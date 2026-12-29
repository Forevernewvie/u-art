import os
import re
import sys
from datetime import datetime
from urllib.parse import urlparse
from pymongo import MongoClient

sys.path.insert(0, os.path.dirname(__file__))

from crawlers.base_crawler import (
    HTTPS_UPGRADE_HOSTS,
    MONGO_TIMEOUT_OPTIONS,
    VALID_DISTRICTS,
    _booking_link_identity,
    normalize_venue_name,
    today_kst_str,
)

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
    "복합",
    "기타",
)
VALID_STATES = frozenset({"공연예정", "공연중", "공연완료", "매진", "공연취소"})
SENTINELS = frozenset({"None", "null"})


def _is_valid_calendar_date(value: str) -> bool:
    if not DATE_RE.match(value):
        return False
    try:
        datetime.strptime(value, "%Y.%m.%d")
        return True
    except ValueError:
        return False


def _validate_url(url: str) -> tuple[bool, str]:
    cleaned = url.strip()
    if not cleaned:
        return False, "empty"
    try:
        parsed = urlparse(cleaned)
        _ = parsed.port
    except ValueError:
        return False, "malformed"
    scheme = parsed.scheme.lower()
    host = (parsed.hostname or "").lower()
    if scheme not in ("http", "https") or not host:
        return False, f"unsafe_scheme:{scheme}"
    if scheme == "http" and host in HTTPS_UPGRADE_HOSTS:
        return False, f"http_on_https_host:{host}"
    return True, ""


def evaluate_data_quality(docs: list[dict], today_str: str) -> tuple[list[str], list[str]]:
    """
    Returns (hard_errors, warnings) for the MongoDB performances snapshot.
    Hard errors fail the crawler workflow (exit 1).
    Warnings are surfaced in logs and GitHub Actions Step Summary without blocking sync.
    """
    hard_errors: list[str] = []
    warnings: list[str] = []

    if not docs:
        hard_errors.append("Performances collection is empty (0 documents).")
        print("[QUALITY] Checked 0 total docs: 1 hard errors, 0 warnings.")
        return hard_errors, warnings

    seen_ids: set[str] = set()
    seen_kopis_ids: set[str] = set()
    active_count = 0

    for doc in docs:
        doc_id = str(doc.get("id") or "").strip()
        if not doc_id:
            hard_errors.append(f"Empty/missing id on document: title={doc.get('title')!r}")
        else:
            if doc_id in seen_ids:
                hard_errors.append(f"Duplicate id detected: {doc_id}")
            seen_ids.add(doc_id)

        kopis_id = str(doc.get("kopisId") or "").strip()
        if kopis_id:
            if kopis_id in seen_kopis_ids:
                hard_errors.append(f"Duplicate kopisId detected: {kopis_id}")
            seen_kopis_ids.add(kopis_id)

        if "isSoldOut" in doc:
            hard_errors.append(f"Deprecated 'isSoldOut' field present on {doc_id}")

        title = str(doc.get("title") or "").strip()
        if not title or title in SENTINELS:
            hard_errors.append(f"Empty/invalid title on {doc_id}")

        start_d = str(doc.get("startDate") or "")
        end_d = str(doc.get("endDate") or "")
        dates_valid = _is_valid_calendar_date(start_d) and _is_valid_calendar_date(end_d) and end_d >= start_d
        if not dates_valid:
            hard_errors.append(f"Invalid/reversed date on {doc_id}: {start_d} ~ {end_d}")

        state = str(doc.get("state") or "").strip()
        is_active = dates_valid and end_d >= today_str
        if dates_valid and not is_active and state not in ("공연완료", "공연취소"):
            warnings.append(f"Past show stale state on {doc_id}: state={state!r}, endDate={end_d}")
        if not state or state not in VALID_STATES:
            warnings.append(f"Unrecognized state on {doc_id}: {state!r}")

        # Always check URL safety on past docs too since detail API serves them
        if not is_active and dates_valid:
            past_poster = str(doc.get("posterUrl") or "").strip()
            if past_poster and past_poster not in SENTINELS:
                ok, reason = _validate_url(past_poster)
                if not ok and reason.startswith(("unsafe_scheme:", "malformed")):
                    hard_errors.append(f"Past show unsafe posterUrl ({reason}): {doc_id} ({past_poster})")
            past_detail_images = doc.get("detailImages")
            if past_detail_images is not None and not isinstance(past_detail_images, list):
                hard_errors.append(f"Past show detailImages is not a list on {doc_id}")
            elif isinstance(past_detail_images, list):
                for pimg in past_detail_images:
                    if pimg:
                        ok, reason = _validate_url(str(pimg))
                        if not ok and reason.startswith(("unsafe_scheme:", "malformed")):
                            hard_errors.append(f"Past show unsafe detailImages ({reason}): {doc_id} ({pimg})")
            past_links = doc.get("bookingLinks")
            if past_links is not None and not isinstance(past_links, list):
                hard_errors.append(f"Past show bookingLinks is not a list on {doc_id}")
            elif isinstance(past_links, list):
                for pl in past_links:
                    if isinstance(pl, dict):
                        purl = str(pl.get("url") or "").strip()
                        if purl:
                            ok, reason = _validate_url(purl)
                            if not ok and reason.startswith(("unsafe_scheme:", "malformed")):
                                hard_errors.append(f"Past show unsafe bookingLink ({reason}): {doc_id} ({purl})")
            continue
        if is_active:
            active_count += 1

        if is_active and state == "공연완료":
            warnings.append(f"Active show prematurely marked 공연완료: {doc_id} (endDate={end_d})")

        poster = str(doc.get("posterUrl") or "").strip()
        if not poster or poster in SENTINELS:
            hard_errors.append(f"Active show missing posterUrl: {doc_id} ({title})")
        else:
            ok, reason = _validate_url(poster)
            if not ok:
                hard_errors.append(f"Active show invalid HTTP posterUrl ({reason}): {doc_id} ({poster})")

        raw_detail_images = doc.get("detailImages")
        if raw_detail_images is not None and not isinstance(raw_detail_images, list):
            hard_errors.append(f"Active show detailImages is not a list on {doc_id}")
        else:
            for img_url in raw_detail_images or []:
                ok, reason = _validate_url(str(img_url or ""))
                if not ok:
                    hard_errors.append(f"Active show invalid/HTTP detailImages ({reason}): {doc_id} ({img_url})")

        raw_links = doc.get("bookingLinks")
        if raw_links is not None and not isinstance(raw_links, list):
            hard_errors.append(f"Active show bookingLinks is not a list on {doc_id}")
            links = []
        else:
            links = raw_links or []
        identities: set[str] = set()
        detail_scopes: set[str] = set()
        list_scopes: set[str] = set()

        for link in links:
            if not isinstance(link, dict):
                hard_errors.append(f"Non-object bookingLink on {doc_id}")
                continue
            url = str(link.get("url") or "").strip()
            ok, reason = _validate_url(url)
            if not ok:
                hard_errors.append(f"Invalid/HTTP bookingLink ({reason}) on {doc_id}: {url}")
                continue
            identity, is_detail = _booking_link_identity(url)
            if identity in identities:
                warnings.append(
                    f"Duplicate canonical booking link on {doc_id}: {identity} ({url})"
                )
            identities.add(identity)
            prefix = identity.split(":", 1)[0]
            if prefix in ("ucac", "junggu"):
                (detail_scopes if is_detail else list_scopes).add(prefix)
            elif prefix == "naver":
                parts = identity.split(":")
                if len(parts) >= 2:
                    scope = f"naver:{parts[1]}"
                    (detail_scopes if is_detail else list_scopes).add(scope)

        for scope in detail_scopes & list_scopes:
            warnings.append(
                f"Both list and detail booking links present on {doc_id} for scope '{scope}'"
            )

        venue = str(doc.get("venue") or "").strip()
        if not venue:
            hard_errors.append(f"Active show missing venue: {doc_id}")
        elif normalize_venue_name(venue) != venue:
            warnings.append(f"Unnormalized venue name on {doc_id}: {venue!r}")

        district = str(doc.get("district") or "").strip()
        if district not in VALID_DISTRICTS:
            warnings.append(f"Unmapped/invalid district on {doc_id}: district={district!r}, venue={venue!r}")

        genre = str(doc.get("genre") or "").strip()
        if not genre or genre in SENTINELS or not any(tok in genre for tok in KNOWN_GENRE_TOKENS):
            warnings.append(
                f"Unrecognized genre on {doc_id}: genre={genre!r}, title={title!r}"
            )

        price = str(doc.get("price") or "").strip()
        if not price or price in SENTINELS:
            warnings.append(f"Active show missing price: {doc_id} ({title})")

        if not links:
            warnings.append(
                f"Active show has empty bookingLinks: {doc_id} ({title})"
            )

    print(
        f"[QUALITY] Checked {len(docs)} total docs ({active_count} active): "
        f"{len(hard_errors)} hard errors, {len(warnings)} warnings."
    )
    return hard_errors, warnings


