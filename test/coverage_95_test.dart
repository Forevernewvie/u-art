import 'dart:async';
import 'dart:convert';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:u_art/data/models/performance.dart';
import 'package:u_art/data/repositories/bookmark_repository.dart';
import 'package:u_art/data/repositories/performance_repository.dart';
import 'package:u_art/data/services/notification_service.dart';
import 'package:u_art/main.dart';
import 'package:u_art/router.dart';
import 'package:u_art/ui/features/bookmark/view_models/bookmark_list_view_model.dart';
import 'package:u_art/ui/features/bookmark/view_models/bookmark_view_model.dart';
import 'package:u_art/ui/features/bookmark/views/bookmark_screen.dart';
import 'package:u_art/ui/features/detail/view_models/detail_view_model.dart';
import 'package:u_art/ui/features/detail/views/detail_screen.dart';
import 'package:u_art/ui/features/home/view_models/home_view_model.dart';
import 'package:u_art/ui/features/home/views/home_screen.dart';
import 'package:u_art/ui/features/search/view_models/search_view_model.dart';
import 'package:u_art/ui/features/search/views/search_screen.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import 'view_models_test.mocks.dart';

class _RecordingNotificationService extends NotificationService {
  final bool denied;
  final String? initialPayload;
  void Function(String performanceId)? tapHandler;
  List<PerformanceDetail> syncedDetails = const [];
  bool initializedSilent = false;

  _RecordingNotificationService({this.denied = false, this.initialPayload});

  @override
  bool get lastPermissionDenied => denied;

  @override
  Future<void> initialize({
    bool requestPermissions = true,
    void Function(String performanceId)? onNotificationTap,
  }) async {
    initializedSilent = !requestPermissions;
    tapHandler = onNotificationTap;
  }

  @override
  Future<String?> getInitialNotificationPayload() async => initialPayload;

  @override
  Future<void> syncBookmarkedNotifications(
    List<PerformanceDetail> details,
  ) async {
    syncedDetails = details;
  }

  @override
  Future<void> scheduleD1Notification(
    PerformanceDetail detail, {
    bool requestPermissions = true,
  }) async {}

  @override
  Future<void> cancelNotification(String id) async {}
}

class _ConfigurableUrlLauncher extends Fake
    with MockPlatformInterfaceMixin
    implements UrlLauncherPlatform {
  bool returnValue = true;
  bool shouldThrow = false;

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    if (shouldThrow) throw PlatformException(code: 'ERR', message: 'boom');
    return returnValue;
  }
}

class _UnavailableBookmarkListVM extends BookmarkListViewModel {
  final List<PerformanceDetail> items;
  final List<String> missing;
  final bool failOnBuild;
  int cleanupCalls = 0;

  _UnavailableBookmarkListVM(
    this.items, {
    this.missing = const [],
    this.failOnBuild = false,
  });

  @override
  List<String> get unavailableIds => missing;

  @override
  Future<List<PerformanceDetail>> build() async {
    if (failOnBuild) throw Exception('bookmark fetch failed');
    return items;
  }

  @override
  Future<void> removeUnavailableBookmarks() async {
    cleanupCalls++;
  }
}

class _FailingRefreshHomeVM extends HomeViewModel {
  final List<Performance> items;
  _FailingRefreshHomeVM(this.items);

  @override
  Future<List<Performance>> build() async => items;

  @override
  Future<String?> refresh() async => '홈 새로고침 실패';
}

class _FailingRefreshSearchVM extends SearchViewModel {
  final List<Performance> items;
  int searchCalls = 0;
  String? lastQuery;
  String? lastDistrict;

  _FailingRefreshSearchVM(this.items);

  @override
  Future<List<Performance>> build() async => items;

  @override
  Future<void> search(
    String query,
    String genre, {
    String district = '전체',
  }) async {
    searchCalls++;
    lastQuery = query;
    lastDistrict = district;
  }

  @override
  Future<String?> refresh() async => '검색 새로고침 실패';
}

class _StaticDetailVM extends DetailViewModel {
  final PerformanceDetail detail;
  _StaticDetailVM(this.detail);

  @override
  Future<PerformanceDetail> build(String id) async => detail;
}

class _FailingDetailVM extends DetailViewModel {
  @override
  Future<PerformanceDetail> build(String id) async =>
      throw Exception('detail failed');
}

