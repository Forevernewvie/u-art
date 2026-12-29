import os
import sys
from datetime import datetime
import mongomock
import pytest

# Add crawler module to sys.path
sys.path.insert(
    0, os.path.abspath(os.path.join(os.path.dirname(__file__), "../crawler"))
)

from crawlers.base_crawler import BaseCrawler, normalize_media_url
from crawlers.junggu_crawler import JungGuCrawler
from crawlers.kopis_crawler import KopisCrawler
from crawlers.ucac_crawler import UcacCrawler, resolve_ucac_date_range


class MockBaseCrawler(BaseCrawler):
    def __init__(self, mock_db):
        self.client = None
        self.db = mock_db
        self.performances = self.db.performances
        self.success_count = 0
        self.updated_count = 0
        self.error_log = ""

    def get_name(self):
        return "MockCrawler"

    def fetch_data(self):
        pass


def test_normalize_media_url_upgrades_kopis_to_https():
    assert (
        normalize_media_url("http://www.kopis.or.kr/upload/a.jpg")
        == "https://kopis.or.kr/upload/a.jpg"
    )
    assert (
        normalize_media_url("https://www.kopis.or.kr/upload/b.jpg")
        == "https://kopis.or.kr/upload/b.jpg"
    )
    assert (
        normalize_media_url("http://kopis.or.kr/upload/c.jpg")
        == "https://kopis.or.kr/upload/c.jpg"
    )
    assert (
        normalize_media_url("https://www.ulsan.go.kr/poster.jpg")
        == "https://www.ulsan.go.kr/poster.jpg"
    )


def test_smart_merge_kopis_first_then_crawled():
    """KOPIS baseline first, then Junggu crawled data merges bookingLinks without persisting isSoldOut."""
    mock_db = mongomock.MongoClient().uart
    crawler = MockBaseCrawler(mock_db)

    crawler.save_performance(
        {
            "id": "PF12345",
            "kopisId": "PF12345",
            "title": "라푼젤 어린이 뮤지컬",
            "normTitle": "라푼젤어린이뮤지컬",
            "startDate": "2026-09-15",
            "endDate": "2026-09-15",
            "venue": "중구문화의전당 함월홀",
            "posterUrl": "http://www.kopis.or.kr/poster.jpg",
            "genre": "뮤지컬",
            "price": "전석 20,000원",
            "source": "KOPIS",
            "bookingLinks": [{"name": "인터파크", "url": "https://interpark.com/123"}],
        }
    )

    crawler.save_performance(
        {
            "id": "JUNGGU_999",
            "title": "[중구] 라푼젤 어린이 뮤지컬",
            "normTitle": "라푼젤어린이뮤지컬",
            "startDate": "2026-09-15",
            "endDate": "2026-09-15",
            "venue": "함월홀",
            "posterUrl": "https://junggu.ulsan.kr/poster.jpg",
            "source": "CRAWLED",
            "isSoldOut": True,
            "bookingLinks": [
                {"name": "중구문화의전당 예매", "url": "https://junggu.ulsan.kr/book/999"}
            ],
        }
    )

    assert mock_db.performances.count_documents({}) == 1
    merged = mock_db.performances.find_one({"startDate": "2026.09.15"})
    assert merged["source"] == "KOPIS"
    assert merged["title"] == "라푼젤 어린이 뮤지컬"
    assert merged["posterUrl"] == "https://kopis.or.kr/poster.jpg"
    assert "isSoldOut" not in merged
    urls = [b["url"] for b in merged["bookingLinks"]]
    assert "https://interpark.com/123" in urls
    assert "https://junggu.ulsan.kr/book/999" in urls


