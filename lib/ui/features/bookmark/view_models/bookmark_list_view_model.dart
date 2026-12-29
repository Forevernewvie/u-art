import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:u_art/data/models/performance.dart';
import 'package:u_art/data/repositories/performance_repository.dart';
import 'package:u_art/ui/features/bookmark/view_models/bookmark_view_model.dart';

part 'bookmark_list_view_model.g.dart';

@riverpod
class BookmarkListViewModel extends _$BookmarkListViewModel {
  @override
  Future<List<PerformanceDetail>> build() async {
    return _fetchBookmarkedDetails();
  }

  Future<List<PerformanceDetail>> _fetchBookmarkedDetails() async {
    final bookmarks = ref.watch(bookmarkProvider);
    if (bookmarks.isEmpty) return [];

    final repo = ref.read(performanceRepositoryProvider);
    final nowStr = formatDateDot(kstNow());
    Object? lastError;

    final fetched = await Future.wait(
      bookmarks.map((id) async {
        try {
          final detail = await repo.getPerformanceDetail(id);
          return (bookmarkId: id, detail: detail);
        } catch (e) {
          lastError = e;
          if (kDebugMode) {
            debugPrint('Failed to fetch bookmarked performance $id: $e');
          }
          return null;
        }
      }),
    );

    if (fetched.every((entry) => entry == null)) {
      throw lastError ?? Exception('찜한 공연 정보를 불러오지 못했습니다.');
    }

    final details = <PerformanceDetail>[];
    final expiredIds = <String>[];

    for (final entry in fetched) {
      if (entry == null) continue;
      final parsedEnd = parseStrictDateDot(entry.detail.endDate);
      if (parsedEnd != null && formatDateDot(parsedEnd).compareTo(nowStr) < 0) {
        expiredIds.add(entry.bookmarkId);
      } else {
        details.add(entry.detail);
      }
    }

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
}
