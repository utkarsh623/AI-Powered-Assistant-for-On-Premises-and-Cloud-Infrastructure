import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infra_assist/core/config/app_config.dart';
import 'package:infra_assist/core/models/admin_models.dart';
import 'package:infra_assist/core/models/api_models.dart';
import 'package:infra_assist/core/models/evaluation_models.dart';
import 'package:infra_assist/core/models/log_models.dart';
import 'package:infra_assist/core/network/api_client.dart';
import 'package:infra_assist/core/network/sse_parser.dart';
import 'package:infra_assist/features/auth/auth_repository.dart';
import 'package:infra_assist/features/logs/logs_controller.dart';
import 'package:infra_assist/main.dart';
import 'package:integration_test/integration_test.dart';

class _E2EAuthRepository implements AuthRepository {
  final _controller = StreamController<AuthEventNotice>.broadcast();
  bool _signedIn = false;

  @override
  Stream<AuthEventNotice> get authEvents => _controller.stream;

  @override
  bool get hasCurrentSession => _signedIn;

  @override
  String? get currentUserId => _signedIn ? 'e2e-user-1' : null;

  @override
  String? get currentUserEmail => _signedIn ? 'operator@example.com' : null;

  @override
  Future<String?> getAccessToken() async => _signedIn ? 'e2e-jwt-token' : null;

  @override
  Future<void> signInWithPassword({
    required String email,
    required String password,
  }) async {
    _signedIn = true;
    _controller.add(
      AuthEventNotice(
        kind: AuthEventKind.signedIn,
        userId: 'e2e-user-1',
        email: email,
      ),
    );
  }

  @override
  Future<void> resendConfirmation({required String email}) async {}

  @override
  Future<bool> signUp({
    required String name,
    required String email,
    required String password,
  }) async => true;

  @override
  Future<void> sendPasswordResetEmail({required String email}) async {}

  @override
  Future<void> updatePassword({required String newPassword}) async {}

  @override
  Future<void> signOut() async {
    _signedIn = false;
    _controller.add(const AuthEventNotice(kind: AuthEventKind.signedOut));
  }

  @override
  void dispose() {
    unawaited(_controller.close());
  }
}

class _E2EApiClient implements InfraApiClient {
  int feedbackCalls = 0;
  int troubleshootCalls = 0;
  final List<ConversationSummary> _conversations = <ConversationSummary>[
    ConversationSummary(
      id: 'conv-e2e-1',
      title: 'DNS Forwarder Check',
      productFilter: 'Windows Server',
      versionFilter: '2022',
      createdAt: DateTime(2026, 12, 13, 10),
      updatedAt: DateTime(2026, 12, 13, 10, 30),
    ),
  ];

  @override
  Future<UserProfileBundle> fetchMe() async {
    return const UserProfileBundle(
      user: UserProfile(
        id: 'e2e-user-1',
        email: 'operator@example.com',
        name: 'E2E Operator',
        role: 'user',
      ),
      quota: QuotaStatus(dailyLimit: 50, usedToday: 1, remainingToday: 49),
    );
  }

  @override
  Future<List<ConversationSummary>> listConversations({
    int limit = 30,
    int offset = 0,
  }) async => List<ConversationSummary>.from(_conversations);

  @override
  Future<ConversationSummary> renameConversation({
    required String conversationId,
    required String title,
  }) async {
    final idx = _conversations.indexWhere((c) => c.id == conversationId);
    final updated = _conversations[idx].copyWith(title: title);
    _conversations[idx] = updated;
    return updated;
  }

  @override
  Future<void> deleteConversation(String conversationId) async {
    _conversations.removeWhere((c) => c.id == conversationId);
  }

  @override
  Future<ConversationHistoryResult> fetchConversationMessages(
    String conversationId,
  ) async {
    return ConversationHistoryResult(
      conversation: _conversations.first,
      messages: const <ChatMessageItem>[
        ChatMessageItem(
          id: 'hist-u1',
          role: 'user',
          content: 'Why are DNS forwarders timing out?',
        ),
        ChatMessageItem(
          id: 'hist-a1',
          role: 'assistant',
          content: '## Summary\nVerify port 53 reachability [S1].',
          citations: <CitationItem>[
            CitationItem(citationLabel: 'S1', chunkId: 'chunk-1', rank: 1),
          ],
        ),
      ],
    );
  }