def test_smart_merge_crawled_first_then_kopis():
    """Crawled data exists first, then KOPIS upgrades it while keeping crawled bookingLinks."""
    mock_db = mongomock.MongoClient().uart
    crawler = MockBaseCrawler(mock_db)

    crawler.save_performance(
        {
            "id": "JUNGGU_888",
            "title": "울산시립합창단 정기연주회",
            "normTitle": "울산시립합창단정기연주회",
            "startDate": "2026-10-01",
            "endDate": "2026-10-01",
            "venue": "울산문화예술회관 (대공연장)",
            "posterUrl": "https://ucac.ulsan.kr/poster.jpg",
            "source": "CRAWLED",
            "price": "R석 10,000원",
            "bookingLinks": [
                {"name": "문예회관 직예매", "url": "https://ucac.ulsan.kr/book/888"}
            ],
        }
    )

    crawler.save_performance(
        {
            "id": "PF99999",
            "kopisId": "PF99999",
            "title": "제45회 울산시립합창단 정기연주회",
            "normTitle": "울산시립합창단정기연주회",
            "startDate": "2026-10-01",
            "endDate": "2026-10-01",
            "venue": "울산문화예술회관",
            "posterUrl": "http://kopis.or.kr/high_res.jpg",
            "genre": "클래식",
            "source": "KOPIS",
            "bookingLinks": [{"name": "YES24", "url": "https://yes24.com/456"}],
        }
    )

    assert mock_db.performances.count_documents({}) == 1
    merged = mock_db.performances.find_one({"startDate": "2026.10.01"})
    assert merged["source"] == "KOPIS"
    assert merged["genre"] == "클래식"
    assert merged["price"] == "R석 10,000원"
    assert merged["venue"] == "울산문화예술회관 (대공연장)"
    assert merged["posterUrl"] == "https://kopis.or.kr/high_res.jpg"
    assert "isSoldOut" not in merged
    urls = [b["url"] for b in merged["bookingLinks"]]
    assert "https://ucac.ulsan.kr/book/888" in urls
    assert "https://yes24.com/456" in urls


def test_kopis_update_preserves_existing_details_on_partial_payload():
    """A transient KOPIS detail failure must not wipe previously saved details."""
    mock_db = mongomock.MongoClient().uart
    crawler = MockBaseCrawler(mock_db)

    crawler.save_performance(
        {
            "id": "PF_RICH",
            "kopisId": "PF_RICH",
            "title": "풍성한 공연",
            "startDate": "2027.01.10",
            "endDate": "2027.01.10",
            "venue": "울산문화예술회관",
            "price": "R석 50,000원",
            "cast": "홍길동",
            "runtime": "120분",
            "timeGuidance": "19:30",
            "ageLimit": "8세 이상",
            "detailImages": ["https://kopis.or.kr/upload/d1.jpg"],
            "source": "KOPIS",
            "bookingLinks": [{"name": "인터파크", "url": "https://interpark.com/rich"}],
        }
    )

    crawler.save_performance(
        {
            "id": "PF_RICH",
            "kopisId": "PF_RICH",
            "title": "풍성한 공연",
            "startDate": "2027.01.10",
            "endDate": "2027.01.10",
            "venue": "울산문화예술회관",
            "source": "KOPIS",
            "bookingLinks": [],
        }
    )

    doc = mock_db.performances.find_one({"id": "PF_RICH"})
    assert doc["price"] == "R석 50,000원"
    assert doc["cast"] == "홍길동"
    assert doc["runtime"] == "120분"
    assert doc["timeGuidance"] == "19:30"
    assert doc["ageLimit"] == "8세 이상"
    assert doc["detailImages"] == ["https://kopis.or.kr/upload/d1.jpg"]
    assert len(doc["bookingLinks"]) == 1


def test_duplicate_booking_link_prevention():
    """Duplicate booking URLs must not be appended multiple times."""
    mock_db = mongomock.MongoClient().uart
    crawler = MockBaseCrawler(mock_db)

    data = {
        "id": "PF111",
        "title": "테스트 공연",
        "normTitle": "테스트공연",
        "startDate": "2026-11-11",
        "endDate": "2026-11-11",
        "venue": "테스트홀",
        "source": "KOPIS",
        "bookingLinks": [{"name": "인터파크", "url": "https://interpark.com/same"}],
    }
    crawler.save_performance(data)
    crawler.save_performance(
        {
            **data,
            "bookingLinks": [{"name": "인터파크", "url": "HTTPS://INTERPARK.COM/SAME"}],
        }
    )

    merged = mock_db.performances.find_one({"startDate": "2026.11.11"})
    assert len(merged["bookingLinks"]) == 1


