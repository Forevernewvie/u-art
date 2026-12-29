import pytest
import mongomock
from datetime import datetime
import sys
import os

# Add crawler module to sys.path
sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), '../crawler')))

from crawlers.base_crawler import BaseCrawler
from crawlers.kopis_crawler import KopisCrawler
from crawlers.junggu_crawler import JungGuCrawler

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

def test_smart_merge_kopis_first_then_crawled():
    """KOPIS baseline first, then Junggu crawled data appends bookingLinks without overwriting base"""
    mock_db = mongomock.MongoClient().uart
    crawler = MockBaseCrawler(mock_db)

    # 1. Save KOPIS performance
    kopis_data = {
        "id": "PF12345",
        "kopisId": "PF12345",
        "title": "라푼젤 어린이 뮤지컬",
        "normTitle": "라푼젤어린이뮤지컬",
        "startDate": "2026-09-15",
        "endDate": "2026-09-15",
        "venue": "중구문화의전당 함월홀",
        "posterUrl": "http://kopis.or.kr/poster.jpg",
        "genre": "뮤지컬",
        "price": "전석 20,000원",
        "source": "KOPIS",
        "bookingLinks": [{"name": "인터파크", "url": "https://interpark.com/123"}]
    }
    crawler.save_performance(kopis_data)

    assert mock_db.performances.count_documents({}) == 1
    saved = mock_db.performances.find_one({"id": "PF12345"})
    assert saved["source"] == "KOPIS"
    assert len(saved["bookingLinks"]) == 1

    # 2. Save CRAWLED (Junggu) performance with same date and matching title
    crawled_data = {
        "id": "JUNGGU_999",
        "title": "[중구] 라푼젤 어린이 뮤지컬",
        "normTitle": "라푼젤어린이뮤지컬",
        "startDate": "2026-09-15",
        "endDate": "2026-09-15",
        "venue": "함월홀",
        "posterUrl": "http://junggu.ulsan.kr/poster.jpg",
        "source": "CRAWLED",
        "bookingLinks": [{"name": "중구문화의전당 예매", "url": "https://junggu.ulsan.kr/book/999"}]
    }
    crawler.save_performance(crawled_data)

    # Should NOT insert a new document, but merge booking links into the KOPIS document
    assert mock_db.performances.count_documents({}) == 1
    merged = mock_db.performances.find_one({"startDate": "2026.09.15"})
    assert merged["source"] == "KOPIS"
    assert merged["title"] == "라푼젤 어린이 뮤지컬" # KOPIS title preserved
    assert merged["posterUrl"] == "http://kopis.or.kr/poster.jpg" # KOPIS poster preserved
    assert len(merged["bookingLinks"]) == 2
    urls = [b["url"] for b in merged["bookingLinks"]]
    assert "https://interpark.com/123" in urls
    assert "https://junggu.ulsan.kr/book/999" in urls

