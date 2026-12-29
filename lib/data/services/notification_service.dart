import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:timezone/timezone.dart' as tz;
import 'package:u_art/data/models/performance.dart';

final notificationServiceProvider = Provider<NotificationService>((ref) {
  return NotificationService();
});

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
        AndroidInitializationSettings('@mipmap/ic_launcher');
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
    await _plugin.cancel(id: id.hashCode);
  }

  Future<void> scheduleD1Notification(PerformanceDetail detail) async {
    await initialize();

    try {
      final normalizedStart = detail.startDate.trim().replaceAll('-', '.');
      final dateFormat = DateFormat('yyyy.MM.dd');
      final startDate = dateFormat.parseStrict(normalizedStart);

      final scheduledDate = startDate
          .subtract(const Duration(days: 1))
          .add(const Duration(hours: 10));

      if (scheduledDate.isBefore(DateTime.now())) {
        return;
      }

      await _plugin.zonedSchedule(
        id: detail.id.hashCode,
        title: '다가오는 공연 알림',
        body: '내일 [${detail.title}] 공연이 시작됩니다! 잊지 마세요.',
        scheduledDate: tz.TZDateTime.from(scheduledDate, tz.local),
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
      debugPrint('Failed to schedule notification: $e');
    }
  }
}
