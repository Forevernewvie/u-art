import os
import xml.etree.ElementTree as ET
from datetime import datetime, timedelta
import requests
from crawlers.base_crawler import BaseCrawler

KOPIS_BASE_URL = "https://kopis.or.kr/openApi/restful/pblprfr"
MAX_PAGES = 20
ROWS_PER_PAGE = 100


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

    def fetch_data(self):
        if not self.api_key:
            raise ValueError("KOPIS_API_KEY environment variable is required")

        stdate = datetime.now().strftime("%Y%m%d")
        eddate = (datetime.now() + timedelta(days=90)).strftime("%Y%m%d")

        for cpage in range(1, MAX_PAGES + 1):
            params = {
                "service": self.api_key,
                "stdate": stdate,
                "eddate": eddate,
                "cpage": str(cpage),
                "rows": str(ROWS_PER_PAGE),
                "signgucode": "31",
            }
            resp = requests.get(KOPIS_BASE_URL, params=params, timeout=15)
            if resp.status_code != 200:
                raise Exception(f"HTTP {resp.status_code}")

            root = ET.fromstring(resp.text)
            nodes = root.findall("db")
            if not nodes:
                break

            for node in nodes:
                venue = node.findtext("fcltynm") or ""
                mt20id = node.findtext("mt20id")
                perf = {
                    "id": mt20id,
                    "kopisId": mt20id,
                    "title": node.findtext("prfnm"),
                    "startDate": node.findtext("prfpdfrom"),
                    "endDate": node.findtext("prfpdto"),
                    "venue": venue,
                    "posterUrl": node.findtext("poster"),
                    "genre": node.findtext("genrenm"),
                    "state": node.findtext("prfstate"),
                    "source": "KOPIS",
                    "district": self._map_venue_to_district(venue),
                }
                self.save_performance(perf)

            if len(nodes) < ROWS_PER_PAGE:
                break
