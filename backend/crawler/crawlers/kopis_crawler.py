import os
import xml.etree.ElementTree as ET
from datetime import timedelta
import requests
from crawlers.base_crawler import (
    BaseCrawler,
    create_retry_session,
    map_venue_to_district,
    normalize_booking_url,
    normalize_media_url,
    normalize_venue_name,
    now_kst,
    redact_secrets,
)

KOPIS_BASE_URL = "https://kopis.or.kr/openApi/restful/pblprfr"
MAX_PAGES = 20
ROWS_PER_PAGE = 100
DEFAULT_TIMEOUT = 15
UCAC_OFFICIAL_URL = "https://ucac.ulsan.go.kr"
JUNGGU_OFFICIAL_URL = "https://artscenter.junggu.ulsan.kr/01_Menu/01.do"


def _clean_xml_text(value: str | None) -> str:
    if not value:
        return ""
    text = value.strip()
    return "" if text in ("None", "null") else text


def _check_kopis_error(root: ET.Element):
    returncode = _clean_xml_text(root.findtext(".//returncode"))
    if returncode and returncode != "00":
        errmsg = _clean_xml_text(root.findtext(".//errmsg")) or "Unknown KOPIS error"
        raise RuntimeError(f"KOPIS API error {returncode}: {errmsg}")


class KopisCrawler(BaseCrawler):
    def __init__(self):
        super().__init__()
        self.api_key = os.getenv("KOPIS_API_KEY", "").strip()

    def get_name(self) -> str:
        return "KOPIS"

    def _map_venue_to_district(self, venue: str) -> str:
        return map_venue_to_district(venue)

    def _fallback_booking_links(self, venue: str) -> list[dict]:
        if any(kw in venue for kw in ("울산문화예술회관", "울산문예회관")):
            return [{"name": "울산문화예술회관 공식 예매", "url": UCAC_OFFICIAL_URL}]
        if any(kw in venue for kw in ("중구문화의전당", "함월홀", "달빛마루")):
            return [{"name": "중구문화의전당 공식 예매", "url": JUNGGU_OFFICIAL_URL}]
        return []

    def _fetch_detail(self, session: requests.Session, mt20id: str, venue: str) -> dict:
        detail_url = f"{KOPIS_BASE_URL}/{mt20id}"
        resp = session.get(
            detail_url,
            params={"service": self.api_key},
            timeout=DEFAULT_TIMEOUT,
        )
        if resp.status_code != 200:
            print(f"[WARN] KOPIS detail HTTP {resp.status_code} for {mt20id}")
            return {}

        root = ET.fromstring(resp.content)
        _check_kopis_error(root)
        db = root.find("db")
        if db is None:
            return {}

        booking_links: list[dict] = []
        for relate in db.findall("./relates/relate"):
            name = _clean_xml_text(relate.findtext("relatenm")) or "예매처"
            url = normalize_booking_url(_clean_xml_text(relate.findtext("relateurl")))
            if url:
                booking_links.append({"name": name, "url": url})

        if not booking_links:
            booking_links = self._fallback_booking_links(
                _clean_xml_text(db.findtext("fcltynm")) or venue
            )

        detail_images = [
            normalized
            for el in db.findall("./styurls/styurl")
            if (normalized := normalize_media_url(_clean_xml_text(el.text)))
        ]

        detail: dict = {
            "bookingLinks": booking_links,
            "detailImages": detail_images,
        }
        for xml_tag, field_name in (
            ("pcseguidance", "price"),
            ("prfcast", "cast"),
            ("prfruntime", "runtime"),
            ("dtguidance", "timeGuidance"),
            ("prfage", "ageLimit"),
            ("poster", "posterUrl"),
            ("fcltynm", "venue"),
        ):
            val = _clean_xml_text(db.findtext(xml_tag))
            if val:
                if field_name == "posterUrl":
                    detail[field_name] = normalize_media_url(val)
                elif field_name == "venue":
                    detail[field_name] = normalize_venue_name(val)
                else:
                    detail[field_name] = val

        return detail

    def fetch_data(self):
        if not self.api_key:
            raise ValueError("KOPIS_API_KEY environment variable is required")

        today = now_kst()
        stdate = today.strftime("%Y%m%d")
        eddate = (today + timedelta(days=120)).strftime("%Y%m%d")

        with create_retry_session("Mozilla/5.0 (compatible; U-Art/2.0)") as session:
            for cpage in range(1, MAX_PAGES + 1):
                params = {
                    "service": self.api_key,
                    "stdate": stdate,
                    "eddate": eddate,
                    "cpage": str(cpage),
                    "rows": str(ROWS_PER_PAGE),
                    "signgucode": "31",
                }
                resp = session.get(KOPIS_BASE_URL, params=params, timeout=DEFAULT_TIMEOUT)
                if resp.status_code != 200:
                    raise RuntimeError(f"HTTP {resp.status_code}")

                root = ET.fromstring(resp.content)
                _check_kopis_error(root)
                nodes = root.findall("db")
                if not nodes:
                    break

                for node in nodes:
                    mt20id = _clean_xml_text(node.findtext("mt20id"))
                    title = _clean_xml_text(node.findtext("prfnm"))
                    start_date = _clean_xml_text(node.findtext("prfpdfrom"))
                    end_date = _clean_xml_text(node.findtext("prfpdto"))
                    if not (mt20id and title and start_date and end_date):
                        continue

                    venue = normalize_venue_name(_clean_xml_text(node.findtext("fcltynm")))
                    perf = {
                        "id": mt20id,
                        "kopisId": mt20id,
                        "title": title,
                        "startDate": start_date,
                        "endDate": end_date,
                        "venue": venue,
                        "posterUrl": normalize_media_url(_clean_xml_text(node.findtext("poster"))),
                        "genre": _clean_xml_text(node.findtext("genrenm")),
                        "state": _clean_xml_text(node.findtext("prfstate")) or "공연예정",
                        "source": "KOPIS",
                        "district": self._map_venue_to_district(venue),
                        "bookingLinks": [],
                    }

                    try:
                        detail = self._fetch_detail(session, mt20id, venue)
                        for k, v in detail.items():
                            if v:
                                perf[k] = v
                        if detail.get("venue"):
                            perf["district"] = self._map_venue_to_district(perf["venue"])
                    except Exception as detail_err:
                        print(
                            f"[WARN] Failed to fetch KOPIS detail for {mt20id}: {redact_secrets(str(detail_err))}"
                        )

                    if not perf["bookingLinks"]:
                        perf["bookingLinks"] = self._fallback_booking_links(perf["venue"])

                    self.save_performance(perf)

                if cpage == MAX_PAGES and len(nodes) == ROWS_PER_PAGE:
                    print(f"[WARN] KOPIS pagination reached MAX_PAGES={MAX_PAGES}; older/later rows may be truncated.")
                if len(nodes) < ROWS_PER_PAGE:
                    break
