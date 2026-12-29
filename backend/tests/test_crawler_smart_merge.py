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
    assert map_venue_to_district("KBS홀 [울산]") == "남구"
    assert map_venue_to_district("모스트 아트홀(MOCT Art Hall)") == "남구"
    assert map_venue_to_district("장생포문화창고") == "남구"
    assert map_venue_to_district("로얄앵커 [울산]") == "중구"
    assert map_venue_to_district("울산광역시학생교육문화회관") == "중구"
    assert map_venue_to_district("온양문화복지센터") == "울주군"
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
    assert any("WARN1" in w and "Unmapped/invalid district" in w for w in warnings)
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


def test_cycle_a_is_same_performance_rejects_false_merges():
    from crawlers.base_crawler import is_same_performance

    cases = [
        (
            {"title": "2027 신년음악회", "startDate": "2027.01.05", "venue": "울산문화예술회관 (대공연장)"},
            {"title": "2027 어린이 뮤지컬", "startDate": "2027.01.05", "venue": "울산문화예술회관 (소공연장)"},
        ),
        (
            {"title": "[울산중구] 피아노 독주회", "startDate": "2027.01.05", "venue": "중구문화의전당 (함월홀)"},
            {"title": "[울산중구] 마술쇼", "startDate": "2027.01.05", "venue": "중구문화의전당 (달빛마루)"},
        ),
        (
            {"title": "김민수 독주회", "startDate": "2027.01.05", "venue": "울산문화예술회관 (소공연장)"},
            {"title": "이영희 독주회", "startDate": "2027.01.05", "venue": "울산문화예술회관 (소공연장)"},
        ),
        (
            {"title": "봄", "startDate": "", "venue": ""},
            {"title": "봄날은 간다", "startDate": "2027.03.01", "venue": "울산문화예술회관"},
        ),
        (
            {"title": "갈라 콘서트", "startDate": "2027.02.01", "venue": "동구문화예술회관"},
            {"title": "갈라 콘서트", "startDate": "2027.02.01", "venue": "울산문화예술회관"},
        ),
        (
            {"id": "PF1", "source": "KOPIS", "title": "호두까기 인형 (오후)", "startDate": "2027.01.10", "venue": "울산문화예술회관 (대공연장)"},
            {"id": "PF2", "source": "KOPIS", "title": "호두까기 인형 (저녁)", "startDate": "2027.01.10", "venue": "울산문화예술회관 (대공연장)"},
        ),
        (
            {"title": "어린이뮤지컬 백설공주", "startDate": "2027.01.02", "venue": "울산문화예술회관 (소공연장)"},
            {"title": "어린이뮤지컬 신데렐라", "startDate": "2027.01.02", "venue": "울산문화예술회관 (소공연장)"},
        ),
        (
            {"title": "The Nutcracker", "startDate": "2027.01.02", "venue": "울산문화예술회관 (대공연장)"},
            {"title": "The Lion King", "startDate": "2027.01.02", "venue": "울산문화예술회관 (대공연장)"},
        ),
    ]
    for a, b in cases:
        assert is_same_performance(a, b) is False, f"False merge between {a} and {b}"


def test_cycle_a_save_performance_unique_index_and_first_insert_dedupe():
    mock_db = mongomock.MongoClient().uart
    mock_db.performances.create_index("id", unique=True)
    crawler = MockBaseCrawler(mock_db)

    # First insert must dedupe booking links and ignore non-http schemes
    crawler.save_performance(
        {
            "id": "PF_FIRST",
            "kopisId": "PF_FIRST",
            "source": "KOPIS",
            "title": "첫 저장 테스트",
            "startDate": "2027.01.15",
            "endDate": "2027.01.15",
            "venue": "울산문화예술회관",
            "bookingLinks": [
                {"name": "공식", "url": "https://ucac.ulsan.go.kr"},
                {
                    "name": "울산문화예술회관 공식 예매",
                    "url": "https://www.ulsan.go.kr/ucac/art/page.do?mnu_code=mnu001002&cmd=2&per_sn=900",
                },
                {"name": "위험", "url": "javascript:alert(1)"},
            ],
        }
    )
    doc = mock_db.performances.find_one({"id": "PF_FIRST"})
    assert len(doc["bookingLinks"]) == 1
    assert "per_sn=900" in doc["bookingLinks"][0]["url"]

    # Two distinct KOPIS docs on same date/venue must never E11000 or overwrite each other
    crawler.save_performance(
        {
            "id": "PF_A",
            "kopisId": "PF_A",
            "source": "KOPIS",
            "title": "2027 신년음악회 (오후)",
            "startDate": "2027.01.20",
            "endDate": "2027.01.20",
            "venue": "울산문화예술회관 (대공연장)",
            "bookingLinks": [],
        }
    )
    crawler.save_performance(
        {
            "id": "PF_B",
            "kopisId": "PF_B",
            "source": "KOPIS",
            "title": "2027 신년음악회 (저녁)",
            "startDate": "2027.01.20",
            "endDate": "2027.01.20",
            "venue": "울산문화예술회관 (대공연장)",
            "bookingLinks": [],
        }
    )
    assert mock_db.performances.count_documents({"startDate": "2027.01.20"}) == 2


