import abc
import hashlib
import os
import re
from datetime import date, datetime, timedelta, timezone
from urllib.parse import parse_qs, parse_qsl, unquote, urlencode, urlparse, urlunparse
import requests
from requests.adapters import HTTPAdapter
from urllib3.util.retry import Retry
from pymongo import MongoClient
from pymongo.errors import DuplicateKeyError

KST = timezone(timedelta(hours=9))
DETAIL_TEXT_FIELDS = ("price", "cast", "runtime", "timeGuidance", "ageLimit", "posterUrl", "genre")
MONGO_TIMEOUT_OPTIONS = {
    "serverSelectionTimeoutMS": 10000,
    "connectTimeoutMS": 10000,
    "socketTimeoutMS": 30000,
}
HTTPS_UPGRADE_HOSTS = frozenset(
    {
        "www.ticketlink.co.kr",
        "ticketlink.co.kr",
        "m.ticketlink.co.kr",
        "ticket.interpark.com",
        "tickets.interpark.com",
        "nol.interpark.com",
        "booking.naver.com",
        "m.booking.naver.com",
        "ticket.yes24.com",
        "m.yes24.com",
        "www.kopis.or.kr",
        "kopis.or.kr",
        "www.ulsan.go.kr",
        "ucac.ulsan.go.kr",
        "artscenter.junggu.ulsan.kr",
    }
)
VALID_DISTRICTS = frozenset({"중구", "남구", "북구", "동구", "울주군"})
_PART_MARKER_RE = re.compile(
    r"[\[(](오전|오후|저녁|낮|밤|마티네|\d+부|\d+회차?|\d{1,2}:\d{2}|(?:오전|오후)\s*\d+시)[\])]"
)
_TITLE_STOPWORDS = frozenset(
    {
        "울산",
        "울산중구",
        "중구",
        "남구",
        "북구",
        "동구",
        "울주",
        "공연",
        "콘서트",
        "연주회",
        "정기연주회",
        "독주회",
        "송년음악회",
        "신년음악회",
        "음악회",
        "뮤지컬",
        "연극",
        "발레",
        "오페라",
        "클래식",
        "국악",
        "무용",
        "가족",
        "갈라",
        "겨울",
        "여름",
        "가을",
        "봄",
        "어린이",
        "어린이 뮤지컬",
        "어린이뮤지컬",
        "가족 뮤지컬",
        "대공연장",
        "소공연장",
        "함월홀",
        "달빛마루",
        "기획",
        "초청",
        "the",
        "and",
        "of",
    }
)
_SUBHALL_TOKENS = ("대공연장", "소공연장", "야외공연장", "함월홀", "달빛마루", "전시장")


def now_kst() -> datetime:
    """Returns timezone-aware current time in Asia/Seoul (UTC+9)."""
    return datetime.now(KST)


def today_kst_str() -> str:
    """Returns current KST date formatted as YYYY.MM.DD."""
    return now_kst().strftime("%Y.%m.%d")


def redact_secrets(text: str) -> str:
    """Redacts API keys and MongoDB URIs from logs/error strings."""
    if not text:
        return ""
    masked = re.sub(r"(service=)[^&\s'\"]+", r"\1[REDACTED]", str(text), flags=re.IGNORECASE)
    masked = re.sub(r"mongodb(\+srv)?://[^\s'\"]+", r"mongodb\1://[REDACTED]", masked, flags=re.IGNORECASE)
    return masked


def create_retry_session(user_agent: str) -> requests.Session:
    """Creates a requests Session with bounded retries and backoff for 429/5xx."""
    session = requests.Session()
    session.headers.update({"User-Agent": user_agent})
    retry = Retry(
        total=3,
        backoff_factor=0.5,
        status_forcelist=(429, 500, 502, 503, 504),
        allowed_methods=("GET",),
        raise_on_status=False,
    )
    adapter = HTTPAdapter(max_retries=retry)
    session.mount("https://", adapter)
    session.mount("http://", adapter)
    return session


