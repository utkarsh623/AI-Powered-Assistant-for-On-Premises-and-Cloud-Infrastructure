import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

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

class _LogsFakeAuthRepo implements AuthRepository {
  final _controller = StreamController<AuthEventNotice>.broadcast();

  @override
  Stream<AuthEventNotice> get authEvents => _controller.stream;

  @override
  Future<String?> getAccessToken() async => 'jwt-user-token';

  @override
  bool get hasCurrentSession => true;

  @override
  String? get currentUserId => 'user-1';

  @override
  String? get currentUserEmail => 'operator@example.com';

  @override
  Future<void> signInWithPassword({
    required String email,
    required String password,
  }) async {}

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
    _controller.add(const AuthEventNotice(kind: AuthEventKind.signedOut));
  }

  @override
  void dispose() {
    unawaited(_controller.close());
  }
}

class _LogsFakeApiClient implements InfraApiClient {
  int analyzeCalls = 0;
  int uploadCalls = 0;
  int troubleshootCalls = 0;
  String? lastTroubleshootApprovedText;

  LogAnalyzeResult _buildRedactedResult(String filename) {
    return LogAnalyzeResult(
      filename: filename,
      redactedText:
          '2026-12-13T10:14:04Z WARN Binding check https://[REDACTED_USER]:[REDACTED_PASSWORD]@[REDACTED_HOST]:5986 from [REDACTED_IP]\n'
          '2026-12-13T10:14:05Z ERROR Event ID 1014 DNS Client Events timeout\n'
          '2026-12-13T10:14:06Z ERROR WinRM failed 0x80090322 Bearer [REDACTED_TOKEN]\n'
          '2026-12-13T10:14:07Z INFO Contact [REDACTED_EMAIL]',
      extractedSignals: const ExtractedLogSignals(
        timestamps: <String>['2026-12-13T10:14:04Z', '2026-12-13T10:14:05Z'],
        levels: <String>['WARN', 'ERROR', 'INFO'],
        errorCodes: <String>['0x80090322'],
        eventIds: <String>['1014'],
        nearbyLines: <String>[
          'L2: 2026-12-13T10:14:05Z ERROR Event ID 1014 DNS Client Events timeout',
          'L3: 2026-12-13T10:14:06Z ERROR WinRM failed 0x80090322 Bearer [REDACTED_TOKEN]',
        ],
        totalLines: 4,
      ),
      redactionCount: 5,
      redactionBreakdown: const LogRedactionBreakdown(
        passwords: 1,
        keysAndTokens: 1,
        emails: 1,
        ips: 1,
        hostnames: 1,
      ),
      suggestedQuery: 'Check 0x80090322 and Event ID 1014',
      rawDeleted: true,
      externalCallMade: false,
    );
  }

  @override
  Future<UserProfileBundle> fetchMe() async {
    return const UserProfileBundle(
      user: UserProfile(
        id: 'user-1',
        email: 'operator@example.com',
        name: 'Standard Operator',
        role: 'user',
      ),
      quota: QuotaStatus(dailyLimit: 50, usedToday: 1, remainingToday: 49),
    );
  }

  @override
  Future<LogAnalyzeResult> uploadLogFile({
    required PickedDocFile file,
    String? productFilter,
    String? versionFilter,
  }) async {
    uploadCalls += 1;
    return _buildRedactedResult(file.name);
  }

  @override
  Future<LogAnalyzeResult> analyzeLogText({
    required String filename,
    required String content,
    String? productFilter,
    String? versionFilter,
  }) async {
    analyzeCalls += 1;
    return _buildRedactedResult(filename);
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
    lastTroubleshootApprovedText = approvedRedactedText;
    return const LogTroubleshootResult(
      filename: 'synthetic-winrm.log',
      sanitizedLogUsed: 'REDACTED',
      status: 'answered',
      answer:
          '## Summary\nVerify WinRM SPN registration for error 0x80090322 and DNS port 53 for Event ID 1014 [S1].',
      citations: <CitationItem>[
        CitationItem(
          citationLabel: 'S1',
          chunkId: 'chunk-winrm-1',
          documentId: 'doc-winrm-1',
          documentTitle: 'Error 0x80090322 Connecting via WinRM',
          sourceUrl: 'https://learn.microsoft.com/winrm-spn',
          product: 'Windows Server',
          version: '2022',
          headingPath: 'WinRM > SPN',
          content: 'Check HTTP/ and WSMAN/ SPNs with setspn -L.',
          rank: 1,
          score: 0.93,
        ),
      ],
      citationsVerified: true,
      extractedSignals: ExtractedLogSignals(
        timestamps: <String>['2026-12-13T10:14:05Z'],
        levels: <String>['ERROR'],
        errorCodes: <String>['0x80090322'],
        eventIds: <String>['1014'],
        nearbyLines: <String>[],
        totalLines: 4,
      ),
      additionalRedactionCount: 0,
      rawDeleted: true,
      externalCallMade: true,
    );
  }