def test_cycle_a_booking_links_naver_items_https_and_kopis_upgrade():
    from crawlers.base_crawler import merge_booking_links, normalize_booking_url

    # Naver distinct items under the same bizes ID must both survive
    naver = merge_booking_links(
        [
            {"name": "네이버 A", "url": "https://booking.naver.com/booking/12/bizes/123/items/111"},
            {"name": "네이버 B", "url": "https://booking.naver.com/booking/12/bizes/123/items/222"},
            {"name": "네이버 장소", "url": "https://booking.naver.com/booking/12/bizes/123"},
        ],
        [],
    )
    assert len(naver) == 2
    assert {l["url"] for l in naver} == {
        "https://booking.naver.com/booking/12/bizes/123/items/111",
        "https://booking.naver.com/booking/12/bizes/123/items/222",
    }

    # HTTPS must always beat HTTP and preserve required query params
    prefer = merge_booking_links(
        [
            {"name": "공식 예매", "url": "http://example.kr/show?id=1"},
            {"name": "공식 예매", "url": "https://example.kr/show?id=1"},
        ],
        [],
    )
    assert len(prefer) == 1
    assert prefer[0]["url"].startswith("https://")

    ucac_params = merge_booking_links(
        [
            {"name": "울산문화예술회관", "url": "https://www.ulsan.go.kr/ucac/art/page.do?per_sn=590"},
            {"name": "울산문화예술회관 공식 예매", "url": "https://www.ulsan.go.kr/ucac/art/page.do?mnu_code=mnu001002&cmd=2&per_sn=590"},
        ],
        [],
    )
    assert len(ucac_params) == 1
    assert "mnu_code=mnu001002" in ucac_params[0]["url"]

    # kopis.or.kr & uppercase HTTP upgrade
    assert normalize_booking_url("http://www.kopis.or.kr/pblprfr/PF1") == "https://www.kopis.or.kr/pblprfr/PF1"
    assert normalize_booking_url("HTTP://WWW.TICKETLINK.CO.KR/product/1") == "https://www.ticketlink.co.kr/product/1"
    assert normalize_booking_url("javascript:alert(1)") == ""