def test_crawler_error_resilience():
    """Crawler.run() catches unhandled exceptions gracefully without crashing process."""

    class CrashingCrawler(BaseCrawler):
        def __init__(self):
            self.success_count = 0
            self.updated_count = 0
            self.error_log = ""

        def get_name(self):
            return "BrokenAPI"

        def fetch_data(self):
            raise ConnectionError("External KOPIS API 503 Service Unavailable")

    s, f, u, log = CrashingCrawler().run()
    assert s == 0
    assert f == 1
    assert u == 0
    assert "BrokenAPI Failed" in log


def test_smart_merge_date_and_venue_variations():
    """Matching succeeds with '-' vs '.' dates and subvenues, prioritizing official links."""
    mock_db = mongomock.MongoClient().uart
    crawler = MockBaseCrawler(mock_db)

    crawler.save_performance(
        {
            "id": "PF_YANGPA",
            "title": "양파X전진희 콘서트: 노래가 된 우리 [울산]",
            "startDate": "2026-09-11",
            "endDate": "2026-09-11",
            "venue": "울산중구문화의전당",
            "source": "KOPIS",
            "bookingLinks": [{"name": "인터파크", "url": "https://interpark.com/yangpa"}],
        }
    )

    crawler.save_performance(
        {
            "title": "양파X전진희 콘서트 - 노래가 된 우리",
            "startDate": "2026.09.11",
            "endDate": "2026.09.11",
            "venue": "중구문화의전당 (함월홀(2층))",
            "source": "CRAWLED",
            "bookingLinks": [
                {
                    "name": "중구문화의전당 공식 예매",
                    "url": "https://artscenter.junggu.ulsan.kr/yangpa",
                }
            ],
        }
    )

    assert mock_db.performances.count_documents({}) == 1
    merged = mock_db.performances.find_one({"startDate": "2026.09.11"})
    assert merged is not None
    assert "isSoldOut" not in merged
    assert len(merged["bookingLinks"]) == 2
    assert merged["bookingLinks"][0]["url"] == "https://artscenter.junggu.ulsan.kr/yangpa"


def test_deduplicate_clusters_logic():
    """Verify duplicate clustering and official booking link prioritization."""
    from deduplicate import is_same_performance, merge_booking_links

    doc1 = {
        "_id": "id_kopis",
        "title": "양파X전진희 콘서트: 노래가 된 우리 [울산]",
        "startDate": "2026-09-11",
        "venue": "울산중구문화의전당",
        "source": "KOPIS",
        "bookingLinks": [{"name": "인터파크", "url": "https://interpark.com/1"}],
    }
    doc2 = {
        "_id": "id_crawled",
        "title": "양파X전진희 콘서트 - 노래가 된 우리",
        "startDate": "2026.09.11",
        "venue": "중구문화의전당 (함월홀(2층))",
        "source": "CRAWLED",
        "bookingLinks": [
            {
                "name": "중구문화의전당 공식 예매",
                "url": "https://artscenter.junggu.ulsan.kr/yangpa",
            }
        ],
    }

    assert is_same_performance(doc1, doc2) is True
    links = merge_booking_links(doc2["bookingLinks"], doc1["bookingLinks"])
    assert len(links) == 2
    assert "공식" in links[0]["name"]


