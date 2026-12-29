import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:u_art/data/models/performance.dart';
import 'package:u_art/data/services/uart_api_service.dart';

part 'performance_repository.g.dart';

const String _defaultApiBaseUrl = String.fromEnvironment(
  'UART_API_BASE_URL',
  defaultValue: 'https://u-art.onrender.com',
);

const String _jungguOfficialUrl =
    'https://artscenter.junggu.ulsan.kr/01_Menu/01.do';
const String _ucacOfficialUrl = 'https://ucac.ulsan.go.kr';
const Duration _requestTimeout = Duration(seconds: 20);
final RegExp _partMarkerRe = RegExp(
  r'[\[(](오전|오후|저녁|낮|밤|마티네|\d+부|\d+회차?|\d{1,2}:\d{2}|(?:오전|오후)\s*\d+시)[\])]',
);
const Set<String> _titleStopwords = {
  '울산',
  '울산중구',
  '중구',
  '남구',
  '북구',
  '동구',
  '울주',
  '공연',
  '콘서트',
  '연주회',
  '정기연주회',
  '독주회',
  '송년음악회',
  '신년음악회',
  '음악회',
  '뮤지컬',
  '연극',
  '발레',
  '오페라',
  '클래식',
  '국악',
  '무용',
  '가족',
  '갈라',
  '겨울',
  '여름',
  '가을',
  '봄',
  '어린이',
  '어린이 뮤지컬',
  '어린이뮤지컬',
  '가족 뮤지컬',
  '대공연장',
  '소공연장',
  '함월홀',
  '달빛마루',
  '기획',
  '초청',
  'the',
  'and',
  'of',
};
const List<String> _subhallTokens = [
  '대공연장',
  '소공연장',
  '야외공연장',
  '함월홀',
  '달빛마루',
  '전시장',
];

String _extractSubhall(String venue) {
  for (final token in _subhallTokens) {
    if (venue.contains(token)) return token;
  }
  return '';
}

@riverpod
UartApiService uartApiService(Ref ref) {
  final service = UartApiService(_defaultApiBaseUrl);
  ref.onDispose(service.close);
  return service;
}

@riverpod
PerformanceRepository performanceRepository(Ref ref) {
  return PerformanceRepository(ref.watch(uartApiServiceProvider));
}

class PerformanceRepository {
  final UartApiService _service;

  static List<Performance>? _memoryCachedUpcoming;
  static DateTime? _lastCacheTime;
  static String? _lastCacheKstDate;
  static Future<List<Performance>>? _inFlightUpcoming;
  static int _cacheEpoch = 0;
  static const Duration _cacheDuration = Duration(minutes: 30);
  static const String _storageCacheKey = 'cached_upcoming_performances_v1';

  PerformanceRepository(this._service);

  static void clearCache() {
    _memoryCachedUpcoming = null;
    _lastCacheTime = null;
    _lastCacheKstDate = null;
    _inFlightUpcoming = null;
    _cacheEpoch++;
  }

