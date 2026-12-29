import 'dart:async';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:u_art/data/models/performance.dart';
import 'package:u_art/data/repositories/performance_repository.dart';
import 'package:u_art/ui/features/bookmark/view_models/bookmark_view_model.dart';

part 'bookmark_list_view_model.g.dart';

@riverpod
class BookmarkListViewModel extends _$BookmarkListViewModel {
  List<String> _unavailableIds = const [];

  List<String> get unavailableIds => List.unmodifiable(_unavailableIds);

  @override
  Future<List<PerformanceDetail>> build() async {
    return _fetchBookmarkedDetails();
  }

  Future<List<PerformanceDetail>> _fetchBookmarkedDetails() async {
    final bookmarks = ref.watch(bookmarkProvider);
    if (bookmarks.isEmpty) {
      _unavailableIds = const [];
      return [];
    }

    final repo = ref.read(performanceRepositoryProvider);
    final nowStr = formatDateDot(kstNow());
    final fetched = await repo.getPerformancesByIds(bookmarks);

    final byRequestedId = <String, PerformanceDetail>{};
    for (final detail in fetched) {
      byRequestedId[detail.id] = detail;
      for (final alias in detail.aliases) {
        byRequestedId[alias] = detail;
      }
    }

    final details = <PerformanceDetail>[];
    final seenResolvedIds = <String>{};
    final expiredIds = <String>[];
    final missingIds = <String>[];

    for (final bookmarkId in bookmarks) {
      final matched = byRequestedId[bookmarkId];
      if (matched == null) {
        missingIds.add(bookmarkId);
        continue;
      }
      final parsedEnd = parseStrictDateDot(matched.endDate);
      if (parsedEnd != null && formatDateDot(parsedEnd).compareTo(nowStr) < 0) {
        expiredIds.add(bookmarkId);
      } else if (seenResolvedIds.add(matched.id)) {
        details.add(matched);
      }
    }

    _unavailableIds = missingIds;

    if (expiredIds.isNotEmpty) {
      Future.microtask(() {
        if (!ref.mounted) return;
        ref.read(bookmarkProvider.notifier).removeExpiredBookmarks(expiredIds);
      });
    }

    details.sort((a, b) {
      final da = parseStrictDateDot(a.startDate);
      final db = parseStrictDateDot(b.startDate);
      if (da == null && db == null) return 0;
      if (da == null) return 1;
      if (db == null) return -1;
      return da.compareTo(db);
    });
    return details;
  }

  Future<void> removeUnavailableBookmarks() async {
    final toRemove = List<String>.from(_unavailableIds);
    if (toRemove.isEmpty) return;
    _unavailableIds = const [];
    await ref.read(bookmarkProvider.notifier).removeExpiredBookmarks(toRemove);
  }
}
