import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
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
const Duration _requestTimeout = Duration(seconds: 8);

@riverpod
UartApiService uartApiService(Ref ref) {
  return UartApiService(_defaultApiBaseUrl);
}

@riverpod
PerformanceRepository performanceRepository(Ref ref) {
  return PerformanceRepository(ref.watch(uartApiServiceProvider));
}

class PerformanceRepository {
  final UartApiService _service;

  static final DateFormat _dotDateFormat = DateFormat('yyyy.MM.dd');

  static List<Performance>? _memoryCachedUpcoming;
  static DateTime? _lastCacheTime;
  static const Duration _cacheDuration = Duration(minutes: 30);
  static const String _storageCacheKey = 'cached_upcoming_performances_v1';

  PerformanceRepository(this._service);

  static void clearCache() {
    _memoryCachedUpcoming = null;
    _lastCacheTime = null;
  }

  Future<List<Performance>> getUpcomingPerformances({
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh &&
        _memoryCachedUpcoming != null &&
        _memoryCachedUpcoming!.isNotEmpty &&
        _lastCacheTime != null &&
        DateTime.now().difference(_lastCacheTime!) < _cacheDuration) {
      return List<Performance>.from(_memoryCachedUpcoming!);
    }

    if (!forceRefresh && _memoryCachedUpcoming == null) {
      final diskList = await _readDiskCache();
      if (diskList.isNotEmpty) {
        _memoryCachedUpcoming = diskList;
        _lastCacheTime = DateTime.now();
        unawaited(_revalidateInBackground());
        return diskList;
      }
    }

    return _fetchAndCachePerformances();
  }

  Future<List<Performance>> getPerformancesInRange({
    required DateTime startDate,
    required DateTime endDate,
    bool forceRefresh = false,
  }) async {
    return _fetchPerformances(startDate: startDate, endDate: endDate);
  }

