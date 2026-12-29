const String _defaultPriceFallback = '공연장/기획사 문의';
const Set<String> _httpsUpgradeHosts = {
  'www.ticketlink.co.kr',
  'ticketlink.co.kr',
  'm.ticketlink.co.kr',
  'ticket.interpark.com',
  'tickets.interpark.com',
  'nol.interpark.com',
  'booking.naver.com',
  'm.booking.naver.com',
  'ticket.yes24.com',
  'm.yes24.com',
  'www.kopis.or.kr',
  'kopis.or.kr',
  'www.ulsan.go.kr',
  'ucac.ulsan.go.kr',
  'artscenter.junggu.ulsan.kr',
};
final RegExp _strictDotDateRe = RegExp(r'^(\d{4})\.(\d{2})\.(\d{2})$');

/// Returns the current calendar clock shifted to Asia/Seoul (UTC+9, no DST).
DateTime kstNow([DateTime? instant]) {
  final utc = (instant ?? DateTime.now()).toUtc();
  final shifted = utc.add(const Duration(hours: 9));
  return DateTime(
    shifted.year,
    shifted.month,
    shifted.day,
    shifted.hour,
    shifted.minute,
    shifted.second,
  );
}

String formatDateDot(DateTime date) {
  final y = date.year.toString().padLeft(4, '0');
  final m = date.month.toString().padLeft(2, '0');
  final d = date.day.toString().padLeft(2, '0');
  return '$y.$m.$d';
}

/// Strictly parses YYYY.MM.DD or YYYY-MM-DD, rejecting invalid dates like 2026.02.31.
DateTime? parseStrictDateDot(String raw) {
  final cleaned = raw.trim().replaceAll('-', '.');
  final match = _strictDotDateRe.firstMatch(cleaned);
  if (match == null) return null;
  final y = int.parse(match.group(1)!);
  final m = int.parse(match.group(2)!);
  final d = int.parse(match.group(3)!);
  final dt = DateTime(y, m, d);
  if (dt.year != y || dt.month != m || dt.day != d) return null;
  return dt;
}

String _cleanString(Object? raw) {
  if (raw == null) return '';
  final value = raw.toString().trim();
  if (value.isEmpty || value == 'None' || value == 'null') return '';
  return value;
}

String _normalizePrice(Object? raw) {
  final value = _cleanString(raw);
  return value.isNotEmpty ? value : _defaultPriceFallback;
}

Uri _buildCleanUri(
  Uri uri, {
  required String scheme,
  required String host,
  required bool stripPort,
}) {
  return Uri(
    scheme: scheme,
    host: host,
    port: stripPort ? null : (uri.hasPort ? uri.port : null),
    path: uri.path,
    query: uri.hasQuery ? uri.query : null,
    fragment: uri.hasFragment ? uri.fragment : null,
  );
}

/// Upgrades legacy KOPIS/known HTTP media URLs to canonical HTTPS and rejects non-HTTP(S).
String normalizeMediaUrl(String raw) {
  final cleaned = _cleanString(raw);
  if (cleaned.isEmpty) return '';
  final uri = Uri.tryParse(cleaned);
  if (uri == null || !uri.hasAuthority) return '';
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return '';
  final host = uri.host.toLowerCase();
  if (host.isEmpty) return '';
  if (host == 'www.kopis.or.kr' || host == 'kopis.or.kr') {
    return _buildCleanUri(
      uri,
      scheme: 'https',
      host: 'kopis.or.kr',
      stripPort: true,
    ).toString();
  }
  if (scheme == 'http' && _httpsUpgradeHosts.contains(host)) {
    return _buildCleanUri(
      uri,
      scheme: 'https',
      host: host,
      stripPort: uri.hasPort && uri.port == 80,
    ).toString();
  }
  return _buildCleanUri(
    uri,
    scheme: scheme,
    host: host,
    stripPort: false,
  ).toString();
}

