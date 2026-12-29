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
  static final RegExp _canonicalDatePattern = RegExp(r'^\d{4}\.\d{2}\.\d{2}$');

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
          final detail = await repo.getPerformanceDetail(id);
          return (bookmarkId: id, detail: detail);
        } catch (e) {
          debugPrint('Failed to fetch bookmarked performance $id: $e');
          return null;
        }
      }),
    );

    final details = <PerformanceDetail>[];
    final expiredIds = <String>[];

    for (final entry in fetched) {
      if (entry == null) continue;
      final normalizedEnd = entry.detail.endDate.trim().replaceAll('-', '.');
      if (_canonicalDatePattern.hasMatch(normalizedEnd) &&
          normalizedEnd.compareTo(nowStr) < 0) {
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

    details.sort((a, b) => a.startDate.compareTo(b.startDate));
    return details;
  }
}