def parse_ul_info_meta(soup) -> dict[str, str]:
    """Extracts timeGuidance, runtime, and ageLimit from UCAC/Junggu ul.info > li blocks."""
    meta: dict[str, str] = {}
    for li in soup.select("ul.info > li"):
        cate_el = li.select_one(".cate")
        detail_el = li.select_one(".detail")
        if not cate_el or not detail_el:
            continue
        label = " ".join(cate_el.get_text(" ", strip=True).split())
        value = " ".join(detail_el.get_text(" ", strip=True).replace("\xa0", " ").split())
        if not value or value in ("None", "null"):
            continue
        if label in ("공연시간", "공연 일시", "공연일시"):
            meta["timeGuidance"] = value
        elif label in ("러닝타임", "소요시간"):
            meta["runtime"] = re.sub(r"\s+분", "분", value)
        elif label in ("관람등급", "관람연령"):
            meta["ageLimit"] = value
    return meta


def _safe_parse_http_url(url: str):
    if not url or not isinstance(url, str):
        return None
    cleaned = url.strip()
    if not cleaned:
        return None
    try:
        parsed = urlparse(cleaned)
        _ = parsed.port  # validate port eagerly (urlparse defers ValueError)
    except ValueError:
        return None
    scheme = parsed.scheme.lower()
    if scheme not in ("http", "https") or not parsed.hostname:
        return None
    return parsed


def normalize_media_url(url: str) -> str:
    """Upgrades legacy KOPIS/known HTTP media URLs to canonical HTTPS and rejects non-HTTP(S) schemes."""
    parsed = _safe_parse_http_url(url)
    if parsed is None:
        return ""
    scheme = parsed.scheme.lower()
    hostname = (parsed.hostname or "").lower()
    port = parsed.port
    if hostname in ("www.kopis.or.kr", "kopis.or.kr"):
        hostname = "kopis.or.kr"
        scheme = "https"
        port = None
    elif scheme == "http" and hostname in HTTPS_UPGRADE_HOSTS:
        scheme = "https"
        if port == 80:
            port = None
    port_suffix = f":{port}" if port else ""
    netloc = f"{hostname}{port_suffix}"
    return urlunparse((scheme, netloc, parsed.path, parsed.params, parsed.query, parsed.fragment))


def normalize_booking_url(url: str) -> str:
    """Upgrades known HTTPS-capable ticketing domains from HTTP to HTTPS and rejects unsafe schemes."""
    parsed = _safe_parse_http_url(url)
    if parsed is None:
        return ""
    scheme = parsed.scheme.lower()
    hostname = (parsed.hostname or "").lower()
    port = parsed.port
    if scheme == "http" and hostname in HTTPS_UPGRADE_HOSTS:
        scheme = "https"
        if port == 80:
            port = None
    port_suffix = f":{port}" if port else ""
    netloc = f"{hostname}{port_suffix}"
    return urlunparse((scheme, netloc, parsed.path, parsed.params, parsed.query, parsed.fragment))


def normalize_venue_name(venue: str) -> str:
    """Cleans duplicate KOPIS '(venue)' suffixes and stray whitespace inside parentheses."""
    if not venue:
        return ""
    cleaned = " ".join(venue.split())
    # Limit length before backreference match to stay fast on unexpected input
    if len(cleaned) <= 200:
        dup_match = re.match(r"^(.+?)\s*\(\s*\1\s*\)$", cleaned, flags=re.IGNORECASE)
        if dup_match:
            cleaned = dup_match.group(1).strip()
        cleaned = re.sub(r"(\([^()]{1,60}\))\s*\1$", r"\1", cleaned, flags=re.IGNORECASE)
    cleaned = re.sub(r"\(\s+", "(", cleaned)
    cleaned = re.sub(r"\s+\)", ")", cleaned)
    return cleaned


def map_venue_to_district(venue: str) -> str:
    """Maps verified Ulsan venues to their administrative district."""
    if not venue:
        return "전체"
    if any(bad in venue for bad in ("강남구", "강동구", "강북구")):
        return "전체"
    if any(
        kw in venue
        for kw in (
            "중구문화의전당",
            "중구",
            "함월홀",
            "달빛마루",
            "아트홀 마당",
            "토마토소극장",
            "J아트홀",
            "태화강국가정원",
            "로얄앵커",
            "학생교육문화회관",
        )
    ):
        return "중구"
    if any(
        kw in venue
        for kw in (
            "남구",
            "울산문화예술회관",
            "울산문예회관",
            "울산대공원",
            "KBS홀",
            "KBS울산홀",
            "모스트 아트홀",
            "장생포문화창고",
        )
    ):
        return "남구"
    if any(kw in venue for kw in ("북구", "레미어린이극장")):
        return "북구"
    if any(kw in venue for kw in ("동구", "현대예술관", "HD아트센터", "꽃바위")):
        return "동구"
    if any(kw in venue for kw in ("울주", "서울주", "온양문화복지센터")):
        return "울주군"
    return "전체"


