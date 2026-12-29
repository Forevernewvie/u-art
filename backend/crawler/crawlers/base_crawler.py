import abc
import hashlib
import os
import re
from datetime import datetime, timezone
from urllib.parse import parse_qs, urlparse
from pymongo import MongoClient

DETAIL_TEXT_FIELDS = ("price", "cast", "runtime", "timeGuidance", "ageLimit", "posterUrl", "genre")


def normalize_media_url(url: str) -> str:
    """Upgrades legacy KOPIS HTTP/www media URLs to canonical HTTPS."""
    if not url:
        return ""
    cleaned = url.strip()
    for prefix in (
        "http://www.kopis.or.kr/",
        "https://www.kopis.or.kr/",
        "http://kopis.or.kr/",
    ):
        if cleaned.startswith(prefix):
            return "https://kopis.or.kr/" + cleaned[len(prefix) :]
    return cleaned


def normalize_booking_url(url: str) -> str:
    """Upgrades known HTTPS-capable ticketing domains from HTTP to HTTPS."""
    if not url:
        return ""
    cleaned = url.strip()
    for domain in ("www.ticketlink.co.kr/", "ticket.interpark.com/"):
        http_prefix = f"http://{domain}"
        if cleaned.startswith(http_prefix):
            return f"https://{domain}" + cleaned[len(http_prefix) :]
    return cleaned


def normalize_venue_name(venue: str) -> str:
    """Cleans duplicate KOPIS '(venue)' suffixes and stray whitespace inside parentheses."""
    if not venue:
        return ""
    cleaned = " ".join(venue.split())
    dup_match = re.match(r"^(.+?)\s*\(\s*\1\s*\)$", cleaned)
    if dup_match:
        cleaned = dup_match.group(1).strip()
    cleaned = re.sub(r"\(\s+", "(", cleaned)
    cleaned = re.sub(r"\s+\)", ")", cleaned)
    return cleaned


def map_venue_to_district(venue: str) -> str:
    """Maps verified Ulsan venues to their administrative district."""
    if not venue:
        return "전체"
    if any(kw in venue for kw in ("중구", "함월홀", "달빛마루", "아트홀 마당", "토마토소극장", "J아트홀")):
        return "중구"
    if any(kw in venue for kw in ("남구", "울산문화예술회관", "울산문예회관")):
        return "남구"
    if any(kw in venue for kw in ("북구", "레미어린이극장")):
        return "북구"
    if any(kw in venue for kw in ("동구", "현대예술관", "HD아트센터", "꽃바위")):
        return "동구"
    if any(kw in venue for kw in ("울주", "서울주")):
        return "울주군"
    return "전체"


def _clean_text(value: str | None) -> str:
    if not value:
        return ""
    text = value.strip()
    return "" if text in ("None", "null") else text


def canonical_date(d_str: str) -> str:
    """Normalizes YYYY-MM-DD or YYYY.MM.DD to YYYY.MM.DD."""
    if not d_str:
        return ""
    cleaned = d_str.strip().replace("-", ".")
    parts = cleaned.split(".")
    if len(parts) == 3:
        return f"{parts[0]}.{parts[1].zfill(2)}.{parts[2].zfill(2)}"
    return cleaned


def canonical_venue(v_str: str) -> str:
    """Normalizes venue names into core facility clusters without cross-district collision."""
    if not v_str:
        return ""
    v_str = normalize_venue_name(v_str)
    if "북구" in v_str and ("문화예술회관" in v_str or "문예회관" in v_str):
        return "북구문화예술회관"
    if "울주" in v_str and ("문화예술회관" in v_str or "문예회관" in v_str):
        return "울주문화예술회관"
    if "중구문화의전당" in v_str or "함월홀" in v_str or "달빛마루" in v_str:
        return "중구문화의전당"
    if "문화예술회관" in v_str or "문예회관" in v_str:
        return "울산문화예술회관"
    if "태화강" in v_str:
        return "태화강"
    if "꽃바위" in v_str:
        return "꽃바위문화관"
    if "서울주" in v_str:
        return "서울주문화센터"
    if "현대예술관" in v_str:
        return "현대예술관"
    return re.sub(r"[\s\W_]+", "", v_str)


