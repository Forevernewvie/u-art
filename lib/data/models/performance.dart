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
  });

  factory Performance.fromJson(Map<String, dynamic> json) {
    return Performance(
      id: (json['id'] ?? json['kopisId'])?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      startDate: json['startDate']?.toString() ?? '',
      endDate: json['endDate']?.toString() ?? '',
      venue: json['venue']?.toString() ?? '',
      posterUrl: normalizeMediaUrl(json['posterUrl']?.toString() ?? ''),
      genre: json['genre']?.toString() ?? '',
      state: json['state']?.toString() ?? '공연예정',
      district: json['district']?.toString() ?? '전체',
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
          parsedLinks.add(
            BookingLink(
              name: link['name']?.toString() ?? '',
              url: link['url']?.toString() ?? '',
            ),
          );
        }
      }
    }

    final stateStr = json['state']?.toString() ?? '';
    final rawCast = json['cast']?.toString().trim() ?? '';

    return PerformanceDetail(
      id: (json['id'] ?? json['kopisId'])?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      startDate: json['startDate']?.toString() ?? '',
      endDate: json['endDate']?.toString() ?? '',
      venue: json['venue']?.toString() ?? '',
      cast: rawCast.isNotEmpty ? rawCast : '출연진 정보 없음',
      runtime: json['runtime']?.toString() ?? '',
      timeGuidance: json['timeGuidance']?.toString() ?? '',
      ageLimit: json['ageLimit']?.toString() ?? '전체관람가',
      price: _normalizePrice(json['price']),
      posterUrl: normalizeMediaUrl(json['posterUrl']?.toString() ?? ''),
      genre: json['genre']?.toString() ?? '',
      state: stateStr.isNotEmpty ? stateStr : '공연예정',
      district: json['district']?.toString() ?? '전체',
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