def _clean_text(value: str | None) -> str:
    if value is None or not isinstance(value, str):
        return ""
    text = value.strip()
    return "" if text in ("None", "null") else text


def canonical_date(d_str: str) -> str:
    """Normalizes valid YYYY-MM-DD / YYYY.MM.DD / YYYY/MM/DD / YYYYMMDD / YYYY.M.D to YYYY.MM.DD."""
    if not d_str or not isinstance(d_str, str):
        return ""
    cleaned = re.sub(r"\([^)]*\)", "", d_str.strip()).rstrip(".").strip()
    m = re.match(r"^(\d{4})[.\-/]\s*(\d{1,2})[.\-/]\s*(\d{1,2})$", cleaned)
    if not m:
        m = re.match(r"^(\d{4})(\d{2})(\d{2})$", cleaned)
    if not m:
        return ""
    year, month, day = int(m.group(1)), int(m.group(2)), int(m.group(3))
    try:
        parsed = date(year, month, day)
    except ValueError:
        return ""
    return f"{parsed.year:04d}.{parsed.month:02d}.{parsed.day:02d}"


def parse_date_range(raw_date: str, today: datetime | None = None) -> tuple[str, str]:
    """Parses date range strings cleanly (incl. Dec->Jan/leap rollover & weekday parens)."""
    if not raw_date or not isinstance(raw_date, str):
        return "", ""
    ref = today or now_kst()
    # Strip parenthesized weekday annotations like "(수~금)" BEFORE splitting on "~"
    without_parens = re.sub(r"\([^)]*\)", "", raw_date.replace("\xa0", " "))
    normalized = " ".join(without_parens.split())
    parts = [p.strip() for p in normalized.split("~") if p.strip()]
    if not parts:
        return "", ""

    def _parse_short_md(token: str) -> tuple[int, int] | None:
        cleaned = token.strip().rstrip(".").strip()
        m = re.match(r"^(\d{1,2})[.\-/]\s*(\d{1,2})$", cleaned)
        if not m:
            return None
        return int(m.group(1)), int(m.group(2))

    start_date = canonical_date(parts[0])
    if not start_date:
        md = _parse_short_md(parts[0])
        if not md:
            return "", ""
        if ref.month >= 11 and md[0] <= 2:
            sy_guess = ref.year + 1
        elif ref.month <= 2 and md[0] >= 11:
            sy_guess = ref.year - 1
        else:
            sy_guess = ref.year
        try:
            s_obj = date(sy_guess, md[0], md[1])
            start_date = f"{s_obj.year:04d}.{s_obj.month:02d}.{s_obj.day:02d}"
        except ValueError:
            return "", ""

    if len(parts) == 1:
        return start_date, start_date

    end_token = parts[-1]
    end_date = canonical_date(end_token)
    if not end_date:
        md = _parse_short_md(end_token)
        if md:
            sy, sm, _sd = (int(x) for x in start_date.split("."))
            em, ed = md
            start_obj = date.fromisoformat(start_date.replace(".", "-"))
            cand = None
            if sm >= 11 and em <= 2:
                try:
                    cand = date(sy + 1, em, ed)
                except ValueError:
                    return start_date, ""
            else:
                try:
                    cand = date(sy, em, ed)
                except ValueError:
                    return start_date, ""
                if cand < start_obj:
                    return start_date, ""
            end_date = f"{cand.year:04d}.{cand.month:02d}.{cand.day:02d}"
        else:
            # Handle day-only end token e.g. "2026.12.28 ~ 30"
            day_m = re.match(r"^(\d{1,2})$", end_token.strip().rstrip(".").strip())
            if day_m:
                sy, sm, _sd = (int(x) for x in start_date.split("."))
                try:
                    cand = date(sy, sm, int(day_m.group(1)))
                    end_date = f"{cand.year:04d}.{cand.month:02d}.{cand.day:02d}"
                except ValueError:
                    return start_date, ""
            else:
                return start_date, ""

    if end_date < start_date:
        return start_date, ""
    return start_date, end_date


