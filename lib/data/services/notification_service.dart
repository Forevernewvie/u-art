import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:timezone/timezone.dart' as tz;
import 'package:u_art/data/models/performance.dart';

final notificationServiceProvider = Provider<NotificationService>((ref) {
  return NotificationService();
});

/// Deterministic positive 31-bit FNV-1a notification ID derived from performance ID.
int stableNotificationId(String performanceId) {
  int hash = 0x811c9dc5;
  for (final unit in performanceId.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0x7fffffff;
  }
  return hash == 0 ? 1 : hash;
}

class NotificationService {
  final FlutterLocalNotificationsPlugin _plugin;
  bool _initialized = false;

  NotificationService({FlutterLocalNotificationsPlugin? plugin})
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  Future<void> initialize() async {
    if (_initialized) return;

    tz.initializeTimeZones();
    tz.setLocalLocation(tz.getLocation('Asia/Seoul'));

    const AndroidInitializationSettings initializationSettingsAndroid =
        AndroidInitializationSettings('@mipmap/launcher_icon');
    const DarwinInitializationSettings initializationSettingsDarwin =
        DarwinInitializationSettings();
    const InitializationSettings initializationSettings =
        InitializationSettings(
          android: initializationSettingsAndroid,
          iOS: initializationSettingsDarwin,
        );

    await _plugin.initialize(settings: initializationSettings);

    if (!kIsWeb) {
      await _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.requestNotificationsPermission();
    }

    _initialized = true;
  }

  Future<void> cancelNotification(String id) async {
    try {
      await initialize();
      await _plugin.cancel(id: stableNotificationId(id));
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Failed to cancel notification for $id: $e');
      }
    }
  }

  Future<void> scheduleD1Notification(PerformanceDetail detail) async {
    await initialize();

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
}
