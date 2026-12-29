import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:u_art/data/models/performance.dart';
import 'package:u_art/data/repositories/bookmark_repository.dart';
import 'package:u_art/data/repositories/performance_repository.dart';
import 'package:u_art/data/services/notification_service.dart';
import 'package:u_art/data/services/uart_api_service.dart';
import 'package:u_art/main.dart';
import 'package:u_art/router.dart';

class _FakeApiService extends UartApiService {
  _FakeApiService() : super('https://fake.local');

  static const List<Performance> _items = [
    Performance(
      id: 'PF_E2E_1',
      title: '울산 신년 갈라 콘서트 [울산]',
      startDate: '2099.01.02',
      endDate: '2099.01.03',
      venue: '울산문화예술회관 (대공연장)',
      posterUrl: '',
      genre: '클래식',
      state: '공연예정',
      district: '남구',
      updatedAt: '2026-12-29T13:43:53Z',
    ),
    Performance(
      id: 'PF_E2E_2',
      title: '가족뮤지컬 백설공주',
      startDate: '2099.01.10',
      endDate: '2099.01.11',
      venue: '중구문화의전당 함월홀',
      posterUrl: '',
      genre: '뮤지컬',
      state: '공연예정',
      district: '중구',
    ),
    Performance(
      id: 'PF_E2E_3',
      title: '가족뮤지컬 백설공주',
      startDate: '2099.01.10',
      endDate: '2099.01.31',
      venue: '레미어린이극장 [울산진장]',
      posterUrl: '',
      genre: '뮤지컬',
      state: '공연예정',
      district: '북구',
    ),
    Performance(
      id: 'PF_E2E_4',
      title: '매직 버블 서커스',
      startDate: '2099.03.10',
      endDate: '2099.03.10',
      venue: 'J아트홀',
      posterUrl: '',
      genre: '서커스/마술',
      state: '공연예정',
      district: '중구',
    ),
  ];

  static final Map<String, PerformanceDetail> _details = {
    'PF_E2E_2': const PerformanceDetail(
      id: 'PF_E2E_2',
      title: '가족뮤지컬 백설공주',
      startDate: '2099.01.10',
      endDate: '2099.01.11',
      venue: '중구문화의전당 함월홀',
      cast: '극단 울산',
      runtime: '70분',
      timeGuidance: '일요일(14:00)',
      ageLimit: '전체관람가',
      price: '전석 15,000원',
      posterUrl: '',
      genre: '뮤지컬',
      state: '공연예정',
      district: '중구',
      bookingLinks: [],
      detailImages: [],
    ),
    'PF_E2E_3': const PerformanceDetail(
      id: 'PF_E2E_3',
      title: '가족뮤지컬 백설공주',
      startDate: '2099.01.10',
      endDate: '2099.01.31',
      venue: '레미어린이극장 [울산진장]',
      cast: '레미극단',
      runtime: '50분',
      timeGuidance: '토요일(14:00)',
      ageLimit: '24개월 이상',
      price: '전석 20,000원',
      posterUrl: '',
      genre: '뮤지컬',
      state: '공연예정',
      district: '북구',
      bookingLinks: [
        BookingLink(name: '네이버N예약', url: 'https://booking.naver.com/test'),
      ],
      detailImages: [],
    ),
  };

  @override
  Future<List<Performance>> getPerformances({
    String? genre,
    String? venue,
    String? q,
    String? stdate,
    String? eddate,
    String? district,
  }) async {
    return _items;
  }

  @override
  Future<PerformanceDetail> getPerformanceDetail(String id) async {
    final detail = _details[id];
    if (detail == null) {
      throw Exception('Not found: $id');
    }
    return detail;
  }

  @override
  Future<List<PerformanceDetail>> getPerformancesByIds(List<String> ids) async {
    return ids
        .map((id) => _details[id])
        .whereType<PerformanceDetail>()
        .toList();
  }
}

