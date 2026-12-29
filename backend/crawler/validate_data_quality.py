import os
import re
import sys
from datetime import datetime, timezone
from pymongo import MongoClient

sys.path.insert(0, os.path.dirname(__file__))

from crawlers.base_crawler import _booking_link_identity, normalize_venue_name

DATE_RE = re.compile(r"^\d{4}\.\d{2}\.\d{2}$")
KNOWN_GENRE_TOKENS = (
    "뮤지컬",
    "연극",
    "클래식",
    "서양음악",
    "오페라",
    "국악",
    "한국음악",
    "대중음악",
    "무용",
    "발레",
    "서커스",
    "마술",
    "기타",
)
HTTPS_REQUIRED_HOSTS = (
    "http://www.ticketlink.co.kr/",
    "http://ticket.interpark.com/",
    "http://www.kopis.or.kr/",
    "http://kopis.or.kr/",
)


def evaluate_data_quality(docs: list[dict], today_str: str) -> tuple[list[str], list[str]]:
    """
    Returns (hard_errors, warnings) for the MongoDB performances snapshot.
    Hard errors fail the crawler workflow (exit 1).
    Warnings are surfaced in logs and GitHub Actions Step Summary without blocking sync.
    """
    hard_errors: list[str] = []
    warnings: list[str] = []

    seen_ids: set[str] = set()
    active_count = 0

    for doc in docs:
        doc_id = str(doc.get("id") or "")
        if doc_id:
            if doc_id in seen_ids:
                hard_errors.append(f"Duplicate id detected: {doc_id}")
            seen_ids.add(doc_id)

        if "isSoldOut" in doc:
            hard_errors.append(f"Deprecated 'isSoldOut' field present on {doc_id}")

        start_d = str(doc.get("startDate") or "")
        end_d = str(doc.get("endDate") or "")
        if not DATE_RE.match(start_d) or not DATE_RE.match(end_d) or end_d < start_d:
            hard_errors.append(f"Invalid/reversed date on {doc_id}: {start_d} ~ {end_d}")
            continue

        is_active = end_d >= today_str
        if not is_active:
            continue
        active_count += 1

        poster = str(doc.get("posterUrl") or "").strip()
        if not poster:
            hard_errors.append(f"Active show missing posterUrl: {doc_id} ({doc.get('title')})")
        elif poster.startswith("http://"):
            hard_errors.append(f"Active show has HTTP posterUrl: {doc_id} ({poster})")

        links = doc.get("bookingLinks") or []
        identities: set[str] = set()
        detail_prefixes: set[str] = set()
        list_prefixes: set[str] = set()

        for link in links:
            url = str(link.get("url") or "").strip()
            if any(url.startswith(prefix) for prefix in HTTPS_REQUIRED_HOSTS):
                hard_errors.append(f"HTTP URL on HTTPS-capable host for {doc_id}: {url}")
            if url:
                identity, is_detail = _booking_link_identity(url)
                if identity in identities:
                    warnings.append(
                        f"Duplicate canonical booking link on {doc_id}: {identity} ({url})"
                    )
                identities.add(identity)
                prefix = identity.split(":", 1)[0]
                if prefix in ("ucac", "junggu"):
                    if is_detail:
                        detail_prefixes.add(prefix)
                    else:
                        list_prefixes.add(prefix)

        for prefix in detail_prefixes & list_prefixes:
            warnings.append(
                f"Both list and detail booking links present on {doc_id} for host '{prefix}'"
            )

        venue = str(doc.get("venue") or "")
        if normalize_venue_name(venue) != venue:
            warnings.append(f"Unnormalized venue name on {doc_id}: {venue!r}")

        district = str(doc.get("district") or "").strip()
        if not district or district == "전체":
            warnings.append(f"Unmapped district on {doc_id}: venue={venue!r}")

        genre = str(doc.get("genre") or "").strip()
        if not genre or not any(tok in genre for tok in KNOWN_GENRE_TOKENS):
            warnings.append(
                f"Unrecognized genre on {doc_id}: genre={genre!r}, title={doc.get('title')!r}"
            )

        if not str(doc.get("price") or "").strip():
            warnings.append(f"Active show missing price: {doc_id} ({doc.get('title')})")

        if not links:
            warnings.append(
                f"Active show has empty bookingLinks: {doc_id} ({doc.get('title')})"
            )

    print(
        f"[QUALITY] Checked {len(docs)} total docs ({active_count} active): "
        f"{len(hard_errors)} hard errors, {len(warnings)} warnings."
    )
    return hard_errors, warnings


def _write_summary(hard_errors: list[str], warnings: list[str]):
    summary_path = os.getenv("GITHUB_STEP_SUMMARY", "").strip()
    if not summary_path:
        return
    lines = ["### U-Art Data Quality Gate", ""]
    if not hard_errors and not warnings:
        lines.append("- All checks passed with **0 errors** and **0 warnings**.")
    if hard_errors:
        lines.append(f"#### Hard Errors ({len(hard_errors)})")
        lines.extend(f"- {err}" for err in hard_errors)
        lines.append("")
    if warnings:
        lines.append(f"#### Warnings ({len(warnings)})")
        lines.extend(f"- {w}" for w in warnings)
        lines.append("")
    with open(summary_path, "a", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")


def main() -> int:
    mongo_uri = os.getenv("MONGO_URI", "").strip()
    if not mongo_uri:
        print("ERROR: MONGO_URI environment variable is required")
        return 1

    client = MongoClient(mongo_uri)
    try:
        docs = list(client.uart.performances.find({}))
    finally:
        client.close()

    today_str = datetime.now(timezone.utc).strftime("%Y.%m.%d")
    hard_errors, warnings = evaluate_data_quality(docs, today_str)

    for w in warnings:
        print(f"[WARN] {w}")
    for err in hard_errors:
        print(f"[ERROR] {err}")

    _write_summary(hard_errors, warnings)
    return 1 if hard_errors else 0


if __name__ == "__main__":
    raise SystemExit(main())
