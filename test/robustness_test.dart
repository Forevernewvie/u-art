import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:u_art/data/models/performance.dart';
import 'package:u_art/data/repositories/performance_repository.dart';
import 'package:u_art/ui/features/search/view_models/search_view_model.dart';

import 'performance_repository_test.mocks.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Robustness: Performance Model Serialization & Media URL', () {
    test('toJson and fromJson round-trip preserves all fields cleanly', () {
      const original = Performance(
        id: 'PF_TEST_99',
        title: '테스트 뮤지컬 [울산]',
        startDate: '2026.10.15',
        endDate: '2026.10.20',
        venue: '울산문화예술회관 (대공연장)',
        posterUrl: 'https://kopis.or.kr/upload/poster.jpg',
        genre: '뮤지컬',
        state: '공연예정',
        district: '남구',
      );

      final jsonMap = original.toJson();
      expect(jsonMap['id'], 'PF_TEST_99');
      expect(jsonMap.containsKey('isSoldOut'), isFalse);

      final restored = Performance.fromJson(jsonMap);
      expect(restored.id, original.id);
      expect(restored.title, original.title);
      expect(restored.startDate, original.startDate);
      expect(restored.endDate, original.endDate);
      expect(restored.venue, original.venue);
      expect(restored.posterUrl, original.posterUrl);
      expect(restored.genre, original.genre);
      expect(restored.state, '공연예정');
      expect(restored.district, original.district);
    });

    test('normalizeMediaUrl upgrades legacy KOPIS URLs to HTTPS', () {
      expect(
        normalizeMediaUrl('http://www.kopis.or.kr/upload/a.jpg'),
        'https://kopis.or.kr/upload/a.jpg',
      );
      expect(
        normalizeMediaUrl('https://www.kopis.or.kr/upload/b.jpg'),
        'https://kopis.or.kr/upload/b.jpg',
      );
      expect(
        normalizeMediaUrl('http://kopis.or.kr/upload/c.jpg'),
        'https://kopis.or.kr/upload/c.jpg',
      );
    });

    test(
      'fromJson handles null and missing fields gracefully with safe fallbacks',
      () {
        final corruptedJson = <String, dynamic>{
          'id': null,
          'title': null,
          'startDate': null,
          'state': null,
        };

        final perf = Performance.fromJson(corruptedJson);
        expect(perf.id, isEmpty);
        expect(perf.title, isEmpty);
        expect(perf.startDate, isEmpty);
        expect(perf.state, '공연예정');
        expect(perf.district, '전체');
      },
    );
  });

  group('Robustness: PerformanceRepository Edge Cases', () {
    late MockUartApiService mockService;
    late PerformanceRepository repo;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      mockService = MockUartApiService();
      repo = PerformanceRepository(mockService);
      PerformanceRepository.clearCache();
    });

    test(
      'propagates error on cold start when backend fails instead of silent empty state',
      () async {
        when(
          mockService.getPerformances(
            stdate: anyNamed('stdate'),
            eddate: anyNamed('eddate'),
          ),
        ).thenThrow(Exception('Backend network down'));

        await expectLater(
          () => repo.getUpcomingPerformances(forceRefresh: true),
          throwsException,
        );
      },
    );

    test(
      'merges duplicate performances keeping KOPIS metadata and detailed venue',
      () async {
        const p1 = Performance(
          id: 'PF1',
          title: '울산 오페라 축제 [울산]',
          startDate: '2026.11.01',
          endDate: '2026.11.01',
          venue: '울산문화예술회관',
          posterUrl: 'https://kopis.or.kr/1.jpg',
          genre: '클래식',
          state: '공연예정',
          district: '남구',
        );
        const p2 = Performance(
          id: 'CRAWLED1',
          title: '울산 오페라 축제',
          startDate: '2026.11.01',
          endDate: '2026.11.01',
          venue: '울산문화예술회관 (대공연장)',
          posterUrl: '',
          genre: '',
          state: '공연예정',
          district: '남구',
        );

        when(
          mockService.getPerformances(
            stdate: anyNamed('stdate'),
            eddate: anyNamed('eddate'),
          ),
        ).thenAnswer((_) async => [p1, p2]);

        final results = await repo.getUpcomingPerformances(forceRefresh: true);
        expect(results.length, 1);
        expect(results.first.id, 'PF1');
        expect(results.first.title, '울산 오페라 축제 [울산]');
        expect(results.first.venue, '울산문화예술회관 (대공연장)');
      },
    );

    test(
      'normalizeVenueName, normalizeBookingUrl, and mapVenueToDistrict clean KOPIS anomalies',
      () {
        expect(normalizeVenueName('J아트홀 (J아트홀)'), 'J아트홀');
        expect(normalizeVenueName('아트홀 마당 (아트홀 마당)'), '아트홀 마당');
        expect(
          normalizeVenueName('울산중구문화의전당 (함월홀 (2층) )'),
          '울산중구문화의전당 (함월홀 (2층))',
        );
        expect(
          normalizeBookingUrl('http://www.ticketlink.co.kr/product/67098'),
          'https://www.ticketlink.co.kr/product/67098',
        );
        expect(
          normalizeBookingUrl(
            'http://ticket.interpark.com/Ticket/Goods/GoodsInfo.asp?GoodsCode=1',
          ),
          'https://ticket.interpark.com/Ticket/Goods/GoodsInfo.asp?GoodsCode=1',
        );
        expect(mapVenueToDistrict('레미어린이극장 [울산진장]'), '북구');
        expect(mapVenueToDistrict('KBS홀 [울산]'), '남구');
        expect(mapVenueToDistrict('모스트 아트홀(MOCT Art Hall)'), '남구');
        expect(mapVenueToDistrict('장생포문화창고'), '남구');
        expect(mapVenueToDistrict('로얄앵커 [울산]'), '중구');
        expect(mapVenueToDistrict('울산광역시학생교육문화회관'), '중구');
        expect(mapVenueToDistrict('온양문화복지센터'), '울주군');
        expect(mapVenueToDistrict('아트홀 마당'), '중구');
        expect(mapVenueToDistrict('토마토소극장'), '중구');
        expect(mapVenueToDistrict('J아트홀'), '중구');
      },
    );

    test(
      'synthesizePerformances keeps same-title shows at distinct venues separate',
      () async {
        const showA = Performance(
          id: 'PF305766',
          title: '백설공주 [울산]',
          startDate: '2027.01.02',
          endDate: '2027.01.03',
          venue: '울산문화예술회관 (소공연장)',
          posterUrl: 'https://kopis.or.kr/a.jpg',
          genre: '뮤지컬',
          state: '공연예정',
          district: '남구',
        );
        const showB = Performance(
          id: 'PF309367',
          title: '백설공주 [울산]',
          startDate: '2027.01.02',
          endDate: '2027.01.31',
          venue: '레미어린이극장 [울산진장]',
          posterUrl: 'https://kopis.or.kr/b.jpg',
          genre: '뮤지컬',
          state: '공연예정',
          district: '북구',
        );

        when(
          mockService.getPerformances(
            stdate: anyNamed('stdate'),
            eddate: anyNamed('eddate'),
          ),
        ).thenAnswer((_) async => [showA, showB]);

        final results = await repo.getUpcomingPerformances(forceRefresh: true);
        expect(results.length, 2);
        expect(results.map((e) => e.id).toSet(), {'PF305766', 'PF309367'});
      },
    );

    test('PerformanceDetail.fromJson prevents false free price fallback', () {
      expect(
        PerformanceDetail.fromJson({
          'id': 'PF99',
          'title': '임윤찬 리사이틀',
          'price': null,
        }).price,
        '공연장/기획사 문의',
      );
      expect(
        PerformanceDetail.fromJson({
          'id': 'PF99',
          'title': '임윤찬 리사이틀',
          'price': 'None',
        }).price,
        '공연장/기획사 문의',
      );
      expect(
        PerformanceDetail.fromJson({
          'id': 'PF99',
          'title': '울산시민 무료음악회',
          'price': '전석 무료',
        }).price,
        '전석 무료',
      );
      expect(
        PerformanceDetail.fromJson({
          'id': 'PF99',
          'title': '임윤찬 리사이틀',
          'price': 'R석 150,000원',
        }).price,
        'R석 150,000원',
      );
    });

    test(
      'PerformanceDetail.fromJson upgrades KOPIS poster & detailImages to HTTPS',
      () {
        final detail = PerformanceDetail.fromJson({
          'id': 'PF305766',
          'title': '백설공주 [울산]',
          'posterUrl': 'http://www.kopis.or.kr/upload/poster.jpg',
          'detailImages': ['http://www.kopis.or.kr/upload/detail.jpg', ''],
        });
        expect(detail.posterUrl, 'https://kopis.or.kr/upload/poster.jpg');
        expect(detail.detailImages, ['https://kopis.or.kr/upload/detail.jpg']);
      },
    );

    test(
      'getPerformanceDetail preserves backend Junggu deep link verbatim',
      () async {
        const jungguDoc = PerformanceDetail(
          id: 'PF307530',
          title: '아트 온 스크린, 백조의 호수 [울산] (영상화)',
          startDate: '2026.12.29',
          endDate: '2026.12.29',
          venue: '울산중구문화의전당 (함월홀 (2층))',
          cast: '',
          runtime: '2시간 12분',
          timeGuidance: '19:30',
          ageLimit: '8세 이상',
          price: '전석무료',
          posterUrl: 'https://kopis.or.kr/swan.jpg',
          genre: '무용(서양/한국무용)',
          state: '공연중',
          district: '중구',
          bookingLinks: [
            BookingLink(
              name: '울산중구문화의전당',
              url:
                  'https://artscenter.junggu.ulsan.kr/01_Menu/01_view.do?prcValue=P0001914&searchCat1=PFMANC',
            ),
          ],
          detailImages: [],
        );

        when(
          mockService.getPerformanceDetail('PF307530'),
        ).thenAnswer((_) async => jungguDoc);

        final result = await repo.getPerformanceDetail('PF307530');
        expect(result.bookingLinks.length, 1);
        expect(result.bookingLinks.first.name, '울산중구문화의전당');
        expect(
          result.bookingLinks.first.url,
          'https://artscenter.junggu.ulsan.kr/01_Menu/01_view.do?prcValue=P0001914&searchCat1=PFMANC',
        );
      },
    );

    test(
      'getPerformanceDetail adds Junggu official fallback only when backend links are empty',
      () async {
        const emptyPaidDoc = PerformanceDetail(
          id: 'PF_JUNGGU_PAID',
          title: '유료 연주회',
          startDate: '2027.01.10',
          endDate: '2027.01.10',
          venue: '중구문화의전당 함월홀',
          cast: '',
          runtime: '',
          timeGuidance: '',
          ageLimit: '전체 관람가',
          price: '전석 20,000원',
          posterUrl: '',
          genre: '클래식',
          state: '공연예정',
          district: '중구',
          bookingLinks: [],
          detailImages: [],
        );

        when(
          mockService.getPerformanceDetail('PF_JUNGGU_PAID'),
        ).thenAnswer((_) async => emptyPaidDoc);

        final result = await repo.getPerformanceDetail('PF_JUNGGU_PAID');
        expect(result.bookingLinks.length, 1);
        expect(result.bookingLinks.first.name, '중구문화의전당 공식 예매');
        expect(
          result.bookingLinks.first.url,
          'https://artscenter.junggu.ulsan.kr/01_Menu/01.do',
        );
      },
    );

    test(
      'getPerformanceDetail preserves Naver direct booking link order from backend',
      () async {
        const naverDoc = PerformanceDetail(
          id: 'PF_BEAUTY_BEAST',
          title: '가족뮤지컬 미녀와야수 [울산]',
          startDate: '2026.09.20',
          endDate: '2026.09.20',
          venue: '중구문화의전당 함월홀',
          cast: '',
          runtime: '60분',
          timeGuidance: '11:00, 14:00',
          ageLimit: '전체 관람가',
          price: '사전예약 9,900원',
          posterUrl: '',
          genre: '뮤지컬',
          state: '공연예정',
          district: '중구',
          bookingLinks: [
            BookingLink(
              name: '네이버N예약',
              url: 'https://booking.naver.com/booking/12/bizes/1698367',
            ),
            BookingLink(
              name: '중구문화의전당 공식 예매',
              url: 'https://artscenter.junggu.ulsan.kr/01_Menu/01.do',
            ),
          ],
          detailImages: [],
        );

        when(
          mockService.getPerformanceDetail('PF_BEAUTY_BEAST'),
        ).thenAnswer((_) async => naverDoc);

        final result = await repo.getPerformanceDetail('PF_BEAUTY_BEAST');
        expect(result.bookingLinks.first.name, '네이버N예약');
        expect(result.bookingLinks[1].name, '중구문화의전당 공식 예매');
      },
    );
  });

  group('Robustness: SearchViewModel Date Calculation', () {
    test('calculateEndDate returns 120 days from reference date', () {
      final vm = SearchViewModel();
      final decDate = DateTime(2026, 12, 29);
      expect(
        vm.calculateEndDate(decDate),
        DateTime(decDate.year, decDate.month, decDate.day + 120),
      );
    });

    test(
      'Cycle C: KST helpers, strict dates, URL safety, sentinel cleanup',
      () {
        // 15:00 UTC Dec 29 == 00:00 KST Dec 30
        expect(
          formatDateDot(kstNow(DateTime.utc(2026, 12, 29, 15, 0))),
          '2026.12.30',
        );
        expect(
          formatDateDot(kstNow(DateTime.utc(2026, 12, 31, 18, 0))),
          '2027.01.01',
        );
        expect(parseStrictDateDot('2026.02.31'), isNull);
        expect(parseStrictDateDot('2026-12-29'), DateTime(2026, 12, 29));
        expect(normalizeBookingUrl('javascript:alert(1)'), '');
        expect(
          normalizeBookingUrl('HTTP://WWW.KOPIS.OR.KR/pblprfr/PF1'),
          'https://www.kopis.or.kr/pblprfr/PF1',
        );
        expect(mapVenueToDistrict('강남구민회관'), '전체');
        expect(mapVenueToDistrict('강동구아트센터'), '전체');
        expect(mapVenueToDistrict('강북구문화회관'), '전체');

        final detail = PerformanceDetail.fromJson({
          'id': 'PF_CLEAN',
          'title': '정리 테스트',
          'ageLimit': 'None',
          'cast': 'null',
          'district': ' 남구 ',
          'detailImages': [
            null,
            'javascript:alert(1)',
            'http://www.kopis.or.kr/a.jpg',
          ],
          'bookingLinks': [
            {'name': '위험', 'url': 'javascript:alert(1)'},
            {
              'name': '정상',
              'url': 'https://booking.naver.com/booking/12/bizes/1/items/2',
            },
          ],
        });
        expect(detail.ageLimit, '공연장 문의');
        expect(detail.cast, '출연진 정보 없음');
        expect(detail.district, '남구');
        expect(detail.detailImages, ['https://kopis.or.kr/a.jpg']);
        expect(detail.bookingLinks.length, 1);
        expect(
          normalizeMediaUrl('http://www.kopis.or.kr:80/a.jpg'),
          'https://kopis.or.kr/a.jpg',
        );
        expect(
          normalizeBookingUrl('http://www.ticketlink.co.kr:80/product/1'),
          'https://www.ticketlink.co.kr/product/1',
        );
        expect(
          normalizeMediaUrl('http://www.kopis.or.kr:8080/a.jpg'),
          'https://kopis.or.kr/a.jpg',
        );
        expect(
          normalizeBookingUrl('http://evil.com@www.ticketlink.co.kr/product/1'),
          'https://www.ticketlink.co.kr/product/1',
        );
        expect(normalizeMediaUrl('http:///foo'), '');
        expect(
          Performance.fromJson({
            'id': '',
            'kopisId': 'PF_FALLBACK',
            'title': '백업 ID',
          }).id,
          'PF_FALLBACK',
        );
      },
    );
  });
}
