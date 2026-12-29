import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:u_art/data/models/performance.dart';
import 'package:u_art/data/repositories/performance_repository.dart';
import 'package:u_art/ui/features/bookmark/view_models/bookmark_view_model.dart';

part 'bookmark_list_view_model.g.dart';

@riverpod
class BookmarkListViewModel extends _$BookmarkListViewModel {
  static final DateFormat _dotDateFormat = DateFormat('yyyy.MM.dd');

  @override
  Future<List<PerformanceDetail>> build() async {
    return _fetchBookmarkedDetails();
  }

  Future<List<PerformanceDetail>> _fetchBookmarkedDetails() async {
    final bookmarks = ref.watch(bookmarkProvider);
    if (bookmarks.isEmpty) return [];

    final repo = ref.read(performanceRepositoryProvider);
    final nowStr = _dotDateFormat.format(DateTime.now());

    final fetched = await Future.wait(
      bookmarks.map((id) async {
        try {
          return await repo.getPerformanceDetail(id);
        } catch (e) {
          debugPrint('Failed to fetch bookmarked performance $id: $e');
          return null;
        }
      }),
    );

    final details = <PerformanceDetail>[];
    final expiredIds = <String>[];

    for (final detail in fetched) {
      if (detail == null) continue;
      if (detail.endDate.compareTo(nowStr) < 0) {
        expiredIds.add(detail.id);
      } else {
        details.add(detail);
      }
    }

    if (expiredIds.isNotEmpty) {
      Future.microtask(() {
        if (!ref.mounted) return;
        ref.read(bookmarkProvider.notifier).removeExpiredBookmarks(expiredIds);
      });
    }

    details.sort((a, b) => a.startDate.compareTo(b.startDate));
    return details;
  }
}
