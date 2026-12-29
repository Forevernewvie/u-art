import html
import os
import smtplib
import time
from email.mime.multipart import MIMEMultipart
from email.mime.text import MIMEText
import schedule

from crawlers.base_crawler import now_kst, redact_secrets
from crawlers.junggu_crawler import JungGuCrawler
from crawlers.kopis_crawler import KopisCrawler
from crawlers.ucac_crawler import UcacCrawler
from deduplicate import run_deduplication


def get_crawlers():
    return [
        KopisCrawler(),
        JungGuCrawler(),
        UcacCrawler(),
    ]


def _parse_smtp_port(raw_port: str) -> int:
    cleaned = raw_port.strip()
    if not cleaned:
        return 587
    port = int(cleaned)
    if not (1 <= port <= 65535):
        raise ValueError(f"Invalid SMTP_PORT: {port}")
    return port


def send_email_report(
    success_count: int,
    fail_count: int,
    new_count: int,
    logs: str,
    *,
    subject_prefix: str = "[U-Art] 크롤러 정기 보고서",
    warning_count: int = 0,
) -> bool:
    smtp_user = os.getenv("SMTP_USER", "").strip()
    smtp_pass = os.getenv("SMTP_PASS", "").strip()
    report_email = os.getenv("REPORT_EMAIL", "").strip()
    smtp_host = os.getenv("SMTP_HOST", "").strip() or "smtp.gmail.com"
    smtp_port_raw = os.getenv("SMTP_PORT", "")

    if not (smtp_user and smtp_pass and report_email):
        print("SMTP credentials not configured; skipping email report.")
        return False

    try:
        smtp_port = _parse_smtp_port(smtp_port_raw)
        msg = MIMEMultipart()
        msg["From"] = smtp_user
        msg["To"] = report_email
        timestamp = now_kst().strftime("%Y-%m-%d %H:%M KST")
        msg["Subject"] = f"{subject_prefix} ({timestamp})"

        escaped_logs = html.escape(redact_secrets(logs))
        body = f"""
        <h2>U-Art 공연 데이터 크롤링 결과</h2>
        <ul>
            <li><b>저장 성공:</b> {success_count}건</li>
            <li><b>신규/변경 업데이트:</b> {new_count}건</li>
            <li><b>실패:</b> {fail_count}건</li>
            <li><b>품질 경고:</b> {warning_count}건</li>
        </ul>
        <hr>
        <h3>상세 로그</h3>
        <pre>{escaped_logs}</pre>
        """
        msg.attach(MIMEText(body, "html"))

        with smtplib.SMTP(smtp_host, smtp_port, timeout=15) as server:
            server.starttls()
            server.login(smtp_user, smtp_pass)
            server.send_message(msg)
        print("Email report sent successfully.")
        return True
    except Exception as e:
        print(f"Failed to send email report: {redact_secrets(str(e))}")
        return False


def full_sync_job(send_email: bool = True):
    print(f"Starting full sync job at {now_kst().isoformat()}")
    total_success = total_fail = total_new = 0
    logs = ""

    for crawler in get_crawlers():
        s, f, n, log = crawler.run()
        print(log, end="")
        total_success += s
        total_fail += f
        total_new += n
        logs += log

    if send_email:
        send_email_report(total_success, total_fail, total_new, logs)
    print(
        f"Full sync job completed (success={total_success}, fail={total_fail}, updated={total_new})."
    )
    return total_success, total_fail, total_new


def send_pipeline_report(
    crawl_outcome: str,
    dedup_outcome: str,
    quality_outcome: str,
    summary_text: str = "",
    *,
    indexes_outcome: str = "success",
    success_count: int = 0,
    fail_count: int = 0,
    updated_count: int = 0,
    warning_count: int = 0,
    only_on_issue: bool = True,
) -> bool:
    step_failures = sum(
        1
        for st in (indexes_outcome, crawl_outcome, dedup_outcome, quality_outcome)
        if st != "success"
    )
    total_fail = fail_count + step_failures
    has_issue = total_fail > 0 or warning_count > 0

    if only_on_issue and not has_issue:
        print(
            "Pipeline healthy (0 failures, 0 warnings); skipping alert email."
        )
        return False

    logs = (
        f"[Pipeline Status]\n"
        f"- MongoDB Indexes: {indexes_outcome}\n"
        f"- Crawler Sync: {crawl_outcome} (success={success_count}, updated={updated_count}, fail={fail_count})\n"
        f"- Deduplication: {dedup_outcome}\n"
        f"- Data Quality Gate: {quality_outcome} (warnings={warning_count})\n"
    )
    if summary_text.strip():
        logs += f"\n{summary_text.strip()}\n"

    subject_prefix = (
        "[U-Art] 크롤러 경고/실패 보고서"
        if has_issue
        else "[U-Art] 크롤러 정기 보고서"
    )
    return send_email_report(
        success_count,
        total_fail,
        updated_count,
        logs,
        subject_prefix=subject_prefix,
        warning_count=warning_count,
    )


def _daemon_cycle():
    try:
        full_sync_job()
        run_deduplication(dry_run=False)
    except Exception as e:
        print(f"[ERROR] Daemon sync cycle failed: {redact_secrets(str(e))}")


if __name__ == "__main__":
    print("Crawler started. Running initial sync...")
    _daemon_cycle()
    schedule.every(6).hours.do(_daemon_cycle)
    while True:
        schedule.run_pending()
        time.sleep(60)
