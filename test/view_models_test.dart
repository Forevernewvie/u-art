import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';
import 'package:riverpod/riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:u_art/data/models/performance.dart';
import 'package:u_art/data/repositories/bookmark_repository.dart';
import 'package:u_art/data/repositories/performance_repository.dart';
import 'package:u_art/data/services/notification_service.dart';
import 'package:u_art/data/services/uart_api_service.dart';
import 'package:u_art/ui/features/bookmark/view_models/bookmark_list_view_model.dart';
import 'package:u_art/ui/features/bookmark/view_models/bookmark_view_model.dart';
import 'package:u_art/ui/features/detail/view_models/detail_view_model.dart';
import 'package:u_art/ui/features/home/view_models/home_view_model.dart';
import 'package:u_art/ui/features/search/view_models/search_view_model.dart';

import 'view_models_test.mocks.dart';

class MockNotificationService extends NotificationService {
  int scheduleD1Count = 0;
  int cancelCount = 0;

  @override
  Future<void> initialize({
    bool requestPermissions = true,
    void Function(String performanceId)? onNotificationTap,
  }) async {}

  @override
  Future<void> cancelNotification(String id) async {
    cancelCount++;
  }

  @override
  Future<void> scheduleD1Notification(
    PerformanceDetail detail, {
    bool requestPermissions = true,
  }) async {
    scheduleD1Count++;
  }
}

