import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';
import 'package:riverpod/riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:u_art/data/models/performance.dart';
import 'package:u_art/data/repositories/performance_repository.dart';
import 'package:u_art/data/services/uart_api_service.dart';

import 'performance_repository_test.mocks.dart';

@GenerateMocks([UartApiService])
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PerformanceRepository', () {
    late MockUartApiService mockService;
    late PerformanceRepository repository;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      PerformanceRepository.clearCache();
      mockService = MockUartApiService();
      repository = PerformanceRepository(mockService);
    });

    test('getUpcomingPerformances returns sorted list', () async {
      final p1 = Performance(
        id: '1',
        title: 'A',
        startDate: '2026.12.31',
        endDate: '2026.12.31',
        venue: '울산문화예술회관',
        posterUrl: '',
        genre: 'G',
        state: '공연예정',
        district: '남구',
      );
      final p2 = Performance(
        id: '2',
        title: 'B',
        startDate: '2026.12.30',
        endDate: '2026.12.30',
        venue: '중구문화의전당',
        posterUrl: '',
        genre: 'G',
        state: '공연예정',
        district: '중구',
      );

      when(
        mockService.getPerformances(
          stdate: anyNamed('stdate'),
          eddate: anyNamed('eddate'),
        ),
      ).thenAnswer((_) async => [p1, p2]);

      final result = await repository.getUpcomingPerformances();

      expect(result.length, 2);
      expect(result.first.id, '2');
      expect(result.last.id, '1');
    });

    test('getPerformanceDetail calls service and preserves fields', () async {
      final detail = PerformanceDetail(
        id: '1',
        title: 'A',
        startDate: '2026.12.30',
        endDate: '2026.12.30',
        venue: 'V',
        cast: 'C',
        runtime: 'R',
        timeGuidance: 'T',
        ageLimit: 'A',
        price: 'P',
        posterUrl: 'P',
        genre: 'G',
        state: 'S',
        district: '전체',
        bookingLinks: [],
        detailImages: [],
      );

      when(
        mockService.getPerformanceDetail('1'),
      ).thenAnswer((_) async => detail);

      final result = await repository.getPerformanceDetail('1');
      expect(result, detail);
    });

    test(
      'getPerformanceDetail adds official UCAC fallback link when empty',
      () async {
        final detail = PerformanceDetail(
          id: 'PF_UCAC',
          title: '울산 공연',
          startDate: '2027.01.02',
          endDate: '2027.01.03',
          venue: '울산문화예술회관',
          cast: '출연진',
          runtime: '60분',
          timeGuidance: '14:00',
          ageLimit: '전체',
          price: '전석 20,000원',
          posterUrl: 'https://kopis.or.kr/poster.jpg',
          genre: '뮤지컬',
          state: '공연예정',
          district: '남구',
          bookingLinks: [],
          detailImages: [],
        );

        when(
          mockService.getPerformanceDetail('PF_UCAC'),
        ).thenAnswer((_) async => detail);

        final result = await repository.getPerformanceDetail('PF_UCAC');
        expect(result.bookingLinks.length, 1);
        expect(result.bookingLinks.first.name, '울산문화예술회관 공식 예매');
        expect(result.bookingLinks.first.url, 'https://ucac.ulsan.go.kr');
      },
    );

    test(
      'in-memory cache returns data without calling service again',
      () async {
        final p1 = Performance(
          id: '1',
          title: 'Cached Perf',
          startDate: '2026.12.30',
          endDate: '2026.12.30',
          venue: '울산문화예술회관',
          posterUrl: '',
          genre: '뮤지컬',
          state: '공연예정',
          district: '전체',
        );

        when(
          mockService.getPerformances(
            stdate: anyNamed('stdate'),
            eddate: anyNamed('eddate'),
          ),
        ).thenAnswer((_) async => [p1]);

        final res1 = await repository.getUpcomingPerformances();
        expect(res1.length, 1);
        verify(
          mockService.getPerformances(
            stdate: anyNamed('stdate'),
            eddate: anyNamed('eddate'),
          ),
        ).called(1);

        final res2 = await repository.getUpcomingPerformances();
        expect(res2.length, 1);
        verifyNever(
          mockService.getPerformances(
            stdate: anyNamed('stdate'),
            eddate: anyNamed('eddate'),
          ),
        );

        final res3 = await repository.getUpcomingPerformances(
          forceRefresh: true,
        );
        expect(res3.length, 1);
        verify(
          mockService.getPerformances(
            stdate: anyNamed('stdate'),
            eddate: anyNamed('eddate'),
          ),
        ).called(1);
      },
    );

    test(
      'does not wipe valid disk cache when background revalidation fails or returns empty',
      () async {
        final cachedPayload = jsonEncode([
          {
            'id': 'PF_DISK_01',
            'title': '디스크 캐시 공연',
            'startDate': '2027.01.02',
            'endDate': '2027.01.03',
            'venue': '울산문예회관',
            'posterUrl': 'http://www.kopis.or.kr/upload/p.jpg',
            'genre': '연극',
            'state': '공연중',
            'district': '남구',
          },
        ]);
        SharedPreferences.setMockInitialValues({
          'cached_upcoming_performances_v1': cachedPayload,
        });

        when(
          mockService.getPerformances(
            stdate: anyNamed('stdate'),
            eddate: anyNamed('eddate'),
          ),
        ).thenThrow(Exception('503 Service Unavailable'));

        final list = await repository.getUpcomingPerformances();
        expect(list.length, 1);
        expect(list.first.id, 'PF_DISK_01');
        expect(list.first.posterUrl, 'https://kopis.or.kr/upload/p.jpg');

        await Future<void>.delayed(Duration.zero);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('cached_upcoming_performances_v1'), isNotEmpty);

        // Even an empty 200 response must not overwrite existing cached items
        when(
          mockService.getPerformances(
            stdate: anyNamed('stdate'),
            eddate: anyNamed('eddate'),
          ),
        ).thenAnswer((_) async => []);
        await repository.getUpcomingPerformances(forceRefresh: true);

        final cachedAfterEmpty = await repository.getUpcomingPerformances();
        expect(cachedAfterEmpty.length, 1);
        expect(cachedAfterEmpty.first.id, 'PF_DISK_01');
      },
    );

    test(
      'cold-start backend failure throws instead of caching empty',
      () async {
        when(
          mockService.getPerformances(
            stdate: anyNamed('stdate'),
            eddate: anyNamed('eddate'),
          ),
        ).thenThrow(Exception('Backend down'));

        await expectLater(
          () => repository.getUpcomingPerformances(),
          throwsException,
        );

        when(
          mockService.getPerformanceDetail('PF_FAIL'),
        ).thenThrow(Exception('Backend down'));
        await expectLater(
          () => repository.getPerformanceDetail('PF_FAIL'),
          throwsException,
        );
      },
    );

    test(
      'smart synthesis merges KOPIS title/poster with crawled detailed venue',
      () async {
        final kopisItem = Performance(
          id: 'PF296392',
          title: '긴긴밤 [울산]',
          startDate: '2026.09.05',
          endDate: '2026.09.05',
          venue: '울산중구문화의전당',
          posterUrl: 'https://kopis.or.kr/poster.jpg',
          genre: '한국음악(국악)',
          state: '공연예정',
          district: '전체',
        );
        final crawledItem = Performance(
          id: 'junggu_8735792628459320356',
          title: '입과손스튜디오 <긴긴밤>',
          startDate: '2026.09.05',
          endDate: '2026.09.05',
          venue: '중구문화의전당 (함월홀(2층))',
          posterUrl: '',
          genre: '',
          state: '공연중',
          district: '전체',
        );

        when(
          mockService.getPerformances(
            stdate: anyNamed('stdate'),
            eddate: anyNamed('eddate'),
          ),
        ).thenAnswer((_) async => [kopisItem, crawledItem]);

        final results = await repository.getUpcomingPerformances(
          forceRefresh: true,
        );

        expect(results.length, 1);
        final merged = results.first;
        expect(merged.id, 'PF296392');
        expect(merged.title, '긴긴밤 [울산]');
        expect(merged.venue, '중구문화의전당 (함월홀(2층))');
        expect(merged.state, '공연예정');
        expect(merged.posterUrl, 'https://kopis.or.kr/poster.jpg');
      },
    );

    test(
      'getPerformanceDetail adds Junggu official info link for free shows',
      () async {
        final rawDetail = PerformanceDetail(
          id: 'PF296392',
          title: '긴긴밤 [울산]',
          startDate: '2026.09.05',
          endDate: '2026.09.05',
          venue: '울산중구문화의전당',
          cast: '입과손스튜디오',
          runtime: '70분',
          timeGuidance: '15:00',
          ageLimit: '만 7세 이상',
          price: '무료',
          posterUrl: 'https://kopis.or.kr/poster.jpg',
          genre: '국악',
          state: '공연예정',
          district: '전체',
          bookingLinks: [],
          detailImages: [],
        );

        when(
          mockService.getPerformanceDetail('PF296392'),
        ).thenAnswer((_) async => rawDetail);

        final enriched = await repository.getPerformanceDetail('PF296392');
        expect(enriched.price, '무료');
        expect(enriched.state, '공연예정');
        expect(enriched.bookingLinks, isNotEmpty);
        expect(enriched.bookingLinks.first.name, '중구문화의전당 공식 안내');
      },
    );

    test(
      'synthesizePerformances does not merge distinct performances with empty normalized titles',
      () {
        final p1 = Performance(
          id: 'PF_SYM_1',
          title: '!!!',
          startDate: '2026.10.10',
          endDate: '2026.10.10',
          venue: '울산문화예술회관',
          posterUrl: '',
          genre: '기타',
          state: '공연예정',
          district: '남구',
        );
        final p2 = Performance(
          id: 'CR_SYM_2',
          title: '울산 정기 공연',
          startDate: '2026.10.10',
          endDate: '2026.10.10',
          venue: '울산문화예술회관 (대공연장)',
          posterUrl: '',
          genre: '클래식',
          state: '공연예정',
          district: '남구',
        );

        final result = PerformanceRepository.synthesizePerformances([p1, p2]);
        expect(result.length, 2);
      },
    );

    test(
      'synthesizePerformances handles kopis item with empty poster and genre and venue without parentheses',
      () {
        final crawled = Performance(
          id: 'CR01',
          title: '테스트 오페라',
          startDate: '2026.10.10',
          endDate: '2026.10.10',
          venue: '울산문예회관 대공연장',
          posterUrl: 'https://crawled.com/poster.jpg',
          genre: '오페라',
          state: '공연중',
          district: '남구',
        );
        final kopis = Performance(
          id: 'PF9999',
          title: '테스트 오페라 [울산]',
          startDate: '2026.10.10',
          endDate: '2026.10.10',
          venue: '울산문예회관',
          posterUrl: '',
          genre: '',
          state: '공연중',
          district: '전체',
        );

        final result = PerformanceRepository.synthesizePerformances([
          crawled,
          kopis,
        ]);
        expect(result.length, 1);
        expect(result.first.id, 'PF9999');
        expect(result.first.posterUrl, 'https://crawled.com/poster.jpg');
        expect(result.first.genre, '오페라');
        expect(result.first.venue, '울산문예회관');
        expect(result.first.district, '남구');
      },
    );

    test('getPerformancesInRange calls backend with dot date range', () async {
      when(
        mockService.getPerformances(stdate: '2027.01.01', eddate: '2027.01.31'),
      ).thenAnswer(
        (_) async => [
          const Performance(
            id: 'PF_RANGE_01',
            title: '범위 공연',
            startDate: '2027.01.15',
            endDate: '2027.01.15',
            venue: '울산문화예술회관',
            posterUrl: '',
            genre: '무용',
            state: '공연예정',
            district: '남구',
          ),
        ],
      );

      final results = await repository.getPerformancesInRange(
        startDate: DateTime(2027, 1, 1),
        endDate: DateTime(2027, 1, 31),
      );
      expect(results.length, 1);
      expect(results.first.id, 'PF_RANGE_01');
    });

    test('providers construct default instances', () {
      final container = ProviderContainer();
      expect(container.read(uartApiServiceProvider), isA<UartApiService>());
      expect(
        container.read(performanceRepositoryProvider),
        isA<PerformanceRepository>(),
      );
    });
  });
}
