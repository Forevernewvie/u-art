const String _defaultPriceFallback = '공연장/기획사 문의';

String _normalizePrice(Object? raw) {
  final value = raw?.toString().trim();
  if (value != null && value.isNotEmpty && value != 'None' && value != 'null') {
    return value;
  }
  return _defaultPriceFallback;
}

/// Upgrades legacy KOPIS HTTP/www media URLs to canonical HTTPS.
String normalizeMediaUrl(String raw) {
  final cleaned = raw.trim();
  for (final prefix in const [
    'http://www.kopis.or.kr/',
    'https://www.kopis.or.kr/',
    'http://kopis.or.kr/',
  ]) {
    if (cleaned.startsWith(prefix)) {
      return 'https://kopis.or.kr/${cleaned.substring(prefix.length)}';
    }
  }
  return cleaned;
}

/// Upgrades known HTTPS-capable ticketing URLs from HTTP to HTTPS.
String normalizeBookingUrl(String raw) {
  final cleaned = raw.trim();
  for (final domain in const [
    'www.ticketlink.co.kr/',
    'ticket.interpark.com/',
  ]) {
    final httpPrefix = 'http://$domain';
    if (cleaned.startsWith(httpPrefix)) {
      return 'https://$domain${cleaned.substring(httpPrefix.length)}';
    }
  }
  return cleaned;
}

/// Cleans duplicate KOPIS '(venue)' suffixes and stray whitespace inside parentheses.
String normalizeVenueName(String raw) {
  final cleaned = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
  final dupMatch = RegExp(r'^(.+?)\s*\(\s*\1\s*\)$').firstMatch(cleaned);
  final deduped = dupMatch != null ? dupMatch.group(1)!.trim() : cleaned;
  return deduped
      .replaceAll(RegExp(r'\(\s+'), '(')
      .replaceAll(RegExp(r'\s+\)'), ')');
}

/// Maps verified Ulsan venues to their administrative district.
String mapVenueToDistrict(String venue) {
  if (venue.isEmpty) return '전체';
  if (venue.contains('중구') ||
      venue.contains('함월홀') ||
      venue.contains('달빛마루') ||
      venue.contains('아트홀 마당') ||
      venue.contains('토마토소극장') ||
      venue.contains('J아트홀')) {
    return '중구';
  }
  if (venue.contains('남구') ||
      venue.contains('울산문화예술회관') ||
      venue.contains('울산문예회관')) {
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
  if (venue.contains('울주') || venue.contains('서울주')) {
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
    final venue = normalizeVenueName(json['venue']?.toString() ?? '');
    final rawDistrict = json['district']?.toString() ?? '';
    final district = (rawDistrict.isEmpty || rawDistrict == '전체')
        ? mapVenueToDistrict(venue)
        : rawDistrict;

    return Performance(
      id: (json['id'] ?? json['kopisId'])?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      startDate: json['startDate']?.toString() ?? '',
      endDate: json['endDate']?.toString() ?? '',
      venue: venue,
      posterUrl: normalizeMediaUrl(json['posterUrl']?.toString() ?? ''),
      genre: json['genre']?.toString() ?? '',
      state: json['state']?.toString() ?? '공연예정',
      district: district,
      updatedAt: json['updatedAt']?.toString(),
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
  });

  factory PerformanceDetail.fromJson(Map<String, dynamic> json) {
    final parsedLinks = <BookingLink>[];
    if (json['bookingLinks'] case final List<dynamic> links) {
      for (final link in links) {
        if (link is Map<String, dynamic>) {
          final url = normalizeBookingUrl(link['url']?.toString() ?? '');
          if (url.isNotEmpty) {
            parsedLinks.add(
              BookingLink(name: link['name']?.toString() ?? '', url: url),
            );
          }
        }
      }
    }

    final venue = normalizeVenueName(json['venue']?.toString() ?? '');
    final rawDistrict = json['district']?.toString() ?? '';
    final district = (rawDistrict.isEmpty || rawDistrict == '전체')
        ? mapVenueToDistrict(venue)
        : rawDistrict;
    final stateStr = json['state']?.toString() ?? '';
    final rawCast = json['cast']?.toString().trim() ?? '';

    return PerformanceDetail(
      id: (json['id'] ?? json['kopisId'])?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      startDate: json['startDate']?.toString() ?? '',
      endDate: json['endDate']?.toString() ?? '',
      venue: venue,
      cast: rawCast.isNotEmpty ? rawCast : '출연진 정보 없음',
      runtime: json['runtime']?.toString() ?? '',
      timeGuidance: json['timeGuidance']?.toString() ?? '',
      ageLimit: json['ageLimit']?.toString() ?? '전체관람가',
      price: _normalizePrice(json['price']),
      posterUrl: normalizeMediaUrl(json['posterUrl']?.toString() ?? ''),
      genre: json['genre']?.toString() ?? '',
      state: stateStr.isNotEmpty ? stateStr : '공연예정',
      district: district,
      bookingLinks: parsedLinks,
      detailImages: switch (json['detailImages']) {
        final List<dynamic> images =>
          images
              .map((e) => normalizeMediaUrl(e.toString()))
              .where((url) => url.isNotEmpty)
              .toList(),
        _ => const [],
      },
    );
  }
}