  @override
  Future<List<ConversationSummary>> listConversations({
    int limit = 30,
    int offset = 0,
  }) async => const [];

  @override
  Future<ConversationSummary> renameConversation({
    required String conversationId,
    required String title,
  }) => throw UnimplementedError();

  @override
  Future<void> deleteConversation(String conversationId) async {}

  @override
  Future<ConversationHistoryResult> fetchConversationMessages(
    String conversationId,
  ) => throw UnimplementedError();

  @override
  Future<void> submitFeedback({
    required String messageId,
    required int rating,
    String? comment,
  }) async {}

  @override
  Future<ChunkDetail> fetchChunkDetail(String chunkId) =>
      throw UnimplementedError();

  @override
  Stream<SseEvent> streamChat({
    required String question,
    String? conversationId,
    String? productFilter,
    String? versionFilter,
    String mode = 'rag',
    CancelToken? cancelToken,
    void Function()? onServerWakingUp,
  }) => const Stream.empty();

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
  final testConfig = AppConfig.fromValues(
    supabaseUrl: 'https://example.supabase.co',
    supabasePublishableKey: 'sb_publishable_test_key',
    apiBaseUrl: 'http://localhost:8080',
  );

  testWidgets(
    'supports local log upload and text redaction approval before any external troubleshooting call',
    (WidgetTester tester) async {
      final authRepo = _LogsFakeAuthRepo();
      final apiClient = _LogsFakeApiClient();
      addTearDown(authRepo.dispose);

      await tester.binding.setSurfaceSize(const Size(1280, 920));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appConfigProvider.overrideWithValue(testConfig),
            authRepositoryProvider.overrideWithValue(authRepo),
            apiClientProvider.overrideWithValue(apiClient),
            logFilePickerProvider.overrideWithValue(
              () async => PickedDocFile(
                name: 'synthetic-winrm.log',
                bytes: Uint8List.fromList(
                  utf8.encode(
                    '2026-12-13T10:14:04Z ERROR 0x80090322 host=dc01.corp.com',
                  ),
                ),
                sizeBytes: 57,
              ),
            ),
          ],
          child: const InfraAssistApp(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Logs'));
      await tester.pumpAndSettle();

      expect(
        find.text('Synthetic Log Redaction & Troubleshooting'),
        findsOneWidget,
      );

      // Step 1: File upload triggers local redaction ONLY (zero RAG calls before approval)
      await tester.tap(find.text('Upload .log / .txt file'));
      await tester.pumpAndSettle();

      expect(apiClient.uploadCalls, 1);
      expect(apiClient.troubleshootCalls, 0);
      expect(find.text('Raw upload deleted'), findsOneWidget);
      expect(find.text('0 external AI calls made'), findsOneWidget);
      expect(find.text('Codes: 0x80090322'), findsOneWidget);
      expect(find.text('Event IDs: 1014'), findsOneWidget);
      expect(find.textContaining('[REDACTED_PASSWORD]'), findsWidgets);

      // Step 2: Explicit approval sends redacted text to grounded RAG
      await tester.ensureVisible(find.text('Approve & Troubleshoot with RAG'));
      await tester.tap(find.text('Approve & Troubleshoot with RAG'));
      await tester.pumpAndSettle();

      expect(apiClient.troubleshootCalls, 1);
      expect(
        apiClient.lastTroubleshootApprovedText,
        contains('[REDACTED_PASSWORD]'),
      );
      expect(find.text('Citations verified'), findsOneWidget);
      expect(
        find.text('Error 0x80090322 Connecting via WinRM'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'LogsScreen meets Flutter accessibility guidelines at 2.0x text scaling on compact mobile',
    (WidgetTester tester) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      final authRepo = _LogsFakeAuthRepo();
      final apiClient = _LogsFakeApiClient();
      addTearDown(authRepo.dispose);

      await tester.binding.setSurfaceSize(const Size(360, 780));
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(() => tester.binding.setSurfaceSize(null));

      try {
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

        await tester.tap(find.byIcon(Icons.manage_search_rounded));
        await tester.pumpAndSettle();

        expect(
          find.text('Synthetic Log Redaction & Troubleshooting'),
          findsOneWidget,
        );

        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
      } finally {
        handle.dispose();
      }
    },
  );
}
