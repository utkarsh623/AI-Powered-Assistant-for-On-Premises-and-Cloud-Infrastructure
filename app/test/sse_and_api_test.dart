import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infra_assist/core/config/app_config.dart';
import 'package:infra_assist/core/models/admin_models.dart';
import 'package:infra_assist/core/models/evaluation_models.dart';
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
    test('handles CRLF split exactly at packet boundaries', () async {
      final bytes = utf8.encode(
        'event: token\r\ndata: {"text":"café"}\r\n\r\n',
      );
      final events = await SseStreamParser.transform(
        Stream.fromIterable(bytes.map((b) => <int>[b])),
      ).toList();
      expect(events.single.event, 'token');
      expect(events.single.data['text'], 'café');
    });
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
      'email signup returns to the app without leaking old URL parameters',
      () {
        expect(
          buildConfirmationRedirectUrl(
            overrideIsWeb: true,
            baseUri: Uri.parse(
              'https://infraassist.web.app:8443/signup?code=old#type=recovery',
            ),
          ),
          'https://infraassist.web.app:8443/',
        );
        expect(
          buildConfirmationRedirectUrl(overrideIsWeb: false),
          'io.infraassist.app://confirm-email',
        );
        expect(
          buildConfirmationRedirectUrl(overrideIsWeb: false),
          isNot(buildPasswordResetRedirectUrl(overrideIsWeb: false)),
        );
      },
    );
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

    test(
      'uploads multipart document with progress callback and parses outcome',
      () async {
        final dio = Dio(BaseOptions(baseUrl: 'http://localhost:8080/api/v1'));
        String? capturedContentType;
        var bodyBytesRead = 0;

        dio.httpClientAdapter = _MockDioAdapter((
          options,
          requestStream,
          _,
        ) async {
          expect(options.path, '/admin/documents/upload');
          expect(options.method, 'POST');
          capturedContentType = options.contentType;
          if (requestStream != null) {
            await for (final chunk in requestStream) {
              bodyBytesRead += chunk.length;
            }
          }
          return ResponseBody.fromString(
            jsonEncode(<String, dynamic>{
              'ingestion': <String, dynamic>{
                'action': 'indexed',
                'documentId': 'doc-42',
                'jobId': 'job-42',
                'title': 'WinRM TLS Guide',
                'docType': 'markdown',
                'chunkCount': 4,
                'totalTokens': 910,
              },
            }),
            201,
            headers: <String, List<String>>{
              'content-type': <String>['application/json'],
            },
          );
        });

        final client = DioInfraApiClient(
          config: testConfig,
          readAccessToken: () async => 'jwt-admin',
          dio: dio,
        );

        final progressSteps = <double>[];
        final outcome = await client.uploadAdminDocument(
          file: PickedDocFile(
            name: 'winrm.md',
            bytes: Uint8List.fromList(utf8.encode('# WinRM\nEnable listener.')),
            sizeBytes: 25,
          ),
          product: 'Windows Server',
          version: '2022',
          forceReindex: false,
          onSendProgress: (sent, total) {
            if (total > 0) {
              progressSteps.add(sent / total);
            }
          },
        );

        expect(capturedContentType, contains('multipart/form-data'));
        expect(bodyBytesRead, greaterThan(25));
        expect(outcome.documentId, 'doc-42');
        expect(outcome.chunkCount, 4);
        expect(outcome.totalTokens, 910);
      },
    );

    test(
      'patches document metadata with nullable sourceUrl and parses coverage & feedback',
      () async {
        final dio = Dio(BaseOptions(baseUrl: 'http://localhost:8080/api/v1'));
        dio.httpClientAdapter = _MockDioAdapter((
          options,
          requestStream,
          _,
        ) async {
          if (options.path == '/admin/documents/doc-1' &&
              options.method == 'PATCH') {
            final bodyText = requestStream == null
                ? ''
                : utf8.decode(
                    await requestStream.expand((chunk) => chunk).toList(),
                  );
            final decoded = jsonDecode(bodyText) as Map<String, dynamic>;
            expect(decoded.containsKey('sourceUrl'), isTrue);
            expect(decoded['sourceUrl'], isNull);
            expect(decoded['title'], 'Updated Guide');
            return ResponseBody.fromString(
              jsonEncode(<String, dynamic>{
                'document': <String, dynamic>{
                  'id': 'doc-1',
                  'title': 'Updated Guide',
                  'source_url': null,
                  'product': 'Azure',
                  'version': 'current',
                  'doc_type': 'pdf',
                  'status': 'ready',
                  'content_hash': 'abcd1234',
                },
              }),
              200,
              headers: <String, List<String>>{
                'content-type': <String>['application/json'],
              },
            );
          }

          if (options.path == '/admin/coverage') {
            return ResponseBody.fromString(
              jsonEncode(<String, dynamic>{
                'coverage': <String, dynamic>{
                  'totals': <String, dynamic>{
                    'documents': 2,
                    'readyDocuments': 1,
                    'pendingDocuments': 0,
                    'failedDocuments': 1,
                    'chunks': 14,
                    'totalTokens': 3200,
                  },
                  'byDocType': <String, dynamic>{'pdf': 1, 'html': 1},
                  'byProduct': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'product': 'Windows Server',
                      'version': '2022',
                      'documentCount': 2,
                      'readyCount': 1,
                      'chunkCount': 14,
                      'tokenCount': 3200,
                    },
                  ],
                  'scenarioChecks': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'scenario': 'DNS resolution failure',
                      'matchedProducts': <String>['Windows Server'],
                      'readyDocuments': 1,
                      'readyChunks': 14,
                      'covered': true,
                    },
                  ],
                },
              }),
              200,
              headers: <String, List<String>>{
                'content-type': <String>['application/json'],
              },
            );
          }

          if (options.path == '/admin/feedback') {
            expect(options.queryParameters['rating'], -1);
            return ResponseBody.fromString(
              jsonEncode(<String, dynamic>{
                'feedback': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'id': 'fb-1',
                    'message_id': 'msg-1',
                    'user_id': 'user-1',
                    'rating': -1,
                    'comment': 'Missing port 53 TCP check.',
                    'created_at': '2026-12-13T12:00:00Z',
                    'messages': <String, dynamic>{
                      'id': 'msg-1',
                      'mode': 'rag',
                      'status': 'answered',
                      'content': 'Check UDP 53 first.',
                      'model': 'gemini-3.8-flash',
                      'citations_verified': true,
                    },
                  },
                ],
              }),
              200,
              headers: <String, List<String>>{
                'content-type': <String>['application/json'],
              },
            );
          }

          throw StateError('Unexpected path ${options.path}');
        });

        final client = DioInfraApiClient(
          config: testConfig,
          readAccessToken: () async => 'jwt-admin',
          dio: dio,
        );

        final updated = await client.updateAdminDocument(
          documentId: 'doc-1',
          title: 'Updated Guide',
          product: 'Azure',
          version: 'current',
          clearSourceUrl: true,
        );
        expect(updated.title, 'Updated Guide');
        expect(updated.sourceUrl, isNull);

        final coverage = await client.fetchAdminCoverage();
        expect(coverage.totals.documents, 2);
        expect(coverage.totals.chunks, 14);
        expect(coverage.scenarioChecks.first.covered, isTrue);

        final feedback = await client.listAdminFeedback(rating: -1);
        expect(feedback, hasLength(1));
        expect(feedback.first.rating, -1);
        expect(feedback.first.comment, 'Missing port 53 TCP check.');
        expect(feedback.first.citationsVerified, isTrue);
      },
    );

    test(
      'executes evaluation runs, parses separate human vs AI scores, updates failure labels, and exports CSV',
      () async {
        final dio = Dio(BaseOptions(baseUrl: 'http://localhost:8080/api/v1'));
        dio.httpClientAdapter = _MockDioAdapter((options, _, _) async {
          if (options.path == '/admin/evaluation/runs' &&
              options.method == 'POST') {
            return ResponseBody.fromString(
              jsonEncode(<String, dynamic>{
                'run': <String, dynamic>{
                  'id': 'run-1',
                  'name': 'Hybrid Thesis Run',
                  'mode': 'hybrid',
                  'chat_model': 'gemini-3.8-flash',
                  'embed_model': 'gemini-embedding-2',
                  'settings_json': <String, dynamic>{'split': 'test'},
                  'status': 'running',
                },
              }),
              202,
              headers: <String, List<String>>{
                'content-type': <String>['application/json'],
              },
            );
          }

          if (options.path == '/admin/evaluation/runs/run-1/execute') {
            return ResponseBody.fromString(
              jsonEncode(<String, dynamic>{
                'run': <String, dynamic>{
                  'id': 'run-1',
                  'name': 'Hybrid Thesis Run',
                  'mode': 'hybrid',
                  'chat_model': 'gemini-3.8-flash',
                  'embed_model': 'gemini-embedding-2',
                  'settings_json': <String, dynamic>{'split': 'test'},
                  'status': 'completed',
                },
                'summary': <String, dynamic>{
                  'totalQuestions': 2,
                  'supportableQuestions': 1,
                  'unsupportedQuestions': 1,
                  'errorCount': 0,
                  'hitAtKCount': 1,
                  'hitRateAtK': 1.0,
                  'mrr': 1.0,
                  'meanCitationSupportRate': 0.9,
                  'refusalTotal': 1,
                  'refusalCorrectCount': 1,
                  'correctRefusalRate': 1.0,
                  'medianLatencyMs': 320,
                  'p95LatencyMs': 480,
                  'humanScores': <String, dynamic>{
                    'reviewCount': 2,
                    'scoredResultsCount': 1,
                    'avgCorrectness': 1.5,
                    'avgClarity': 2.0,
                  },
                  'aiJudgeScores': <String, dynamic>{
                    'scoreCount': 1,
                    'scoredResultsCount': 1,
                    'avgCorrectness': 1.0,
                    'avgClarity': 1.0,
                  },
                  'failureBreakdown': <String, dynamic>{
                    'missing_source': 0,
                    'irrelevant_retrieval': 0,
                    'ambiguous_query': 0,
                    'outdated_document': 0,
                    'unsupported_inference': 0,
                    'unclear_instructions': 1,
                  },
                },
                'results': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'id': 'res-1',
                    'run_id': 'run-1',
                    'question_id': 'q-1',
                    'answer': 'Run Resolve-DnsName [S1].',
                    'status': 'answered',
                    'retrieved_chunk_ids': <String>['c-1'],
                    'latency_ms': 320,
                    'hit_at_k': true,
                    'mrr': 1.0,
                    'citation_support_rate': 0.9,
                    'refusal_correct': true,
                    'failure_label': 'unclear_instructions',
                    'eval_questions': <String, dynamic>{
                      'category': 'setup',
                      'product': 'Windows Server',
                      'version': '2022',
                      'question_text': 'How to verify DNS?',
                      'is_unsupported': false,
                      'split': 'test',
                    },
                    'eval_scores': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'id': 'sc-h',
                        'reviewer_id': 'u-1',
                        'correctness': 2,
                        'clarity': 2,
                        'is_ai_judge': false,
                      },
                      <String, dynamic>{
                        'id': 'sc-ai',
                        'reviewer_id': 'u-1',
                        'correctness': 1,
                        'clarity': 1,
                        'is_ai_judge': true,
                      },
                    ],
                  },
                ],
              }),
              200,
              headers: <String, List<String>>{
                'content-type': <String>['application/json'],
              },
            );
          }

          if (options.path == '/admin/evaluation/runs/export-summary') {
            return ResponseBody.fromString(
              'run_id,run_name,mode\r\nrun-1,Hybrid Thesis Run,hybrid',
              200,
              headers: <String, List<String>>{
                'content-type': <String>['text/csv; charset=utf-8'],
              },
            );
          }

          throw StateError('Unexpected path ${options.path}');
        });

        final client = DioInfraApiClient(
          config: testConfig,
          readAccessToken: () async => 'jwt-admin',
          dio: dio,
        );

        final details = await client.createAndExecuteEvalRun(
          name: 'Hybrid Thesis Run',
          mode: 'hybrid',
          split: 'test',
        );
        expect(details.run.status, 'completed');
        expect(details.summary.humanScores.avgCorrectness, 1.5);
        expect(details.summary.aiJudgeScores.avgCorrectness, 1.0);
        expect(details.results.first.humanScores, hasLength(1));
        expect(details.results.first.aiJudgeScores, hasLength(1));

        final csv = await client.exportEvalSummaryCsv();
        expect(csv, contains('Hybrid Thesis Run'));
        expect(kEvalFailureLabels, contains('missing_source'));
      },
    );

    test(
      'uploads synthetic log file, inspects redacted signals, and approves troubleshooting',
      () async {
        final dio = Dio(BaseOptions(baseUrl: 'http://localhost:8080/api/v1'));
        dio.httpClientAdapter = _MockDioAdapter((options, _, _) async {
          if (options.path == '/logs/upload') {
            return ResponseBody.fromString(
              jsonEncode(<String, dynamic>{
                'analysis': <String, dynamic>{
                  'filename': 'synthetic.log',
                  'redactedText': 'ERROR Event ID 1014 [REDACTED_HOST]',
                  'extractedSignals': <String, dynamic>{
                    'timestamps': <String>['2026-12-13T10:14:05Z'],
                    'levels': <String>['ERROR'],
                    'errorCodes': <String>['0x80090322'],
                    'eventIds': <String>['1014'],
                    'nearbyLines': <String>[
                      'L1: ERROR Event ID 1014 [REDACTED_HOST]',
                    ],
                    'totalLines': 1,
                  },
                  'redactionCount': 2,
                  'redactionBreakdown': <String, dynamic>{
                    'passwords': 0,
                    'keysAndTokens': 0,
                    'emails': 0,
                    'ips': 1,
                    'hostnames': 1,
                  },
                  'suggestedQuery': 'Check Event ID 1014',
                  'rawDeleted': true,
                  'externalCallMade': false,
                },
              }),
              200,
              headers: <String, List<String>>{
                'content-type': <String>['application/json'],
              },
            );
          }

          if (options.path == '/logs/troubleshoot') {
            return ResponseBody.fromString(
              jsonEncode(<String, dynamic>{
                'troubleshooting': <String, dynamic>{
                  'filename': 'synthetic.log',
                  'sanitizedLogUsed': 'ERROR Event ID 1014 [REDACTED_HOST]',
                  'status': 'answered',
                  'answer': '## Summary\nCheck DNS server port 53 [S1].',
                  'citations': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'citationLabel': 'S1',
                      'chunkId': 'ch-dns-1',
                      'documentId': 'doc-dns-1',
                      'documentTitle': 'DNS Client Resolution Timeouts',
                      'product': 'Windows Server',
                      'version': '2022',
                      'headingPath': 'Timeouts',
                      'content': 'Check UDP/TCP port 53.',
                      'rank': 1,
                      'score': 0.9,
                    },
                  ],
                  'citationsVerified': true,
                  'extractedSignals': <String, dynamic>{
                    'timestamps': <String>[],
                    'levels': <String>['ERROR'],
                    'errorCodes': <String>[],
                    'eventIds': <String>['1014'],
                    'nearbyLines': <String>[],
                    'totalLines': 1,
                  },
                  'additionalRedactionCount': 0,
                  'rawDeleted': true,
                  'externalCallMade': true,
                },
              }),
              200,
              headers: <String, List<String>>{
                'content-type': <String>['application/json'],
              },
            );
          }

          throw StateError('Unexpected path ${options.path}');
        });

        final client = DioInfraApiClient(
          config: testConfig,
          readAccessToken: () async => 'jwt-user',
          dio: dio,
        );

        final analysis = await client.uploadLogFile(
          file: PickedDocFile(
            name: 'synthetic.log',
            bytes: Uint8List.fromList(
              utf8.encode('ERROR 10.0.0.1 dc01.corp.com'),
            ),
            sizeBytes: 28,
          ),
        );
        expect(analysis.rawDeleted, isTrue);
        expect(analysis.externalCallMade, isFalse);
        expect(analysis.extractedSignals.eventIds, contains('1014'));

        final result = await client.troubleshootApprovedLog(
          filename: analysis.filename,
          approvedRedactedText: analysis.redactedText,
        );
        expect(result.status, 'answered');
        expect(result.citationsVerified, isTrue);
        expect(result.citations, hasLength(1));
      },
    );
  });
}
