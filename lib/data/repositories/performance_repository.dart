import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:u_art/data/models/performance.dart';
import 'package:u_art/data/services/kopis_service.dart';
import 'package:u_art/data/services/uart_api_service.dart';

part 'performance_repository.g.dart';

const String _defaultApiBaseUrl = String.fromEnvironment(
  'UART_API_BASE_URL',
  defaultValue: 'https://u-art.onrender.com',
);
const String _kopisApiKey = String.fromEnvironment('KOPIS_API_KEY');

const String _missingPriceLabel = '공연장/기획사 문의';
const String _jungguOfficialUrl =
    'https://artscenter.junggu.ulsan.kr/01_Menu/01.do';

@riverpod
UartApiService uartApiService(Ref ref) {
  return UartApiService(_defaultApiBaseUrl);
}

@riverpod
PerformanceRepository performanceRepository(Ref ref) {
  return PerformanceRepository(
    ref.watch(uartApiServiceProvider),
    kopisService: _kopisApiKey.isNotEmpty ? KopisService(_kopisApiKey) : null,
  );
}

class PerformanceRepository {
  final UartApiService _service;
  final KopisService? _kopisService;

  static final DateFormat _compactDateFormat = DateFormat('yyyyMMdd');
  static final DateFormat _dotDateFormat = DateFormat('yyyy.MM.dd');

  static List<Performance>? _memoryCachedUpcoming;
  static DateTime? _lastCacheTime;
  static const Duration _cacheDuration = Duration(minutes: 30);
  static const String _storageCacheKey = 'cached_upcoming_performances_v1';

  PerformanceRepository(this._service, {KopisService? kopisService})
    : _kopisService = kopisService;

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
        unawaited(_fetchAndCachePerformances());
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

  Future<List<Performance>> _fetchAndCachePerformances() async {
    final now = DateTime.now();
    final endDate = now.add(const Duration(days: 14));
    final enriched = await _fetchPerformances(startDate: now, endDate: endDate);

    _memoryCachedUpcoming = enriched;
    _lastCacheTime = DateTime.now();
    await _writeDiskCache(enriched);

    return enriched;
  }

  Future<List<Performance>> _fetchPerformances({
    required DateTime startDate,
    required DateTime endDate,
  }) async {
    final stdateCompact = _compactDateFormat.format(startDate);
    final eddateCompact = _compactDateFormat.format(endDate);
    final stdateDot = _dotDateFormat.format(startDate);
    final eddateDot = _dotDateFormat.format(endDate);

    List<Performance> combined = [];

    try {
      try {
        combined = await _service
            .getPerformances(stdate: stdateDot, eddate: eddateDot)
            .timeout(const Duration(milliseconds: 1500));
      } catch (_) {
        final venueResults = await Future.wait([
          _service
              .getPerformances(
                stdate: stdateDot,
                eddate: eddateDot,
                venue: '울산문화예술회관',
              )
              .timeout(const Duration(milliseconds: 1500)),
          _service
              .getPerformances(
                stdate: stdateDot,
                eddate: eddateDot,
                venue: '중구문화의전당',
              )
              .timeout(const Duration(milliseconds: 1500)),
        ]);
        combined = [...venueResults[0], ...venueResults[1]];
      }
    } catch (e) {
      debugPrint('Backend fetch failed, attempting KOPIS fallback: $e');
      final kopis = _kopisService;
      if (kopis != null) {
        try {
          final results = await Future.wait([
            kopis.getPerformances(
              stdate: stdateCompact,
              eddate: eddateCompact,
              shprfnmfct: '울산문화예술회관',
            ),
            kopis.getPerformances(
              stdate: stdateCompact,
              eddate: eddateCompact,
              shprfnmfct: '중구문화의전당',
            ),
          ]);
          combined = [...results[0], ...results[1]];
        } catch (kopisError) {
          debugPrint('KOPIS fallback failed: $kopisError');
          combined = [];
        }
      }
    }

    final deduped = synthesizePerformances(combined);
    deduped.sort((a, b) => a.startDate.compareTo(b.startDate));
    return deduped;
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

      String? matchedKey;
      if (normTitle.isNotEmpty) {
        for (final existingKey in synthesizedMap.keys) {
          final parts = existingKey.split('__');
          final existingDate = parts[0];
          final existingTitle = parts.length > 1 ? parts[1] : '';
          if (existingDate == p.startDate &&
              existingTitle.isNotEmpty &&
              (normTitle.contains(existingTitle) ||
                  existingTitle.contains(normTitle))) {
            matchedKey = existingKey;
            break;
          }
        }
      }

      if (matchedKey != null) {
        final existing = synthesizedMap[matchedKey]!;
        final isPNewKopis = p.id.startsWith('PF');
        final kopisItem = isPNewKopis ? p : existing;
        final crawledItem = isPNewKopis ? existing : p;

        final detailedVenue = crawledItem.venue.contains('(')
            ? crawledItem.venue
            : kopisItem.venue;

        synthesizedMap[matchedKey] = Performance(
          id: kopisItem.id,
          title: kopisItem.title,
          startDate: kopisItem.startDate,
          endDate: kopisItem.endDate,
          venue: detailedVenue,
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
        );
      } else {
        synthesizedMap['${p.startDate}__$normTitle'] = p;
      }
    }