def canonical_venue(v_str: str) -> str:
    """Normalizes venue names into core facility clusters without cross-district collision."""
    if not v_str:
        return ""
    v_str = normalize_venue_name(v_str)
    v_lower = v_str.lower()
    if "북구" in v_str and ("문화예술회관" in v_str or "문예회관" in v_str):
        return "북구문화예술회관"
    if "울주" in v_str and ("문화예술회관" in v_str or "문예회관" in v_str):
        return "울주문화예술회관"
    if "동구" in v_str and ("문화예술회관" in v_str or "문예회관" in v_str):
        return "동구문화예술회관"
    if "중구문화의전당" in v_str or "함월홀" in v_str or "달빛마루" in v_str:
        return "중구문화의전당"
    if "울산문화예술회관" in v_str or "울산문예회관" in v_str:
        return "울산문화예술회관"
    if "태화강" in v_str:
        return "태화강"
    if "꽃바위" in v_str:
        return "꽃바위문화관"
    if "서울주" in v_str:
        return "서울주문화센터"
    if "현대예술관" in v_str or "hd아트센터" in v_lower:
        return "현대예술관"
    return re.sub(r"[\s\W_]+", "", v_lower)


def _extract_subhall(venue: str) -> str:
    for token in _SUBHALL_TOKENS:
        if token in venue:
            return token
    return ""


def _extract_part_marker(title: str) -> str:
    m = _PART_MARKER_RE.search(title or "")
    return m.group(1) if m else ""


def canonical_title(t_str: str) -> str:
    """Strips regional brackets, subtitles, and symbols for normalized matching."""
    if not t_str:
        return ""
    stripped = re.sub(r"\[.*?\]", "", t_str)
    stripped = re.sub(r"\(.*?\)", "", stripped)
    norm = re.sub(r"[^a-zA-Z0-9가-힣]+", "", stripped).lower()
    if norm:
        return norm
    # Fallback when title consists solely of bracketed text
    return re.sub(r"[^a-zA-Z0-9가-힣]+", "", t_str).lower()


def _significant_tokens(title: str) -> set[str]:
    stripped = re.sub(r"\[.*?\]", " ", title or "")
    stripped = re.sub(r"\(.*?\)", " ", stripped)
    tokens = set()
    for tok in re.findall(r"[가-힣a-zA-Z0-9]{2,}", stripped.lower()):
        if tok in _TITLE_STOPWORDS or tok.isdigit():
            continue
        if re.match(r"^제?\d+회$", tok):
            continue
        tokens.add(tok)
    return tokens


def is_same_performance(perf_a: dict, perf_b: dict) -> bool:
    """Conservative identity check preventing cross-show false merges."""
    # Never auto-merge two distinct KOPIS records
    if perf_a.get("source") == "KOPIS" and perf_b.get("source") == "KOPIS":
        id_a = str(perf_a.get("kopisId") or perf_a.get("id") or "")
        id_b = str(perf_b.get("kopisId") or perf_b.get("id") or "")
        if id_a and id_b and id_a != id_b:
            return False

    date_a = canonical_date(perf_a.get("startDate", ""))
    date_b = canonical_date(perf_b.get("startDate", ""))
    if not date_a or not date_b or date_a != date_b:
        return False

    raw_venue_a = perf_a.get("venue", "") or ""
    raw_venue_b = perf_b.get("venue", "") or ""
    venue_a = canonical_venue(raw_venue_a)
    venue_b = canonical_venue(raw_venue_b)
    if not venue_a or not venue_b or venue_a != venue_b:
        return False

    hall_a = _extract_subhall(raw_venue_a)
    hall_b = _extract_subhall(raw_venue_b)
    if hall_a and hall_b and hall_a != hall_b:
        return False

    raw_title_a = perf_a.get("title", "") or ""
    raw_title_b = perf_b.get("title", "") or ""
    part_a = _extract_part_marker(raw_title_a)
    part_b = _extract_part_marker(raw_title_b)
    if part_a and part_b and part_a != part_b:
        return False

    title_a = canonical_title(raw_title_a)
    title_b = canonical_title(raw_title_b)
    if not title_a or not title_b:
        return False

    # 1. Exact canonical title match
    if title_a == title_b:
        return True

    # 2. Boundary-delimited containment (strip [...] / (...) tags on BOTH sides so performer tags don't false-match)
    if len(title_a) <= len(title_b):
        shorter_src, longer_src = raw_title_a, raw_title_b
    else:
        shorter_src, longer_src = raw_title_b, raw_title_a
    shorter_clean = re.sub(
        r"\s+", " ", re.sub(r"\[.*?\]|\(.*?\)", "", shorter_src)
    ).strip().lower()
    longer_clean = re.sub(
        r"\s+", " ", re.sub(r"\[.*?\]|\(.*?\)", "", longer_src)
    ).strip().lower()
    if (
        len(shorter_clean) >= 3
        and shorter_clean not in _TITLE_STOPWORDS
        and re.search(
            rf"(?:^|[\s<《〈:·\-]){re.escape(shorter_clean)}(?:$|[\s>》〉:·\-])",
            longer_clean,
        )
    ):
        return True

    # 3. High non-generic token Jaccard overlap (requires >= 2 shared tokens)
    sig_a = _significant_tokens(raw_title_a)
    sig_b = _significant_tokens(raw_title_b)
    overlap = sig_a & sig_b
    union = sig_a | sig_b
    if len(overlap) >= 2 and union and (len(overlap) / len(union)) >= 0.75:
        return True

    return False


