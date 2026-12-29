import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:u_art/data/models/performance.dart';
import 'package:u_art/data/services/notification_service.dart';

class FakeAndroidNotificationsPlugin extends Mock
    implements AndroidFlutterLocalNotificationsPlugin {
  bool? permissionResult = true;
  int requestCount = 0;

  @override
  Future<bool?> requestNotificationsPermission() async {
    requestCount++;
    return permissionResult;
  }
}

class FakeIOSNotificationsPlugin extends Mock
    implements IOSFlutterLocalNotificationsPlugin {
  bool? permissionResult = true;
  int requestCount = 0;

  @override
  Future<bool?> requestPermissions({
    bool sound = false,
    bool alert = false,
    bool badge = false,
    bool provisional = false,
    bool critical = false,
    bool carPlay = false,
    bool providesAppNotificationSettings = false,
  }) async {
    requestCount++;
    return permissionResult;
  }
}

class MockFlutterLocalNotificationsPlugin extends Mock
    implements FlutterLocalNotificationsPlugin {
  AndroidScheduleMode? lastScheduleMode;
  InitializationSettings? lastInitSettings;
  DidReceiveNotificationResponseCallback? lastTapCallback;
  NotificationAppLaunchDetails? launchDetails;
  bool throwOnLaunchDetails = false;
  bool throwOnCancel = false;
  bool throwOnSchedule = false;
  FakeAndroidNotificationsPlugin? androidPlugin;
  FakeIOSNotificationsPlugin? iosPlugin;
  int zonedScheduleCallCount = 0;
  int cancelCallCount = 0;
  String? lastPayload;

  @override
  Future<bool?> initialize({
    required InitializationSettings settings,
    DidReceiveNotificationResponseCallback? onDidReceiveNotificationResponse,
    DidReceiveBackgroundNotificationResponseCallback?
    onDidReceiveBackgroundNotificationResponse,
  }) async {
    lastInitSettings = settings;
    lastTapCallback = onDidReceiveNotificationResponse;
    return true;
  }

  @override
  T? resolvePlatformSpecificImplementation<
    T extends FlutterLocalNotificationsPlatform
  >() {
    if (T == AndroidFlutterLocalNotificationsPlugin) {
      return androidPlugin as T?;
    }
    if (T == IOSFlutterLocalNotificationsPlugin) {
      return iosPlugin as T?;
    }
    return null;
  }

  @override
  Future<NotificationAppLaunchDetails?>
  getNotificationAppLaunchDetails() async {
    if (throwOnLaunchDetails) throw Exception('launch error');
    return launchDetails;
  }

  @override
  Future<void> cancel({required int id, String? tag}) async {
    if (throwOnCancel) throw Exception('cancel error');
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
    if (throwOnSchedule) throw Exception('schedule error');
    lastScheduleMode = androidScheduleMode;
    lastPayload = payload;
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

    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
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
        expect(mockPlugin.lastPayload, equals('1'));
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

        mockPlugin.throwOnCancel = true;
        await service.cancelNotification('1');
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

    test(
      'notification tap callback and cold-start launch payload route non-empty IDs',
      () async {
        String? tappedId;
        await service.initialize(
          requestPermissions: false,
          onNotificationTap: (id) => tappedId = id,
        );
        mockPlugin.lastTapCallback?.call(
          const NotificationResponse(
            notificationResponseType:
                NotificationResponseType.selectedNotification,
            payload: '  PF308982  ',
          ),
        );
        expect(tappedId, 'PF308982');

        mockPlugin.launchDetails = const NotificationAppLaunchDetails(
          true,
          notificationResponse: NotificationResponse(
            notificationResponseType:
                NotificationResponseType.selectedNotification,
            payload: 'PF307927',
          ),
        );
        expect(await service.getInitialNotificationPayload(), 'PF307927');

        mockPlugin.launchDetails = const NotificationAppLaunchDetails(
          true,
          notificationResponse: NotificationResponse(
            notificationResponseType:
                NotificationResponseType.selectedNotification,
            payload: '   ',
          ),
        );
        expect(await service.getInitialNotificationPayload(), isNull);

        mockPlugin.throwOnLaunchDetails = true;
        expect(await service.getInitialNotificationPayload(), isNull);
      },
    );

    test('tracks denied permission on Android and skips scheduling', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final android = FakeAndroidNotificationsPlugin()
        ..permissionResult = false;
      mockPlugin.androidPlugin = android;

      const detail = PerformanceDetail(
        id: 'PF_ANDROID',
        title: '안드로이드 공연',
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
        state: '공연예정',
        district: '남구',
        bookingLinks: [],
        detailImages: [],
      );
      await service.scheduleD1Notification(detail);
      expect(android.requestCount, 1);
      expect(service.lastPermissionDenied, isTrue);
      expect(mockPlugin.zonedScheduleCallCount, 0);

      await service.syncBookmarkedNotifications([detail]);
      expect(mockPlugin.zonedScheduleCallCount, 0);
    });

    test(
      'tracks iOS permission grant and syncBookmarkedNotifications reschedules silently',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        final ios = FakeIOSNotificationsPlugin()..permissionResult = true;
        mockPlugin.iosPlugin = ios;

        const detail = PerformanceDetail(
          id: 'PF_IOS',
          title: 'iOS 공연',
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
          state: '공연예정',
          district: '남구',
          bookingLinks: [],
          detailImages: [],
        );

        await service.syncBookmarkedNotifications([detail]);
        expect(ios.requestCount, 0);
        expect(mockPlugin.zonedScheduleCallCount, 1);

        await service.initialize(requestPermissions: true);
        expect(ios.requestCount, 1);
        expect(service.lastPermissionDenied, isFalse);

        mockPlugin.throwOnSchedule = true;
        await service.scheduleD1Notification(detail);
      },
    );

    test('notificationServiceProvider provides service', () {
      final container = ProviderContainer();
      expect(container.read(notificationServiceProvider), isNotNull);
    });
  });
}