  @override
  Future<ChunkDetail> fetchChunkDetail(String chunkId) async {
    return ChunkDetail(
      id: chunkId,
      documentId: 'doc-1',
      documentTitle: 'Troubleshooting DNS Client Resolution Timeouts',
      sourceUrl:
          'https://learn.microsoft.com/en-us/troubleshoot/windows-server/networking/dns-timeouts',
      product: 'Windows Server',
      version: '2022',
      headingPath: 'DNS > Checks',
      content: 'Run Resolve-DnsName 10.0.0.10 -TcpOnly on UDP/TCP port 53.',
      tokenCount: 22,
      retrievedAt: '2026-12-13T10:00:00Z',
    );
  }

  @override
  Future<void> submitFeedback({
    required String messageId,
    required int rating,
    String? comment,
  }) async {
    feedbackCalls += 1;
  }

  @override
  Stream<SseEvent> streamChat({
    required String question,
    String? conversationId,
    String? productFilter,
    String? versionFilter,
    String mode = 'rag',
    CancelToken? cancelToken,
    void Function()? onServerWakingUp,
  }) async* {
    yield const SseEvent(
      event: 'meta',
      data: <String, dynamic>{
        'conversationId': 'conv-e2e-1',
        'userMessageId': 'msg-u1',
      },
    );

    const markdown =
        '## Summary\nCheck DNS forwarders with Resolve-DnsName [S1].\n\n'
        '```powershell\nResolve-DnsName example.com -Server 10.0.0.10\n```';

    yield const SseEvent(
      event: 'token',
      data: <String, dynamic>{'text': markdown},
    );

    final citationsPayload = <Map<String, dynamic>>[
      <String, dynamic>{
        'citationLabel': 'S1',
        'chunkId': 'chunk-1',
        'documentId': 'doc-1',
        'documentTitle': 'Troubleshooting DNS Client Resolution Timeouts',
        'sourceUrl':
            'https://learn.microsoft.com/en-us/troubleshoot/windows-server/networking/dns-timeouts',
        'product': 'Windows Server',
        'version': '2022',
        'headingPath': 'DNS > Checks',
        'retrievedAt': '2026-12-13T10:00:00Z',
        'content':
            'Run Resolve-DnsName against your forwarder on port 53 [S1].',
        'rank': 1,
        'score': 0.91,
      },
    ];

    yield SseEvent(
      event: 'citations',
      data: <String, dynamic>{
        'messageId': 'msg-a1',
        'citations': citationsPayload,
        'citationsVerified': true,
        'invalidCitationsRemoved': const <String>[],
        'versionWarnings': const <Map<String, dynamic>>[],
      },
    );

    yield SseEvent(
      event: 'done',
      data: <String, dynamic>{
        'messageId': 'msg-a1',
        'conversationId': 'conv-e2e-1',
        'mode': mode,
        'status': 'answered',
        'model': 'gemini-3.8-flash',
        'latencyMs': 240,
        'citationsVerified': true,
        'content': markdown,
        'citations': citationsPayload,
        'versionWarnings': const <Map<String, dynamic>>[],
      },
    );
  }

  @override
  Future<LogAnalyzeResult> uploadLogFile({
    required PickedDocFile file,
    String? productFilter,
    String? versionFilter,
  }) => throw UnimplementedError();

  @override
  Future<LogAnalyzeResult> analyzeLogText({
    required String filename,
    required String content,
    String? productFilter,
    String? versionFilter,
  }) async {
    return LogAnalyzeResult(
      filename: filename,
      redactedText:
          '2026-12-13T10:14:04Z WARN Binding [REDACTED_HOST]:5986 from [REDACTED_IP]\n'
          '2026-12-13T10:14:05Z ERROR Event ID 1014 DNS Client Events timeout',
      extractedSignals: const ExtractedLogSignals(
        timestamps: <String>['2026-12-13T10:14:04Z'],
        levels: <String>['WARN', 'ERROR'],
        errorCodes: <String>['0x80090322'],
        eventIds: <String>['1014'],
        nearbyLines: <String>[
          'L2: 2026-12-13T10:14:05Z ERROR Event ID 1014 DNS Client Events timeout',
        ],
        totalLines: 2,
      ),
      redactionCount: 4,
      redactionBreakdown: const LogRedactionBreakdown(
        passwords: 1,
        keysAndTokens: 0,
        emails: 1,
        ips: 1,
        hostnames: 1,
      ),
      suggestedQuery: 'Event ID 1014 DNS Client Events timeout 0x80090322',
      rawDeleted: true,
      externalCallMade: false,
    );
  }