def canonical_title(t_str: str) -> str:
    """Strips regional brackets, subtitles, and symbols for fuzzy matching."""
    if not t_str:
        return ""
    s = re.sub(r"\[.*?\]", "", t_str)
    s = re.sub(r"\(.*?\)", "", s)
    s = re.sub(r"[\s\W_]+", "", s)
    return s.lower()


def is_same_performance(perf_a: dict, perf_b: dict) -> bool:
    """Identity key check: canonical date + venue cluster + title fuzzy inclusion."""
    date_a = canonical_date(perf_a.get("startDate", ""))
    date_b = canonical_date(perf_b.get("startDate", ""))
    if date_a and date_b and date_a != date_b:
        return False

    venue_a = canonical_venue(perf_a.get("venue", ""))
    venue_b = canonical_venue(perf_b.get("venue", ""))
    if venue_a and venue_b and venue_a != venue_b:
        return False

    title_a = canonical_title(perf_a.get("title", ""))
    title_b = canonical_title(perf_b.get("title", ""))
    if not title_a or not title_b:
        return False

    # 1. Direct inclusion
    if title_a in title_b or title_b in title_a:
        return True

    # 2. Significant keyword inclusion (handles '양파 콘서트' vs '양파X전진희 콘서트')
    kws_a = set(re.findall(r"[가-힣a-zA-Z0-9]{2,}", perf_a.get("title", "")))
    kws_b = set(re.findall(r"[가-힣a-zA-Z0-9]{2,}", perf_b.get("title", "")))
    stopwords = {
        "울산",
        "공연",
        "콘서트",
        "연주회",
        "정기연주회",
        "대공연장",
        "소공연장",
        "함월홀",
        "기획",
        "초청",
    }
    sig_a = kws_a - stopwords
    sig_b = kws_b - stopwords
    if sig_a and sig_b and any(w1 in w2 or w2 in w1 for w1 in sig_a for w2 in sig_b):
        return True

    # 3. 4-character substring matching
    min_len = min(len(title_a), len(title_b))
    if min_len >= 4:
        for i in range(len(title_a) - 3):
            sub = title_a[i : i + 4]
            if sub in title_b:
                return True

    return False


def _booking_link_identity(url: str) -> tuple[str, bool]:
    """
    Returns (canonical_identity_key, is_detail_link) for a booking URL.
    Used to collapse duplicate links pointing to the same show (e.g. same per_sn/prcValue)
    and drop generic list links when a specific detail link exists for the same venue host.
    """
    parsed = urlparse(url)
    host = parsed.netloc.lower().removeprefix("www.")
    path = parsed.path.rstrip("/")
    qs = parse_qs(parsed.query)

    if host == "ulsan.go.kr" and "/ucac/art" in path:
        per_sn = qs.get("per_sn", [""])[0].strip()
        if per_sn:
            return (f"ucac:{per_sn}", True)
        return ("ucac:__list__", False)

    if host == "artscenter.junggu.ulsan.kr":
        prc_value = qs.get("prcValue", [""])[0].strip()
        if prc_value:
            return (f"junggu:{prc_value}", True)
        return ("junggu:__list__", False)

    if host == "booking.naver.com":
        m = re.search(r"/bizes/(\d+)", path)
        if m:
            return (f"naver:{m.group(1)}", True)

    if host == "ticket.interpark.com":
        goods = qs.get("GoodsCode", [""])[0].strip()
        if goods:
            return (f"interpark:{goods}", True)

    if host == "ticketlink.co.kr":
        m = re.search(r"/product/(\d+)", path)
        if m:
            return (f"ticketlink:{m.group(1)}", True)

    if host == "ticket.yes24.com":
        m = re.search(r"/Perf/(\d+)", path, re.IGNORECASE)
        if m:
            return (f"yes24:{m.group(1)}", True)

    normalized = f"{parsed.scheme.lower()}://{host}{path}"
    if parsed.query:
        normalized = f"{normalized}?{parsed.query}"
    return (normalized.lower(), True)


def _is_better_link(candidate: dict, current: dict) -> bool:
    cand_name = candidate.get("name", "")
    curr_name = current.get("name", "")
    cand_has_official = any(kw in cand_name for kw in ("공식", "직예매", "예매"))
    curr_has_official = any(kw in curr_name for kw in ("공식", "직예매", "예매"))
    if cand_has_official != curr_has_official:
        return cand_has_official
    return len(candidate.get("url", "")) < len(current.get("url", ""))


