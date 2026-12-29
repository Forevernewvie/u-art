import 'package:shared_preferences/shared_preferences.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'bookmark_repository.g.dart';

@riverpod
BookmarkRepository bookmarkRepository(Ref ref) {
  throw UnimplementedError(
    'Initialize with SharedPreferences in main.dart or use FutureProvider',
  );
}

class BookmarkRepository {
  static const String _key = 'bookmarked_performances';
  final SharedPreferences _prefs;
  Future<void> _mutationQueue = Future.value();

  BookmarkRepository(this._prefs);

  List<String> getBookmarks() {
    final raw = _prefs.getStringList(_key) ?? const [];
    return raw.toSet().toList();
  }

  Future<void> _enqueue(Future<void> Function() task) {
    final next = _mutationQueue.then((_) => task());
    _mutationQueue = next.catchError((_) {});
    return next;
  }

  Future<void> toggleBookmark(String id) {
    return _enqueue(() async {
      final bookmarks = getBookmarks();
      if (bookmarks.contains(id)) {
        bookmarks.removeWhere((item) => item == id);
      } else {
        bookmarks.add(id);
      }
      await _prefs.setStringList(_key, bookmarks);
    });
  }

  Future<void> removeBookmarks(List<String> idsToRemove) {
    return _enqueue(() async {
      final removeSet = idsToRemove.toSet();
      final bookmarks = getBookmarks()
        ..removeWhere((id) => removeSet.contains(id));
      await _prefs.setStringList(_key, bookmarks);
    });
  }

  bool isBookmarked(String id) {
    return getBookmarks().contains(id);
  }
}
