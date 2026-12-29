import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:u_art/data/repositories/bookmark_repository.dart';
import 'package:u_art/data/repositories/performance_repository.dart';
import 'package:u_art/data/services/notification_service.dart';

part 'bookmark_view_model.g.dart';

@riverpod
class BookmarkNotifier extends _$BookmarkNotifier {
  final Map<String, int> _toggleVersion = {};

  @override
  List<String> build() {
    final repo = ref.watch(bookmarkRepositoryProvider);
    return repo.getBookmarks();
  }

  Future<void> toggleBookmark(String id) async {
    final version = (_toggleVersion[id] ?? 0) + 1;
    _toggleVersion[id] = version;

    final repo = ref.read(bookmarkRepositoryProvider);
    final notiService = ref.read(notificationServiceProvider);
    final performanceRepo = ref.read(performanceRepositoryProvider);

    await repo.toggleBookmark(id);
    if (!ref.mounted) return;
    state = repo.getBookmarks();

    if (state.contains(id)) {
      try {
        final detail = await performanceRepo.getPerformanceDetail(id);
        // Prevent ghost scheduling if user unbookmarked or toggled again mid-fetch
        if (!ref.mounted ||
            _toggleVersion[id] != version ||
            !state.contains(id)) {
          return;
        }
        await notiService.scheduleD1Notification(detail);
      } catch (e) {
        if (kDebugMode) {
          debugPrint('Failed to schedule bookmark notification for $id: $e');
        }
      }
    } else {
      await notiService.cancelNotification(id);
    }
  }

  Future<void> removeExpiredBookmarks(List<String> ids) async {
    if (ids.isEmpty) return;
    final repo = ref.read(bookmarkRepositoryProvider);
    await repo.removeBookmarks(ids);
    if (!ref.mounted) return;
    state = repo.getBookmarks();
  }
}
