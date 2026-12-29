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


def send_email_report(success_count: int, fail_count: int, new_count: int, logs: str):
    smtp_user = os.getenv("SMTP_USER", "").strip()
    smtp_pass = os.getenv("SMTP_PASS", "").strip()
    report_email = os.getenv("REPORT_EMAIL", "").strip()

    if not (smtp_user and smtp_pass and report_email):
        print("SMTP credentials not configured; skipping email report.")
        return

    try:
        msg = MIMEMultipart()
        msg["From"] = smtp_user
        msg["To"] = report_email
        timestamp = now_kst().strftime("%Y-%m-%d %H:%M KST")
        msg["Subject"] = f"[U-Art] 크롤러 정기 보고서 ({timestamp})"

        escaped_logs = html.escape(redact_secrets(logs))
        body = f"""
        <h2>U-Art 공연 데이터 크롤링 결과</h2>
        <ul>
            <li><b>저장 성공:</b> {success_count}건</li>
            <li><b>신규/변경 업데이트:</b> {new_count}건</li>
            <li><b>크롤러 실패:</b> {fail_count}건</li>
        </ul>
        <hr>
        <h3>상세 로그</h3>
        <pre>{escaped_logs}</pre>
        """
        msg.attach(MIMEText(body, "html"))

        with smtplib.SMTP("smtp.gmail.com", 587, timeout=15) as server:
            server.starttls()
            server.login(smtp_user, smtp_pass)
            server.send_message(msg)
        print("Email report sent successfully.")
    except Exception as e:
        print(f"Failed to send email report: {redact_secrets(str(e))}")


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
):
    logs = (
        f"[Pipeline Status]\n"
        f"- Crawler Sync: {crawl_outcome}\n"
        f"- Deduplication: {dedup_outcome}\n"
        f"- Data Quality Gate: {quality_outcome}\n"
    )
    if summary_text.strip():
        logs += f"\n{summary_text.strip()}\n"
    fail_count = sum(
        1 for st in (crawl_outcome, dedup_outcome, quality_outcome) if st != "success"
    )
    send_email_report(0, fail_count, 0, logs)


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
