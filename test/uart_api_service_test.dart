import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';

import 'package:u_art/data/services/uart_api_service.dart';
import 'uart_api_service_test.mocks.dart';

@GenerateMocks([http.Client])
void main() {
  group('UartApiService', () {
    late UartApiService service;
    late MockClient mockClient;

    setUp(() {
      mockClient = MockClient();
      service = UartApiService('http://test', client: mockClient);
    });

    test('getPerformances returns list of Performance on success', () async {
      final jsonResponse = [
        {
          "id": "PF123",
          "title": "Test Title",
          "startDate": "2023.01.01",
          "endDate": "2023.12.31",
          "venue": "Test Venue",
          "posterUrl": "http://test.com/poster.jpg",
          "genre": "Musical",
          "state": "Playing",
        },
      ];

      when(mockClient.get(any)).thenAnswer(
        (_) async =>
            http.Response.bytes(utf8.encode(json.encode(jsonResponse)), 200),
      );

      final result = await service.getPerformances(
        stdate: '20230101',
        eddate: '20231231',
        venue: 'test_venue',
        genre: 'Musical',
      );

      expect(result.length, 1);
      expect(result.first.id, 'PF123');
      expect(result.first.title, 'Test Title');
      verify(mockClient.get(any, headers: null)).called(1);
    });

    test('getPerformances throws on error', () async {
      when(
        mockClient.get(any),
      ).thenAnswer((_) async => http.Response('Error', 404));

      expect(
        () => service.getPerformances(stdate: 'a', eddate: 'b'),
        throwsException,
      );
    });

    test('getPerformanceDetail returns PerformanceDetail on success', () async {
      final jsonResponse = {
        "id": "PF123",
        "title": "Test Title",
        "startDate": "2023.01.01",
        "endDate": "2023.12.31",
        "venue": "Test Venue",
        "cast": "Test Cast",
        "runtime": "120m",
        "timeGuidance": "금요일(19:30)",
        "ageLimit": "All",
        "price": "10000",
        "posterUrl": "http://test.com/poster.jpg",
        "genre": "Musical",
        "state": "Playing",
        "bookingLinks": [
          {"name": "예매처", "url": "http://test.com/book"},
        ],
        "detailImages": ["http://test.com/detail.jpg"],
      };

      when(mockClient.get(any)).thenAnswer(
        (_) async =>
            http.Response.bytes(utf8.encode(json.encode(jsonResponse)), 200),
      );

      final result = await service.getPerformanceDetail('PF123');

      expect(result.id, 'PF123');
      expect(result.title, 'Test Title');
      expect(result.cast, 'Test Cast');
      expect(result.timeGuidance, '금요일(19:30)');
      expect(result.bookingLinks.length, 1);
      expect(result.bookingLinks.first.name, '예매처');
      expect(result.detailImages.length, 1);
      verify(mockClient.get(any, headers: null)).called(1);
    });

    test('getPerformanceDetail throws on error', () async {
      when(
        mockClient.get(any),
      ).thenAnswer((_) async => http.Response('Error', 404));

      expect(() => service.getPerformanceDetail('PF123'), throwsException);
    });

    test(
      'getPerformances handles q, district, and invalid response shape',
      () async {
        when(
          mockClient.get(any),
        ).thenAnswer((_) async => http.Response('{}', 200));

        expect(
          () => service.getPerformances(q: '갈라', district: '남구'),
          throwsA(isA<FormatException>()),
        );

        final captured =
            verify(mockClient.get(captureAny)).captured.single as Uri;
        expect(captured.queryParameters['q'], '갈라');
        expect(captured.queryParameters['district'], '남구');
      },
    );

    test(
      'getPerformanceDetail throws FormatException on non-map JSON',
      () async {
        when(
          mockClient.get(any),
        ).thenAnswer((_) async => http.Response('[]', 200));

        expect(
          () => service.getPerformanceDetail('PF123'),
          throwsA(isA<FormatException>()),
        );
      },
    );

    test(
      'getPerformancesByIds deduplicates, chunks by 100, and handles empty',
      () async {
        expect(await service.getPerformancesByIds(['', '  ']), isEmpty);
        verifyNever(mockClient.get(any));

        final ids = List.generate(105, (i) => 'PF$i')..add('PF0');
        when(mockClient.get(any)).thenAnswer((invocation) async {
          final uri = invocation.positionalArguments.first as Uri;
          final batch = uri.queryParameters['ids']!.split(',');
          final body = batch
              .map(
                (id) => {
                  'id': id,
                  'title': 'T-$id',
                  'startDate': '2027.01.01',
                  'endDate': '2027.01.02',
                  'venue': 'V',
                  'posterUrl': '',
                  'genre': '클래식',
                  'state': '공연예정',
                  'aliases': ['old_$id'],
                },
              )
              .toList();
          return http.Response.bytes(utf8.encode(json.encode(body)), 200);
        });

        final results = await service.getPerformancesByIds(ids);
        expect(results.length, 105);
        expect(results.first.aliases, ['old_PF0']);

        final uris = verify(mockClient.get(captureAny)).captured.cast<Uri>();
        expect(uris.length, 2);
        expect(uris[0].queryParameters['ids']!.split(',').length, 100);
        expect(uris[1].queryParameters['ids']!.split(',').length, 5);
      },
    );

    test(
      'getPerformancesByIds throws on HTTP error and non-list JSON',
      () async {
        when(
          mockClient.get(any),
        ).thenAnswer((_) async => http.Response('Bad Request', 400));
        expect(() => service.getPerformancesByIds(['PF1']), throwsException);

        when(
          mockClient.get(any),
        ).thenAnswer((_) async => http.Response('{}', 200));
        expect(
          () => service.getPerformancesByIds(['PF1']),
          throwsA(isA<FormatException>()),
        );
        service.close();
      },
    );
  });
}