/// Upgrades known HTTPS-capable ticketing URLs from HTTP to HTTPS and rejects unsafe schemes.
String normalizeBookingUrl(String raw) {
  final cleaned = _cleanString(raw);
  if (cleaned.isEmpty) return '';
  final uri = Uri.tryParse(cleaned);
  if (uri == null || !uri.hasAuthority) return '';
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return '';
  final host = uri.host.toLowerCase();
  if (host.isEmpty) return '';
  if (scheme == 'http' && _httpsUpgradeHosts.contains(host)) {
    return _buildCleanUri(
      uri,
      scheme: 'https',
      host: host,
      stripPort: uri.hasPort && uri.port == 80,
    ).toString();
  }
  return _buildCleanUri(
    uri,
    scheme: scheme,
    host: host,
    stripPort: false,
  ).toString();
}

/// Cleans duplicate KOPIS '(venue)' suffixes and stray whitespace inside parentheses.
String normalizeVenueName(String raw) {
  final cleaned = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
  final dupMatch = RegExp(
    r'^(.+?)\s*\(\s*\1\s*\)$',
    caseSensitive: false,
  ).firstMatch(cleaned);
  final deduped = dupMatch != null ? dupMatch.group(1)!.trim() : cleaned;
  return deduped
      .replaceAll(RegExp(r'\(\s+'), '(')
      .replaceAll(RegExp(r'\s+\)'), ')');
}

/// Maps verified Ulsan venues to their administrative district.
String mapVenueToDistrict(String venue) {
  if (venue.isEmpty) return '전체';
  if (venue.contains('강남구') || venue.contains('강동구') || venue.contains('강북구')) {
    return '전체';
  }
  if (venue.contains('중구문화의전당') ||
      venue.contains('중구') ||
      venue.contains('함월홀') ||
      venue.contains('달빛마루') ||
      venue.contains('아트홀 마당') ||
      venue.contains('토마토소극장') ||
      venue.contains('J아트홀') ||
      venue.contains('태화강국가정원') ||
      venue.contains('로얄앵커') ||
      venue.contains('학생교육문화회관')) {
    return '중구';
  }
  if (venue.contains('남구') ||
      venue.contains('울산문화예술회관') ||
      venue.contains('울산문예회관') ||
      venue.contains('울산대공원') ||
      venue.contains('KBS홀') ||
      venue.contains('KBS울산홀') ||
      venue.contains('모스트 아트홀') ||
      venue.contains('장생포문화창고')) {
    return '남구';
  }
  if (venue.contains('북구') || venue.contains('레미어린이극장')) {
    return '북구';
  }
  if (venue.contains('동구') ||
      venue.contains('현대예술관') ||
      venue.contains('HD아트센터') ||
      venue.contains('꽃바위')) {
    return '동구';
  }
  if (venue.contains('울주') ||
      venue.contains('서울주') ||
      venue.contains('온양문화복지센터')) {
    return '울주군';
  }
  return '전체';
}

class Performance {
  final String id;
  final String title;
  final String startDate;
  final String endDate;
  final String venue;
  final String posterUrl;
  final String genre;
  final String state;
  final String district;
  final String? updatedAt;

  const Performance({
    required this.id,
    required this.title,
    required this.startDate,
    required this.endDate,
    required this.venue,
    required this.posterUrl,
    required this.genre,
    required this.state,
    required this.district,
    this.updatedAt,
  });