  Future<List<Performance>> _readDiskCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawJson = prefs.getString(_storageCacheKey);
      if (rawJson == null || rawJson.isEmpty) return [];
      final decoded = jsonDecode(rawJson) as List<dynamic>;
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(Performance.fromJson)
          .toList();
    } catch (e) {
      debugPrint('Failed to read performance disk cache: $e');
      return [];
    }
  }

  Future<void> _writeDiskCache(List<Performance> items) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = jsonEncode(items.map((p) => p.toJson()).toList());
      await prefs.setString(_storageCacheKey, encoded);
    } catch (e) {
      debugPrint('Failed to write performance disk cache: $e');
    }
  }

  Future<void> _revalidateInBackground() async {
    try {
      await _fetchAndCachePerformances();
    } catch (e) {
      // Keep stale cache intact on transient background failures
      debugPrint('Background performance revalidation failed: $e');
    }
  }

  Future<List<Performance>> _fetchAndCachePerformances() async {
    final now = DateTime.now();
    final endDate = now.add(const Duration(days: 14));
    final enriched = await _fetchPerformances(startDate: now, endDate: endDate);

    // Do not wipe a valid cache if the server unexpectedly returns empty
    if (enriched.isNotEmpty) {
      _memoryCachedUpcoming = enriched;
      _lastCacheTime = DateTime.now();
      await _writeDiskCache(enriched);
    } else if (_memoryCachedUpcoming == null) {
      _memoryCachedUpcoming = [];
      _lastCacheTime = DateTime.now();
    }

    return enriched;
  }

  Future<List<Performance>> _fetchPerformances({
    required DateTime startDate,
    required DateTime endDate,
  }) async {
    final stdateDot = _dotDateFormat.format(startDate);
    final eddateDot = _dotDateFormat.format(endDate);

    final combined = await _service
        .getPerformances(stdate: stdateDot, eddate: eddateDot)
        .timeout(_requestTimeout);

    final synthesized = synthesizePerformances(combined);
    synthesized.sort((a, b) => a.startDate.compareTo(b.startDate));
    return synthesized;
  }

  static String canonicalVenue(String venue) {
    if (venue.isEmpty) return '';
    if (venue.contains('북구') &&
        (venue.contains('문화예술회관') || venue.contains('문예회관'))) {
      return '북구문화예술회관';
    }
    if (venue.contains('울주') &&
        (venue.contains('문화예술회관') || venue.contains('문예회관'))) {
      return '울주문화예술회관';
    }
    if (venue.contains('중구문화의전당') ||
        venue.contains('함월홀') ||
        venue.contains('달빛마루')) {
      return '중구문화의전당';
    }
    if (venue.contains('문화예술회관') || venue.contains('문예회관')) {
      return '울산문화예술회관';
    }
    if (venue.contains('태화강')) return '태화강';
    if (venue.contains('꽃바위')) return '꽃바위문화관';
    if (venue.contains('서울주')) return '서울주문화센터';
    if (venue.contains('현대예술관') || venue.contains('HD아트센터')) {
      return '현대예술관';
    }
    return normalizeVenueName(
      venue,
    ).replaceAll(RegExp(r'[^a-zA-Z0-9가-힣]+'), '');
  }

  static List<Performance> synthesizePerformances(List<Performance> list) {
    final seenIds = <String>{};
    final synthesizedMap = <String, Performance>{};

    for (final p in list) {
      if (!seenIds.add(p.id)) continue;

      final normTitle = p.title
          .replaceAll(RegExp(r'\[.*?\]'), '')
          .replaceAll(RegExp(r'\(.*?\)'), '')
          .replaceAll(RegExp(r'[^a-zA-Z0-9가-힣]+'), '')
          .toLowerCase();
      final pVenue = canonicalVenue(p.venue);

      String? matchedKey;
      if (normTitle.isNotEmpty) {
        for (final entry in synthesizedMap.entries) {
          final parts = entry.key.split('__');
          final existingDate = parts[0];
          final existingTitle = parts.length > 2 ? parts[2] : '';
          final existingVenue = canonicalVenue(entry.value.venue);
          final sameVenue =
              pVenue.isEmpty ||
              existingVenue.isEmpty ||
              pVenue == existingVenue;

          if (existingDate == p.startDate &&
              sameVenue &&
              existingTitle.isNotEmpty &&
              (normTitle.contains(existingTitle) ||
                  existingTitle.contains(normTitle))) {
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
        final key = '${p.startDate}__${pVenue}__$normTitle';
        synthesizedMap[key] = p;
      }
    }

    return synthesizedMap.values.toList();
  }

  Future<PerformanceDetail> getPerformanceDetail(String id) async {
    final detail = await _service
        .getPerformanceDetail(id)
        .timeout(_requestTimeout);

    if (_isJungguVenue(detail.venue)) {
      return _normalizeJungguDetail(detail);
    }

    if (detail.bookingLinks.isEmpty && detail.venue.contains('울산문화예술회관')) {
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
        bookingLinks: const [
          BookingLink(name: '울산문화예술회관 공식 예매', url: _ucacOfficialUrl),
        ],
        detailImages: detail.detailImages,
      );
    }

    return detail;
  }

  bool _isJungguVenue(String venue) {
    return venue.contains('중구') ||
        venue.contains('함월홀') ||
        venue.contains('달빛마루');
  }

  PerformanceDetail _normalizeJungguDetail(PerformanceDetail detail) {
    final hasInfoOnly =
        detail.bookingLinks.any((l) => l.name.contains('안내')) ||
        detail.price.contains('무료') ||
        detail.price.contains('전석무료');
    final jungguOfficialLink = BookingLink(
      name: hasInfoOnly ? '중구문화의전당 공식 안내' : '중구문화의전당 공식 예매',
      url: _jungguOfficialUrl,
    );

    final seenUrls = <String>{_jungguOfficialUrl.toLowerCase()};
    final directBookingLinks = <BookingLink>[];
    final otherLinks = <BookingLink>[];

    for (final link in detail.bookingLinks) {
      final cleanUrl = link.url.trim();
      final lowerUrl = cleanUrl.toLowerCase();
      if (cleanUrl.isEmpty ||
          lowerUrl.contains('artscenter.junggu.ulsan.kr') ||
          link.name.contains('중구문화의전당')) {
        continue;
      }
      if (!seenUrls.add(lowerUrl)) {
        continue;
      }

      if (lowerUrl.contains('booking.naver.com') ||
          lowerUrl.contains('/goods/') ||
          link.name.contains('네이버')) {
        directBookingLinks.add(link);
      } else {
        otherLinks.add(link);
      }
    }

    final updatedLinks = [
      ...directBookingLinks,
      jungguOfficialLink,
      ...otherLinks,
    ];

    final hasLinkChanged =
        updatedLinks.length != detail.bookingLinks.length ||
        detail.bookingLinks.isEmpty ||
        detail.bookingLinks.first.url != updatedLinks.first.url;

    if (!hasLinkChanged) return detail;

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
      bookingLinks: updatedLinks,
      detailImages: detail.detailImages,
    );
  }
}