@GenerateMocks([UartApiService])
void main() {
  group('ViewModels', () {
    late MockUartApiService mockService;
    late MockNotificationService mockNotiService;
    late ProviderContainer container;
    late SharedPreferences prefs;
    late BookmarkRepository bookmarkRepo;

    setUp(() async {
      mockService = MockUartApiService();
      mockNotiService = MockNotificationService();
      SharedPreferences.setMockInitialValues({
        'bookmarked_performances': ['1'],
      });
      prefs = await SharedPreferences.getInstance();
      bookmarkRepo = BookmarkRepository(prefs);

      container = ProviderContainer(
        overrides: [
          uartApiServiceProvider.overrideWithValue(mockService),
          bookmarkRepositoryProvider.overrideWithValue(bookmarkRepo),
          notificationServiceProvider.overrideWithValue(mockNotiService),
        ],
      );
    });

    test('HomeViewModel fetches performances', () async {
      when(
        mockService.getPerformances(
          stdate: anyNamed('stdate'),
          eddate: anyNamed('eddate'),
          venue: anyNamed('venue'),
          genre: anyNamed('genre'),
        ),
      ).thenAnswer((_) async => []);

      final state = await container.read(homeViewModelProvider.future);
      expect(state, isEmpty);

      await container.read(homeViewModelProvider.notifier).refresh();
      final refreshedState = await container.read(homeViewModelProvider.future);
      expect(refreshedState, isEmpty);
    });

    test('BookmarkNotifier toggles bookmark and schedules only D-1', () async {
      final notifier = container.read(bookmarkProvider.notifier);
      expect(container.read(bookmarkProvider), ['1']);

      final detail2 = PerformanceDetail(
        id: '2',
        title: 'T2',
        startDate: '2099.01.01',
        endDate: '2099.12.31',
        venue: 'V',
        cast: 'C',
        runtime: 'R',
        timeGuidance: 'TG',
        ageLimit: 'A',
        price: 'P',
        posterUrl: 'P',
        genre: 'G',
        state: '공연예정',
        district: '전체',
        bookingLinks: [],
        detailImages: [],
      );
      when(
        mockService.getPerformanceDetail('2'),
      ).thenAnswer((_) async => detail2);

      await notifier.toggleBookmark('2');
      expect(container.read(bookmarkProvider), ['1', '2']);
      expect(mockNotiService.scheduleD1Count, 1);

      await notifier.toggleBookmark('1');
      expect(container.read(bookmarkProvider), ['2']);
      expect(mockNotiService.cancelCount, 1);
    });

    test(
      'BookmarkListViewModel removes expired bookmark using original bookmark key',
      () async {
        // Simulates bookmarking an alias key whose canonical detail.id differs
        final expiredDetail = PerformanceDetail(
          id: 'canonical_999',
          title: 'T',
          startDate: '2020.01.01',
          endDate: '2020.01.01',
          venue: 'V',
          cast: 'C',
          runtime: 'R',
          timeGuidance: 'TG',
          ageLimit: 'A',
          price: 'P',
          posterUrl: 'P',
          genre: 'G',
          state: '공연완료',
          district: '전체',
          bookingLinks: [],
          detailImages: [],
          aliases: ['1'],
        );
        when(
          mockService.getPerformancesByIds(['1']),
        ).thenAnswer((_) async => [expiredDetail]);

        final state = await container.read(
          bookmarkListViewModelProvider.future,
        );
        expect(state, isEmpty);
        expect(
          container.read(bookmarkListViewModelProvider.notifier).unavailableIds,
          isEmpty,
        );

        await Future.delayed(Duration.zero);
        expect(container.read(bookmarkProvider), isEmpty);
        expect(bookmarkRepo.getBookmarks(), isEmpty);
      },
    );

    test(
      'BookmarkListViewModel keeps bookmarks with empty, malformed, or hyphenated future endDate',
      () async {
        final emptyEnd = PerformanceDetail(
          id: '1',
          title: '빈 종료일 공연',
          startDate: '2099.01.01',
          endDate: '',
          venue: 'V',
          cast: 'C',
          runtime: 'R',
          timeGuidance: 'TG',
          ageLimit: 'A',
          price: 'P',
          posterUrl: 'P',
          genre: 'G',
          state: '공연예정',
          district: '전체',
          bookingLinks: [],
          detailImages: [],
        );
        final hyphenFuture = PerformanceDetail(
          id: '2',
          title: '하이픈 미래 공연',
          startDate: '2099-05-01',
          endDate: '2099-05-02',
          venue: 'V',
          cast: 'C',
          runtime: 'R',
          timeGuidance: 'TG',
          ageLimit: 'A',
          price: 'P',
          posterUrl: 'P',
          genre: 'G',
          state: '공연예정',
          district: '전체',
          bookingLinks: [],
          detailImages: [],
        );

        when(
          mockService.getPerformancesByIds(any),
        ).thenAnswer((_) async => [emptyEnd, hyphenFuture]);
        when(
          mockService.getPerformanceDetail('2'),
        ).thenAnswer((_) async => hyphenFuture);
        await container.read(bookmarkProvider.notifier).toggleBookmark('2');

        final state = await container.read(
          bookmarkListViewModelProvider.future,
        );
        expect(state.length, 2);

        await Future.delayed(Duration.zero);
        expect(container.read(bookmarkProvider), ['1', '2']);
      },
    );

    test(
      'BookmarkListViewModel returns valid details and tracks missing IDs for cleanup',
      () async {
        final validDetail = PerformanceDetail(
          id: '2',
          title: 'T',
          startDate: '2099.01.01',
          endDate: '2099.01.01',
          venue: 'V',
          cast: 'C',
          runtime: 'R',
          timeGuidance: 'TG',
          ageLimit: 'A',
          price: 'P',
          posterUrl: 'P',
          genre: 'G',
          state: '공연예정',
          district: '전체',
          bookingLinks: [],
          detailImages: [],
        );
        when(
          mockService.getPerformanceDetail('2'),
        ).thenAnswer((_) async => validDetail);
        await container.read(bookmarkProvider.notifier).toggleBookmark('2');

        when(
          mockService.getPerformancesByIds(['1', '2']),
        ).thenAnswer((_) async => [validDetail]);

        final state = await container.read(
          bookmarkListViewModelProvider.future,
        );
        expect(state.length, 1);
        expect(state.first.id, '2');

        final notifier = container.read(bookmarkListViewModelProvider.notifier);
        expect(notifier.unavailableIds, ['1']);

        when(
          mockService.getPerformancesByIds(['2']),
        ).thenAnswer((_) async => [validDetail]);
        await notifier.removeUnavailableBookmarks();
        expect(container.read(bookmarkProvider), ['2']);
        expect(notifier.unavailableIds, isEmpty);
      },
    );

    test(
      'BookmarkListViewModel deduplicates alias bookmarks and propagates batch errors',
      () async {
        await bookmarkRepo.toggleBookmark('PF1');
        container.invalidate(bookmarkProvider);
        expect(container.read(bookmarkProvider), ['1', 'PF1']);

        final canonical = PerformanceDetail(
          id: 'PF1',
          title: '통합 공연',
          startDate: '2099.05.01',
          endDate: '2099.05.02',
          venue: 'V',
          cast: 'C',
          runtime: 'R',
          timeGuidance: 'TG',
          ageLimit: 'A',
          price: 'P',
          posterUrl: 'P',
          genre: 'G',
          state: '공연예정',
          district: '전체',
          bookingLinks: [],
          detailImages: [],
          aliases: ['1'],
        );
        when(
          mockService.getPerformancesByIds(['1', 'PF1']),
        ).thenAnswer((_) async => [canonical]);

        final state = await container.read(
          bookmarkListViewModelProvider.future,
        );
        expect(state.length, 1);
        expect(state.first.id, 'PF1');

        when(
          mockService.getPerformancesByIds(['1', 'PF1']),
        ).thenThrow(Exception('network down'));
        final errorContainer = ProviderContainer(
          retry: (_, _) => null,
          overrides: [
            uartApiServiceProvider.overrideWithValue(mockService),
            bookmarkRepositoryProvider.overrideWithValue(bookmarkRepo),
            notificationServiceProvider.overrideWithValue(mockNotiService),
          ],
        );
        addTearDown(errorContainer.dispose);
        final sub = errorContainer.listen(
          bookmarkListViewModelProvider,
          (_, _) {},
        );
        addTearDown(sub.close);
        await expectLater(
          errorContainer.read(bookmarkListViewModelProvider.future),
          throwsException,
        );
      },
    );

    test(
      'SearchViewModel searches with query, venue name, and genre',
      () async {
        final p1 = Performance(
          id: '1',
          title: 'Test Musical',
          startDate: '2023.01.01',
          endDate: '2023.01.01',
          venue: '울산문화예술회관',
          posterUrl: '',
          genre: '뮤지컬',
          state: 'S',
          district: '전체',
        );
        final p2 = Performance(
          id: '2',
          title: 'Test Play',
          startDate: '2023.01.02',
          endDate: '2023.01.02',
          venue: '중구문화의전당',
          posterUrl: '',
          genre: '연극',
          state: 'S',
          district: '중구',
        );

        when(
          mockService.getPerformances(
            stdate: anyNamed('stdate'),
            eddate: anyNamed('eddate'),
          ),
        ).thenAnswer((_) async => [p1, p2]);

        await container.read(searchViewModelProvider.future);
        final notifier = container.read(searchViewModelProvider.notifier);

        await notifier.search('Musical', '전체');
        var state = container.read(searchViewModelProvider).value!;
        expect(state.length, 1);
        expect(state.first.id, '1');

        await notifier.search('중구', '전체');
        state = container.read(searchViewModelProvider).value!;
        expect(state.length, 1);
        expect(state.first.id, '2');

        await notifier.search('', '연극');
        state = container.read(searchViewModelProvider).value!;
        expect(state.length, 1);
        expect(state.first.id, '2');

        await notifier.search('', '전체', district: '중구');
        state = container.read(searchViewModelProvider).value!;
        expect(state.length, 1);
        expect(state.first.id, '2');

        // Refresh preserves active district filter
        await notifier.refresh();
        state = container.read(searchViewModelProvider).value!;
        expect(state.length, 1);
        expect(state.first.id, '2');

        await notifier.search('', '전체', district: '전체');
        state = container.read(searchViewModelProvider).value!;
        expect(state.length, 2);
      },
    );

    test('SearchViewModel calculates 120-day range and genre mapping', () {
      final notifier = container.read(searchViewModelProvider.notifier);

      expect(
        notifier.calculateEndDate(DateTime(2026, 12, 29)),
        DateTime(2026, 12, 29).add(const Duration(days: 120)),
      );

      expect(matchesGenreFilter('서양음악(클래식)', '클래식'), isTrue);
      expect(matchesGenreFilter('클래식', '클래식'), isTrue);
      expect(matchesGenreFilter('오페라', '클래식'), isTrue);
      expect(matchesGenreFilter('한국음악(국악)', '국악'), isTrue);
      expect(matchesGenreFilter('무용(서양/한국무용)', '무용'), isTrue);
      expect(matchesGenreFilter('발레', '무용'), isTrue);
      expect(matchesGenreFilter('대중무용', '무용'), isTrue);
      expect(matchesGenreFilter('서커스/마술', '서커스/마술'), isTrue);
      expect(matchesGenreFilter('서커스/마술', '기타'), isFalse);
      expect(matchesGenreFilter('기타공연', '기타'), isTrue);
    });

    test('DetailViewModel fetches single detail', () async {
      final detail = PerformanceDetail(
        id: '1',
        title: 'T',
        startDate: 'S',
        endDate: 'E',
        venue: 'V',
        cast: 'C',
        runtime: 'R',
        timeGuidance: 'TG',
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

      final state = await container.read(detailViewModelProvider('1').future);
      expect(state.id, '1');
    });
  });
}
