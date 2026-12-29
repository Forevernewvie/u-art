import re
from urllib.parse import urljoin
import requests
from bs4 import BeautifulSoup
from crawlers.base_crawler import BaseCrawler

JUNGGU_BASE_URL = "https://artscenter.junggu.ulsan.kr"
JUNGGU_LIST_URL = f"{JUNGGU_BASE_URL}/01_Menu/01.do"


class JungGuCrawler(BaseCrawler):
    def get_name(self) -> str:
        return "중구문화의전당"

    def fetch_data(self):
        resp = requests.get(
            JUNGGU_LIST_URL,
            timeout=10,
            headers={"User-Agent": "Mozilla/5.0"},
        )
        if resp.status_code != 200:
            raise Exception(f"HTTP {resp.status_code}")

        soup = BeautifulSoup(resp.text, "html.parser")
        for li in soup.select("ul.board_list > li"):
            title_el = li.select_one(".title_info") or li.select_one("dt")
            if not title_el:
                continue
            title = title_el.text.strip()

            img_el = li.select_one(".img_box img")
            img_src = img_el.get("src", "") if img_el else ""
            alt_text = img_el.get("alt", "") if img_el else ""
            poster_url = urljoin(JUNGGU_BASE_URL, img_src) if img_src else ""

            date_el = li.select_one(".date_info") or li.select_one("dd.date")
            raw_date = date_el.text.strip() if date_el else ""
            clean_date = raw_date.replace("-", ".")
            if "~" in clean_date:
                start_date, end_date = (p.strip() for p in clean_date.split("~", 1))
            else:
                start_date = end_date = clean_date

            genre_el = li.select_one(".genre_info")
            genre = genre_el.text.strip() if genre_el else "기타"

            where_el = li.select_one(".where_info")
            sub_venue = where_el.text.strip() if where_el else ""
            venue = f"중구문화의전당 {sub_venue}".strip() if sub_venue else "중구문화의전당"

            buy_btn = li.select_one(".buy_ticket_btn")
            is_sold_out = (
                "매진" in title
                or "매진" in alt_text
                or "sold" in alt_text.lower()
                or "마감" in alt_text
                or "마감" in title
            )
            state = "매진" if is_sold_out else "공연중"

            booking_label = "중구문화의전당 예매" if buy_btn else "중구문화의전당 공식 안내"
            booking_links = [{"name": booking_label, "url": JUNGGU_LIST_URL}]

            perf = {
                "title": title,
                "normTitle": re.sub(r"[\s\W_]+", "", title),
                "startDate": start_date,
                "endDate": end_date,
                "venue": venue,
                "posterUrl": poster_url,
                "genre": genre,
                "state": state,
                "isSoldOut": is_sold_out,
                "source": "CRAWLED",
                "district": "중구",
                "bookingLinks": booking_links,
            }
            self.save_performance(perf)