def merge_booking_links(links_a: list, links_b: list) -> list:
    """
    Single source of truth for booking link normalization & deduplication:
    - Upgrades known HTTPS-capable ticketing URLs
    - Collapses duplicate URLs sharing canonical show ID (per_sn, prcValue, GoodsCode, etc.)
    - Drops generic venue list URLs when a specific detail link exists for that venue
    - Prioritizes direct Naver / official venue booking links first
    """
    by_identity: dict[str, tuple[dict, bool]] = {}

    for link in links_a + links_b:
        url = normalize_booking_url(link.get("url") or "")
        if not url:
            continue
        name = (link.get("name") or "").strip() or "예매처"
        clean_link = {"name": name, "url": url}
        identity, is_detail = _booking_link_identity(url)

        if identity not in by_identity:
            by_identity[identity] = (clean_link, is_detail)
        elif _is_better_link(clean_link, by_identity[identity][0]):
            by_identity[identity] = (clean_link, is_detail)

    detail_prefixes = {
        key.split(":", 1)[0]
        for key, (_link, is_detail) in by_identity.items()
        if is_detail and key.startswith(("ucac:", "junggu:"))
    }

    priority_links = []
    other_links = []
    for key, (clean_link, is_detail) in by_identity.items():
        if not is_detail and key.split(":", 1)[0] in detail_prefixes:
            continue
        name = clean_link["name"]
        url_lower = clean_link["url"].lower()
        if (
            "booking.naver.com" in url_lower
            or any(
                kw in name for kw in ("중구", "문예회관", "공식", "직예매", "전당", "네이버")
            )
        ):
            priority_links.append(clean_link)
        else:
            other_links.append(clean_link)

    return priority_links + other_links