def _escape_md_inline(text: str) -> str:
    return text.replace("`", "'").replace("\r", " ").replace("\n", " ")


def _write_summary(hard_errors: list[str], warnings: list[str]):
    summary_path = os.getenv("GITHUB_STEP_SUMMARY", "").strip()
    if not summary_path:
        return
    lines = ["### U-Art Data Quality Gate", ""]
    if not hard_errors and not warnings:
        lines.append("- All checks passed with **0 errors** and **0 warnings**.")
    if hard_errors:
        lines.append(f"#### Hard Errors ({len(hard_errors)})")
        lines.extend(f"- `{_escape_md_inline(err)}`" for err in hard_errors)
        lines.append("")
    if warnings:
        lines.append(f"#### Warnings ({len(warnings)})")
        lines.extend(f"- `{_escape_md_inline(w)}`" for w in warnings)
        lines.append("")
    with open(summary_path, "a", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")


def _write_github_output(hard_errors: list[str], warnings: list[str]):
    output_path = os.getenv("GITHUB_OUTPUT", "").strip()
    if not output_path:
        return
    with open(output_path, "a", encoding="utf-8") as f:
        f.write(f"error_count={len(hard_errors)}\n")
        f.write(f"warning_count={len(warnings)}\n")


def main() -> int:
    mongo_uri = os.getenv("MONGO_URI", "").strip()
    if not mongo_uri:
        print("ERROR: MONGO_URI environment variable is required")
        return 1

    client = MongoClient(mongo_uri, **MONGO_TIMEOUT_OPTIONS)
    try:
        docs = list(client.uart.performances.find({}))
    finally:
        client.close()

    today_str = today_kst_str()
    hard_errors, warnings = evaluate_data_quality(docs, today_str)

    for w in warnings:
        print(f"[WARN] {w}")
    for err in hard_errors:
        print(f"[ERROR] {err}")

    _write_summary(hard_errors, warnings)
    _write_github_output(hard_errors, warnings)
    return 1 if hard_errors else 0


if __name__ == "__main__":
    raise SystemExit(main())
