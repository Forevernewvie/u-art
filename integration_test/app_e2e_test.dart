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
      genre: '서양음악(클래식)',
      state: '공연예정',
      district: '남구',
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
  ];

  static final Map<String, PerformanceDetail> _details = {
    'PF_E2E_1': const PerformanceDetail(
      id: 'PF_E2E_1',
      title: '울산 신년 갈라 콘서트 [울산]',
      startDate: '2099.01.02',
      endDate: '2099.01.03',
      venue: '울산문화예술회관 (대공연장)',
      cast: '울산시립교향악단',
      runtime: '1시간 40분',
      timeGuidance: '토요일(19:30)',
      ageLimit: '초등학생 이상',
      price: 'R석 30,000원, S석 20,000원',
      posterUrl: '',
      genre: '서양음악(클래식)',
      state: '공연예정',
      district: '남구',
      bookingLinks: [
        BookingLink(name: '울산문화예술회관 공식 예매', url: 'https://ucac.ulsan.go.kr'),
      ],
      detailImages: [],
    ),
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
}

class _NoOpNotificationService extends NotificationService {
  int scheduledCount = 0;
  int cancelledCount = 0;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> scheduleD1Notification(PerformanceDetail detail) async {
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
    'Full E2E flow: Home -> Detail -> Bookmark -> Search -> Unbookmark',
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

      // 1. Home displays both performances
      expect(find.text('U-Art'), findsOneWidget);
      expect(find.text('최근 14일간 공연'), findsOneWidget);
      expect(find.text('울산 신년 갈라 콘서트 [울산]'), findsWidgets);

      // 2. Navigate to Detail screen from Home list
      await tester.tap(find.text('가족뮤지컬 백설공주').last);
      await tester.pumpAndSettle();

      expect(find.text('전석 15,000원'), findsOneWidget);
      expect(find.text('극단 울산'), findsOneWidget);
      // Junggu venue gets automatic official booking link fallback
      expect(find.text('지금 예매하기'), findsOneWidget);

      // 3. Toggle bookmark on (schedules D-1 notification, NOT 5s demo alert)
      await tester.tap(find.byIcon(Icons.favorite_border));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.favorite), findsOneWidget);
      expect(noOpNoti.scheduledCount, 1);

      // 4. Go back to Home and switch to Bookmark tab
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      await tester.tap(find.text('찜'));
      await tester.pumpAndSettle();
      expect(find.text('찜 목록'), findsOneWidget);
      expect(find.text('가족뮤지컬 백설공주'), findsOneWidget);

      // 5. Switch to Search tab, filter by keyword and genre chip
      await tester.tap(find.text('검색'));
      await tester.pumpAndSettle();
      expect(find.text('공연 검색'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '갈라');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(find.text('울산 신년 갈라 콘서트 [울산]'), findsOneWidget);
      expect(find.text('가족뮤지컬 백설공주'), findsNothing);

      await tester.enterText(find.byType(TextField), '');
      await tester.tap(find.text('뮤지컬'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(find.text('가족뮤지컬 백설공주'), findsOneWidget);
      expect(find.text('울산 신년 갈라 콘서트 [울산]'), findsNothing);

      // 6. Open bookmarked item from Bookmark tab and remove bookmark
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
