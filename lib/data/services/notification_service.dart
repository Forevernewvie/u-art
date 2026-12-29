import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:timezone/timezone.dart' as tz;
import 'package:u_art/data/models/performance.dart';

final notificationServiceProvider = Provider<NotificationService>((ref) {
  return NotificationService();
});

/// Deterministic positive 31-bit FNV-1a notification ID (JS-safe precision).
int stableNotificationId(String performanceId) {
  int hash = 0x811c9dc5;
  for (final unit in performanceId.codeUnits) {
    hash ^= unit;
    // Split 16-bit multiply avoids exceeding JS MAX_SAFE_INTEGER on web builds
    final lo = hash & 0xffff;
    final hi = (hash >>> 16) & 0xffff;
    hash =
        ((lo * 0x0193) + (((hi * 0x0193 + lo * 0x0100) & 0xffff) << 16)) &
        0x7fffffff;
  }
  return (hash & 0x7fffffff) == 0 ? 1 : (hash & 0x7fffffff);
}

class NotificationService {
  final FlutterLocalNotificationsPlugin _plugin;
  bool _initialized = false;
  bool _permissionsRequested = false;
  bool? _lastPermissionGranted;
  Future<void>? _initFuture;
  void Function(String performanceId)? _onNotificationTap;

  NotificationService({FlutterLocalNotificationsPlugin? plugin})
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  bool get lastPermissionDenied => _lastPermissionGranted == false;

  Future<void> initialize({
    bool requestPermissions = true,
    void Function(String performanceId)? onNotificationTap,
  }) async {
    if (onNotificationTap != null) {
      _onNotificationTap = onNotificationTap;
    }
    if (!_initialized) {
      _initFuture ??= _doInitialize();
      await _initFuture;
    }
    if (requestPermissions && !_permissionsRequested && !kIsWeb) {
      _permissionsRequested = true;
      bool? granted;
      if (defaultTargetPlatform == TargetPlatform.android) {
        granted = await _plugin
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >()
            ?.requestNotificationsPermission();
      } else if (defaultTargetPlatform == TargetPlatform.iOS) {
        granted = await _plugin
            .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin
            >()
            ?.requestPermissions(alert: true, badge: true, sound: true);
      }
      _lastPermissionGranted = granted;
    }
  }

  Future<void> _doInitialize() async {
    tz.initializeTimeZones();
    tz.setLocalLocation(tz.getLocation('Asia/Seoul'));

    const AndroidInitializationSettings initializationSettingsAndroid =
        AndroidInitializationSettings('@mipmap/launcher_icon');
    // Never request OS permissions silently during init (e.g. cold-start unbookmark)
    const DarwinInitializationSettings initializationSettingsDarwin =
        DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        );
    const InitializationSettings initializationSettings =
        InitializationSettings(
          android: initializationSettingsAndroid,
          iOS: initializationSettingsDarwin,
        );

    await _plugin.initialize(
      settings: initializationSettings,
      onDidReceiveNotificationResponse: (response) {
        final payload = response.payload?.trim() ?? '';
        if (payload.isNotEmpty) {
          _onNotificationTap?.call(payload);
        }
      },
    );
    _initialized = true;
  }

  Future<String?> getInitialNotificationPayload() async {
    try {
      await initialize(requestPermissions: false);
      final details = await _plugin.getNotificationAppLaunchDetails();
      if (details != null && details.didNotificationLaunchApp) {
        final payload = details.notificationResponse?.payload?.trim() ?? '';
        return payload.isNotEmpty ? payload : null;
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Failed to inspect initial notification payload: $e');
      }
    }
    return null;
  }

  Future<void> cancelNotification(String id) async {
    try {
      await initialize(requestPermissions: false);
      await _plugin.cancel(id: stableNotificationId(id));
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Failed to cancel notification for $id: $e');
      }
    }
  }

  Future<void> scheduleD1Notification(
    PerformanceDetail detail, {
    bool requestPermissions = true,
  }) async {
    await initialize(requestPermissions: requestPermissions);
    if (requestPermissions && lastPermissionDenied) {
      return;
    }

    try {
      if (detail.state == '공연취소') return;
      final startDate = parseStrictDateDot(detail.startDate);
      if (startDate == null) return;

      // Construct directly in Asia/Seoul (tz.local) to avoid device-TZ/DST drift
      final scheduledDate = tz.TZDateTime(
        tz.local,
        startDate.year,
        startDate.month,
        startDate.day - 1,
        10,
      );

      if (scheduledDate.isBefore(tz.TZDateTime.now(tz.local))) {
        return;
      }

      await _plugin.zonedSchedule(
        id: stableNotificationId(detail.id),
        title: '다가오는 공연 알림',
        body: '내일 [${detail.title}] 공연이 시작됩니다! 잊지 마세요.',
        scheduledDate: scheduledDate,
        payload: detail.id,
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            'uart_d1_notifications',
            'D-1 공연 알림',
            channelDescription: '찜한 공연이 다가올 때 알려줍니다.',
            importance: Importance.high,
            priority: Priority.high,
          ),
          iOS: DarwinNotificationDetails(),
        ),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Failed to schedule notification: $e');
      }
    }
  }

  /// Re-syncs D-1 alarms for existing bookmarks on startup without prompting permissions.
  Future<void> syncBookmarkedNotifications(
    List<PerformanceDetail> details,
  ) async {
    if (details.isEmpty || lastPermissionDenied) return;
    await initialize(requestPermissions: false);
    for (final detail in details) {
      await scheduleD1Notification(detail, requestPermissions: false);
    }
  }
}
