import re
from datetime import datetime
from urllib.parse import urljoin
import requests
from bs4 import BeautifulSoup
from crawlers.base_crawler import BaseCrawler

UCAC_BASE_URL = "https://www.ulsan.go.kr"
UCAC_LIST_URL = f"{UCAC_BASE_URL}/ucac/art/page.do?mnu_code=mnu001002"


def resolve_ucac_date_range(raw_date: str, today: datetime | None = None) -> tuple[str, str]:
    """Parses UCAC date range strings and handles Dec -> Jan year rollover."""
    ref = today or datetime.now()
    normalized = " ".join(raw_date.split())
    parts = [p.strip() for p in normalized.split("~") if p.strip()]
    start_date = parts[0] if parts else ref.strftime("%Y.%m.%d")
    end_date = start_date

    if len(parts) > 1:
        end_p = parts[1]
        if len(end_p) == 5 and "." in end_p:  # e.g. "01.06"
            start_year_str = start_date.split(".")[0]
            year = int(start_year_str) if start_year_str.isdigit() else ref.year
            candidate = f"{year}.{end_p}"
            if candidate < start_date:
                candidate = f"{year + 1}.{end_p}"
            end_date = candidate
        else:
            end_date = end_p

    return start_date, end_date


class UcacCrawler(BaseCrawler):
    def get_name(self) -> str:
        return "울산문화예술회관"

    def fetch_data(self):
        resp = requests.get(
            UCAC_LIST_URL,
            timeout=10,
            headers={"User-Agent": "Mozilla/5.0"},
        )
        if resp.status_code != 200:
            raise Exception(f"HTTP {resp.status_code}")

        today = datetime.now()
        today_str = today.strftime("%Y.%m.%d")
        soup = BeautifulSoup(resp.text, "html.parser")

        for li in soup.select("ul.list_in > li"):
            title_el = li.select_one(".pf_title") or li.select_one("strong")
            if not title_el:
                continue

            title = title_el.get_text(" ", strip=True)

            img_link_el = li.select_one(".img_zone a[href]")
            detail_href = img_link_el.get("href", "") if img_link_el else ""
            booking_url = (
                urljoin(UCAC_LIST_URL, detail_href) if detail_href else UCAC_LIST_URL
            )

            img_el = li.select_one(".img_zone img")
            img_src = img_el.get("src", "") if img_el else ""
            poster_url = urljoin(UCAC_BASE_URL, img_src) if img_src else ""

            date_el = li.select_one(".date")
            raw_date = date_el.get_text(" ", strip=True) if date_el else ""
            start_date, end_date = resolve_ucac_date_range(raw_date, today=today)
            state = "공연예정" if start_date > today_str else "공연중"

            loc_el = li.select_one(".loc")
            subvenue = loc_el.get_text(" ", strip=True) if loc_el else ""
            venue = (
                f"울산문화예술회관 ({subvenue})".strip()
                if subvenue
                else "울산문화예술회관"
            )

            price_el = li.select_one(".price")
            price = " ".join(price_el.get_text(" ", strip=True).split()) if price_el else ""

            genre_el = li.select_one(".cate_field span")
            genre = genre_el.get_text(" ", strip=True) if genre_el else "기타"

            perf = {
                "title": title,
                "normTitle": re.sub(r"[\s\W_]+", "", title),
                "startDate": start_date,
                "endDate": end_date,
                "venue": venue,
                "posterUrl": poster_url,
                "genre": genre,
                "price": price,
                "state": state,
                "source": "CRAWLED",
                "district": "남구",
                "bookingLinks": [
                    {"name": "울산문화예술회관 공식 예매", "url": booking_url}
                ],
            }
            self.save_performance(perf)
