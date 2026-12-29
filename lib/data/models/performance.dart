import 'package:xml/xml.dart';

const String _defaultPriceFallback = '공연장/기획사 문의';

String _normalizePrice(Object? raw) {
  final value = raw?.toString().trim();
  if (value != null && value.isNotEmpty && value != 'None' && value != 'null') {
    return value;
  }
  return _defaultPriceFallback;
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
      posterUrl: json['posterUrl']?.toString() ?? '',
      genre: json['genre']?.toString() ?? '',
      state: json['state']?.toString() ?? '공연예정',
      district: json['district']?.toString() ?? '전체',
    );
  }

  factory Performance.fromXml(XmlElement node) {
    return Performance(
      id: node.findElements('mt20id').firstOrNull?.innerText ?? '',
      title: node.findElements('prfnm').firstOrNull?.innerText ?? '',
      startDate: node.findElements('prfpdfrom').firstOrNull?.innerText ?? '',
      endDate: node.findElements('prfpdto').firstOrNull?.innerText ?? '',
      venue: node.findElements('fcltynm').firstOrNull?.innerText ?? '',
      posterUrl: node.findElements('poster').firstOrNull?.innerText ?? '',
      genre: node.findElements('genrenm').firstOrNull?.innerText ?? '',
      state: node.findElements('prfstate').firstOrNull?.innerText ?? '',
      district: '전체',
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

    return PerformanceDetail(
      id: (json['id'] ?? json['kopisId'])?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      startDate: json['startDate']?.toString() ?? '',
      endDate: json['endDate']?.toString() ?? '',
      venue: json['venue']?.toString() ?? '',
      cast: json['cast']?.toString() ?? '출연진 정보 없음',
      runtime: json['runtime']?.toString() ?? '',
      timeGuidance: json['timeGuidance']?.toString() ?? '',
      ageLimit: json['ageLimit']?.toString() ?? '전체관람가',
      price: _normalizePrice(json['price']),
      posterUrl: json['posterUrl']?.toString() ?? '',
      genre: json['genre']?.toString() ?? '',
      state: stateStr.isNotEmpty ? stateStr : '공연예정',
      district: json['district']?.toString() ?? '전체',
      bookingLinks: parsedLinks,
      detailImages: switch (json['detailImages']) {
        final List<dynamic> images => images.map((e) => e.toString()).toList(),
        _ => const [],
      },
    );
  }

  factory PerformanceDetail.fromXml(XmlElement node) {
    final title = node.findElements('prfnm').firstOrNull?.innerText ?? '';
    final venue = node.findElements('fcltynm').firstOrNull?.innerText ?? '';

    final parsedLinks = <BookingLink>[];
    final relatesElements = node
        .findElements('relates')
        .expand((r) => r.findElements('relate'));
    for (final r in relatesElements) {
      final name =
          r.findElements('relatenm').firstOrNull?.innerText.trim() ?? '';
      final url =
          r.findElements('relateurl').firstOrNull?.innerText.trim() ?? '';
      if (url.isNotEmpty && url.startsWith('http')) {
        parsedLinks.add(
          BookingLink(name: name.isNotEmpty ? name : '예매처 바로가기', url: url),
        );
      }
    }

    if (parsedLinks.isEmpty) {
      if (venue.contains('울산문화예술회관')) {
        parsedLinks.add(
          const BookingLink(
            name: '울산문화예술회관 공식 예매',
            url: 'https://ucac.ulsan.go.kr',
          ),
        );
      } else if (venue.contains('중구문화의전당') ||
          venue.contains('함월홀') ||
          venue.contains('달빛마루')) {
        parsedLinks.add(
          const BookingLink(
            name: '중구문화의전당 공식 예매',
            url: 'https://artscenter.junggu.ulsan.kr/01_Menu/01.do',
          ),
        );
      } else {
        parsedLinks.add(
          BookingLink(
            name: '인터파크 티켓 검색',
            url:
                'https://tickets.interpark.com/search?keyword=${Uri.encodeComponent(title)}',
          ),
        );
      }
    }

    return PerformanceDetail(
      id: node.findElements('mt20id').firstOrNull?.innerText ?? '',
      title: title,
      startDate: node.findElements('prfpdfrom').firstOrNull?.innerText ?? '',
      endDate: node.findElements('prfpdto').firstOrNull?.innerText ?? '',
      venue: venue,
      cast: node.findElements('prfcast').firstOrNull?.innerText ?? '',
      runtime: node.findElements('prfruntime').firstOrNull?.innerText ?? '',
      timeGuidance:
          node.findElements('dtguidance').firstOrNull?.innerText ?? '',
      ageLimit: node.findElements('prfage').firstOrNull?.innerText ?? '',
      price: _normalizePrice(
        node.findElements('pcseguidance').firstOrNull?.innerText,
      ),
      posterUrl: node.findElements('poster').firstOrNull?.innerText ?? '',
      genre: node.findElements('genrenm').firstOrNull?.innerText ?? '',
      state: node.findElements('prfstate').firstOrNull?.innerText ?? '',
      district: '전체',
      bookingLinks: parsedLinks,
      detailImages: node
          .findElements('styurls')
          .expand((s) => s.findElements('styurl'))
          .map((e) => e.innerText.trim())
          .where((url) => url.isNotEmpty)
          .toList(),
    );
  }
}
