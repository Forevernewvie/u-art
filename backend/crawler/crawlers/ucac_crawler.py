import re
from datetime import datetime
from urllib.parse import urljoin, urlparse
from bs4 import BeautifulSoup
from crawlers.base_crawler import (
    BaseCrawler,
    create_retry_session,
    normalize_booking_url,
    normalize_media_url,
    now_kst,
    parse_date_range,
    parse_ul_info_meta,
    redact_secrets,
)

UCAC_BASE_URL = "https://www.ulsan.go.kr"
UCAC_LIST_URL = f"{UCAC_BASE_URL}/ucac/art/page.do?mnu_code=mnu001002"


def resolve_ucac_date_range(raw_date: str, today: datetime | None = None) -> tuple[str, str]:
    """Parses UCAC date range strings cleanly with Dec -> Jan year rollover."""
    return parse_date_range(raw_date, today=today)


def _format_ucac_venue(subvenue: str) -> str:
    cleaned = " ".join(subvenue.split()).strip()
    if not cleaned:
        return "울산문화예술회관"
    cleaned = re.sub(r"^울산문화예술회관\s*", "", cleaned).strip()
    if not cleaned:
        return "울산문화예술회관"
    if cleaned.startswith("(") and cleaned.endswith(")"):
        cleaned = cleaned[1:-1].strip()
    return f"울산문화예술회관 ({cleaned})" if cleaned else "울산문화예술회관"


class UcacCrawler(BaseCrawler):
    def get_name(self) -> str:
        return "울산문화예술회관"

    def _fetch_detail_meta(self, session, detail_url: str) -> dict[str, str]:
        resp = session.get(detail_url, timeout=10)
        if resp.status_code != 200:
            return {}
        soup = BeautifulSoup(resp.content, "html.parser")
        return parse_ul_info_meta(soup)

    def fetch_data(self):
        today = now_kst()
        today_str = today.strftime("%Y.%m.%d")
        parsed_count = 0

        with create_retry_session("Mozilla/5.0 (compatible; U-Art/2.0)") as session:
            resp = session.get(UCAC_LIST_URL, timeout=15)
            if resp.status_code != 200:
                raise RuntimeError(f"HTTP {resp.status_code}")

            soup = BeautifulSoup(resp.content, "html.parser")
            for li in soup.select("ul.list_in > li"):
                title_el = li.select_one(".pf_title") or li.select_one("strong")
                if not title_el:
                    continue

                title = " ".join(title_el.get_text(" ", strip=True).split())
                if not title:
                    continue

                img_link_el = li.select_one(".img_zone a[href]")
                detail_href = (img_link_el.get("href", "") if img_link_el else "").strip()
                booking_url = (
                    normalize_booking_url(urljoin(UCAC_LIST_URL, detail_href))
                    if detail_href
                    else UCAC_LIST_URL
                )
                if not booking_url:
                    booking_url = UCAC_LIST_URL

                img_el = li.select_one(".img_zone img")
                img_src = (img_el.get("src", "") if img_el else "").strip()
                poster_url = normalize_media_url(urljoin(UCAC_LIST_URL, img_src)) if img_src else ""

                date_el = li.select_one(".date")
                raw_date = date_el.get_text(" ", strip=True) if date_el else ""
                start_date, end_date = resolve_ucac_date_range(raw_date, today=today)
                if not start_date:
                    continue
                if not end_date:
                    end_date = start_date
                if end_date < today_str:
                    state = "공연완료"
                elif start_date > today_str:
                    state = "공연예정"
                else:
                    state = "공연중"

                loc_el = li.select_one(".loc")
                subvenue = loc_el.get_text(" ", strip=True) if loc_el else ""
                venue = _format_ucac_venue(subvenue)

                price_el = li.select_one(".price")
                price = " ".join(price_el.get_text(" ", strip=True).split()) if price_el else ""

                genre_el = li.select_one(".cate_field span")
                genre = (genre_el.get_text(" ", strip=True) if genre_el else "") or "기타"

                perf = {
                    "title": title,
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

                booking_host = (urlparse(booking_url).hostname or "").lower()
                if (
                    "per_sn=" in booking_url
                    and booking_url != UCAC_LIST_URL
                    and (booking_host == "ulsan.go.kr" or booking_host.endswith(".ulsan.go.kr"))
                ):
                    try:
                        meta = self._fetch_detail_meta(session, booking_url)
                        perf.update(meta)
                    except Exception as detail_err:
                        print(f"[WARN] Failed UCAC detail: {redact_secrets(str(detail_err))}")

                self.save_performance(perf)
                parsed_count += 1

        if parsed_count == 0:
            raise RuntimeError("No performances parsed from UCAC list page (selector change or block?)")