def test_smart_merge_crawled_first_then_kopis():
    """Crawled data exists first, then KOPIS upgrades it while keeping crawled bookingLinks"""
    mock_db = mongomock.MongoClient().uart
    crawler = MockBaseCrawler(mock_db)

    # 1. Save CRAWLED first
    crawled_data = {
        "id": "JUNGGU_888",
        "title": "울산시립합창단 정기연주회",
        "normTitle": "울산시립합창단정기연주회",
        "startDate": "2026-10-01",
        "endDate": "2026-10-01",
        "venue": "울산문화예술회관 대공연장",
        "posterUrl": "http://ucac.ulsan.kr/poster.jpg",
        "source": "CRAWLED",
        "bookingLinks": [{"name": "문예회관 직예매", "url": "https://ucac.ulsan.kr/book/888"}]
    }
    crawler.save_performance(crawled_data)
    assert mock_db.performances.count_documents({}) == 1

    # 2. Later KOPIS comes in with high-fidelity metadata
    kopis_data = {
        "id": "PF99999",
        "kopisId": "PF99999",
        "title": "제45회 울산시립합창단 정기연주회",
        "normTitle": "울산시립합창단정기연주회",
        "startDate": "2026-10-01",
        "endDate": "2026-10-01",
        "venue": "울산문화예술회관",
        "posterUrl": "http://kopis.or.kr/high_res.jpg",
        "genre": "클래식",
        "price": "R석 10,000원",
        "source": "KOPIS",
        "bookingLinks": [{"name": "YES24", "url": "https://yes24.com/456"}]
    }
    crawler.save_performance(kopis_data)

    assert mock_db.performances.count_documents({}) == 1
    merged = mock_db.performances.find_one({"startDate": "2026.10.01"})
    assert merged["source"] == "KOPIS"
    assert merged["genre"] == "클래식"
    assert merged["posterUrl"] == "http://kopis.or.kr/high_res.jpg"
    assert len(merged["bookingLinks"]) == 2
    urls = [b["url"] for b in merged["bookingLinks"]]
    assert "https://ucac.ulsan.kr/book/888" in urls
    assert "https://yes24.com/456" in urls

def test_duplicate_booking_link_prevention():
    """Duplicate booking URLs must not be appended multiple times"""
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
        "bookingLinks": [{"name": "인터파크", "url": "https://interpark.com/same"}]
    }
    crawler.save_performance(data)
    # Re-run same crawling
    crawler.save_performance(data)

    merged = mock_db.performances.find_one({"startDate": "2026.11.11"})
    assert len(merged["bookingLinks"]) == 1

def test_crawler_error_resilience():
    """Crawler.run() should catch any unhandled exceptions gracefully without crashing process"""
    class CrashingCrawler(BaseCrawler):
        def __init__(self):
            self.success_count = 0
            self.updated_count = 0
            self.error_log = ""
        def get_name(self):
            return "BrokenAPI"
        def fetch_data(self):
            raise ConnectionError("External KOPIS API 503 Service Unavailable")

    broken = CrashingCrawler()
    s, f, u, log = broken.run()
    assert s == 0
    assert f == 1
    assert "BrokenAPI Failed" in log

def test_smart_merge_sold_out_propagation():
    """When crawler marks a performance as sold out, smart merge must propagate isSoldOut to KOPIS doc"""
    mock_db = mongomock.MongoClient().uart
    crawler = MockBaseCrawler(mock_db)

    # 1. KOPIS doc initially saved as '공연중'
    kopis_data = {
        "id": "PF_SOLDOUT",
        "title": "양파 콘서트",
        "normTitle": "양파콘서트",
        "startDate": "2026-09-11",
        "endDate": "2026-09-11",
        "venue": "중구문화의전당",
        "state": "공연중",
        "source": "KOPIS"
    }
    crawler.save_performance(kopis_data)

    # 2. Junggu Crawler detects it's sold out
    crawled_data = {
        "title": "양파X전진희 콘서트",
        "normTitle": "양파콘서트",
        "startDate": "2026-09-11",
        "endDate": "2026-09-11",
        "venue": "중구문화의전당",
        "state": "매진",
        "isSoldOut": True,
        "source": "CRAWLED"
    }
    crawler.save_performance(crawled_data)

    merged = mock_db.performances.find_one({"startDate": "2026.09.11"})
    assert merged["state"] == "매진"
    assert merged["isSoldOut"] is True