def test_smart_merge_ginginbam_synthesis():
    """Ginginbam synthesis preserves KOPIS title, synthesizes price & detailed hall without isSoldOut."""
    mock_db = mongomock.MongoClient().uart
    crawler = MockBaseCrawler(mock_db)

    crawler.save_performance(
        {
            "id": "PF296392",
            "kopisId": "PF296392",
            "title": "긴긴밤 [울산]",
            "startDate": "2026-09-05",
            "endDate": "2026-09-05",
            "venue": "울산중구문화의전당",
            "posterUrl": "http://kopis.or.kr/ginginbam.jpg",
            "genre": "한국음악(국악)",
            "source": "KOPIS",
        }
    )

    crawler.save_performance(
        {
            "id": "junggu_8735792628459320356",
            "title": "입과손스튜디오 <긴긴밤>",
            "startDate": "2026.09.05",
            "endDate": "2026.09.05",
            "venue": "중구문화의전당 (함월홀(2층))",
            "price": "일반 10,000원",
            "source": "CRAWLED",
            "bookingLinks": [
                {
                    "name": "중구문화의전당 예매",
                    "url": "https://artscenter.junggu.ulsan.kr/01_Menu/01.do",
                }
            ],
        }
    )

    assert mock_db.performances.count_documents({}) == 1
    merged = mock_db.performances.find_one({"startDate": "2026.09.05"})
    assert merged["title"] == "긴긴밤 [울산]"
    assert merged["price"] == "일반 10,000원"
    assert merged["venue"] == "중구문화의전당 (함월홀(2층))"
    assert merged["posterUrl"] == "https://kopis.or.kr/ginginbam.jpg"
    assert "isSoldOut" not in merged
    assert merged["bookingLinks"][0]["name"] == "중구문화의전당 예매"


def test_kopis_crawler_paginates_and_enriches_details_over_https():
    """KopisCrawler requires key, paginates, enriches details, and upgrades media URLs to HTTPS."""
    import responses as resp_lib

    mock_db = mongomock.MongoClient().uart
    crawler = KopisCrawler.__new__(KopisCrawler)
    crawler.client = None
    crawler.db = mock_db
    crawler.performances = mock_db.performances
    crawler.success_count = 0
    crawler.updated_count = 0
    crawler.error_log = ""
    crawler.api_key = ""

    with pytest.raises(ValueError, match="KOPIS_API_KEY"):
        crawler.fetch_data()

    crawler.api_key = "test-key"

    def build_xml(items):
        body = "".join(
            f"<db><mt20id>{perf_id}</mt20id><prfnm>{title}</prfnm>"
            f"<prfpdfrom>{date}</prfpdfrom><prfpdto>{date}</prfpdto>"
            f"<fcltynm>울산문화예술회관</fcltynm>"
            f"<poster>http://www.kopis.or.kr/upload/{perf_id}.jpg</poster>"
            f"<genrenm>클래식</genrenm><prfstate>공연예정</prfstate></db>"
            for perf_id, title, date in items
        )
        return f"<dbs>{body}</dbs>"

    page1_items = [
        (f"PF{i:03d}", f"연주{i}", f"2027.01.{(i % 28) + 1:02d}") for i in range(100)
    ]
    page2_items = [("PF100", "독주100", "2027.02.14")]

    detail_xml_pf100 = """
    <dbs>
      <db>
        <mt20id>PF100</mt20id>
        <fcltynm>울산문화예술회관 (대공연장)</fcltynm>
        <pcseguidance>R석 30,000원, S석 20,000원</pcseguidance>
        <prfcast>홍길동</prfcast>
        <prfruntime>1시간 30분</prfruntime>
        <dtguidance>토요일(19:30)</dtguidance>
        <prfage>8세 이상</prfage>
        <styurls><styurl>http://www.kopis.or.kr/upload/d1.jpg</styurl></styurls>
        <relates>
          <relate>
            <relatenm>인터파크</relatenm>
            <relateurl>https://tickets.interpark.com/PF100</relateurl>
          </relate>
        </relates>
      </db>
    </dbs>
    """

    with resp_lib.RequestsMock(assert_all_requests_are_fired=False) as rsps:
        rsps.add(
            resp_lib.GET,
            "https://kopis.or.kr/openApi/restful/pblprfr",
            body=build_xml(page1_items),
            status=200,
        )
        rsps.add(
            resp_lib.GET,
            "https://kopis.or.kr/openApi/restful/pblprfr",
            body=build_xml(page2_items),
            status=200,
        )
        for i in range(100):
            rsps.add(
                resp_lib.GET,
                f"https://kopis.or.kr/openApi/restful/pblprfr/PF{i:03d}",
                body="<dbs></dbs>",
                status=200,
            )
        rsps.add(
            resp_lib.GET,
            "https://kopis.or.kr/openApi/restful/pblprfr/PF100",
            body=detail_xml_pf100,
            status=200,
        )
        crawler.fetch_data()
        assert "python-requests" not in rsps.calls[0].request.headers.get(
            "User-Agent", ""
        )
        assert "U-Art" in rsps.calls[0].request.headers.get("User-Agent", "")

    assert crawler.success_count == 101
    pf100 = mock_db.performances.find_one({"id": "PF100"})
    assert pf100 is not None
    assert pf100["price"] == "R석 30,000원, S석 20,000원"
    assert pf100["cast"] == "홍길동"
    assert pf100["runtime"] == "1시간 30분"
    assert pf100["timeGuidance"] == "토요일(19:30)"
    assert pf100["ageLimit"] == "8세 이상"
    assert pf100["posterUrl"] == "https://kopis.or.kr/upload/PF100.jpg"
    assert pf100["detailImages"] == ["https://kopis.or.kr/upload/d1.jpg"]
    assert pf100["bookingLinks"] == [
        {"name": "인터파크", "url": "https://tickets.interpark.com/PF100"}
    ]
    assert "isSoldOut" not in pf100

    # PF000 had empty detail XML, so fallback official venue link is populated
    pf000 = mock_db.performances.find_one({"id": "PF000"})
    assert pf000["bookingLinks"][0]["name"] == "울산문화예술회관 공식 예매"