    return synthesizedMap.values.toList();
  }

  Future<PerformanceDetail> getPerformanceDetail(String id) async {
    PerformanceDetail detail;
    try {
      detail = await _service
          .getPerformanceDetail(id)
          .timeout(const Duration(milliseconds: 1500));
    } catch (e) {
      final kopis = _kopisService;
      if (kopis == null) rethrow;
      debugPrint('Backend detail failed for $id, using KOPIS fallback: $e');
      detail = await kopis.getPerformanceDetail(id);
    }

    if (id.startsWith('PF') &&
        (detail.price == _missingPriceLabel || detail.bookingLinks.isEmpty)) {
      detail = await _enrichFromKopis(detail);
    }

    if (_isJungguVenue(detail.venue)) {
      return _normalizeJungguDetail(detail);
    }

    return detail;
  }

  bool _isJungguVenue(String venue) {
    return venue.contains('중구') ||
        venue.contains('함월홀') ||
        venue.contains('달빛마루');
  }

  Future<PerformanceDetail> _enrichFromKopis(PerformanceDetail detail) async {
    final kopis = _kopisService;
    if (kopis == null) return detail;

    try {
      final kopisDetail = await kopis.getPerformanceDetail(detail.id);
      final enrichedPrice =
          (kopisDetail.price.isNotEmpty &&
              kopisDetail.price != _missingPriceLabel)
          ? kopisDetail.price
          : detail.price;
      final enrichedLinks = detail.bookingLinks.isNotEmpty
          ? detail.bookingLinks
          : kopisDetail.bookingLinks;

      return PerformanceDetail(
        id: detail.id,
        title: detail.title,
        startDate: detail.startDate,
        endDate: detail.endDate,
        venue: detail.venue.isNotEmpty ? detail.venue : kopisDetail.venue,
        cast: detail.cast.isNotEmpty && detail.cast != '출연진 정보 없음'
            ? detail.cast
            : kopisDetail.cast,
        runtime: detail.runtime.isNotEmpty
            ? detail.runtime
            : kopisDetail.runtime,
        timeGuidance: detail.timeGuidance.isNotEmpty
            ? detail.timeGuidance
            : kopisDetail.timeGuidance,
        ageLimit: detail.ageLimit.isNotEmpty
            ? detail.ageLimit
            : kopisDetail.ageLimit,
        price: enrichedPrice,
        posterUrl: detail.posterUrl.isNotEmpty
            ? detail.posterUrl
            : kopisDetail.posterUrl,
        genre: detail.genre.isNotEmpty ? detail.genre : kopisDetail.genre,
        state: detail.state,
        district: detail.district,
        bookingLinks: enrichedLinks,
        detailImages: detail.detailImages.isNotEmpty
            ? detail.detailImages
            : kopisDetail.detailImages,
      );
    } catch (e) {
      debugPrint('Failed to enrich detail ${detail.id} from KOPIS: $e');
      return detail;
    }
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
