import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:u_art/data/repositories/bookmark_repository.dart';
import 'package:u_art/data/repositories/performance_repository.dart';
import 'package:u_art/data/services/notification_service.dart';
import 'router.dart';
import 'ui/core/theme.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  runApp(
    ProviderScope(
      overrides: [
        bookmarkRepositoryProvider.overrideWithValue(BookmarkRepository(prefs)),
      ],
      child: const UArtApp(),
    ),
  );
}

class UArtApp extends ConsumerStatefulWidget {
  const UArtApp({super.key});

  @override
  ConsumerState<UArtApp> createState() => _UArtAppState();
}

class _UArtAppState extends ConsumerState<UArtApp> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_bootstrapNotifications());
    });
  }

  void _openDetailFromNotification(String performanceId) {
    final cleanId = performanceId.trim();
    if (cleanId.isEmpty) return;
    appRouter.go('/home/detail/${Uri.encodeComponent(cleanId)}');
  }

  Future<void> _bootstrapNotifications() async {
    try {
      final notiService = ref.read(notificationServiceProvider);
      await notiService.initialize(
        requestPermissions: false,
        onNotificationTap: _openDetailFromNotification,
      );

      final initialPayload = await notiService.getInitialNotificationPayload();
      if (initialPayload != null && mounted) {
        _openDetailFromNotification(initialPayload);
      }

      final bookmarks = ref.read(bookmarkRepositoryProvider).getBookmarks();
      if (bookmarks.isNotEmpty) {
        final perfRepo = ref.read(performanceRepositoryProvider);
        final details = await perfRepo.getPerformancesByIds(bookmarks);
        await notiService.syncBookmarkedNotifications(details);
      }
    } catch (_) {
      // Never block app startup on background notification sync failures
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'U-Art',
      locale: const Locale('ko', 'KR'),
      supportedLocales: const [Locale('ko', 'KR')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: AppTheme.darkTheme,
      routerConfig: appRouter,
    );
  }
}
