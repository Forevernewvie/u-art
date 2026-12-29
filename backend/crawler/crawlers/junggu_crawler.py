import re
from urllib.parse import urljoin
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

JUNGGU_BASE_URL = "https://artscenter.junggu.ulsan.kr"
JUNGGU_LIST_URL = f"{JUNGGU_BASE_URL}/01_Menu/01.do"
_EGOV_SELECT_RE = re.compile(r"fn_egov_select\(\s*['\"]([A-Za-z0-9_-]+)['\"](?:\s*,|\s*\))")


def _format_junggu_venue(sub_venue: str) -> str:
    cleaned = " ".join(sub_venue.split()).strip()
    if not cleaned:
        return "중구문화의전당"
    cleaned = re.sub(r"^(?:울산)?중구문화의전당\s*", "", cleaned).strip()
    if not cleaned:
        return "중구문화의전당"
    if cleaned.startswith("(") and cleaned.endswith(")"):
        cleaned = cleaned[1:-1].strip()
    return f"중구문화의전당 ({cleaned})" if cleaned else "중구문화의전당"


def _extract_prc_value(li) -> str:
    for el in li.select("[onclick]"):
        onclick = el.get("onclick") or ""
        m = _EGOV_SELECT_RE.search(onclick)
        if m:
            return m.group(1)
    for a in li.select("a[href*='prcValue=']"):
        href = a.get("href") or ""
        m = re.search(r"prcValue=([A-Za-z0-9_-]+)", href)
        if m:
            return m.group(1)
    return ""


class JungGuCrawler(BaseCrawler):
    def get_name(self) -> str:
        return "중구문화의전당"

    def _fetch_detail_meta(self, session, prc_value: str) -> dict[str, str]:
        detail_url = f"{JUNGGU_BASE_URL}/01_Menu/01_view.do"
        resp = session.get(
            detail_url,
            params={"prcValue": prc_value, "searchCat1": "PFMANC"},
            timeout=10,
        )
        if resp.status_code != 200:
            return {}
        soup = BeautifulSoup(resp.content, "html.parser")
        return parse_ul_info_meta(soup)

    def fetch_data(self):
        today = now_kst()
        today_str = today.strftime("%Y.%m.%d")
        parsed_count = 0

        with create_retry_session("Mozilla/5.0 (compatible; U-Art/2.0)") as session:
            resp = session.get(JUNGGU_LIST_URL, timeout=15)
            if resp.status_code != 200:
                raise RuntimeError(f"HTTP {resp.status_code}")

            soup = BeautifulSoup(resp.content, "html.parser")
            for li in soup.select("ul.board_list > li"):
                title_el = li.select_one(".title_info") or li.select_one("dt")
                if not title_el:
                    continue
                title = " ".join(title_el.get_text(" ", strip=True).split())
                if not title:
                    continue

                img_el = li.select_one(".img_box img")
                img_src = (img_el.get("src", "") if img_el else "").strip()
                poster_url = normalize_media_url(urljoin(JUNGGU_BASE_URL, img_src)) if img_src else ""

                date_el = li.select_one(".date_info") or li.select_one("dd.date")
                raw_date = date_el.get_text(" ", strip=True) if date_el else ""
                start_date, end_date = parse_date_range(raw_date, today=today)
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

                genre_el = li.select_one(".genre_info")
                genre = (genre_el.get_text(" ", strip=True) if genre_el else "") or "기타"

                where_el = li.select_one(".where_info")
                sub_venue = where_el.get_text(" ", strip=True) if where_el else ""
                venue = _format_junggu_venue(sub_venue)

                price_el = li.select_one(".price_info")
                raw_price = " ".join(price_el.get_text(" ", strip=True).split()) if price_el else ""
                price = re.sub(r"\s+원", "원", raw_price)

                prc_value = _extract_prc_value(li)
                buy_btn = li.select_one(".buy_ticket_btn")
                booking_label = "중구문화의전당 예매" if buy_btn else "중구문화의전당 공식 안내"
                booking_url = (
                    f"{JUNGGU_BASE_URL}/01_Menu/01_view.do?prcValue={prc_value}&searchCat1=PFMANC"
                    if prc_value
                    else JUNGGU_LIST_URL
                )
                booking_links = [
                    {"name": booking_label, "url": normalize_booking_url(booking_url)}
                ]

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
                    "district": "중구",
                    "bookingLinks": booking_links,
                }

                if prc_value:
                    try:
                        meta = self._fetch_detail_meta(session, prc_value)
                        perf.update(meta)
                    except Exception as detail_err:
                        print(f"[WARN] Failed Junggu detail {prc_value}: {redact_secrets(str(detail_err))}")

                self.save_performance(perf)
                parsed_count += 1

        if parsed_count == 0:
            raise RuntimeError("No performances parsed from JungGu list page (selector change or block?)")