class _NoOpNotificationService extends NotificationService {
  int scheduledCount = 0;
  int cancelledCount = 0;

  @override
  Future<void> initialize({
    bool requestPermissions = true,
    void Function(String performanceId)? onNotificationTap,
  }) async {}

  @override
  Future<String?> getInitialNotificationPayload() async => null;

  @override
  Future<void> syncBookmarkedNotifications(
    List<PerformanceDetail> details,
  ) async {}

  @override
  Future<void> scheduleD1Notification(
    PerformanceDetail detail, {
    bool requestPermissions = true,
  }) async {
    scheduledCount++;
  }

  @override
  Future<void> cancelNotification(String id) async {
    cancelledCount++;
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Full E2E flow: Distinct venues, Share, Bookmark, Genre+District Search, Unbookmark',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      PerformanceRepository.clearCache();
      final prefs = await SharedPreferences.getInstance();
      final fakeApi = _FakeApiService();
      final noOpNoti = _NoOpNotificationService();

      appRouter.go('/home');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            bookmarkRepositoryProvider.overrideWithValue(
              BookmarkRepository(prefs),
            ),
            uartApiServiceProvider.overrideWithValue(fakeApi),
            notificationServiceProvider.overrideWithValue(noOpNoti),
          ],
          child: const UArtApp(),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Both same-title shows at distinct venues remain visible
      expect(find.text('U-Art'), findsOneWidget);
      expect(find.textContaining('중구문화의전당 함월홀'), findsWidgets);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(find.textContaining('레미어린이극장 [울산진장]'), findsWidgets);

      // 2. Navigate to Detail screen, confirm price & Share icon
      await tester.tap(find.textContaining('중구문화의전당 함월홀').last);
      await tester.pumpAndSettle();

      expect(find.text('전석 15,000원'), findsOneWidget);
      expect(find.byIcon(Icons.share), findsOneWidget);
      expect(find.text('지금 예매하기'), findsOneWidget);

      // 3. Toggle bookmark on (D-1 only)
      await tester.tap(find.byIcon(Icons.favorite_border));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.favorite), findsOneWidget);
      expect(noOpNoti.scheduledCount, 1);

      // 4. Back -> Bookmark tab verifies saved performance
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      await tester.tap(find.text('찜'));
      await tester.pumpAndSettle();
      expect(find.text('찜 목록'), findsOneWidget);
      expect(find.text('가족뮤지컬 백설공주'), findsOneWidget);

      // 5. Search tab: test normalized '클래식', '서커스/마술', and district chip '북구'
      await tester.tap(find.text('검색'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('클래식'));
      await tester.pumpAndSettle();
      expect(find.text('울산 신년 갈라 콘서트 [울산]'), findsOneWidget);
      expect(find.text('매직 버블 서커스'), findsNothing);

      final circusChip = find.text('서커스/마술');
      await tester.ensureVisible(circusChip);
      await tester.tap(circusChip);
      await tester.pumpAndSettle();
      expect(find.text('매직 버블 서커스'), findsOneWidget);

      final allGenreChip = find.text('전체');
      await tester.ensureVisible(allGenreChip);
      await tester.tap(allGenreChip);
      await tester.pumpAndSettle();

      final bukguChip = find.text('북구');
      await tester.ensureVisible(bukguChip);
      await tester.tap(bukguChip);
      await tester.pumpAndSettle();
      expect(find.textContaining('레미어린이극장 [울산진장]'), findsOneWidget);
      expect(find.textContaining('중구문화의전당 함월홀'), findsNothing);

      // 6. Bookmark tab -> Detail -> Unbookmark -> empty state
      await tester.tap(find.text('찜'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('가족뮤지컬 백설공주'));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.favorite).first);
      await tester.pumpAndSettle();
      expect(noOpNoti.cancelledCount, 1);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text('찜한 공연이 없습니다.'), findsOneWidget);
    },
  );
}