  factory Performance.fromJson(Map<String, dynamic> json) {
    final venue = normalizeVenueName(_cleanString(json['venue']));
    final rawDistrict = _cleanString(json['district']);
    final district = (rawDistrict.isEmpty || rawDistrict == '전체')
        ? mapVenueToDistrict(venue)
        : rawDistrict;
    final stateStr = _cleanString(json['state']);

    final rawId = _cleanString(json['id']);
    final id = rawId.isNotEmpty ? rawId : _cleanString(json['kopisId']);
    return Performance(
      id: id,
      title: _cleanString(json['title']),
      startDate: _cleanString(json['startDate']).replaceAll('-', '.'),
      endDate: _cleanString(json['endDate']).replaceAll('-', '.'),
      venue: venue,
      posterUrl: normalizeMediaUrl(_cleanString(json['posterUrl'])),
      genre: _cleanString(json['genre']),
      state: stateStr.isNotEmpty ? stateStr : '공연예정',
      district: district,
      updatedAt: _cleanString(json['updatedAt']).isNotEmpty
          ? _cleanString(json['updatedAt'])
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'startDate': startDate,
      'endDate': endDate,
      'venue': venue,
      'posterUrl': posterUrl,
      'genre': genre,
      'state': state,
      'district': district,
      if (updatedAt != null) 'updatedAt': updatedAt,
    };
  }
}

class BookingLink {
  final String name;
  final String url;

  const BookingLink({required this.name, required this.url});
}

class PerformanceDetail {
  final String id;
  final String title;
  final String startDate;
  final String endDate;
  final String venue;
  final String cast;
  final String runtime;
  final String timeGuidance;
  final String ageLimit;
  final String price;
  final String posterUrl;
  final String genre;
  final String state;
  final String district;
  final List<BookingLink> bookingLinks;
  final List<String> detailImages;
  final List<String> aliases;

  const PerformanceDetail({
    required this.id,
    required this.title,
    required this.startDate,
    required this.endDate,
    required this.venue,
    required this.cast,
    required this.runtime,
    required this.timeGuidance,
    required this.ageLimit,
    required this.price,
    required this.posterUrl,
    required this.genre,
    required this.state,
    required this.district,
    required this.bookingLinks,
    required this.detailImages,
    this.aliases = const [],
  });

  factory PerformanceDetail.fromJson(Map<String, dynamic> json) {
    final parsedLinks = <BookingLink>[];
    if (json['bookingLinks'] case final List<dynamic> links) {
      for (final link in links) {
        if (link is Map<String, dynamic>) {
          final url = normalizeBookingUrl(_cleanString(link['url']));
          if (url.isNotEmpty) {
            final name = _cleanString(link['name']);
            parsedLinks.add(
              BookingLink(name: name.isNotEmpty ? name : '예매처', url: url),
            );
          }
        }
      }
    }

    final venue = normalizeVenueName(_cleanString(json['venue']));
    final rawDistrict = _cleanString(json['district']);
    final district = (rawDistrict.isEmpty || rawDistrict == '전체')
        ? mapVenueToDistrict(venue)
        : rawDistrict;
    final stateStr = _cleanString(json['state']);
    final rawCast = _cleanString(json['cast']);
    final rawAge = _cleanString(json['ageLimit']);

    final rawId = _cleanString(json['id']);
    final id = rawId.isNotEmpty ? rawId : _cleanString(json['kopisId']);
    return PerformanceDetail(
      id: id,
      title: _cleanString(json['title']),
      startDate: _cleanString(json['startDate']).replaceAll('-', '.'),
      endDate: _cleanString(json['endDate']).replaceAll('-', '.'),
      venue: venue,
      cast: rawCast.isNotEmpty ? rawCast : '출연진 정보 없음',
      runtime: _cleanString(json['runtime']),
      timeGuidance: _cleanString(json['timeGuidance']),
      ageLimit: rawAge.isNotEmpty ? rawAge : '공연장 문의',
      price: _normalizePrice(json['price']),
      posterUrl: normalizeMediaUrl(_cleanString(json['posterUrl'])),
      genre: _cleanString(json['genre']),
      state: stateStr.isNotEmpty ? stateStr : '공연예정',
      district: district,
      bookingLinks: parsedLinks,
      detailImages: switch (json['detailImages']) {
        final List<dynamic> images =>
          images
              .whereType<String>()
              .map(normalizeMediaUrl)
              .where((url) => url.isNotEmpty)
              .toList(),
        _ => const [],
      },
      aliases: switch (json['aliases']) {
        final List<dynamic> values =>
          values
              .whereType<String>()
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList(),
        _ => const [],
      },
    );
  }
}