def test_cycle_a_date_rollover_kst_and_metadata_extraction():
    import responses as resp_lib
    from crawlers.base_crawler import canonical_date, parse_date_range

    assert canonical_date("2026/12/29") == "2026.12.29"
    assert canonical_date("2026.2.1") == "2026.02.01"
    assert canonical_date("20261229") == "2026.12.29"
    assert canonical_date("2026.02.31") == ""

    assert parse_date_range("2026.12.28 ~ 1.6", datetime(2026, 12, 29)) == ("2026.12.28", "2027.01.06")
    assert parse_date_range("2026.12.28 ~ 01.06(수)", datetime(2026, 12, 29)) == ("2026.12.28", "2027.01.06")
    assert parse_date_range("2026.2.15 ~ 02.20", datetime(2026, 2, 1)) == ("2026.02.15", "2026.02.20")
    assert parse_date_range("", datetime(2026, 12, 29)) == ("", "")

    # Junggu extracts fn_egov_select deep link + detail metadata
    mock_db = mongomock.MongoClient().uart
    jc = JungGuCrawler.__new__(JungGuCrawler)
    jc.client = None
    jc.db = mock_db
    jc.performances = mock_db.performances
    jc.success_count = 0
    jc.updated_count = 0
    jc.error_log = ""

    list_html = """
    <ul class="board_list">
      <li>
        <div class="img_box">
          <a href="#" onclick="javascript:fn_egov_select('P0001941');return false;">
            <img src="/AttachUP/Program/Poster/d.jpg" />
          </a>
        </div>
        <div class="info_box">
          <div class="where_info">함월홀(2층)</div>
          <p class="title_info">아트 온 스크린 - 발레 &lt;돈키호테&gt;</p>
          <p class="date_info">2026.12.28 ~ 01.06</p>
          <span class="genre_info">발레</span>
          <span class="price_info">무료</span>
        </div>
      </li>
    </ul>
    """
    detail_html = """
    <ul class="info">
      <li><span class="cate">공연 일시</span><span class="detail">2026.12.28 19:30</span></li>
      <li><span class="cate">소요시간</span><span class="detail">90\xa0분</span></li>
      <li><span class="cate">관람연령</span><span class="detail">8세 이상 관람가</span></li>
    </ul>
    """
    with resp_lib.RequestsMock() as rsps:
        rsps.add(
            resp_lib.GET,
            "https://artscenter.junggu.ulsan.kr/01_Menu/01.do",
            body=list_html.encode("utf-8"),
            content_type="text/html",  # no charset -> tests resp.content UTF-8 handling!
            status=200,
        )
        rsps.add(
            resp_lib.GET,
            "https://artscenter.junggu.ulsan.kr/01_Menu/01_view.do",
            body=detail_html.encode("utf-8"),
            content_type="text/html",
            status=200,
        )
        jc.fetch_data()

    jdoc = mock_db.performances.find_one({})
    assert jdoc["title"] == "아트 온 스크린 - 발레 <돈키호테>"
    assert jdoc["venue"] == "중구문화의전당 (함월홀(2층))"
    assert jdoc["endDate"] == "2027.01.06"
    assert "prcValue=P0001941" in jdoc["bookingLinks"][0]["url"]
    assert jdoc["runtime"] == "90분"
    assert jdoc["ageLimit"] == "8세 이상 관람가"
    assert jdoc["timeGuidance"] == "2026.12.28 19:30"


def test_cycle_a_deduplicate_backup_pruning_and_validate_blind_spots():
    from unittest.mock import patch
    from deduplicate import run_deduplication
    from validate_data_quality import evaluate_data_quality

    mock_client = mongomock.MongoClient()
    db = mock_client.uart
    for i in range(8):
        db[f"performances_backup_2026120{i}_000000"].insert_one({"id": f"old{i}"})
    db.performances.insert_many(
        [
            {
                "id": "PAST1",
                "title": "종료 공연",
                "startDate": "2026.12.01",
                "endDate": "2026.12.28",
                "venue": "울산문화예술회관",
                "district": "남구",
                "genre": "복합",
                "state": "공연중",
                "bookingLinks": None,
                "price": "None",
            },
            {
                "id": "START1",
                "title": "오늘 시작",
                "startDate": "2026.12.29",
                "endDate": "2026.12.31",
                "venue": "울산문화예술회관",
                "district": "남구",
                "genre": "클래식",
                "state": "공연예정",
                "bookingLinks": [],
            },
        ]
    )
    with patch("deduplicate.MongoClient", return_value=mock_client):
        run_deduplication(dry_run=False, uri="mongodb://mock")

    backups = sorted(n for n in db.list_collection_names() if n.startswith("performances_backup_"))
    assert len(backups) <= 5
    assert db.performances.find_one({"id": "PAST1"})["state"] == "공연완료"
    assert db.performances.find_one({"id": "START1"})["state"] == "공연중"

    # Validator catches empty DB, invalid calendar date, missing id, stale past state, sentinel price, detailImages HTTP
    empty_errs, _ = evaluate_data_quality([], "2026.12.29")
    assert empty_errs

    bad_errs, bad_warns = evaluate_data_quality(
        [
            {
                "id": "",
                "title": "결함",
                "startDate": "2026.02.31",
                "endDate": "2026.02.31",
                "venue": "울산문화예술회관",
                "district": "서울",
                "genre": "복합",
                "state": "공연중",
                "price": "None",
                "posterUrl": "HTTP://www.kopis.or.kr/p.jpg",
                "detailImages": ["http://www.kopis.or.kr/d.jpg"],
                "bookingLinks": [{"name": "위험", "url": "javascript:alert(1)"}],
            },
            {
                "id": "STALE_PAST",
                "title": "지난 공연",
                "startDate": "2026.12.01",
                "endDate": "2026.12.10",
                "venue": "울산문화예술회관",
                "district": "남구",
                "genre": "복합",
                "state": "공연중",
                "posterUrl": "https://kopis.or.kr/p.jpg",
                "bookingLinks": [],
            },
        ],
        "2026.12.29",
    )
    assert any("2026.02.31" in e for e in bad_errs)
    assert any("missing id" in e.lower() or "empty id" in e.lower() for e in bad_errs)
    assert any("posterUrl" in e for e in bad_errs)
    assert any("detailImages" in e for e in bad_errs)
    assert any("javascript:" in e for e in bad_errs)
    assert any("STALE_PAST" in w for w in bad_warns)
    assert any("서울" in w or "district" in w.lower() for w in bad_warns)
    assert not any("복합" in w for w in bad_warns)