class BaseCrawler(abc.ABC):
    def __init__(self):
        mongo_uri = os.getenv("MONGO_URI", "").strip()
        if not mongo_uri:
            raise RuntimeError("MONGO_URI environment variable is required")
        self.client = MongoClient(mongo_uri)
        self.db = self.client.uart
        self.performances = self.db.performances
        self.success_count = 0
        self.updated_count = 0
        self.error_log = ""

    def save_performance(self, perf: dict):
        # Never persist deprecated isSoldOut field
        perf.pop("isSoldOut", None)

        # Normalize dates and media URLs on ingestion
        start_d = canonical_date(perf.get("startDate", ""))
        perf["startDate"] = start_d
        if perf.get("endDate"):
            perf["endDate"] = canonical_date(perf.get("endDate", ""))

        if "posterUrl" in perf:
            perf["posterUrl"] = normalize_media_url(perf.get("posterUrl") or "")
        if "detailImages" in perf and isinstance(perf["detailImages"], list):
            perf["detailImages"] = [
                normalize_media_url(url) for url in perf["detailImages"] if url
            ]
        if perf.get("venue"):
            perf["venue"] = normalize_venue_name(perf["venue"])
        if not perf.get("district") or perf.get("district") == "전체":
            perf["district"] = map_venue_to_district(perf.get("venue", ""))
        if isinstance(perf.get("bookingLinks"), list):
            perf["bookingLinks"] = [
                {
                    "name": link.get("name", ""),
                    "url": normalize_booking_url(link.get("url") or ""),
                }
                for link in perf["bookingLinks"]
                if (link.get("url") or "").strip()
            ]

        perf["normTitle"] = canonical_title(perf.get("title", ""))

        # Ensure unique, stable deterministic ID
        if not perf.get("id"):
            raw_key = f"{perf.get('venue')}_{perf.get('normTitle')}_{start_d}".encode()
            h = hashlib.md5(raw_key, usedforsecurity=False).hexdigest()[:12]
            perf["id"] = f"{perf.get('source', 'CRAWLED').lower()}_{h}"

        # 1. Search by exact ID first, plus date variations (dot and hyphen)
        dash_date = start_d.replace(".", "-")
        or_clauses: list[dict] = [{"startDate": start_d}, {"startDate": dash_date}]
        if perf.get("id"):
            or_clauses.insert(0, {"id": perf["id"]})
        candidates = list(self.performances.find({"$or": or_clauses}))

        matching_docs = [
            doc
            for doc in candidates
            if (perf.get("id") and doc.get("id") == perf["id"])
            or is_same_performance(perf, doc)
        ]
        target_doc = None
        extra_docs = []

        if matching_docs:
            kopis_targets = [d for d in matching_docs if d.get("source") == "KOPIS"]
            target_doc = kopis_targets[0] if kopis_targets else matching_docs[0]
            extra_docs = [d for d in matching_docs if d["_id"] != target_doc["_id"]]

        now_utc = datetime.now(timezone.utc)
        perf["updatedAt"] = now_utc

        if target_doc:
            existing_source = target_doc.get("source", "CRAWLED")
            new_source = perf.get("source", "CRAWLED")

            all_existing_links = list(target_doc.get("bookingLinks", []))
            for ex in extra_docs:
                all_existing_links.extend(ex.get("bookingLinks", []))

            merged_links = merge_booking_links(
                perf.get("bookingLinks", []), all_existing_links
            )

            if new_source == "KOPIS":
                # KOPIS is authoritative baseline; preserve rich fields if incoming lacks them
                perf["bookingLinks"] = merged_links
                for field in DETAIL_TEXT_FIELDS:
                    if not _clean_text(perf.get(field)) and _clean_text(
                        target_doc.get(field)
                    ):
                        perf[field] = target_doc.get(field)
                if not perf.get("detailImages") and target_doc.get("detailImages"):
                    perf["detailImages"] = target_doc.get("detailImages")
                existing_venue = normalize_venue_name(target_doc.get("venue") or "")
                if "(" in existing_venue and "(" not in (perf.get("venue") or ""):
                    perf["venue"] = existing_venue
                perf.pop("isSoldOut", None)
                self.performances.replace_one({"_id": target_doc["_id"]}, perf)
                self.updated_count += 1

            elif new_source == "CRAWLED" and existing_source == "KOPIS":
                # KOPIS baseline is preserved; enrich booking links, missing details, and detailed venue
                update_fields: dict = {
                    "bookingLinks": merged_links,
                    "updatedAt": now_utc,
                }
                for field in DETAIL_TEXT_FIELDS:
                    if _clean_text(perf.get(field)) and not _clean_text(
                        target_doc.get(field)
                    ):
                        update_fields[field] = perf.get(field)
                if perf.get("detailImages") and not target_doc.get("detailImages"):
                    update_fields["detailImages"] = perf.get("detailImages")
                if "(" in (perf.get("venue") or "") and "(" not in (
                    target_doc.get("venue") or ""
                ):
                    update_fields["venue"] = perf.get("venue")
                self.performances.update_one(
                    {"_id": target_doc["_id"]},
                    {"$set": update_fields, "$unset": {"isSoldOut": ""}},
                )
                self.updated_count += 1
            else:
                # Same source (CRAWLED -> CRAWLED): keep merged links and non-empty fields
                perf["bookingLinks"] = merged_links
                for field in DETAIL_TEXT_FIELDS:
                    if not _clean_text(perf.get(field)) and _clean_text(
                        target_doc.get(field)
                    ):
                        perf[field] = target_doc.get(field)
                perf.pop("isSoldOut", None)
                self.performances.replace_one({"_id": target_doc["_id"]}, perf)
                self.updated_count += 1

            if extra_docs:
                self.performances.delete_many(
                    {"_id": {"$in": [d["_id"] for d in extra_docs]}}
                )
        else:
            self.performances.insert_one(perf)
            self.updated_count += 1

        self.success_count += 1

    def run(self):
        """Returns a tuple: (success_count, fail_count, new_updated_count, log_str)."""
        self.success_count = 0
        self.updated_count = 0
        self.error_log = ""

        try:
            print(f"Fetching {self.get_name()} data...")
            self.fetch_data()
            msg = f"{self.get_name()}: {self.success_count}건 수집 완료\n"
            return self.success_count, 0, self.updated_count, msg
        except Exception as e:
            msg = f"{self.get_name()} Failed: {str(e)}\n"
            return 0, 1, 0, msg

    @abc.abstractmethod
    def get_name(self) -> str:
        pass

    @abc.abstractmethod
    def fetch_data(self):
        pass