def test_smart_merge_date_and_venue_variations():
    """Matching should succeed even when dates use '-' vs '.' and venue names contain subvenues"""
    mock_db = mongomock.MongoClient().uart
    crawler = MockBaseCrawler(mock_db)

    # 1. KOPIS doc uses hyphenated date and simple venue
    kopis_data = {
        "id": "PF_YANGPA",
        "title": "양파X전진희 콘서트: 노래가 된 우리 [울산]",
        "startDate": "2026-09-11",
        "endDate": "2026-09-11",
        "venue": "울산중구문화의전당",
        "source": "KOPIS",
        "bookingLinks": [{"name": "인터파크", "url": "https://interpark.com/yangpa"}]
    }
    crawler.save_performance(kopis_data)

    # 2. Crawled doc uses dot date and subvenue with parentheses
    crawled_data = {
        "title": "양파X전진희 콘서트 - 노래가 된 우리",
        "startDate": "2026.09.11",
        "endDate": "2026.09.11",
        "venue": "중구문화의전당 (함월홀(2층))",
        "source": "CRAWLED",
        "state": "매진",
        "isSoldOut": True,
        "bookingLinks": [{"name": "중구문화의전당 공식 예매", "url": "https://artscenter.junggu.ulsan.kr/yangpa"}]
    }
    crawler.save_performance(crawled_data)

    # Must be merged into ONE document!
    assert mock_db.performances.count_documents({}) == 1
    merged = mock_db.performances.find_one({"startDate": "2026.09.11"})
    assert merged is not None
    assert merged["state"] == "매진"
    assert merged["isSoldOut"] is True
    # Official venue booking link must be prioritized first
    assert len(merged["bookingLinks"]) == 2
    assert "공식" in merged["bookingLinks"][0]["name"] or "중구" in merged["bookingLinks"][0]["name"]
    assert merged["bookingLinks"][0]["url"] == "https://artscenter.junggu.ulsan.kr/yangpa"

def test_deduplicate_clusters_logic():
    """Verify that multiple pre-existing duplicate documents are accurately resolved into 1 master record"""
    from deduplicate import is_same_performance, merge_booking_links, canonical_date

    doc1 = {
        "_id": "id_kopis",
        "title": "양파X전진희 콘서트: 노래가 된 우리 [울산]",
        "startDate": "2026-09-11",
        "venue": "울산중구문화의전당",
        "source": "KOPIS",
        "bookingLinks": [{"name": "인터파크", "url": "https://interpark.com/1"}]
    }
    doc2 = {
        "_id": "id_crawled",
        "title": "양파X전진희 콘서트 - 노래가 된 우리",
        "startDate": "2026.09.11",
        "venue": "중구문화의전당 (함월홀(2층))",
        "source": "CRAWLED",
        "state": "매진",
        "isSoldOut": True,
        "bookingLinks": [{"name": "중구문화의전당 공식 예매", "url": "https://artscenter.junggu.ulsan.kr/yangpa"}]
    }

    assert is_same_performance(doc1, doc2) is True

    # Test booking link priority
    links = merge_booking_links(doc2["bookingLinks"], doc1["bookingLinks"])
    assert len(links) == 2
    assert "공식" in links[0]["name"]

def test_smart_merge_ginginbam_synthesis():
    """Verify smart synthesis for Ginginbam: preserves KOPIS title, synthesizes price, detailed venue, and sold-out"""
    mock_db = mongomock.MongoClient().uart
    crawler = MockBaseCrawler(mock_db)

    # 1. KOPIS item saved first without price
    kopis_doc = {
        "id": "PF296392",
        "kopisId": "PF296392",
        "title": "긴긴밤 [울산]",
        "startDate": "2026-09-05",
        "endDate": "2026-09-05",
        "venue": "울산중구문화의전당",
        "posterUrl": "http://kopis.or.kr/ginginbam.jpg",
        "genre": "한국음악(국악)",
        "source": "KOPIS"
    }
    crawler.save_performance(kopis_doc)
    assert mock_db.performances.count_documents({}) == 1

    # 2. Crawled item arrives with price, detailed hall, official booking link, and sold-out
    crawled_doc = {
        "id": "junggu_8735792628459320356",
        "title": "입과손스튜디오 <긴긴밤>",
        "startDate": "2026.09.05",
        "endDate": "2026.09.05",
        "venue": "중구문화의전당 (함월홀(2층))",
        "price": "일반 10,000원",
        "state": "매진",
        "isSoldOut": True,
        "source": "CRAWLED",
        "bookingLinks": [{"name": "중구문화의전당 예매", "url": "https://artscenter.junggu.ulsan.kr/01_Menu/01.do"}]
    }
    crawler.save_performance(crawled_doc)

    # Must remain exactly ONE document
    assert mock_db.performances.count_documents({}) == 1
    merged = mock_db.performances.find_one({"startDate": "2026.09.05"})
    assert merged is not None
    assert merged["title"] == "긴긴밤 [울산]"  # KOPIS title preserved
    assert merged["price"] == "일반 10,000원"  # Crawled price synthesized
    assert merged["venue"] == "중구문화의전당 (함월홀(2층))"  # Detailed venue preserved
    assert merged["state"] == "매진"  # Sold out propagated
    assert merged["isSoldOut"] is True
    assert len(merged["bookingLinks"]) == 1
    assert merged["bookingLinks"][0]["name"] == "중구문화의전당 예매"


