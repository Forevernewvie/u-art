import os
import xml.etree.ElementTree as ET
from datetime import datetime, timedelta
import requests
from crawlers.base_crawler import BaseCrawler, normalize_media_url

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


class KopisCrawler(BaseCrawler):
    def __init__(self):
        super().__init__()
        self.api_key = os.getenv("KOPIS_API_KEY", "").strip()

    def get_name(self) -> str:
        return "KOPIS"

    def _map_venue_to_district(self, venue: str) -> str:
        if "중구" in venue:
            return "중구"
        if "남구" in venue:
            return "남구"
        if "북구" in venue:
            return "북구"
        if "동구" in venue:
            return "동구"
        if "울주" in venue:
            return "울주군"
        if "울산문화예술회관" in venue:
            return "남구"
        return "전체"

    def _fallback_booking_links(self, venue: str) -> list[dict]:
        if "울산문화예술회관" in venue:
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
            return {}

        root = ET.fromstring(resp.text)
        db = root.find("db")
        if db is None:
            return {}

        booking_links: list[dict] = []
        for relate in db.findall("./relates/relate"):
            name = _clean_xml_text(relate.findtext("relatenm")) or "예매처"
            url = _clean_xml_text(relate.findtext("relateurl"))
            if url.startswith(("http://", "https://")):
                booking_links.append({"name": name, "url": url})

        if not booking_links:
            booking_links = self._fallback_booking_links(
                _clean_xml_text(db.findtext("fcltynm")) or venue
            )

        detail_images = [
            normalize_media_url(_clean_xml_text(el.text))
            for el in db.findall("./styurls/styurl")
            if _clean_xml_text(el.text)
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
                detail[field_name] = (
                    normalize_media_url(val) if field_name == "posterUrl" else val
                )

        return detail

    def fetch_data(self):
        if not self.api_key:
            raise ValueError("KOPIS_API_KEY environment variable is required")

        stdate = datetime.now().strftime("%Y%m%d")
        eddate = (datetime.now() + timedelta(days=90)).strftime("%Y%m%d")

        with requests.Session() as session:
            session.headers.update({"User-Agent": "Mozilla/5.0 (compatible; U-Art/2.0)"})
            for cpage in range(1, MAX_PAGES + 1):
                params = {
                    "service": self.api_key,
                    "stdate": stdate,
                    "eddate": eddate,
                    "cpage": str(cpage),
                    "rows": str(ROWS_PER_PAGE),
                    "signgucode": "31",
                }
                resp = session.get(
                    KOPIS_BASE_URL, params=params, timeout=DEFAULT_TIMEOUT
                )
                if resp.status_code != 200:
                    raise Exception(f"HTTP {resp.status_code}")

                root = ET.fromstring(resp.text)
                nodes = root.findall("db")
                if not nodes:
                    break

                for node in nodes:
                    venue = _clean_xml_text(node.findtext("fcltynm"))
                    mt20id = _clean_xml_text(node.findtext("mt20id"))
                    perf = {
                        "id": mt20id,
                        "kopisId": mt20id,
                        "title": _clean_xml_text(node.findtext("prfnm")),
                        "startDate": _clean_xml_text(node.findtext("prfpdfrom")),
                        "endDate": _clean_xml_text(node.findtext("prfpdto")),
                        "venue": venue,
                        "posterUrl": normalize_media_url(
                            _clean_xml_text(node.findtext("poster"))
                        ),
                        "genre": _clean_xml_text(node.findtext("genrenm")),
                        "state": _clean_xml_text(node.findtext("prfstate")) or "공연예정",
                        "source": "KOPIS",
                        "district": self._map_venue_to_district(venue),
                        "bookingLinks": [],
                    }

                    if mt20id:
                        try:
                            detail = self._fetch_detail(session, mt20id, venue)
                            for k, v in detail.items():
                                if v:
                                    perf[k] = v
                        except Exception as detail_err:
                            print(
                                f"[WARN] Failed to fetch KOPIS detail for {mt20id}: {detail_err}"
                            )

                    if not perf["bookingLinks"]:
                        perf["bookingLinks"] = self._fallback_booking_links(
                            perf["venue"]
                        )

                    self.save_performance(perf)

                if len(nodes) < ROWS_PER_PAGE:
                    break
