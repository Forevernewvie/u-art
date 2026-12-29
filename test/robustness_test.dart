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
      'getPerformanceDetail prioritizes Junggu official booking link as primary link',
      () async {
        const jungguDoc = PerformanceDetail(
          id: 'PF_JUNGGU_01',
          title: '중구 클래식 연주회',
          startDate: '2026.10.01',
          endDate: '2026.10.01',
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
          bookingLinks: [
            BookingLink(
              name: '인터파크 티켓 검색',
              url: 'https://tickets.interpark.com/search?keyword=test',
            ),
          ],
          detailImages: [],
        );

        when(
          mockService.getPerformanceDetail('PF_JUNGGU_01'),
        ).thenAnswer((_) async => jungguDoc);

        final result = await repo.getPerformanceDetail('PF_JUNGGU_01');
        expect(result.bookingLinks.first.name, '중구문화의전당 공식 예매');
        expect(
          result.bookingLinks.first.url,
          'https://artscenter.junggu.ulsan.kr/01_Menu/01.do',
        );
        expect(result.bookingLinks.length, 2);
      },
    );

    test(
      'Naver direct booking link is prioritized before Junggu official link',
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

    test(
      'strictly deduplicates duplicate URLs and sets official info label for free shows',
      () async {
        const doc = PerformanceDetail(
          id: 'PF_DUPLICATE_TEST',
          title: '무료 야외 영화 콘서트',
          startDate: '2026.09.25',
          endDate: '2026.09.25',
          venue: '중구문화의전당 달빛마루',
          cast: '',
          runtime: '',
          timeGuidance: '',
          ageLimit: '전체 관람가',
          price: '전석 무료',
          posterUrl: '',
          genre: '영화',
          state: '공연예정',
          district: '중구',
          bookingLinks: [
            BookingLink(
              name: '중구 홈',
              url: 'https://artscenter.junggu.ulsan.kr',
            ),
            BookingLink(
              name: '중구 홈 중복',
              url: 'https://artscenter.junggu.ulsan.kr/01_Menu/01.do',
            ),
            BookingLink(
              name: '인터파크 1',
              url: 'https://tickets.interpark.com/search?keyword=movie',
            ),
            BookingLink(
              name: '인터파크 1 중복',
              url: 'https://tickets.interpark.com/search?keyword=movie',
            ),
          ],
          detailImages: [],
        );

        when(
          mockService.getPerformanceDetail('PF_DUPLICATE_TEST'),
        ).thenAnswer((_) async => doc);

        final result = await repo.getPerformanceDetail('PF_DUPLICATE_TEST');
        expect(result.bookingLinks.first.name, '중구문화의전당 공식 안내');
        expect(result.bookingLinks.length, 2);
      },
    );
  });

  group('Robustness: SearchViewModel Date Calculation', () {
    test('calculateEndDate returns 120 days from reference date', () {
      final vm = SearchViewModel();
      final decDate = DateTime(2026, 12, 29);
      expect(
        vm.calculateEndDate(decDate),
        decDate.add(const Duration(days: 120)),
      );
    });
  });
}