def _booking_link_identity(url: str) -> tuple[str, bool]:
    """
    Returns (canonical_identity_key, is_detail_link) for a booking URL.
    Used to collapse duplicate links pointing to the same show (e.g. same per_sn/prcValue/item)
    and drop generic list links when a specific detail link exists for the same venue host.
    """
    parsed = _safe_parse_http_url(url)
    if parsed is None:
        return ("", False)

    host = (parsed.hostname or "").lower().removeprefix("www.")
    path = unquote(parsed.path).rstrip("/")
    path_lower = path.lower()
    qs_lower = {k.lower(): v for k, v in parse_qs(parsed.query).items()}

    if (host == "ulsan.go.kr" and "/ucac/art" in path_lower) or host == "ucac.ulsan.go.kr":
        per_sn = qs_lower.get("per_sn", [""])[0].strip()
        if per_sn:
            return (f"ucac:{per_sn}", True)
        return ("ucac:__list__", False)

    if host == "artscenter.junggu.ulsan.kr":
        prc_value = qs_lower.get("prcvalue", [""])[0].strip()
        if prc_value:
            return (f"junggu:{prc_value}", True)
        if path_lower in ("", "/01_menu/01.do"):
            return ("junggu:__list__", False)

    if host in ("booking.naver.com", "m.booking.naver.com"):
        m = re.search(r"/bizes/(\d+)/items/(\d+)", path_lower)
        if m:
            return (f"naver:{m.group(1)}:{m.group(2)}", True)
        m_biz = re.search(r"/bizes/(\d+)", path_lower)
        if m_biz:
            return (f"naver:{m_biz.group(1)}:list", False)

    if host in ("ticket.interpark.com", "tickets.interpark.com", "nol.interpark.com"):
        goods = qs_lower.get("goodscode", [""])[0].strip()
        if goods:
            return (f"interpark:{goods}", True)
        m = re.search(r"/goods/(\d+)", path_lower)
        if m:
            return (f"interpark:{m.group(1)}", True)

    if host in ("ticketlink.co.kr", "m.ticketlink.co.kr"):
        m = re.search(r"/product/(\d+)", path_lower)
        if m:
            return (f"ticketlink:{m.group(1)}", True)

    if host in ("ticket.yes24.com", "m.yes24.com"):
        m = re.search(r"/perf/(\d+)", path_lower)
        if m:
            return (f"yes24:{m.group(1)}", True)

    sorted_qs = urlencode(sorted((k.lower(), v) for k, v in parse_qsl(parsed.query, keep_blank_values=False)))
    normalized = f"{host}{path_lower}"
    if sorted_qs:
        normalized = f"{normalized}?{sorted_qs}"
    if parsed.fragment:
        normalized = f"{normalized}#{parsed.fragment.lower()}"
    return (normalized, True)


def _link_rank(link: dict) -> tuple[int, int, int, int]:
    url = link.get("url", "")
    name = link.get("name", "")
    is_https = 1 if url.lower().startswith("https://") else 0
    if any(bad in name for bad in ("불가", "마감", "종료")):
        label_score = 0
    elif any(kw in name for kw in ("공식 예매", "직예매")):
        label_score = 4
    elif "예매" in name and name != "예매처":
        label_score = 3
    elif any(kw in name for kw in ("공식", "안내")):
        label_score = 2
    else:
        label_score = 1
    parsed = _safe_parse_http_url(url)
    qs_keys = {k.lower() for k, _ in parse_qsl(parsed.query)} if parsed else set()
    required_count = len({"mnu_code", "cmd", "searchcat1"} & qs_keys)
    return (is_https, label_score, required_count, -len(url))