def test_junggu_crawler_extracts_price_without_is_sold_out():
    """JungGuCrawler extracts price cleanly and omits deprecated isSoldOut."""
    import responses as resp_lib

    mock_db = mongomock.MongoClient().uart
    crawler = JungGuCrawler.__new__(JungGuCrawler)
    crawler.client = None
    crawler.db = mock_db
    crawler.performances = mock_db.performances
    crawler.success_count = 0
    crawler.updated_count = 0
    crawler.error_log = ""

    html = """
    <ul class="board_list">
      <li>
        <div class="title_info">입과손스튜디오 &lt;긴긴밤&gt;</div>
        <div class="img_box"><img src="/poster.jpg" alt="긴긴밤 포스터" /></div>
        <div class="date_info">2027-01-10 ~ 2027-01-11</div>
        <div class="genre_info">국악</div>
        <div class="where_info">함월홀</div>
        <span class="price_info">일반 <span>10,000</span> <span>원</span></span>
        <a class="buy_ticket_btn">예매</a>
      </li>
    </ul>
    """
    with resp_lib.RequestsMock() as rsps:
        rsps.add(
            resp_lib.GET,
            "https://artscenter.junggu.ulsan.kr/01_Menu/01.do",
            body=html,
            status=200,
        )
        crawler.fetch_data()

    docs = list(mock_db.performances.find({}))
    assert len(docs) == 1
    assert docs[0]["price"] == "일반 10,000원"
    assert docs[0]["bookingLinks"][0]["name"] == "중구문화의전당 예매"
    assert "isSoldOut" not in docs[0]