def test_kopis_crawler_requires_api_key_and_paginates_over_https(monkeypatch):
    """KopisCrawler requires KOPIS_API_KEY and paginates over HTTPS."""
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
            f"<fcltynm>울산문화예술회관</fcltynm><poster></poster>"
            f"<genrenm>클래식</genrenm><prfstate>공연예정</prfstate></db>"
            for perf_id, title, date in items
        )
        return f"<dbs>{body}</dbs>"

    page1_items = [
        (f"PF{i:03d}", f"연주{i}", f"2027.01.{(i % 28) + 1:02d}") for i in range(100)
    ]
    page2_items = [("PF100", "독주100", "2027.02.14")]

    with resp_lib.RequestsMock() as rsps:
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
        crawler.fetch_data()
        assert len(rsps.calls) == 2

    assert crawler.success_count == 101
    assert mock_db.performances.find_one({"id": "PF100"}) is not None


def test_junggu_crawler_parses_without_hardcoded_soldout():
    """JungGuCrawler must not force sold-out based on hardcoded performance titles."""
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
        <a class="buy_ticket_btn">예매</a>
      </li>
      <li>
        <div class="title_info">신년 음악회 [매진]</div>
        <div class="img_box"><img src="/newyear.jpg" alt="신년 음악회" /></div>
        <div class="date_info">2027-01-20</div>
        <div class="genre_info">클래식</div>
        <div class="where_info">달빛마루</div>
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

    docs = list(mock_db.performances.find({}).sort("startDate", 1))
    assert len(docs) == 2
    assert docs[0]["isSoldOut"] is False
    assert docs[0]["state"] == "공연중"
    assert docs[1]["isSoldOut"] is True
    assert docs[1]["state"] == "매진"


def test_ucac_crawler_parses_verified_https_list():
    """UcacCrawler parses list items cleanly using verified HTTPS and date range completion."""
    import responses as resp_lib
    from crawlers.ucac_crawler import UcacCrawler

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
        <div class="pf_title">울산 신년 콘서트</div>
        <div class="img_zone"><img src="/ucac/poster.jpg" /></div>
        <div class="btn_zone"></div>
        <div class="date">2027.02.04 ~ 02.05</div>
        <div class="loc">대공연장</div>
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
    assert doc["startDate"] == "2027.02.04"
    assert doc["endDate"] == "2027.02.05"
    assert doc["venue"] == "울산문화예술회관 (대공연장)"
    assert doc["posterUrl"] == "https://www.ulsan.go.kr/ucac/poster.jpg"


def test_main_email_report_skips_without_smtp_env(monkeypatch, capsys):
    """send_email_report skips gracefully when SMTP env vars are not set."""
    import main as crawler_main

    monkeypatch.delenv("SMTP_USER", raising=False)
    monkeypatch.delenv("SMTP_PASS", raising=False)
    monkeypatch.delenv("REPORT_EMAIL", raising=False)

    crawler_main.send_email_report(10, 0, 2, "ok")
    captured = capsys.readouterr()
    assert "skipping email report" in captured.out