def _is_better_link(candidate: dict, current: dict) -> bool:
    return _link_rank(candidate) > _link_rank(current)


def merge_booking_links(links_a: list | None, links_b: list | None) -> list:
    """
    Single source of truth for booking link normalization & deduplication:
    - Rejects non-HTTP(S) schemes and upgrades known HTTPS-capable ticketing URLs
    - Collapses duplicate URLs sharing canonical show ID (per_sn, prcValue, naver item, GoodsCode, etc.)
    - Drops generic venue/business list URLs when a specific detail link exists
    - Prioritizes direct Naver / official venue booking links first
    """
    by_identity: dict[str, tuple[dict, bool]] = {}

    for link in (links_a or []) + (links_b or []):
        if not isinstance(link, dict):
            continue
        url = normalize_booking_url(link.get("url") or "")
        if not url:
            continue
        name = _clean_text(link.get("name")) or "예매처"
        clean_link = {"name": name, "url": url}
        identity, is_detail = _booking_link_identity(url)
        if not identity:
            continue

        if identity not in by_identity:
            by_identity[identity] = (clean_link, is_detail)
        elif _is_better_link(clean_link, by_identity[identity][0]):
            by_identity[identity] = (clean_link, is_detail)

    detail_scopes: set[str] = set()
    for key, (_link, is_detail) in by_identity.items():
        if not is_detail:
            continue
        if key.startswith(("ucac:", "junggu:")):
            detail_scopes.add(key.split(":", 1)[0])
        elif key.startswith("naver:"):
            parts = key.split(":")
            if len(parts) == 3:
                detail_scopes.add(f"naver:{parts[1]}")

    priority_links = []
    other_links = []
    closed_links = []
    for key, (clean_link, is_detail) in by_identity.items():
        if not is_detail:
            scope = key.split(":", 1)[0]
            naver_scope = ":".join(key.split(":")[:2]) if key.startswith("naver:") else ""
            if scope in detail_scopes or naver_scope in detail_scopes:
                continue
        name = clean_link["name"]
        is_closed = any(bad in name for bad in ("불가", "마감", "종료"))
        if is_closed:
            closed_links.append(clean_link)
            continue
        parsed = _safe_parse_http_url(clean_link["url"])
        host = (parsed.hostname or "").lower() if parsed else ""
        is_naver = host == "booking.naver.com" or host.endswith(".booking.naver.com")
        if is_naver or any(
            kw in name for kw in ("중구", "문예회관", "공식", "직예매", "전당", "네이버")
        ):
            priority_links.append(clean_link)
        else:
            other_links.append(clean_link)

    return priority_links + other_links + closed_links


