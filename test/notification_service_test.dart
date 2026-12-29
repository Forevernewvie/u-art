import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:u_art/data/models/performance.dart';
import 'package:u_art/data/services/notification_service.dart';

class MockFlutterLocalNotificationsPlugin extends Mock
    implements FlutterLocalNotificationsPlugin {
  AndroidScheduleMode? lastScheduleMode;
  InitializationSettings? lastInitSettings;
  int zonedScheduleCallCount = 0;
  int cancelCallCount = 0;

  @override
  Future<bool?> initialize({
    required InitializationSettings settings,
    DidReceiveNotificationResponseCallback? onDidReceiveNotificationResponse,
    DidReceiveBackgroundNotificationResponseCallback?
    onDidReceiveBackgroundNotificationResponse,
  }) async {
    lastInitSettings = settings;
    return true;
  }

  @override
  Future<void> cancel({required int id, String? tag}) async {
    cancelCallCount++;
  }

  @override
  Future<void> zonedSchedule({
    required int id,
    String? title,
    String? body,
    required tz.TZDateTime scheduledDate,
    required NotificationDetails notificationDetails,
    required AndroidScheduleMode androidScheduleMode,
    String? payload,
    DateTimeComponents? matchDateTimeComponents,
  }) async {
    lastScheduleMode = androidScheduleMode;
    zonedScheduleCallCount++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('NotificationService', () {
    late NotificationService service;
    late MockFlutterLocalNotificationsPlugin mockPlugin;

    setUp(() {
      mockPlugin = MockFlutterLocalNotificationsPlugin();
      service = NotificationService(plugin: mockPlugin);
    });

    test('scheduleD1Notification skips past date', () async {
      const detail = PerformanceDetail(
        id: '1',
        title: 'T',
        startDate: '2000.01.01',
        endDate: '2000.01.01',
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

      await service.scheduleD1Notification(detail);
      expect(mockPlugin.zonedScheduleCallCount, 0);
    });

    test(
      'scheduleD1Notification schedules with inexactAllowWhileIdle for future date',
      () async {
        const detail = PerformanceDetail(
          id: '1',
          title: 'T',
          startDate: '2099-12-31',
          endDate: '2099-12-31',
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

        await service.scheduleD1Notification(detail);
        expect(mockPlugin.zonedScheduleCallCount, equals(1));
        expect(
          mockPlugin.lastScheduleMode,
          equals(AndroidScheduleMode.inexactAllowWhileIdle),
        );
      },
    );

    test('scheduleD1Notification handles invalid date gracefully', () async {
      const detail = PerformanceDetail(
        id: '1',
        title: 'T',
        startDate: 'invalid_date',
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

      await service.scheduleD1Notification(detail);
      expect(mockPlugin.zonedScheduleCallCount, 0);
    });

    test(
      'cancelNotification initializes silently without OS permission prompt',
      () async {
        await service.cancelNotification('1');
        expect(mockPlugin.cancelCallCount, 1);
        final darwin = mockPlugin.lastInitSettings?.iOS;
        expect(darwin, isNotNull);
        expect(darwin!.requestAlertPermission, isFalse);
        expect(darwin.requestBadgePermission, isFalse);
        expect(darwin.requestSoundPermission, isFalse);
      },
    );

    test(
      'scheduleD1Notification skips cancelled show and stableNotificationId stays 31-bit',
      () async {
        const cancelled = PerformanceDetail(
          id: 'PF_CANCEL',
          title: '취소 공연',
          startDate: '2099.12.31',
          endDate: '2099.12.31',
          venue: 'V',
          cast: 'C',
          runtime: 'R',
          timeGuidance: 'TG',
          ageLimit: 'A',
          price: 'P',
          posterUrl: 'P',
          genre: 'G',
          state: '공연취소',
          district: '남구',
          bookingLinks: [],
          detailImages: [],
        );
        await service.scheduleD1Notification(cancelled);
        expect(mockPlugin.zonedScheduleCallCount, 0);

        final emptyId = stableNotificationId('');
        expect(emptyId, greaterThan(0));
        expect(emptyId, lessThanOrEqualTo(0x7fffffff));
        expect(
          stableNotificationId('PF305766'),
          stableNotificationId('PF305766'),
        );
      },
    );

    test('notificationServiceProvider provides service', () {
      final container = ProviderContainer();
      expect(container.read(notificationServiceProvider), isNotNull);
    });
  });
}
