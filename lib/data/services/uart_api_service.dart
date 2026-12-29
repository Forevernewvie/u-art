import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:u_art/data/models/performance.dart';

class UartApiService {
  final String baseUrl;
  final http.Client _client;

  UartApiService(String rawBaseUrl, {http.Client? client})
    : baseUrl = rawBaseUrl.trim().replaceAll(RegExp(r'/+$'), ''),
      _client = client ?? http.Client();

  void close() {
    _client.close();
  }

  Future<List<Performance>> getPerformances({
    String? genre,
    String? venue,
    String? q,
    String? stdate,
    String? eddate,
    String? district,
  }) async {
    final queryParams = <String, String>{};
    if (genre != null && genre.isNotEmpty) queryParams['genre'] = genre;
    if (venue != null && venue.isNotEmpty) queryParams['venue'] = venue;
    if (q != null && q.isNotEmpty) queryParams['q'] = q;
    if (stdate != null && stdate.isNotEmpty) queryParams['stdate'] = stdate;
    if (eddate != null && eddate.isNotEmpty) queryParams['eddate'] = eddate;
    if (district != null && district.isNotEmpty) {
      queryParams['district'] = district;
    }

    final uri = Uri.parse(
      '$baseUrl/api/performances',
    ).replace(queryParameters: queryParams.isEmpty ? null : queryParams);

    final response = await _client.get(uri);

    if (response.statusCode == 200) {
      final decoded = json.decode(
        utf8.decode(response.bodyBytes, allowMalformed: true),
      );
      if (decoded is! List<dynamic>) {
        throw const FormatException('Unexpected performances response format');
      }
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(Performance.fromJson)
          .where((p) => p.id.isNotEmpty)
          .toList();
    }
    throw Exception(
      'Failed to load performances from U-Art API (HTTP ${response.statusCode})',
    );
  }

  Future<PerformanceDetail> getPerformanceDetail(String id) async {
    final uri = Uri.parse(
      '$baseUrl/api/performances/${Uri.encodeComponent(id)}',
    );
    final response = await _client.get(uri);

    if (response.statusCode == 200) {
      final decoded = json.decode(
        utf8.decode(response.bodyBytes, allowMalformed: true),
      );
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Unexpected detail response format');
      }
      return PerformanceDetail.fromJson(decoded);
    }
    throw Exception(
      'Failed to load performance detail from U-Art API (HTTP ${response.statusCode})',
    );
  }

  Future<List<PerformanceDetail>> getPerformancesByIds(List<String> ids) async {
    final cleaned = ids
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList();
    if (cleaned.isEmpty) return [];

    final results = <PerformanceDetail>[];
    for (var i = 0; i < cleaned.length; i += 100) {
      final chunk = cleaned.sublist(
        i,
        i + 100 > cleaned.length ? cleaned.length : i + 100,
      );
      final uri = Uri.parse(
        '$baseUrl/api/performances',
      ).replace(queryParameters: {'ids': chunk.join(',')});
      final response = await _client.get(uri);
      if (response.statusCode != 200) {
        throw Exception(
          'Failed to batch-load performances from U-Art API (HTTP ${response.statusCode})',
        );
      }
      final decoded = json.decode(
        utf8.decode(response.bodyBytes, allowMalformed: true),
      );
      if (decoded is! List<dynamic>) {
        throw const FormatException('Unexpected batch response format');
      }
      results.addAll(
        decoded
            .whereType<Map<String, dynamic>>()
            .map(PerformanceDetail.fromJson)
            .where((p) => p.id.isNotEmpty),
      );
    }
    return results;
  }
}