class BaseCrawler(abc.ABC):
    def __init__(self):
        mongo_uri = os.getenv("MONGO_URI", "").strip()
        if not mongo_uri:
            raise RuntimeError("MONGO_URI environment variable is required")
        self.client = MongoClient(mongo_uri, **MONGO_TIMEOUT_OPTIONS)
        self.db = self.client.uart
        self.performances = self.db.performances
        self.success_count = 0
        self.updated_count = 0
        self.error_log = ""

    def close(self):
        if getattr(self, "client", None) is not None:
            self.client.close()
            self.client = None

    def save_performance(self, perf: dict):
        perf = dict(perf)
        perf.pop("isSoldOut", None)

        title = _clean_text(perf.get("title"))
        start_d = canonical_date(perf.get("startDate", ""))
        if not title or not start_d:
            print(f"[WARN] Skipping invalid performance record: id={perf.get('id')!r}, title={title!r}, startDate={perf.get('startDate')!r}")
            return

        perf["title"] = title
        perf["startDate"] = start_d
        end_d = canonical_date(perf.get("endDate", "")) if perf.get("endDate") else start_d
        perf["endDate"] = end_d if end_d and end_d >= start_d else start_d

        if "posterUrl" in perf:
            perf["posterUrl"] = normalize_media_url(perf.get("posterUrl") or "")
        if "detailImages" in perf and isinstance(perf["detailImages"], list):
            perf["detailImages"] = [
                normalized
                for url in perf["detailImages"]
                if (normalized := normalize_media_url(url))
            ]
        if perf.get("venue"):
            perf["venue"] = normalize_venue_name(perf["venue"])
        if not _clean_text(perf.get("district")) or perf.get("district") == "전체":
            perf["district"] = map_venue_to_district(perf.get("venue", ""))

        # Single source of truth for booking link normalization even on first insert
        perf["bookingLinks"] = merge_booking_links(perf.get("bookingLinks") or [], [])
        perf["normTitle"] = canonical_title(title)

        if not perf.get("id"):
            raw_key = f"{perf.get('venue')}_{perf.get('normTitle')}_{start_d}".encode()
            h = hashlib.md5(raw_key, usedforsecurity=False).hexdigest()[:12]
            perf["id"] = f"{perf.get('source', 'CRAWLED').lower()}_{h}"

        self._upsert_with_merge(perf, allow_retry=True)
        self.success_count += 1

    def _upsert_with_merge(self, perf: dict, allow_retry: bool):
        start_d = perf["startDate"]
        dash_date = start_d.replace(".", "-")
        or_clauses: list[dict] = [{"id": perf["id"]}, {"startDate": start_d}, {"startDate": dash_date}]
        candidates = list(self.performances.find({"$or": or_clauses}))

        matching_docs = []
        for doc in candidates:
            if doc.get("id") == perf["id"]:
                matching_docs.append(doc)
            elif is_same_performance(perf, doc):
                matching_docs.append(doc)

        target_doc = None
        extra_docs: list[dict] = []

        if matching_docs:
            new_source = perf.get("source", "CRAWLED")
            exact_matches = [d for d in matching_docs if d.get("id") == perf["id"]]
            kopis_targets = [d for d in matching_docs if d.get("source") == "KOPIS"]
            # Always keep KOPIS as master when a CRAWLED doc matches it (never delete KOPIS!)
            if kopis_targets and new_source != "KOPIS":
                target_doc = kopis_targets[0]
            elif exact_matches:
                target_doc = exact_matches[0]
            elif kopis_targets:
                target_doc = kopis_targets[0]
            else:
                target_doc = matching_docs[0]
            extra_docs = [
                d
                for d in matching_docs
                if d["_id"] != target_doc["_id"]
                and not (
                    d.get("source") == "KOPIS"
                    and d.get("id") != target_doc.get("id")
                )
            ]

        now_utc = datetime.now(timezone.utc)
        perf["updatedAt"] = now_utc

        if target_doc:
            existing_source = target_doc.get("source", "CRAWLED")
            new_source = perf.get("source", "CRAWLED")

            all_existing_links = list(target_doc.get("bookingLinks") or [])
            for ex in extra_docs:
                all_existing_links.extend(ex.get("bookingLinks") or [])

            merged_links = merge_booking_links(perf.get("bookingLinks") or [], all_existing_links)
            donors = [target_doc, *extra_docs]

            if new_source == "KOPIS":
                perf["bookingLinks"] = merged_links
                alias_ids: set[str] = set()
                for donor in donors:
                    for existing_alias in donor.get("aliases") or []:
                        if isinstance(existing_alias, str) and existing_alias and existing_alias != perf["id"]:
                            alias_ids.add(existing_alias)
                    donor_id = donor.get("id")
                    if (
                        isinstance(donor_id, str)
                        and donor_id
                        and donor_id != perf["id"]
                        and donor.get("source") != "KOPIS"
                    ):
                        alias_ids.add(donor_id)
                if alias_ids:
                    perf["aliases"] = sorted(alias_ids)
                for field in DETAIL_TEXT_FIELDS:
                    if not _clean_text(perf.get(field)):
                        for donor in donors:
                            if _clean_text(donor.get(field)):
                                perf[field] = donor.get(field)
                                break
                if not perf.get("detailImages"):
                    for donor in donors:
                        if donor.get("detailImages"):
                            perf["detailImages"] = donor.get("detailImages")
                            break
                if "(" not in (perf.get("venue") or ""):
                    for donor in donors:
                        donor_venue = normalize_venue_name(donor.get("venue") or "")
                        if "(" in donor_venue:
                            perf["venue"] = donor_venue
                            mapped = map_venue_to_district(donor_venue)
                            if mapped != "전체":
                                perf["district"] = mapped
                            break
                perf.pop("isSoldOut", None)
                if extra_docs:
                    self.performances.delete_many({"_id": {"$in": [d["_id"] for d in extra_docs]}})
                self.performances.replace_one({"_id": target_doc["_id"]}, perf)
                self.updated_count += 1

            elif new_source == "CRAWLED" and existing_source == "KOPIS":
                update_fields: dict = {
                    "bookingLinks": merged_links,
                    "updatedAt": now_utc,
                }
                alias_ids: set[str] = {
                    a
                    for a in (target_doc.get("aliases") or [])
                    if isinstance(a, str) and a and a != target_doc.get("id")
                }
                incoming_id = perf.get("id")
                if isinstance(incoming_id, str) and incoming_id and incoming_id != target_doc.get("id"):
                    alias_ids.add(incoming_id)
                for ex in extra_docs:
                    for a in ex.get("aliases") or []:
                        if isinstance(a, str) and a and a != target_doc.get("id"):
                            alias_ids.add(a)
                    ex_id = ex.get("id")
                    if isinstance(ex_id, str) and ex_id and ex_id != target_doc.get("id"):
                        alias_ids.add(ex_id)
                if alias_ids:
                    update_fields["aliases"] = sorted(alias_ids)
                crawled_donors = [perf, *extra_docs]
                for field in DETAIL_TEXT_FIELDS:
                    if not _clean_text(target_doc.get(field)):
                        for donor in crawled_donors:
                            if _clean_text(donor.get(field)):
                                update_fields[field] = donor.get(field)
                                break
                if not target_doc.get("detailImages"):
                    for donor in crawled_donors:
                        if donor.get("detailImages"):
                            update_fields["detailImages"] = donor.get("detailImages")
                            break
                if "(" not in (target_doc.get("venue") or ""):
                    for donor in crawled_donors:
                        donor_venue = normalize_venue_name(donor.get("venue") or "")
                        if "(" in donor_venue:
                            update_fields["venue"] = donor_venue
                            mapped = map_venue_to_district(donor_venue)
                            if mapped != "전체":
                                update_fields["district"] = mapped
                            break
                if extra_docs:
                    self.performances.delete_many({"_id": {"$in": [d["_id"] for d in extra_docs]}})
                self.performances.update_one(
                    {"_id": target_doc["_id"]},
                    {"$set": update_fields, "$unset": {"isSoldOut": ""}},
                )
                self.updated_count += 1
            else:
                # CRAWLED -> CRAWLED: keep merged links, detailImages, sub-venue, and non-"기타" genre
                perf["bookingLinks"] = merged_links
                for field in DETAIL_TEXT_FIELDS:
                    incoming_val = _clean_text(perf.get(field))
                    if field == "genre" and incoming_val in ("", "기타"):
                        for donor in donors:
                            donor_genre = _clean_text(donor.get("genre"))
                            if donor_genre and donor_genre != "기타":
                                perf["genre"] = donor_genre
                                break
                    elif not incoming_val:
                        for donor in donors:
                            if _clean_text(donor.get(field)):
                                perf[field] = donor.get(field)
                                break
                if not perf.get("detailImages"):
                    for donor in donors:
                        if donor.get("detailImages"):
                            perf["detailImages"] = donor.get("detailImages")
                            break
                if "(" not in (perf.get("venue") or ""):
                    for donor in donors:
                        donor_venue = normalize_venue_name(donor.get("venue") or "")
                        if "(" in donor_venue:
                            perf["venue"] = donor_venue
                            mapped = map_venue_to_district(donor_venue)
                            if mapped != "전체":
                                perf["district"] = mapped
                            break
                perf.pop("isSoldOut", None)
                if extra_docs:
                    self.performances.delete_many({"_id": {"$in": [d["_id"] for d in extra_docs]}})
                # Keep target_doc's id if we matched via fuzzy merge so replace_one never hits E11000
                perf["id"] = target_doc.get("id", perf["id"])
                self.performances.replace_one({"_id": target_doc["_id"]}, perf)
                self.updated_count += 1
        else:
            try:
                self.performances.insert_one(perf)
                self.updated_count += 1
            except DuplicateKeyError:
                if allow_retry:
                    self._upsert_with_merge(perf, allow_retry=False)
                else:
                    raise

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
            safe_err = redact_secrets(str(e))
            msg = f"{self.get_name()} Failed: {safe_err}\n"
            return self.success_count, 1, self.updated_count, msg
        finally:
            self.close()

    @abc.abstractmethod
    def get_name(self) -> str:
        pass

    @abc.abstractmethod
    def fetch_data(self):
        pass