  Future<List<Performance>> getUpcomingPerformances({
    bool forceRefresh = false,
  }) async {
    final todayStr = formatDateDot(kstNow());
    final memDiff = _lastCacheTime == null
        ? null
        : DateTime.now().difference(_lastCacheTime!);
    if (!forceRefresh &&
        _memoryCachedUpcoming != null &&
        _memoryCachedUpcoming!.isNotEmpty &&
        memDiff != null &&
        !memDiff.isNegative &&
        memDiff < _cacheDuration &&
        _lastCacheKstDate == todayStr) {
      return List<Performance>.from(_memoryCachedUpcoming!);
    }

    if (!forceRefresh && _memoryCachedUpcoming == null) {
      final cached = await _readDiskCache();
      if (cached.items.isNotEmpty) {
        final diskDiff = cached.savedAt == null
            ? null
            : DateTime.now().difference(cached.savedAt!);
        final isFresh =
            cached.cachedDate == todayStr &&
            diskDiff != null &&
            !diskDiff.isNegative &&
            diskDiff < _cacheDuration;
        _memoryCachedUpcoming = cached.items;
        if (isFresh) {
          _lastCacheTime = cached.savedAt;
          _lastCacheKstDate = cached.cachedDate;
        } else {
          unawaited(_revalidateInBackground());
        }
        return cached.items;
      }
    }

    if (!forceRefresh && _inFlightUpcoming != null) {
      return _inFlightUpcoming!;
    }

    final future = _fetchAndCachePerformances();
    _inFlightUpcoming = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlightUpcoming, future)) {
        _inFlightUpcoming = null;
      }
    }
  }

  Future<List<Performance>> getPerformancesInRange({
    required DateTime startDate,
    required DateTime endDate,
    bool forceRefresh = false,
  }) async {
    return _fetchPerformances(startDate: startDate, endDate: endDate);
  }

  Future<({List<Performance> items, String? cachedDate, DateTime? savedAt})>
  _readDiskCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawJson = prefs.getString(_storageCacheKey);
      if (rawJson == null || rawJson.isEmpty) {
        return (items: <Performance>[], cachedDate: null, savedAt: null);
      }
      final decoded = jsonDecode(rawJson);
      if (decoded is Map<String, dynamic>) {
        final rawItems = decoded['items'];
        final items = rawItems is List<dynamic>
            ? rawItems
                  .whereType<Map<String, dynamic>>()
                  .map(Performance.fromJson)
                  .where((p) => p.id.isNotEmpty)
                  .toList()
            : <Performance>[];
        return (
          items: items,
          cachedDate: decoded['cachedDate']?.toString(),
          savedAt: DateTime.tryParse(decoded['savedAt']?.toString() ?? ''),
        );
      }
      if (decoded is List<dynamic>) {
        // Legacy format without timestamp: treat as stale so background refresh runs
        final items = decoded
            .whereType<Map<String, dynamic>>()
            .map(Performance.fromJson)
            .where((p) => p.id.isNotEmpty)
            .toList();
        return (items: items, cachedDate: null, savedAt: null);
      }
      await prefs.remove(_storageCacheKey);
      return (items: <Performance>[], cachedDate: null, savedAt: null);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Failed to read performance disk cache: $e');
      }
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(_storageCacheKey);
      } catch (_) {}
      return (items: <Performance>[], cachedDate: null, savedAt: null);
    }
  }

  Future<void> _writeDiskCache(List<Performance> items, String kstDate) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final payload = {
        'cachedDate': kstDate,
        'savedAt': DateTime.now().toUtc().toIso8601String(),
        'items': items.map((p) => p.toJson()).toList(),
      };
      await prefs.setString(_storageCacheKey, jsonEncode(payload));
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Failed to write performance disk cache: $e');
      }
    }
  }

  Future<void> _revalidateInBackground() async {
    if (_inFlightUpcoming != null) return;
    final epochAtStart = _cacheEpoch;
    final future = _fetchAndCachePerformances(expectedEpoch: epochAtStart);
    _inFlightUpcoming = future;
    try {
      await future;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Background performance revalidation failed: $e');
      }
    } finally {
      if (identical(_inFlightUpcoming, future)) {
        _inFlightUpcoming = null;
      }
    }
  }

  Future<List<Performance>> _fetchAndCachePerformances({
    int? expectedEpoch,
  }) async {
    final startEpoch = expectedEpoch ?? ++_cacheEpoch;
    final now = kstNow();
    final todayStr = formatDateDot(now);
    final endDate = DateTime(now.year, now.month, now.day + 14);
    final enriched = await _fetchPerformances(startDate: now, endDate: endDate);

    // Prevent stale background refresh from overwriting newer forced refresh
    if (startEpoch != _cacheEpoch) {
      return enriched;
    }

    // Do not wipe a valid cache if the server unexpectedly returns empty
    if (enriched.isNotEmpty) {
      _memoryCachedUpcoming = enriched;
      _lastCacheTime = DateTime.now();
      _lastCacheKstDate = todayStr;
      await _writeDiskCache(enriched, todayStr);
      return enriched;
    }
    if (_memoryCachedUpcoming != null && _memoryCachedUpcoming!.isNotEmpty) {
      return List<Performance>.from(_memoryCachedUpcoming!);
    }
    _memoryCachedUpcoming = [];
    _lastCacheTime = DateTime.now();
    _lastCacheKstDate = todayStr;
    return enriched;
  }

  Future<List<Performance>> _fetchPerformances({
    required DateTime startDate,
    required DateTime endDate,
  }) async {
    final stdateDot = formatDateDot(startDate);
    final eddateDot = formatDateDot(endDate);

    final combined = await _service
        .getPerformances(stdate: stdateDot, eddate: eddateDot)
        .timeout(_requestTimeout);

    final synthesized = synthesizePerformances(combined);
    synthesized.sort((a, b) {
      final da = parseStrictDateDot(a.startDate);
      final db = parseStrictDateDot(b.startDate);
      if (da == null && db == null) return 0;
      if (da == null) return 1;
      if (db == null) return -1;
      return da.compareTo(db);
    });
    return synthesized;
  }

  static String canonicalVenue(String venue) {
    if (venue.isEmpty) return '';
    final normalized = normalizeVenueName(venue);
    final lower = normalized.toLowerCase();
    if (normalized.contains('북구') &&
        (normalized.contains('문화예술회관') || normalized.contains('문예회관'))) {
      return '북구문화예술회관';
    }
    if (normalized.contains('울주') &&
        (normalized.contains('문화예술회관') || normalized.contains('문예회관'))) {
      return '울주문화예술회관';
    }
    if (normalized.contains('동구') &&
        (normalized.contains('문화예술회관') || normalized.contains('문예회관'))) {
      return '동구문화예술회관';
    }
    if (normalized.contains('중구문화의전당') ||
        normalized.contains('함월홀') ||
        normalized.contains('달빛마루')) {
      return '중구문화의전당';
    }
    if (normalized.contains('울산문화예술회관') || normalized.contains('울산문예회관')) {
      return '울산문화예술회관';
    }
    if (normalized.contains('태화강')) return '태화강';
    if (normalized.contains('꽃바위')) return '꽃바위문화관';
    if (normalized.contains('서울주')) return '서울주문화센터';
    if (normalized.contains('현대예술관') || lower.contains('hd아트센터')) {
      return '현대예술관';
    }
    return lower.replaceAll(RegExp(r'[^a-z0-9가-힣]+'), '');
  }

  static List<Performance> synthesizePerformances(List<Performance> list) {
    final seenIds = <String>{};
    final synthesizedMap = <String, Performance>{};

    for (final p in list) {
      if (p.id.isNotEmpty && !seenIds.add(p.id)) continue;

      final pDate = p.startDate.trim().replaceAll('-', '.');
      final partMarker = _partMarkerRe.firstMatch(p.title)?.group(1) ?? '';
      final normTitle = p.title
          .replaceAll(RegExp(r'\[.*?\]|［.*?］'), '')
          .replaceAll(RegExp(r'\(.*?\)|（.*?）'), '')
          .replaceAll(RegExp(r'[^a-zA-Z0-9가-힣]+'), '')
          .toLowerCase();
      final pVenue = canonicalVenue(p.venue);

      String? matchedKey;
      if (normTitle.isNotEmpty && pVenue.isNotEmpty && pDate.isNotEmpty) {
        for (final entry in synthesizedMap.entries) {
          final existing = entry.value;
          final existingDate = existing.startDate.trim().replaceAll('-', '.');
          if (existingDate != pDate) continue;
          if (p.id.startsWith('PF') &&
              existing.id.startsWith('PF') &&
              p.id != existing.id) {
            continue;
          }
          final existingVenue = canonicalVenue(existing.venue);
          if (existingVenue.isEmpty || existingVenue != pVenue) continue;
          final pHall = _extractSubhall(p.venue);
          final existingHall = _extractSubhall(existing.venue);
          if (pHall.isNotEmpty &&
              existingHall.isNotEmpty &&
              pHall != existingHall) {
            continue;
          }

          final existingPart =
              _partMarkerRe.firstMatch(existing.title)?.group(1) ?? '';
          if (partMarker.isNotEmpty &&
              existingPart.isNotEmpty &&
              partMarker != existingPart) {
            continue;
          }

          final existingNorm = existing.title
              .replaceAll(RegExp(r'\[.*?\]|［.*?］'), '')
              .replaceAll(RegExp(r'\(.*?\)|（.*?）'), '')
              .replaceAll(RegExp(r'[^a-zA-Z0-9가-힣]+'), '')
              .toLowerCase();
          if (existingNorm.isNotEmpty && existingNorm == normTitle) {
            matchedKey = entry.key;
            break;
          }

          // Mirror backend boundary-delimited containment (strip tags on BOTH sides)
          final cleanA = p.title
              .replaceAll(RegExp(r'\[.*?\]|［.*?］|\(.*?\)|（.*?）'), '')
              .replaceAll(RegExp(r'\s+'), ' ')
              .trim()
              .toLowerCase();
          final cleanB = existing.title
              .replaceAll(RegExp(r'\[.*?\]|［.*?］|\(.*?\)|（.*?）'), '')
              .replaceAll(RegExp(r'\s+'), ' ')
              .trim()
              .toLowerCase();
          final shorter = normTitle.length <= existingNorm.length
              ? cleanA
              : cleanB;
          final longer = normTitle.length <= existingNorm.length
              ? cleanB
              : cleanA;
          if (shorter.length >= 3 &&
              !_titleStopwords.contains(shorter) &&
              RegExp(
                '(?:^|[\\s<《〈:·\\-])${RegExp.escape(shorter)}(?:\$|[\\s>》〉:·\\-])',
              ).hasMatch(longer)) {
            matchedKey = entry.key;
            break;
          }
        }
      }

      if (matchedKey != null) {
        final existing = synthesizedMap[matchedKey]!;
        final isPNewKopis = p.id.startsWith('PF');
        final kopisItem = isPNewKopis ? p : existing;
        final crawledItem = isPNewKopis ? existing : p;

        final bestVenue = crawledItem.venue.contains('(')
            ? crawledItem.venue
            : kopisItem.venue;

        synthesizedMap[matchedKey] = Performance(
          id: kopisItem.id,
          title: kopisItem.title,
          startDate: kopisItem.startDate,
          endDate: kopisItem.endDate,
          venue: bestVenue,
          posterUrl: kopisItem.posterUrl.isNotEmpty
              ? kopisItem.posterUrl
              : crawledItem.posterUrl,
          genre: kopisItem.genre.isNotEmpty
              ? kopisItem.genre
              : crawledItem.genre,
          state: kopisItem.state.isNotEmpty
              ? kopisItem.state
              : (crawledItem.state.isNotEmpty ? crawledItem.state : '공연예정'),
          district: kopisItem.district != '전체'
              ? kopisItem.district
              : crawledItem.district,
          updatedAt: kopisItem.updatedAt ?? crawledItem.updatedAt,
        );
      } else {
        final fallbackKey = p.id.isNotEmpty
            ? p.id
            : '${pDate}__${pVenue}__${p.title}';
        synthesizedMap['${pDate}__${pVenue}__$fallbackKey'] = p;
      }
    }

    return synthesizedMap.values.toList();
  }

  Future<PerformanceDetail> getPerformanceDetail(String id) async {
    final detail = await _service
        .getPerformanceDetail(id)
        .timeout(_requestTimeout);
    return _applyOfficialFallback(detail);
  }

  Future<List<PerformanceDetail>> getPerformancesByIds(List<String> ids) async {
    if (ids.isEmpty) return [];
    final details = await _service
        .getPerformancesByIds(ids)
        .timeout(_requestTimeout);
    return details.map(_applyOfficialFallback).toList();
  }

  PerformanceDetail _applyOfficialFallback(PerformanceDetail detail) {
    // Booking link normalization/deduplication lives solely in backend/crawler.
    // The client only supplies an official fallback URL when the list is empty.
    if (detail.bookingLinks.isNotEmpty) {
      return detail;
    }

    if (_isJungguVenue(detail.venue)) {
      final isFree =
          detail.price.trim() == '무료' ||
          detail.price.trim() == '전석 무료' ||
          detail.price.contains('전석무료');
      return _withBookingLinks(detail, [
        BookingLink(
          name: isFree ? '중구문화의전당 공식 안내' : '중구문화의전당 공식 예매',
          url: _jungguOfficialUrl,
        ),
      ]);
    }

    if (detail.venue.contains('울산문화예술회관')) {
      return _withBookingLinks(detail, const [
        BookingLink(name: '울산문화예술회관 공식 예매', url: _ucacOfficialUrl),
      ]);
    }

    return detail;
  }

  bool _isJungguVenue(String venue) {
    return venue.contains('중구문화의전당') ||
        venue.contains('함월홀') ||
        venue.contains('달빛마루');
  }

  PerformanceDetail _withBookingLinks(
    PerformanceDetail detail,
    List<BookingLink> bookingLinks,
  ) {
    return PerformanceDetail(
      id: detail.id,
      title: detail.title,
      startDate: detail.startDate,
      endDate: detail.endDate,
      venue: detail.venue,
      cast: detail.cast,
      runtime: detail.runtime,
      timeGuidance: detail.timeGuidance,
      ageLimit: detail.ageLimit,
      price: detail.price,
      posterUrl: detail.posterUrl,
      genre: detail.genre,
      state: detail.state,
      district: detail.district,
      bookingLinks: bookingLinks,
      detailImages: detail.detailImages,
      aliases: detail.aliases,
    );
  }
}