def test_cycle_e_round2_regressions():
    from unittest.mock import patch
    from crawlers.base_crawler import (
        is_same_performance,
        merge_booking_links,
        normalize_booking_url,
        normalize_media_url,
        parse_date_range,
    )
    from deduplicate import _prune_old_backups, run_deduplication
    from validate_data_quality import evaluate_data_quality

    # 1. CRAWLED exact-ID must never delete an existing KOPIS master record
    mock_db = mongomock.MongoClient().uart
    mock_db.performances.create_index("id", unique=True)
    mock_db.performances.insert_many(
        [
            {
                "id": "crawled_1",
                "source": "CRAWLED",
                "title": "긴긴밤",
                "startDate": "2027.01.10",
                "endDate": "2027.01.10",
                "venue": "중구문화의전당 (함월홀)",
                "bookingLinks": [],
            },
            {
                "id": "PF999",
                "kopisId": "PF999",
                "source": "KOPIS",
                "title": "긴긴밤 [울산]",
                "startDate": "2027.01.10",
                "endDate": "2027.01.10",
                "venue": "중구문화의전당",
                "bookingLinks": [],
            },
        ]
    )
    crawler = MockBaseCrawler(mock_db)
    crawler.save_performance(
        {
            "id": "crawled_1",
            "source": "CRAWLED",
            "title": "긴긴밤",
            "startDate": "2027.01.10",
            "endDate": "2027.01.10",
            "venue": "중구문화의전당 (함월홀)",
            "price": "일반 10,000원",
            "bookingLinks": [
                {"name": "중구문화의전당 예매", "url": "https://artscenter.junggu.ulsan.kr/01_Menu/01_view.do?prcValue=P9&searchCat1=PFMANC"}
            ],
        }
    )
    assert mock_db.performances.count_documents({}) == 1
    kept = mock_db.performances.find_one({})
    assert kept["id"] == "PF999"
    assert kept["source"] == "KOPIS"
    assert kept["price"] == "일반 10,000원"

    # 2. Malformed port & :80 upgrade
    assert normalize_booking_url("http://example.com:abc/foo") == ""
    assert normalize_media_url("http://example.com:abc/p.jpg") == ""
    assert (
        normalize_booking_url("http://www.ticketlink.co.kr:80/product/1")
        == "https://www.ticketlink.co.kr/product/1"
    )
    assert (
        normalize_media_url("http://www.kopis.or.kr:80/a.jpg")
        == "https://kopis.or.kr/a.jpg"
    )

    # 3. False merge tightening
    assert is_same_performance(
        {"title": "어린이 뮤지컬", "startDate": "2027.01.02", "venue": "울산문화예술회관"},
        {"title": "어린이 뮤지컬 백설공주", "startDate": "2027.01.02", "venue": "울산문화예술회관"},
    ) is False
    assert is_same_performance(
        {"title": "발레", "startDate": "2027.02.23", "venue": "중구문화의전당"},
        {"title": "아트 온 스크린 - 발레 <돈키호테>", "startDate": "2027.02.23", "venue": "중구문화의전당"},
    ) is False
    assert is_same_performance(
        {"title": "최현우", "startDate": "2027.01.02", "venue": "울산문화예술회관"},
        {"title": "어린이 마술쇼 [최현우]", "startDate": "2027.01.02", "venue": "울산문화예술회관"},
    ) is False
    assert is_same_performance(
        {"title": "호두까기 인형 (1회)", "startDate": "2027.01.02", "venue": "울산문화예술회관"},
        {"title": "호두까기 인형 (2회)", "startDate": "2027.01.02", "venue": "울산문화예술회관"},
    ) is False

    # 4. Link ranking: 예매 beats 공식 안내, complete params beat shorter incomplete, closed links deprioritized
    ranked = merge_booking_links(
        [
            {"name": "중구문화의전당 공식 안내", "url": "https://artscenter.junggu.ulsan.kr/01_Menu/01_view.do?prcValue=P1"},
            {"name": "중구문화의전당 예매", "url": "https://artscenter.junggu.ulsan.kr/01_Menu/01_view.do?prcValue=P1&searchCat1=PFMANC"},
        ],
        [],
    )
    assert len(ranked) == 1
    assert ranked[0]["name"] == "중구문화의전당 예매"
    assert "searchCat1=PFMANC" in ranked[0]["url"]

    closed_vs_active = merge_booking_links(
        [
            {"name": "중구문화의전당 예매 마감", "url": "https://artscenter.junggu.ulsan.kr/01_Menu/01_view.do?prcValue=P2"},
            {"name": "인터파크", "url": "https://tickets.interpark.com/goods/123"},
        ],
        [],
    )
    assert closed_vs_active[0]["name"] == "인터파크"

    # 5. Date range edge cases (leap year, day-only paren, tilde inside paren, Dec short M.D)
    assert parse_date_range("2027.12.28 ~ 02.29", datetime(2027, 12, 29)) == ("2027.12.28", "2028.02.29")
    assert parse_date_range("2026.12.28 ~ 30 (수)", datetime(2026, 12, 29)) == ("2026.12.28", "2026.12.30")
    assert parse_date_range("2026.12.28 ~ 2026.12.30 (수~금)", datetime(2026, 12, 29)) == ("2026.12.28", "2026.12.30")
    assert parse_date_range("01.05 ~ 01.10", datetime(2026, 12, 29)) == ("2027.01.05", "2027.01.10")

    # 6. deduplicate normalizes standalone hyphen/slash dates before state transitions & preserves 공연취소
    mc = mongomock.MongoClient()
    mc.uart.performances.insert_many(
        [
            {
                "id": "HYPHEN_FUTURE",
                "title": "미래 공연",
                "startDate": "2026-12-31",
                "endDate": "2026-12-31",
                "venue": "울산문화예술회관",
                "district": "남구",
                "state": "공연예정",
                "bookingLinks": [],
            },
            {
                "id": "CANCEL_PAST",
                "title": "취소 공연",
                "startDate": "2026/12/01",
                "endDate": "2026/12/02",
                "venue": "울산문화예술회관",
                "district": "남구",
                "state": "공연취소",
                "bookingLinks": [],
            },
        ]
    )
    with patch("deduplicate.MongoClient", return_value=mc):
        run_deduplication(dry_run=False, uri="mongodb://mock")
    assert mc.uart.performances.find_one({"id": "HYPHEN_FUTURE"})["startDate"] == "2026.12.31"
    assert mc.uart.performances.find_one({"id": "HYPHEN_FUTURE"})["state"] == "공연예정"
    assert mc.uart.performances.find_one({"id": "CANCEL_PAST"})["state"] == "공연취소"
    assert _prune_old_backups(mc.uart, keep=0) >= 0

    # 7. validate_data_quality catches past unsafe URLs, non-list detailImages, malformed port
    errs, _ = evaluate_data_quality(
        [
            {
                "id": "PAST_XSS",
                "title": "지난 위험",
                "startDate": "2026.11.01",
                "endDate": "2026.11.02",
                "venue": "울산문화예술회관",
                "district": "남구",
                "state": "공연완료",
                "posterUrl": "javascript:alert(1)",
                "bookingLinks": [],
            },
            {
                "id": "BAD_TYPES",
                "title": "타입 오류",
                "startDate": "2027.01.10",
                "endDate": "2027.01.10",
                "venue": "울산문화예술회관",
                "district": "남구",
                "genre": "클래식",
                "state": "공연예정",
                "posterUrl": "https://example.com:abc/p.jpg",
                "detailImages": "https://kopis.or.kr/not-a-list.jpg",
                "bookingLinks": [],
            },
        ],
        "2026.12.29",
    )
    assert any("PAST_XSS" in e and "unsafe_scheme" in e for e in errs)
    assert any("BAD_TYPES" in e and "malformed" in e for e in errs)
    assert any("BAD_TYPES" in e and "not a list" in e for e in errs)

    # 8. Cycle G: Jan/Feb Dec rollover & CRAWLED -> KOPIS extra_docs metadata retention
    assert parse_date_range("12.28 ~ 01.05", datetime(2027, 1, 2)) == (
        "2026.12.28",
        "2027.01.05",
    )
    mc2 = mongomock.MongoClient().uart
    mc2.performances.insert_many(
        [
            {
                "id": "crawled_keep",
                "source": "CRAWLED",
                "title": "메타 보존 공연",
                "startDate": "2027.02.10",
                "endDate": "2027.02.10",
                "venue": "중구문화의전당 (함월홀)",
                "runtime": "90분",
                "ageLimit": "8세 이상",
                "detailImages": ["https://artscenter.junggu.ulsan.kr/d.jpg"],
                "bookingLinks": [],
            },
            {
                "id": "PF_KEEP",
                "kopisId": "PF_KEEP",
                "source": "KOPIS",
                "title": "메타 보존 공연 [울산]",
                "startDate": "2027.02.10",
                "endDate": "2027.02.10",
                "venue": "중구문화의전당",
                "bookingLinks": [],
            },
        ]
    )
    MockBaseCrawler(mc2).save_performance(
        {
            "id": "crawled_keep",
            "source": "CRAWLED",
            "title": "메타 보존 공연",
            "startDate": "2027.02.10",
            "endDate": "2027.02.10",
            "venue": "중구문화의전당",
            "bookingLinks": [],
        }
    )
    kept_kopis = mc2.performances.find_one({"id": "PF_KEEP"})
    assert kept_kopis is not None
    assert kept_kopis["runtime"] == "90분"
    assert kept_kopis["ageLimit"] == "8세 이상"
    assert kept_kopis["detailImages"] == ["https://artscenter.junggu.ulsan.kr/d.jpg"]
    assert kept_kopis["venue"] == "중구문화의전당 (함월홀)"