  @override
  Future<LogTroubleshootResult> troubleshootApprovedLog({
    required String filename,
    required String approvedRedactedText,
    String? userQuestion,
    String? productFilter,
    String? versionFilter,
  }) async {
    troubleshootCalls += 1;
    return LogTroubleshootResult(
      filename: filename,
      sanitizedLogUsed: approvedRedactedText,
      status: 'answered',
      answer: '## Summary\nEvent ID 1014 confirmed against approved log [S1].',
      citations: const <CitationItem>[
        CitationItem(
          citationLabel: 'S1',
          chunkId: 'chunk-1',
          documentId: 'doc-1',
          documentTitle: 'Troubleshooting DNS Client Resolution Timeouts',
          product: 'Windows Server',
          version: '2022',
          headingPath: 'DNS > Checks',
          retrievedAt: '2026-12-13T10:00:00Z',
          content: 'Check forwarder connectivity.',
          rank: 1,
          score: 0.91,
        ),
      ],
      citationsVerified: true,
      extractedSignals: const ExtractedLogSignals(
        timestamps: <String>['2026-12-13T10:14:04Z'],
        levels: <String>['ERROR'],
        errorCodes: <String>['0x80090322'],
        eventIds: <String>['1014'],
        nearbyLines: <String>[],
        totalLines: 2,
      ),
      additionalRedactionCount: 0,
      rawDeleted: true,
      externalCallMade: true,
    );
  }

  @override
  Future<List<AdminDocumentItem>> listAdminDocuments({
    String? status,
    String? product,
    int limit = 50,
  }) async => const <AdminDocumentItem>[];

  @override
  Future<IngestionOutcome> uploadAdminDocument({
    required PickedDocFile file,
    required String product,
    required String version,
    String? title,
    String? sourceUrl,
    bool forceReindex = false,
    int? targetTokens,
    int? overlapTokens,
    void Function(int sentBytes, int totalBytes)? onSendProgress,
  }) => throw UnimplementedError();

  @override
  Future<IngestionOutcome> importAdminDocumentUrl({
    required String sourceUrl,
    required String product,
    required String version,
    String? title,
    bool forceReindex = false,
    int? targetTokens,
    int? overlapTokens,
  }) => throw UnimplementedError();

  @override
  Future<AdminDocumentItem> updateAdminDocument({
    required String documentId,
    String? title,
    String? sourceUrl,
    bool clearSourceUrl = false,
    String? product,
    String? version,
  }) => throw UnimplementedError();

  @override
  Future<void> deleteAdminDocument(String documentId) async {}

  @override
  Future<IngestionOutcome?> reindexAdminDocument(String documentId) async =>
      null;

  @override
  Future<DocumentChunksResponse> listAdminDocumentChunks({
    required String documentId,
    int limit = 50,
    int offset = 0,
  }) => throw UnimplementedError();

  @override
  Future<List<IngestionJobItem>> listAdminIngestionJobs({
    String? documentId,
    String? status,
    int limit = 50,
  }) async => const <IngestionJobItem>[];

  @override
  Future<IngestionOutcome> resumeAdminIngestionJob(String jobId) =>
      throw UnimplementedError();

  @override
  Future<CoverageReportData> fetchAdminCoverage() => throw UnimplementedError();

  @override
  Future<List<AdminFeedbackItem>> listAdminFeedback({
    int? rating,
    int limit = 50,
  }) async => const <AdminFeedbackItem>[];

  @override
  Future<List<EvalQuestionItem>> listEvalQuestions({
    String? split,
    String? category,
  }) async => const <EvalQuestionItem>[];