def test_ucac_date_rollover_and_crawler_price_and_detail_url():
    """UcacCrawler handles Dec->Jan year rollover, extracts price, and links to detail page."""
    import responses as resp_lib

    start, end = resolve_ucac_date_range(
        "2026.12.28\r\n\xa0~\xa0\r\n01.06",
        today=datetime(2026, 12, 29),
    )
    assert start == "2026.12.28"
    assert end == "2027.01.06"

    mock_db = mongomock.MongoClient().uart
    crawler = UcacCrawler.__new__(UcacCrawler)
    crawler.client = None
    crawler.db = mock_db
    crawler.performances = mock_db.performances
    crawler.success_count = 0
    crawler.updated_count = 0
    crawler.error_log = ""

    html = """
    <ul class="list_in">
      <li>
        <div class="img_zone">
          <a href="?mnu_code=mnu001002&amp;cmd=2&amp;per_sn=591">
            <img src="/ucac/poster.jpg" />
          </a>
        </div>
        <div class="pf_title">울산 신년 콘서트</div>
        <div class="date">2026.12.28\xa0~\xa001.06</div>
        <div class="loc">대공연장</div>
        <span class="price">R석 90,000 S석 67,500</span>
        <div class="cate_field"><span>클래식</span></div>
      </li>
    </ul>
    """
    with resp_lib.RequestsMock() as rsps:
        rsps.add(
            resp_lib.GET,
            "https://www.ulsan.go.kr/ucac/art/page.do?mnu_code=mnu001002",
            body=html,
            status=200,
        )
        crawler.fetch_data()

    doc = mock_db.performances.find_one({})
    assert doc is not None
    assert doc["startDate"] == "2026.12.28"
    assert doc["endDate"] == "2027.01.06"
    assert doc["venue"] == "울산문화예술회관 (대공연장)"
    assert doc["price"] == "R석 90,000 S석 67,500"
    assert doc["posterUrl"] == "https://www.ulsan.go.kr/ucac/poster.jpg"
    assert "per_sn=591" in doc["bookingLinks"][0]["url"]
    assert "isSoldOut" not in doc


def test_deduplicate_unsets_is_sold_out_and_synthesizes_details():
    """deduplicate.py removes legacy isSoldOut across all docs and fills missing master fields."""
    from unittest.mock import patch
    from deduplicate import run_deduplication

    mock_client = mongomock.MongoClient()
    col = mock_client.uart.performances
    col.insert_many(
        [
            {
                "_id": "m1",
                "id": "PF777",
                "source": "KOPIS",
                "title": "겨울 갈라 콘서트 [울산]",
                "startDate": "2027-01-20",
                "endDate": "2027-01-20",
                "venue": "울산문화예술회관",
                "posterUrl": "http://www.kopis.or.kr/upload/gala.jpg",
                "isSoldOut": False,
                "bookingLinks": [],
            },
            {
                "_id": "c1",
                "id": "ucac_777",
                "source": "CRAWLED",
                "title": "겨울 갈라 콘서트",
                "startDate": "2027.01.20",
                "endDate": "2027.01.20",
                "venue": "울산문화예술회관 (대공연장)",
                "price": "R석 30,000원",
                "isSoldOut": True,
                "bookingLinks": [
                    {
                        "name": "울산문화예술회관 공식 예매",
                        "url": "https://www.ulsan.go.kr/ucac/art/page.do?mnu_code=mnu001002&cmd=2&per_sn=777",
                    }
                ],
            },
            {
                "_id": "s1",
                "id": "PF888",
                "source": "KOPIS",
                "title": "단독 공연",
                "startDate": "2027.02.10",
                "endDate": "2027.02.10",
                "venue": "중구문화의전당",
                "isSoldOut": False,
                "bookingLinks": [],
            },
        ]
    )

    with patch("deduplicate.MongoClient", return_value=mock_client):
        run_deduplication(dry_run=False, uri="mongodb://mock")

    assert col.count_documents({}) == 2
    assert col.count_documents({"isSoldOut": {"$exists": True}}) == 0
    master = col.find_one({"id": "PF777"})
    assert master["price"] == "R석 30,000원"
    assert master["venue"] == "울산문화예술회관 (대공연장)"
    assert master["posterUrl"] == "https://kopis.or.kr/upload/gala.jpg"
    assert len(master["bookingLinks"]) == 1


