import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infra_assist/core/config/app_config.dart';
import 'package:infra_assist/core/network/api_client.dart';
import 'package:infra_assist/core/network/sse_parser.dart';
import 'package:infra_assist/features/auth/auth_repository.dart';

typedef _AdapterHandler =
    Future<ResponseBody> Function(
      RequestOptions options,
      Stream<Uint8List>? requestStream,
      Future<void>? cancelFuture,
    );

class _MockDioAdapter implements HttpClientAdapter {
  _MockDioAdapter(this.handler);

  final _AdapterHandler handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options, requestStream, cancelFuture);

  @override
  void close({bool force = false}) {}
}

void main() {
  final testConfig = AppConfig.fromValues(
    supabaseUrl: 'https://example.supabase.co',
    supabasePublishableKey: 'sb_publishable_test_key',
    apiBaseUrl: 'http://localhost:8080',
  );

  group('SseStreamParser', () {
    test('parses SSE events across split chunks and CRLF framing', () async {
      final controller = StreamController<List<int>>();
      final eventsFuture = SseStreamParser.transform(
        controller.stream,
      ).toList();

      controller.add(utf8.encode('event: meta\r\ndata: {"conversationId":'));
      controller.add(utf8.encode('"conv-1"}\r\n\r\n: keepalive\r\n\r\n'));
      controller.add(
        utf8.encode('event: token\ndata: {"text":"Check DNS"}\n\n'),
      );
      controller.add(utf8.encode('event: done\ndata: {"status":"answered"}'));
      await controller.close();

      final events = await eventsFuture;
      expect(events, hasLength(3));
      expect(events[0].event, 'meta');
      expect(events[0].data['conversationId'], 'conv-1');
      expect(events[1].event, 'token');
      expect(events[1].data['text'], 'Check DNS');
      expect(events[2].event, 'done');
      expect(events[2].data['status'], 'answered');
    });
  });

  group('Password reset redirect helper', () {
    test(
      'uses HTTPS web origin on Web and custom scheme deep link on Android',
      () {
        expect(
          buildPasswordResetRedirectUrl(
            overrideIsWeb: true,
            baseUri: Uri.parse('https://infraassist.web.app/login'),
          ),
          'https://infraassist.web.app/auth/update-password',
        );
        expect(
          buildPasswordResetRedirectUrl(overrideIsWeb: false),
          'io.infraassist.app://reset-password',
        );
      },
    );
  });

  group('DioInfraApiClient', () {
    test(
      'streams incremental SSE chat frames through Dio ResponseType.stream',
      () async {
        final dio = Dio(BaseOptions(baseUrl: 'http://localhost:8080/api/v1'));
        dio.httpClientAdapter = _MockDioAdapter((options, _, _) async {
          expect(options.path, '/chat');
          expect(options.headers['Authorization'], 'Bearer jwt-123');
          final stream = Stream<Uint8List>.fromIterable(<Uint8List>[
            Uint8List.fromList(
              utf8.encode('event: meta\ndata: {"conversationId":"c1"}\n\n'),
            ),
            Uint8List.fromList(
              utf8.encode('event: token\ndata: {"text":"Step 1 [S1]"}\n\n'),
            ),
            Uint8List.fromList(
              utf8.encode(
                'event: done\ndata: {"messageId":"m1","status":"answered","citations":[{"label":"S1","chunkId":"ch1"}]}\n\n',
              ),
            ),
          ]);
          return ResponseBody(
            stream,
            200,
            headers: <String, List<String>>{
              'content-type': <String>['text/event-stream'],
            },
          );
        });

        final client = DioInfraApiClient(
          config: testConfig,
          readAccessToken: () async => 'jwt-123',
          dio: dio,
        );

        final events = await client
            .streamChat(question: 'How do I check DNS forwarders?')
            .toList();
        expect(events.map((e) => e.event).toList(), ['meta', 'token', 'done']);
        expect(events[1].data['text'], 'Step 1 [S1]');
      },
    );

    test(
      'maps 429 rate-limit, 429 quota, and 503 cold-start responses clearly',
      () async {
        Future<void> expectStreamFailure(
          int status,
          String body,
          ApiFailureKind expectedKind,
        ) async {
          final dio = Dio(BaseOptions(baseUrl: 'http://localhost:8080/api/v1'));
          dio.httpClientAdapter = _MockDioAdapter((_, _, _) async {
            return ResponseBody.fromString(
              body,
              status,
              headers: <String, List<String>>{
                'content-type': <String>['application/json'],
                'retry-after': <String>['15'],
              },
            );
          });
          final client = DioInfraApiClient(
            config: testConfig,
            readAccessToken: () async => 'jwt-123',
            dio: dio,
          );

          await expectLater(
            client.streamChat(question: 'test').toList(),
            throwsA(
              isA<ApiFailure>().having((f) => f.kind, 'kind', expectedKind),
            ),
          );
        }

        await expectStreamFailure(
          429,
          '{"error":{"code":"QUOTA_EXCEEDED","message":"Daily limit reached"}}',
          ApiFailureKind.quotaExceeded,
        );
        await expectStreamFailure(
          429,
          '{"error":{"code":"RATE_LIMITED","message":"Slow down"}}',
          ApiFailureKind.rateLimited,
        );
        await expectStreamFailure(
          503,
          'Service temporarily unavailable',
          ApiFailureKind.serverWakingUp,
        );
      },
    );
  });
}