class _ToggleableBookmarkNotifier extends BookmarkNotifier {
  final List<String> initial;
  _ToggleableBookmarkNotifier(this.initial);

  @override
  List<String> build() => initial;

  @override
  Future<void> toggleBookmark(String id) async {
    state = state.contains(id) ? ([...state]..remove(id)) : [...state, id];
  }
}

PerformanceDetail _makeDetail({
  String id = 'PF1',
  String title = '테스트 공연',
  String startDate = '2099.05.01',
  String endDate = '2099.05.02',
  String venue = '울산문화예술회관',
  List<BookingLink> bookingLinks = const [],
  List<String> detailImages = const [],
  List<String> aliases = const [],
}) {
  return PerformanceDetail(
    id: id,
    title: title,
    startDate: startDate,
    endDate: endDate,
    venue: venue,
    cast: '출연자',
    runtime: '90분',
    timeGuidance: '19:00',
    ageLimit: '전체',
    price: '전석 무료',
    posterUrl: 'https://kopis.or.kr/p.jpg',
    genre: '클래식',
    state: '공연예정',
    district: '남구',
    bookingLinks: bookingLinks,
    detailImages: detailImages,
    aliases: aliases,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('add_2_calendar'), null);
  });

  group('Model & Repository edge coverage', () {
    test(
      'normalizeMediaUrl/BookingUrl handle HTTP allowlist ports and updatedAt',
      () {
        expect(
          normalizeMediaUrl('http://ticket.interpark.com:80/poster.jpg'),
          'https://ticket.interpark.com/poster.jpg',
        );
        expect(
          normalizeBookingUrl('http://ucac.ulsan.go.kr:8080/page'),
          'https://ucac.ulsan.go.kr:8080/page',
        );
        final perf = Performance.fromJson({
          'id': 'PF_UP',
          'title': '업데이트 공연',
          'startDate': '2027-01-01',
          'endDate': '2027-01-02',
          'venue': '울산문화예술회관',
          'posterUrl': 'http://www.kopis.or.kr/p.jpg',
          'genre': '클래식',
          'state': '공연예정',
          'updatedAt': '2026-12-30T00:00:00Z',
        });
        expect(perf.updatedAt, '2026-12-30T00:00:00Z');
        expect(perf.toJson()['updatedAt'], '2026-12-30T00:00:00Z');
      },
    );

    test(
      'PerformanceRepository covers fresh/corrupt/invalid disk cache',
      () async {
        PerformanceRepository.clearCache();
        final mockService = MockUartApiService();
        final repo = PerformanceRepository(mockService);
        final todayStr = formatDateDot(kstNow());

        SharedPreferences.setMockInitialValues({
          'cached_upcoming_performances_v1': jsonEncode({
            'cachedDate': todayStr,
            'savedAt': DateTime.now().toUtc().toIso8601String(),
            'items': [
              {
                'id': 'PF_FRESH',
                'title': '신선 캐시',
                'startDate': '2099.01.01',
                'endDate': '2099.01.02',
                'venue': '울주문화예술회관',
                'posterUrl': '',
                'genre': '국악',
                'state': '공연예정',
                'district': '울주군',
              },
            ],
          }),
        });
        final fresh = await repo.getUpcomingPerformances();
        expect(fresh.single.id, 'PF_FRESH');
        verifyNever(
          mockService.getPerformances(
            stdate: anyNamed('stdate'),
            eddate: anyNamed('eddate'),
          ),
        );

        // Corrupt JSON is evicted and falls back to API
        PerformanceRepository.clearCache();
        SharedPreferences.setMockInitialValues({
          'cached_upcoming_performances_v1': '{broken json',
        });
        when(
          mockService.getPerformances(
            stdate: anyNamed('stdate'),
            eddate: anyNamed('eddate'),
          ),
        ).thenAnswer((_) async => []);
        expect(await repo.getUpcomingPerformances(), isEmpty);

        // Non-map/non-list JSON is evicted cleanly
        PerformanceRepository.clearCache();
        SharedPreferences.setMockInitialValues({
          'cached_upcoming_performances_v1': jsonEncode('unexpected string'),
        });
        expect(await repo.getUpcomingPerformances(), isEmpty);
      },
    );

    test(
      'canonicalVenue, subhall/part separation, and batch official fallback',
      () async {
        expect(PerformanceRepository.canonicalVenue('북구문화예술회관'), '북구문화예술회관');
        expect(PerformanceRepository.canonicalVenue('울주문화예술회관'), '울주문화예술회관');
        expect(PerformanceRepository.canonicalVenue('동구문화예술회관'), '동구문화예술회관');
        expect(PerformanceRepository.canonicalVenue('태화강국가정원'), '태화강');
        expect(PerformanceRepository.canonicalVenue('꽃바위문화관'), '꽃바위문화관');
        expect(PerformanceRepository.canonicalVenue('서울주문화센터'), '서울주문화센터');
        expect(PerformanceRepository.canonicalVenue('현대예술관'), '현대예술관');
        expect(PerformanceRepository.canonicalVenue('HD아트센터'), '현대예술관');

        final separated = PerformanceRepository.synthesizePerformances([
          const Performance(
            id: 'PF1',
            title: '갈라 콘서트 [오전]',
            startDate: '2099.03.01',
            endDate: '2099.03.01',
            venue: '울산문화예술회관 대공연장',
            posterUrl: '',
            genre: '클래식',
            state: '공연예정',
            district: '남구',
          ),
          const Performance(
            id: 'CR1',
            title: '갈라 콘서트 [오후]',
            startDate: '2099.03.01',
            endDate: '2099.03.01',
            venue: '울산문화예술회관 대공연장',
            posterUrl: '',
            genre: '클래식',
            state: '공연예정',
            district: '남구',
          ),
          const Performance(
            id: 'CR2',
            title: '갈라 콘서트',
            startDate: '2099.03.01',
            endDate: '2099.03.01',
            venue: '울산문화예술회관 소공연장',
            posterUrl: '',
            genre: '클래식',
            state: '공연예정',
            district: '남구',
          ),
        ]);
        expect(separated.length, 3);

        final mockService = MockUartApiService();
        final repo = PerformanceRepository(mockService);
        expect(await repo.getPerformancesByIds([]), isEmpty);
        when(
          mockService.getPerformancesByIds(['PF_EMPTY_LINK']),
        ).thenAnswer((_) async => [_makeDetail(id: 'PF_EMPTY_LINK')]);
        final details = await repo.getPerformancesByIds(['PF_EMPTY_LINK']);
        expect(
          details.single.bookingLinks.single.url,
          'https://ucac.ulsan.go.kr',
        );
      },
    );

    test(
      'BookmarkListViewModel handles empty list and null startDates',
      () async {
        SharedPreferences.setMockInitialValues({
          'bookmarked_performances': <String>[],
        });
        final prefs = await SharedPreferences.getInstance();
        final mockService = MockUartApiService();
        final container = ProviderContainer(
          overrides: [
            bookmarkRepositoryProvider.overrideWithValue(
              BookmarkRepository(prefs),
            ),
            uartApiServiceProvider.overrideWithValue(mockService),
          ],
        );
        addTearDown(container.dispose);
        expect(
          await container.read(bookmarkListViewModelProvider.future),
          isEmpty,
        );

        await prefs.setStringList('bookmarked_performances', ['A', 'B']);
        when(mockService.getPerformancesByIds(['A', 'B'])).thenAnswer(
          (_) async => [
            _makeDetail(id: 'A', startDate: 'invalid', endDate: ''),
            _makeDetail(
              id: 'B',
              startDate: '2099.01.01',
              endDate: '2099.01.02',
            ),
          ],
        );
        final sortedContainer = ProviderContainer(
          overrides: [
            bookmarkRepositoryProvider.overrideWithValue(
              BookmarkRepository(prefs),
            ),
            uartApiServiceProvider.overrideWithValue(mockService),
          ],
        );
        addTearDown(sortedContainer.dispose);
        final res = await sortedContainer.read(
          bookmarkListViewModelProvider.future,
        );
        expect(res.map((e) => e.id).toList(), ['B', 'A']);
      },
    );

    test(
      'SearchViewModel covers in-flight search, error state, and custom genre',
      () async {
        expect(matchesGenreFilter('인형극', '인형'), isTrue);

        final mockService = MockUartApiService();
        final completer = Completer<List<Performance>>();
        when(
          mockService.getPerformances(
            stdate: anyNamed('stdate'),
            eddate: anyNamed('eddate'),
          ),
        ).thenAnswer((_) => completer.future);

        final container = ProviderContainer(
          retry: (_, _) => null,
          overrides: [
            performanceRepositoryProvider.overrideWithValue(
              PerformanceRepository(mockService),
            ),
          ],
        );
        addTearDown(container.dispose);
        final sub = container.listen(searchViewModelProvider, (_, _) {});
        addTearDown(sub.close);

        final notifier = container.read(searchViewModelProvider.notifier);
        final searchFuture = notifier.search('가을', '전체');
        completer.complete([
          const Performance(
            id: 'PF_AUTUMN',
            title: '가을 음악회',
            startDate: '2099.10.01',
            endDate: '2099.10.02',
            venue: '울산문화예술회관',
            posterUrl: '',
            genre: '클래식',
            state: '공연예정',
            district: '남구',
          ),
        ]);
        await searchFuture;
        expect(
          container.read(searchViewModelProvider).value?.single.id,
          'PF_AUTUMN',
        );

        // Error branch on refresh
        when(
          mockService.getPerformances(
            stdate: anyNamed('stdate'),
            eddate: anyNamed('eddate'),
          ),
        ).thenThrow(Exception('down'));
        final errMsg = await notifier.refresh();
        expect(errMsg, isNotNull);

        // Search failing before initial load
        final failCompleter = Completer<List<Performance>>();
        final failMock = MockUartApiService();
        when(
          failMock.getPerformances(
            stdate: anyNamed('stdate'),
            eddate: anyNamed('eddate'),
          ),
        ).thenAnswer((_) => failCompleter.future);
        final failContainer = ProviderContainer(
          retry: (_, _) => null,
          overrides: [
            performanceRepositoryProvider.overrideWithValue(
              PerformanceRepository(failMock),
            ),
          ],
        );
        addTearDown(failContainer.dispose);
        final failSub = failContainer.listen(
          searchViewModelProvider,
          (_, _) {},
        );
        addTearDown(failSub.close);
        final failFuture = failContainer
            .read(searchViewModelProvider.notifier)
            .search('x', '전체');
        failCompleter.completeError(Exception('boom'));
        await failFuture;
        expect(failContainer.read(searchViewModelProvider).hasError, isTrue);
      },
    );
  });

  group('UArtApp & Router coverage', () {
    testWidgets('UArtApp bootstraps notifications, handles cold-start & tap', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'bookmarked_performances': ['PF_INIT'],
      });
      final prefs = await SharedPreferences.getInstance();
      final mockService = MockUartApiService();
      final detail = _makeDetail(id: 'PF_INIT', title: '초기 공연');
      when(
        mockService.getPerformancesByIds(['PF_INIT']),
      ).thenAnswer((_) async => [detail]);
      when(
        mockService.getPerformances(
          stdate: anyNamed('stdate'),
          eddate: anyNamed('eddate'),
        ),
      ).thenAnswer((_) async => []);
      when(
        mockService.getPerformanceDetail('PF_INIT'),
      ).thenAnswer((_) async => detail);

      final fakeNoti = _RecordingNotificationService(initialPayload: 'PF_INIT');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            bookmarkRepositoryProvider.overrideWithValue(
              BookmarkRepository(prefs),
            ),
            notificationServiceProvider.overrideWithValue(fakeNoti),
            performanceRepositoryProvider.overrideWithValue(
              PerformanceRepository(mockService),
            ),
            detailViewModelProvider(
              'PF_INIT',
            ).overrideWith(() => _StaticDetailVM(detail)),
            detailViewModelProvider('PF_TAP').overrideWith(
              () => _StaticDetailVM(_makeDetail(id: 'PF_TAP', title: '탭 공연')),
            ),
            homeViewModelProvider.overrideWith(
              () => _FailingRefreshHomeVM(const []),
            ),
          ],
          child: const UArtApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(fakeNoti.initializedSilent, isTrue);
      expect(fakeNoti.syncedDetails.single.id, 'PF_INIT');
      expect(find.text('초기 공연'), findsWidgets);

      fakeNoti.tapHandler?.call('PF_TAP');
      await tester.pumpAndSettle();
      expect(find.text('탭 공연'), findsWidgets);

      // Unknown route errorBuilder and home redirect
      appRouter.go('/does-not-exist');
      await tester.pumpAndSettle();
      expect(find.text('요청한 페이지를 찾을 수 없습니다.'), findsOneWidget);
      await tester.tap(find.text('홈으로 이동'));
      await tester.pumpAndSettle();
      expect(find.text('U-Art'), findsOneWidget);
    });
  });

  group('Screens edge coverage', () {
    testWidgets(
      'BookmarkScreen shows cleanup banner and handles refresh error',
      (tester) async {
        final vm = _UnavailableBookmarkListVM(
          [_makeDetail(id: 'PF_OK', title: '유효 공연')],
          missing: const ['MISSING_1'],
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [bookmarkListViewModelProvider.overrideWith(() => vm)],
            child: const MaterialApp(home: BookmarkScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('찾을 수 없는 공연 1건이 있습니다.'), findsOneWidget);
        await tester.tap(find.text('정리하기'));
        await tester.pump();
        expect(vm.cleanupCalls, 1);

        // Error state renders refresh action
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey('bm_err'),
            retry: (_, _) => null,
            overrides: [
              bookmarkListViewModelProvider.overrideWith(
                () => _UnavailableBookmarkListVM(const [], failOnBuild: true),
              ),
            ],
            child: const MaterialApp(home: BookmarkScreen()),
          ),
        );
        await tester.pumpAndSettle();
        await tester.fling(
          find.text('찜 목록을 불러오는 중 오류가 발생했습니다.'),
          const Offset(0, 300),
          1000,
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('새로고침하지 못했습니다'), findsOneWidget);
      },
    );

    testWidgets(
      'HomeScreen toggles pause/play, shows sync date and refresh error',
      (tester) async {
        final items = [
          const Performance(
            id: 'P1',
            title: '공연 1',
            startDate: '2099.01.01',
            endDate: '2099.01.02',
            venue: '울산문화예술회관',
            posterUrl: '',
            genre: '클래식',
            state: '공연예정',
            district: '남구',
            updatedAt: '2026-12-30T00:00:00Z',
          ),
          const Performance(
            id: 'P2',
            title: '공연 2',
            startDate: '2099.01.03',
            endDate: '2099.01.04',
            venue: '울산문화예술회관',
            posterUrl: '',
            genre: '뮤지컬',
            state: '공연예정',
            district: '남구',
          ),
        ];
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              homeViewModelProvider.overrideWith(
                () => _FailingRefreshHomeVM(items),
              ),
            ],
            child: const MaterialApp(home: HomeScreen()),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.byTooltip('자동 슬라이드 일시정지'), findsOneWidget);
        await tester.tap(find.byTooltip('자동 슬라이드 일시정지'));
        await tester.pump();
        expect(find.byTooltip('자동 슬라이드 재생'), findsOneWidget);

        await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
        await tester.pumpAndSettle();
        expect(find.textContaining('최종 동기화 : 2026.12.30'), findsOneWidget);

        await tester.drag(find.byType(CustomScrollView), const Offset(0, 900));
        await tester.pumpAndSettle();
        await tester.fling(
          find.byType(CustomScrollView),
          const Offset(0, 400),
          1000,
        );
        await tester.pumpAndSettle();
        expect(find.text('홈 새로고침 실패'), findsOneWidget);
      },
    );

    testWidgets(
      'SearchScreen debounces, clears text, selects district, handles refresh error',
      (tester) async {
        final vm = _FailingRefreshSearchVM(const [
          Performance(
            id: 'S1',
            title: '검색 공연',
            startDate: '2099.02.01',
            endDate: '2099.02.02',
            venue: '중구문화의전당',
            posterUrl: '',
            genre: '연극',
            state: '공연예정',
            district: '중구',
          ),
        ]);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [searchViewModelProvider.overrideWith(() => vm)],
            child: const MaterialApp(home: SearchScreen()),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField), '중구');
        await tester.pump(const Duration(milliseconds: 350));
        expect(vm.searchCalls, greaterThanOrEqualTo(1));
        expect(vm.lastQuery, '중구');

        await tester.tap(find.byTooltip('검색어 지우기'));
        await tester.pump();
        expect(vm.lastQuery, '');

        await tester.tap(find.text('중구').first);
        await tester.pump();
        expect(vm.lastDistrict, '중구');

        await tester.fling(find.byType(ListView), const Offset(0, 300), 1000);
        await tester.pumpAndSettle();
        expect(find.text('검색 새로고침 실패'), findsOneWidget);
      },
    );

    testWidgets(
      'DetailScreen shows permission-denied guidance, large-text rows, closed CTA, URL/share/calendar errors',
      (tester) async {
        final launcher = _ConfigurableUrlLauncher();
        UrlLauncherPlatform.instance = launcher;
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('add_2_calendar'),
              (_) async => throw PlatformException(code: 'CAL_ERR'),
            );

        final detail = _makeDetail(
          id: 'PF_DENY',
          title: '권한 거부 공연',
          bookingLinks: const [
            BookingLink(name: '예매 마감', url: 'javascript:alert(1)'),
          ],
          detailImages: const ['https://kopis.or.kr/detail.jpg'],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              detailViewModelProvider(
                'PF_DENY',
              ).overrideWith(() => _StaticDetailVM(detail)),
              bookmarkProvider.overrideWith(
                () => _ToggleableBookmarkNotifier(const []),
              ),
              notificationServiceProvider.overrideWithValue(
                _RecordingNotificationService(denied: true),
              ),
            ],
            child: const MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(textScaler: TextScaler.linear(2.0)),
                child: DetailScreen(id: 'PF_DENY'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('예매 마감 / 안내 확인'), findsOneWidget);

        // Bookmark while notification permission denied -> guidance SnackBar
        await tester.tap(find.byTooltip('찜하기'));
        await tester.pump();
        expect(
          find.textContaining('D-1 알림을 받으려면 기기 설정에서 알림 권한을 허용해 주세요.'),
          findsOneWidget,
        );
        ScaffoldMessenger.of(
          tester.element(find.byType(DetailScreen)),
        ).clearSnackBars();
        await tester.pumpAndSettle();

        // Share button gracefully catches missing platform channel
        await tester.tap(find.byTooltip('공유하기'));
        await tester.pumpAndSettle();
        ScaffoldMessenger.of(
          tester.element(find.byType(DetailScreen)),
        ).clearSnackBars();
        await tester.pumpAndSettle();

        // Detail image errorWidget coverage
        final detailImgs = tester.widgetList<CachedNetworkImage>(
          find.byType(CachedNetworkImage),
        );
        for (final img in detailImgs) {
          img.errorWidget?.call(
            tester.element(find.byType(DetailScreen)),
            img.imageUrl,
            Exception('img fail'),
          );
        }

        // Invalid URL branch
        await tester.tap(find.text('예매 마감 / 안내 확인'));
        await tester.pump();
        expect(find.text('올바르지 않은 예매처 주소입니다.'), findsOneWidget);
        ScaffoldMessenger.of(
          tester.element(find.byType(DetailScreen)),
        ).clearSnackBars();
        await tester.pumpAndSettle();

        // Calendar error branch (iOS)
        await tester.ensureVisible(find.text('내 캘린더에 일정 추가'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('내 캘린더에 일정 추가'));
        await tester.pumpAndSettle();

        // Launch returning false & throwing
        final detailGuide = _makeDetail(
          id: 'PF_GUIDE',
          bookingLinks: const [
            BookingLink(name: '공연장 안내', url: 'https://ucac.ulsan.go.kr'),
          ],
        );
        launcher.returnValue = false;
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey('guide'),
            overrides: [
              detailViewModelProvider(
                'PF_GUIDE',
              ).overrideWith(() => _StaticDetailVM(detailGuide)),
              bookmarkProvider.overrideWith(
                () => _ToggleableBookmarkNotifier(const []),
              ),
              notificationServiceProvider.overrideWithValue(
                _RecordingNotificationService(),
              ),
            ],
            child: const MaterialApp(home: DetailScreen(id: 'PF_GUIDE')),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('공연장 안내 바로가기'), findsOneWidget);
        await tester.tap(find.text('공연장 안내 바로가기'));
        await tester.pump();
        expect(find.text('예매처 페이지를 열 수 없습니다.'), findsOneWidget);
        ScaffoldMessenger.of(
          tester.element(find.byType(DetailScreen)),
        ).clearSnackBars();
        await tester.pumpAndSettle();

        launcher.shouldThrow = true;
        await tester.tap(find.text('공연장 안내 바로가기'));
        await tester.pump();
        expect(find.text('예매처 페이지를 여는 중 오류가 발생했습니다.'), findsOneWidget);

        // Error state retry button
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey('det_err'),
            retry: (_, _) => null,
            overrides: [
              detailViewModelProvider(
                'ERR',
              ).overrideWith(() => _FailingDetailVM()),
              bookmarkProvider.overrideWith(
                () => _ToggleableBookmarkNotifier(const []),
              ),
            ],
            child: const MaterialApp(home: DetailScreen(id: 'ERR')),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('재시도'));
        await tester.pump();
        debugDefaultTargetPlatformOverride = null;
      },
    );
  });
}