def test_normalize_venue_district_and_booking_url():
    from crawlers.base_crawler import (
        map_venue_to_district,
        normalize_booking_url,
        normalize_venue_name,
    )

    assert normalize_venue_name("J아트홀 (J아트홀)") == "J아트홀"
    assert normalize_venue_name("아트홀 마당 (아트홀 마당)") == "아트홀 마당"
    assert (
        normalize_venue_name("울산중구문화의전당 (함월홀 (2층) )")
        == "울산중구문화의전당 (함월홀 (2층))"
    )
    assert (
        normalize_venue_name("울산문화예술회관 (대공연장)")
        == "울산문화예술회관 (대공연장)"
    )
    assert map_venue_to_district("레미어린이극장 [울산진장]") == "북구"
    assert map_venue_to_district("아트홀 마당") == "중구"
    assert map_venue_to_district("토마토소극장") == "중구"
    assert map_venue_to_district("J아트홀") == "중구"
    assert (
        normalize_booking_url("http://www.ticketlink.co.kr/product/67098")
        == "https://www.ticketlink.co.kr/product/67098"
    )
    assert (
        normalize_booking_url(
            "http://ticket.interpark.com/Ticket/Goods/GoodsInfo.asp?GoodsCode=1"
        )
        == "https://ticket.interpark.com/Ticket/Goods/GoodsInfo.asp?GoodsCode=1"
    )


def test_save_performance_matches_existing_id_when_venue_changes_shape():
    """Updating an existing ID whose stored venue has duplicate parens must never trigger duplicate insert."""
    mock_db = mongomock.MongoClient().uart
    mock_db.performances.insert_one(
        {
            "id": "PF309635",
            "kopisId": "PF309635",
            "source": "KOPIS",
            "title": "WINWIN 2nd CONCERT: OUR MOMENT [울산]",
            "startDate": "2027.01.31",
            "endDate": "2027.01.31",
            "venue": "J아트홀 (J아트홀)",
            "district": "전체",
            "bookingLinks": [],
        }
    )
    crawler = MockBaseCrawler(mock_db)
    crawler.save_performance(
        {
            "id": "PF309635",
            "kopisId": "PF309635",
            "source": "KOPIS",
            "title": "WINWIN 2nd CONCERT: OUR MOMENT [울산]",
            "startDate": "2027.01.31",
            "endDate": "2027.01.31",
            "venue": "J아트홀 (J아트홀)",
            "price": "전석 15,000원",
            "bookingLinks": [
                {"name": "네이버N예약", "url": "https://booking.naver.com/1"}
            ],
        }
    )

    assert mock_db.performances.count_documents({}) == 1
    doc = mock_db.performances.find_one({"id": "PF309635"})
    assert doc["venue"] == "J아트홀"
    assert doc["district"] == "중구"
    assert doc["price"] == "전석 15,000원"


def test_merge_booking_links_canonical_dedupe_and_detail_preference():
    """Collapses duplicate per_sn/prcValue URLs and drops generic list links when detail URL exists."""
    from crawlers.base_crawler import merge_booking_links

    # PF309718 case: detail per_sn=596 + generic list URL
    pf309718 = merge_booking_links(
        [
            {
                "name": "울산문화예술회관 공식 예매",
                "url": "https://www.ulsan.go.kr/ucac/art/page.do?mnu_code=mnu001002&cmd=2&per_sn=596",
            },
            {
                "name": "울산문화예술회관",
                "url": "https://www.ulsan.go.kr/ucac/art/page.do?mnu_code=mnu001002",
            },
        ],
        [],
    )
    assert len(pf309718) == 1
    assert "per_sn=596" in pf309718[0]["url"]

    # PF309540 case: two URLs pointing to the same per_sn=590
    pf309540 = merge_booking_links(
        [
            {
                "name": "울산문화예술회관 공식 예매",
                "url": "https://www.ulsan.go.kr/ucac/art/page.do?mnu_code=mnu001002&cmd=2&per_sn=590",
            },
            {
                "name": "울산문화예술회관",
                "url": "https://www.ulsan.go.kr/ucac/art/page.do?mnu_code=mnu001002&site_code=art&cmd=2&per_sn=590&res_cate=ResCateCD_001",
            },
        ],
        [],
    )
    assert len(pf309540) == 1
    assert pf309540[0]["name"] == "울산문화예술회관 공식 예매"

    # PF307530 case: Junggu detail prcValue wins over generic 01_Menu/01.do
    pf307530 = merge_booking_links(
        [
            {
                "name": "중구문화의전당 공식 안내",
                "url": "https://artscenter.junggu.ulsan.kr/01_Menu/01.do",
            },
            {
                "name": "울산중구문화의전당",
                "url": "https://artscenter.junggu.ulsan.kr/01_Menu/01_view.do?prcValue=P0001914&searchCat1=PFMANC",
            },
        ],
        [],
    )
    assert len(pf307530) == 1
    assert "prcValue=P0001914" in pf307530[0]["url"]