def test_ensure_indexes_and_aliases_preservation():
    from ensure_indexes import ensure_indexes
    from main import send_pipeline_report

    mock_db = mongomock.MongoClient().uart
    names = ensure_indexes(mock_db)
    assert len(names) == 8
    assert "idx_id_unique" in names
    assert "idx_aliases" in names
    # Idempotent re-run
    assert ensure_indexes(mock_db) == names

    # Existing indexes with default MongoDB names (e.g. id_1) must not raise IndexOptionsConflict
    legacy_db = mongomock.MongoClient().uart
    legacy_db.performances.create_index([("id", 1)], unique=True, name="id_1")
    legacy_db.performances.create_index([("state", 1)], name="state_1")
    legacy_names = ensure_indexes(legacy_db)
    assert "id_1" in legacy_names
    assert "state_1" in legacy_names
    assert "idx_aliases" in legacy_names
    assert "idx_start_date_id" in legacy_names
    assert len(legacy_names) == 8

    # KOPIS absorbing CRAWLED preserves CRAWLED id inside aliases
    crawler = MockBaseCrawler(mock_db)
    crawler.save_performance(
        {
            "id": "crawled_abc123",
            "source": "CRAWLED",
            "title": "별칭 보존 공연",
            "startDate": "2027.03.05",
            "endDate": "2027.03.05",
            "venue": "울산문화예술회관 (대공연장)",
            "bookingLinks": [],
        }
    )
    crawler.save_performance(
        {
            "id": "PF_ALIAS_1",
            "kopisId": "PF_ALIAS_1",
            "source": "KOPIS",
            "title": "별칭 보존 공연 [울산]",
            "startDate": "2027.03.05",
            "endDate": "2027.03.05",
            "venue": "울산문화예술회관",
            "bookingLinks": [],
        }
    )
    doc = mock_db.performances.find_one({"id": "PF_ALIAS_1"})
    assert doc is not None
    assert "crawled_abc123" in doc.get("aliases", [])

    # Subsequent CRAWLED refresh still retains alias on KOPIS master
    crawler.save_performance(
        {
            "id": "crawled_abc999",
            "source": "CRAWLED",
            "title": "별칭 보존 공연",
            "startDate": "2027.03.05",
            "endDate": "2027.03.05",
            "venue": "울산문화예술회관 (대공연장)",
            "bookingLinks": [],
        }
    )
    doc2 = mock_db.performances.find_one({"id": "PF_ALIAS_1"})
    assert set(doc2.get("aliases", [])) == {"crawled_abc123", "crawled_abc999"}

    # send_pipeline_report skips healthy run in alert-only mode and reports real counts on issue
    assert send_pipeline_report(
        "success",
        "success",
        "success",
        "ok",
        indexes_outcome="success",
        success_count=32,
        fail_count=0,
        updated_count=10,
        warning_count=0,
        only_on_issue=True,
    ) is False


