import 'dart:async';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:u_art/data/models/performance.dart';
import 'package:u_art/data/repositories/performance_repository.dart';

part 'search_view_model.g.dart';

const List<String> kSearchGenres = [
  '전체',
  '뮤지컬',
  '연극',
  '클래식',
  '국악',
  '대중음악',
  '무용',
  '서커스/마술',
  '기타',
];

const List<String> kSearchDistricts = ['전체', '중구', '남구', '북구', '동구', '울주군'];

bool matchesGenreFilter(String rawGenre, String selectedGenre) {
  if (selectedGenre.isEmpty || selectedGenre == '전체') return true;
  final g = rawGenre.trim();

  final isMusical = g.contains('뮤지컬');
  final isPlay = g.contains('연극');
  final isClassic =
      g.contains('클래식') || g.contains('서양음악') || g.contains('오페라');
  final isGugak = g.contains('국악') || g.contains('한국음악');
  final isPop = g.contains('대중음악');
  final isDance = g.contains('무용') || g.contains('발레');
  final isCircusMagic = g.contains('서커스') || g.contains('마술');

  return switch (selectedGenre) {
    '뮤지컬' => isMusical,
    '연극' => isPlay,
    '클래식' => isClassic,
    '국악' => isGugak,
    '대중음악' => isPop,
    '무용' => isDance,
    '서커스/마술' => isCircusMagic,
    '기타' =>
      !(isMusical ||
          isPlay ||
          isClassic ||
          isGugak ||
          isPop ||
          isDance ||
          isCircusMagic),
    _ => g.contains(selectedGenre),
  };
}

@riverpod
class SearchViewModel extends _$SearchViewModel {
  List<Performance> _cachedAllPerformances = [];
  bool _hasLoaded = false;
  Future<List<Performance>>? _inFlightLoad;
  int _loadEpoch = 0;
  int _requestSeq = 0;
  int _refreshSeq = 0;
  String _lastQuery = '';
  String _lastGenre = '전체';
  String _lastDistrict = '전체';

  @override
  Future<List<Performance>> build() async {
    _cachedAllPerformances = await _ensureLoaded();
    return _filterPerformances(
      _cachedAllPerformances,
      _lastQuery,
      _lastGenre,
      _lastDistrict,
    );
  }

  DateTime calculateEndDate(DateTime now) {
    return DateTime(now.year, now.month, now.day + 120);
  }

  Future<List<Performance>> _ensureLoaded({bool forceRefresh = false}) async {
    if (!forceRefresh && _hasLoaded) {
      return _cachedAllPerformances;
    }
    if (!forceRefresh && _inFlightLoad != null) {
      return _inFlightLoad!;
    }
    final epoch = ++_loadEpoch;
    final future = _loadAllUlsanPerformances(forceRefresh: forceRefresh);
    _inFlightLoad = future;
    try {
      final result = await future;
      if (epoch == _loadEpoch) {
        _cachedAllPerformances = result;
        _hasLoaded = true;
      }
      return result;
    } finally {
      if (identical(_inFlightLoad, future)) {
        _inFlightLoad = null;
      }
    }
  }

  Future<List<Performance>> _loadAllUlsanPerformances({
    bool forceRefresh = false,
  }) async {
    final now = kstNow();
    final endDate = calculateEndDate(now);
    final repo = ref.read(performanceRepositoryProvider);
    return repo.getPerformancesInRange(
      startDate: now,
      endDate: endDate,
      forceRefresh: forceRefresh,
    );
  }

  Future<void> search(
    String query,
    String genre, {
    String district = '전체',
  }) async {
    if (!ref.mounted) return;
    final seq = ++_requestSeq;
    _lastQuery = query;
    _lastGenre = genre;
    _lastDistrict = district;

    if (!_hasLoaded) {
      state = const AsyncValue.loading();
      final loadEpochAtStart = _loadEpoch;
      final res = await AsyncValue.guard(() async {
        final loaded = await _ensureLoaded();
        return (
          epoch: _loadEpoch,
          items: _filterPerformances(loaded, query, genre, district),
        );
      });
      if (!ref.mounted ||
          seq != _requestSeq ||
          _loadEpoch > loadEpochAtStart + 1) {
        return;
      }
      if (res.hasValue) {
        state = AsyncValue.data(
          _filterPerformances(
            _cachedAllPerformances,
            _lastQuery,
            _lastGenre,
            _lastDistrict,
          ),
        );
      } else {
        state = AsyncValue.error(res.error!, res.stackTrace!);
      }
    } else {
      final filtered = _filterPerformances(
        _cachedAllPerformances,
        query,
        genre,
        district,
      );
      if (ref.mounted && seq == _requestSeq) {
        state = AsyncValue.data(filtered);
      }
    }
  }

  Future<String?> refresh() async {
    if (!ref.mounted) return null;
    final refreshSeq = ++_refreshSeq;
    ++_requestSeq;
    if (!state.hasValue) {
      state = const AsyncValue.loading();
    }
    final res = await AsyncValue.guard(() async {
      await _ensureLoaded(forceRefresh: true);
      return _filterPerformances(
        _cachedAllPerformances,
        _lastQuery,
        _lastGenre,
        _lastDistrict,
      );
    });
    if (!ref.mounted || refreshSeq != _refreshSeq) return null;
    if (res.hasError && state.hasValue) {
      return '최신 공연 목록을 불러오지 못했습니다. 잠시 후 다시 시도해 주세요.';
    }
    if (res.hasValue) {
      state = AsyncValue.data(
        _filterPerformances(
          _cachedAllPerformances,
          _lastQuery,
          _lastGenre,
          _lastDistrict,
        ),
      );
    } else {
      state = res;
    }
    return null;
  }

  List<Performance> _filterPerformances(
    List<Performance> list,
    String query,
    String genre,
    String district,
  ) {
    var result = list;
    final trimmedQuery = query.trim().toLowerCase();

    if (trimmedQuery.isNotEmpty) {
      result = result.where((p) {
        final matchesTitle = p.title.toLowerCase().contains(trimmedQuery);
        final matchesVenue = p.venue.toLowerCase().contains(trimmedQuery);
        return matchesTitle || matchesVenue;
      }).toList();
    }

    if (genre.isNotEmpty && genre != '전체') {
      result = result.where((p) => matchesGenreFilter(p.genre, genre)).toList();
    }

    if (district.isNotEmpty && district != '전체') {
      result = result.where((p) => p.district == district).toList();
    }

    return result;
  }
}