  @override
  Future<EvalQuestionItem> createEvalQuestion({
    required String category,
    required String product,
    required String version,
    required String symptom,
    required String questionText,
    required String expectedChecks,
    String? expectedSource,
    required bool isUnsupported,
    String split = 'test',
  }) => throw UnimplementedError();

  @override
  Future<List<EvalRunItem>> listEvalRuns() async => const <EvalRunItem>[];

  @override
  Future<EvalRunDetails> createAndExecuteEvalRun({
    required String name,
    required String mode,
    String split = 'test',
    Map<String, dynamic>? settingsJson,
  }) => throw UnimplementedError();

  @override
  Future<EvalRunDetails> fetchEvalRunResults(String runId) =>
      throw UnimplementedError();

  @override
  Future<EvalScoreItem> submitEvalScore({
    required String resultId,
    required int correctness,
    required int clarity,
    String? notes,
  }) => throw UnimplementedError();

  @override
  Future<EvalResultItem> updateEvalResultFailureLabel({
    required String resultId,
    String? failureLabel,
  }) => throw UnimplementedError();

  @override
  Future<String> exportEvalRunCsv(String runId) async => '';

  @override
  Future<String> exportEvalSummaryCsv() async => '';
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final testConfig = AppConfig.fromValues(
    supabaseUrl: 'https://example.supabase.co',
    supabasePublishableKey: 'sb_publishable_test_key',
    apiBaseUrl: 'http://localhost:8080',
  );

  testWidgets(
    'complete E2E operator workflow: login -> ask -> feedback -> history -> logs -> sign out',
    (WidgetTester tester) async {
      final authRepo = _E2EAuthRepository();
      final apiClient = _E2EApiClient();
      addTearDown(authRepo.dispose);

      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appConfigProvider.overrideWithValue(testConfig),
            authRepositoryProvider.overrideWithValue(authRepo),
            apiClientProvider.overrideWithValue(apiClient),
          ],
          child: const InfraAssistApp(),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Login screen -> Sign in
      expect(find.text('Sign in to InfraAssist'), findsOneWidget);
      await tester.enterText(
        find.byType(TextFormField).at(0),
        'operator@example.com',
      );
      await tester.enterText(
        find.byType(TextFormField).at(1),
        'SecurePass123!',
      );
      await tester.tap(find.text('Sign in'));
      await tester.pumpAndSettle();

      // 2. Ask demo scenario -> cited Markdown + feedback
      expect(find.text('Ask an infrastructure question'), findsOneWidget);
      await tester.tap(find.text('DNS Resolution Failure'));
      await tester.pumpAndSettle();
      expect(find.text('Answered'), findsOneWidget);

      await tester.ensureVisible(find.byIcon(Icons.thumb_up_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.thumb_up_outlined));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).last,
        'E2E verified DNS check',
      );
      await tester.tap(find.text('Submit'));
      await tester.pumpAndSettle();
      expect(apiClient.feedbackCalls, 1);

      // 3. History navigation & conversation rename
      await tester.tap(find.text('History'));
      await tester.pumpAndSettle();
      expect(find.text('DNS Forwarder Check'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.edit_outlined).first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'DNS Check E2E Done');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('DNS Check E2E Done'), findsOneWidget);

      // 4. Synthetic Log Analysis two-stage approval flow
      await tester.tap(find.text('Logs'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(kSyntheticLogPresets.first.label));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.text('Redact & Extract Signals (Local Only)'),
      );
      await tester.tap(find.text('Redact & Extract Signals (Local Only)'));
      await tester.pumpAndSettle();
      expect(find.text('0 external AI calls made'), findsOneWidget);
      expect(apiClient.troubleshootCalls, 0);

      await tester.ensureVisible(find.text('Approve & Troubleshoot with RAG'));
      await tester.tap(find.text('Approve & Troubleshoot with RAG'));
      await tester.pumpAndSettle();
      expect(apiClient.troubleshootCalls, 1);
      expect(
        find.text('Troubleshooting DNS Client Resolution Timeouts'),
        findsOneWidget,
      );

      // 5. Sign out back to login screen
      await tester.tap(find.byIcon(Icons.logout_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Sign in to InfraAssist'), findsOneWidget);
    },
  );
}