def test_validate_data_quality_separates_hard_errors_and_warnings():
    """Hard errors fail CI while new venues/genres/duplicates surface as warnings."""
    from validate_data_quality import evaluate_data_quality

    docs = [
        {
            "id": "OK1",
            "title": "정상 공연",
            "startDate": "2027.01.10",
            "endDate": "2027.01.11",
            "venue": "울산문화예술회관 (대공연장)",
            "district": "남구",
            "genre": "클래식",
            "price": "전석 10,000원",
            "posterUrl": "https://kopis.or.kr/ok.jpg",
            "bookingLinks": [
                {
                    "name": "울산문화예술회관 공식 예매",
                    "url": "https://www.ulsan.go.kr/ucac/art/page.do?mnu_code=mnu001002&cmd=2&per_sn=1",
                }
            ],
        },
        {
            "id": "WARN1",
            "title": "신규 장르 공연",
            "startDate": "2027.01.15",
            "endDate": "2027.01.15",
            "venue": "새공연장",
            "district": "전체",
            "genre": "신규장르",
            "price": "",
            "posterUrl": "https://kopis.or.kr/w.jpg",
            "bookingLinks": [
                {
                    "name": "공식",
                    "url": "https://www.ulsan.go.kr/ucac/art/page.do?mnu_code=mnu001002&cmd=2&per_sn=2",
                },
                {
                    "name": "목록",
                    "url": "https://www.ulsan.go.kr/ucac/art/page.do?mnu_code=mnu001002",
                },
            ],
        },
        {
            "id": "ERR1",
            "title": "치명 결함 공연",
            "startDate": "2027.02.10",
            "endDate": "2027.02.01",
            "isSoldOut": True,
        },
        {
            "id": "ERR2",
            "title": "HTTP 링크 공연",
            "startDate": "2027.02.10",
            "endDate": "2027.02.12",
            "venue": "울산문화예술회관",
            "district": "남구",
            "genre": "뮤지컬",
            "price": "10,000원",
            "posterUrl": "http://www.kopis.or.kr/old.jpg",
            "bookingLinks": [
                {"name": "티켓링크", "url": "http://www.ticketlink.co.kr/product/1"}
            ],
        },
    ]

    hard_errors, warnings = evaluate_data_quality(docs, today_str="2026.12.29")
    assert any("ERR1" in e and "isSoldOut" in e for e in hard_errors)
    assert any("ERR1" in e and "Invalid/reversed date" in e for e in hard_errors)
    assert any("ERR2" in e and "HTTP posterUrl" in e for e in hard_errors)
    assert any("ERR2" in e and "ticketlink" in e for e in hard_errors)
    assert any("WARN1" in w and "Unmapped district" in w for w in warnings)
    assert any("WARN1" in w and "Unrecognized genre" in w for w in warnings)
    assert any("WARN1" in w and "Both list and detail" in w for w in warnings)
    assert any("WARN1" in w and "missing price" in w for w in warnings)


def test_main_email_report_skips_without_smtp_env(monkeypatch, capsys):
    """send_email_report skips gracefully when SMTP env vars are not set."""
    import main as crawler_main

    monkeypatch.delenv("SMTP_USER", raising=False)
    monkeypatch.delenv("SMTP_PASS", raising=False)
    monkeypatch.delenv("REPORT_EMAIL", raising=False)

    crawler_main.send_email_report(10, 0, 2, "ok")
    captured = capsys.readouterr()
    assert "skipping email report" in captured.out