def test_alert_only_email_and_quality_github_output(monkeypatch, tmp_path):
    from unittest.mock import MagicMock, patch
    from main import send_pipeline_report
    from validate_data_quality import _write_github_output

    gh_out = tmp_path / "github_output.txt"
    monkeypatch.setenv("GITHUB_OUTPUT", str(gh_out))
    _write_github_output(["err1"], ["warn1", "warn2"])
    content = gh_out.read_text(encoding="utf-8")
    assert "error_count=1" in content
    assert "warning_count=2" in content

    monkeypatch.setenv("SMTP_USER", "bot@example.com")
    monkeypatch.setenv("SMTP_PASS", "app-password")
    monkeypatch.setenv("REPORT_EMAIL", "admin@example.com")
    monkeypatch.setenv("SMTP_HOST", "smtp.example.com")
    monkeypatch.setenv("SMTP_PORT", "2525")

    mock_smtp_cm = MagicMock()
    mock_server = mock_smtp_cm.__enter__.return_value
    with patch("main.smtplib.SMTP", return_value=mock_smtp_cm) as smtp_cls:
        # Healthy run does not open SMTP
        sent_ok = send_pipeline_report(
            "success",
            "success",
            "success",
            indexes_outcome="success",
            success_count=32,
            updated_count=5,
            fail_count=0,
            warning_count=0,
            only_on_issue=True,
        )
        assert sent_ok is False
        smtp_cls.assert_not_called()

        # Warning triggers alert email with accurate counts and custom SMTP host/port
        sent_warn = send_pipeline_report(
            "success",
            "success",
            "success",
            "### Quality warnings",
            indexes_outcome="success",
            success_count=32,
            updated_count=5,
            fail_count=0,
            warning_count=2,
            only_on_issue=True,
        )
        assert sent_warn is True
        smtp_cls.assert_called_once_with("smtp.example.com", 2525, timeout=15)
        mock_server.starttls.assert_called_once()
        mock_server.login.assert_called_once_with("bot@example.com", "app-password")
        sent_msg = mock_server.send_message.call_args.args[0]
        assert "경고/실패" in sent_msg["Subject"]
        html_part = sent_msg.get_payload()[0].get_payload(decode=True).decode("utf-8")
        assert "32건" in html_part
        assert "5건" in html_part
        assert "2건" in html_part

        # Index failure also triggers alert email even if counts are zero
        mock_server.reset_mock()
        sent_idx = send_pipeline_report(
            "skipped",
            "success",
            "success",
            indexes_outcome="failure",
            only_on_issue=True,
        )
        assert sent_idx is True
        idx_html = (
            mock_server.send_message.call_args.args[0]
            .get_payload()[0]
            .get_payload(decode=True)
            .decode("utf-8")
        )
        assert "MongoDB Indexes: failure" in idx_html
