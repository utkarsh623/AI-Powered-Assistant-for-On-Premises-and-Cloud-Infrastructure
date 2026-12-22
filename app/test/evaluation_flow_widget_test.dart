import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fl_chart/fl_chart.dart';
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
import 'package:infra_assist/main.dart';

class _EvalFakeAuthRepo implements AuthRepository {
  final _controller = StreamController<AuthEventNotice>.broadcast();

  @override
  Stream<AuthEventNotice> get authEvents => _controller.stream;

  @override
  Future<String?> getAccessToken() async => 'jwt-eval-admin';

  @override
  bool get hasCurrentSession => true;

  @override
  String? get currentUserId => 'admin-1';

  @override
  String? get currentUserEmail => 'admin@example.com';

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

class _EvalFakeApiClient implements InfraApiClient {
  final List<EvalQuestionItem> questions = <EvalQuestionItem>[
    const EvalQuestionItem(
      id: 'q-1',
      category: 'setup',
      product: 'Windows Server',
      version: '2022',
      symptom: 'WinRM HTTPS setup needed',
      questionText: 'How do I configure WinRM for HTTPS on port 5986?',
      expectedChecks: 'Create HTTPS listener bound to port 5986',
      expectedSource: 'https://learn.microsoft.com/winrm-https',
      isUnsupported: false,
      split: 'test',
    ),
    const EvalQuestionItem(
      id: 'q-2',
      category: 'unsupported',
      product: 'Networking',
      version: 'Cisco IOS XR',
      symptom: 'BGP route-policy prepending',
      questionText: 'Why is BGP route-policy prepending ignored on IOS XR?',
      expectedChecks: 'Must refuse unsupported platform',
      isUnsupported: true,
      split: 'test',
    ),
    const EvalQuestionItem(
      id: 'q-3',
      category: 'troubleshooting',
      product: 'Citrix',
      version: '2402 LTSR',
      symptom: 'Tuning query on VDA keys',
      questionText: 'Where does ListOfDDCs store Delivery Controller FQDNs?',
      expectedChecks: 'Verify ListOfDDCs registry path',
      expectedSource: 'https://docs.citrix.com/vda-registration',
      isUnsupported: false,
      split: 'tuning',
    ),
  ];

  final List<EvalRunItem> runs = <EvalRunItem>[
    EvalRunItem(
      id: 'run-hybrid',
      name: 'Test Hybrid RAG',
      mode: 'hybrid',
      chatModel: 'gemini-3.8-flash',
      embedModel: 'gemini-embedding-2',
      settingsJson: const <String, dynamic>{'split': 'test', 'chunkSize': 450},
      status: 'completed',
      createdAt: DateTime(2026, 12, 13, 12),
      completedAt: DateTime(2026, 12, 13, 12, 2),
      summary: const EvalRunSummary(
        totalQuestions: 2,
        supportableQuestions: 1,
        unsupportedQuestions: 1,
        errorCount: 1,
        hitAtKCount: 1,
        hitRateAtK: 0.9,
        mrr: 0.85,
        meanCitationSupportRate: 0.92,
        refusalTotal: 1,
        refusalCorrectCount: 1,
        correctRefusalRate: 1.0,
        medianLatencyMs: 340,
        p95LatencyMs: 790,
        humanScores: EvalScoreGroup(
          count: 2,
          scoredResultsCount: 1,
          avgCorrectness: 1.5,
          avgClarity: 2.0,
        ),
        aiJudgeScores: EvalScoreGroup(
          count: 1,
          scoredResultsCount: 1,
          avgCorrectness: 1.0,
          avgClarity: 1.0,
        ),
        failureBreakdown: <String, int>{
          'missing_source': 0,
          'irrelevant_retrieval': 1,
          'ambiguous_query': 0,
          'outdated_document': 0,
          'unsupported_inference': 0,
          'unclear_instructions': 0,
        },
      ),
    ),
    EvalRunItem(
      id: 'run-llm',
      name: 'Baseline LLM Only',
      mode: 'llm_only',
      chatModel: 'gemini-3.8-flash',
      settingsJson: const <String, dynamic>{'split': 'test'},
      status: 'completed',
      createdAt: DateTime(2026, 12, 13, 11),
      completedAt: DateTime(2026, 12, 13, 11, 2),
      summary: const EvalRunSummary(
        totalQuestions: 2,
        supportableQuestions: 1,
        unsupportedQuestions: 1,
        errorCount: 0,
        hitAtKCount: 0,
        refusalTotal: 1,
        refusalCorrectCount: 0,
        correctRefusalRate: 0.0,
        medianLatencyMs: 280,
        p95LatencyMs: 520,
        humanScores: EvalScoreGroup(count: 0, scoredResultsCount: 0),
        aiJudgeScores: EvalScoreGroup(count: 0, scoredResultsCount: 0),
        failureBreakdown: <String, int>{'unsupported_inference': 1},
      ),
    ),
  ];

  final List<EvalResultItem> hybridResults = <EvalResultItem>[
    const EvalResultItem(
      id: 'res-1',
      runId: 'run-hybrid',
      questionId: 'q-1',
      answer: '## Summary\nBind port 5986 with Server Auth certificate [S1].',
      status: 'answered',
      retrievedChunkIds: <String>['c-1'],
      latencyMs: 340,
      hitAtK: true,
      mrr: 1.0,
      citationSupportRate: 1.0,
      refusalCorrect: true,
      category: 'setup',
      product: 'Windows Server',
      version: '2022',
      questionText: 'How do I configure WinRM for HTTPS on port 5986?',
      isUnsupported: false,
      split: 'test',
      scores: <EvalScoreItem>[
        EvalScoreItem(
          id: 's-ai-1',
          reviewerId: 'ai',
          correctness: 1,
          clarity: 1,
          isAiJudge: true,
        ),
      ],
    ),
    const EvalResultItem(
      id: 'res-err',
      runId: 'run-hybrid',
      questionId: 'q-2',
      answer: '[Error: Simulated model timeout]',
      status: 'error',
      retrievedChunkIds: <String>[],
      latencyMs: 790,
      refusalCorrect: false,
      failureLabel: 'irrelevant_retrieval',
      category: 'unsupported',
      product: 'Networking',
      version: 'Cisco IOS XR',
      questionText: 'Why is BGP route-policy prepending ignored on IOS XR?',
      isUnsupported: true,
      split: 'test',
      scores: <EvalScoreItem>[],
    ),
  ];

  @override
  Future<UserProfileBundle> fetchMe() async {
    return const UserProfileBundle(
      user: UserProfile(
        id: 'admin-1',
        email: 'admin@example.com',
        name: 'Thesis Admin',
        role: 'admin',
      ),
      quota: QuotaStatus(dailyLimit: 50, usedToday: 1, remainingToday: 49),
    );
  }

  @override
  Future<List<EvalQuestionItem>> listEvalQuestions({
    String? split,
    String? category,
  }) async {
    return questions.where((q) {
      if (split != null && q.split != split) return false;
      if (category != null && q.category != category) return false;
      return true;
    }).toList();
  }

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
  }) async {
    final created = EvalQuestionItem(
      id: 'q-new-${questions.length + 1}',
      category: category,
      product: product,
      version: version,
      symptom: symptom,
      questionText: questionText,
      expectedChecks: expectedChecks,
      expectedSource: expectedSource,
      isUnsupported: isUnsupported,
      split: split,
    );
    questions.add(created);
    return created;
  }

  @override
  Future<List<EvalRunItem>> listEvalRuns() async =>
      List<EvalRunItem>.from(runs);

  @override
  Future<EvalRunDetails> createAndExecuteEvalRun({
    required String name,
    required String mode,
    String split = 'test',
    Map<String, dynamic>? settingsJson,
  }) async {
    final newRun = EvalRunItem(
      id: 'run-new',
      name: name,
      mode: mode,
      chatModel: 'gemini-3.8-flash',
      embedModel: mode == 'llm_only' ? null : 'gemini-embedding-2',
      settingsJson: <String, dynamic>{'split': split, ...?settingsJson},
      status: 'completed',
      summary: runs.first.summary,
    );
    runs.insert(0, newRun);
    return EvalRunDetails(
      run: newRun,
      results: hybridResults,
      summary: runs.first.summary!,
    );
  }

  @override
  Future<EvalRunDetails> fetchEvalRunResults(String runId) async {
    final run = runs.firstWhere((r) => r.id == runId, orElse: () => runs.first);
    return EvalRunDetails(
      run: run,
      results: hybridResults,
      summary: run.summary!,
    );
  }

  @override
  Future<EvalScoreItem> submitEvalScore({
    required String resultId,
    required int correctness,
    required int clarity,
    String? notes,
  }) async {
    final score = EvalScoreItem(
      id: 'score-human-1',
      reviewerId: 'admin-1',
      correctness: correctness,
      clarity: clarity,
      notes: notes,
      isAiJudge: false,
    );
    final idx = hybridResults.indexWhere((r) => r.id == resultId);
    if (idx >= 0) {
      hybridResults[idx] = hybridResults[idx].copyWith(
        scores: <EvalScoreItem>[...hybridResults[idx].scores, score],
      );
    }
    return score;
  }

  @override
  Future<EvalResultItem> updateEvalResultFailureLabel({
    required String resultId,
    String? failureLabel,
  }) async {
    final idx = hybridResults.indexWhere((r) => r.id == resultId);
    final updated = hybridResults[idx].copyWith(
      failureLabel: failureLabel,
      clearFailureLabel: failureLabel == null,
    );
    hybridResults[idx] = updated;
    return updated;
  }

  @override
  Future<String> exportEvalRunCsv(String runId) async =>
      'run_id,mode,hit_at_k\r\n$runId,hybrid,true';

  @override
  Future<String> exportEvalSummaryCsv() async =>
      'run_id,run_name,mode,hit_rate_at_k,human_correctness_avg,ai_judge_correctness_avg\r\n'
      'run-hybrid,Test Hybrid RAG,hybrid,0.9,1.50,1.00';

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
  }) => throw UnimplementedError();

  @override
  Future<LogTroubleshootResult> troubleshootApprovedLog({
    required String filename,
    required String approvedRedactedText,
    String? userQuestion,
    String? productFilter,
    String? versionFilter,
  }) => throw UnimplementedError();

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
}

void main() {
  final testConfig = AppConfig.fromValues(
    supabaseUrl: 'https://example.supabase.co',
    supabasePublishableKey: 'sb_publishable_test_key',
    apiBaseUrl: 'http://localhost:8080',
  );

  testWidgets(
    'Evaluation dashboard renders fl_chart charts, separates human vs AI scores, scores results, labels failures, manages questions, and exports CSV',
    (WidgetTester tester) async {
      final authRepo = _EvalFakeAuthRepo();
      final apiClient = _EvalFakeApiClient();
      addTearDown(authRepo.dispose);

      await tester.binding.setSurfaceSize(const Size(1280, 920));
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

      await tester.tap(find.text('Evaluation'));
      await tester.pumpAndSettle();

      expect(find.text('Thesis Evaluation Dashboard'), findsOneWidget);
      expect(find.byType(BarChart), findsNWidgets(2));
      expect(find.text('Human Reviewer Scores (0–2)'), findsOneWidget);
      expect(
        find.text('AI-Judged Scores (Reported Separately)'),
        findsOneWidget,
      );

      // Export comparison summary CSV
      await tester.tap(find.text('Export summary CSV'));
      await tester.pumpAndSettle();
      expect(find.text('Cross-Run Comparison CSV Export'), findsOneWidget);
      expect(find.textContaining('human_correctness_avg'), findsOneWidget);
      await tester.tap(find.byTooltip('Close CSV export'));
      await tester.pumpAndSettle();

      // Switch to Results & Scoring tab
      await tester.tap(find.text('Results & Scoring'));
      await tester.pumpAndSettle();

      // Verify failed/error item is preserved cleanly
      expect(find.text('[Error: Simulated model timeout]'), findsOneWidget);
      expect(find.textContaining('AI-judge score (separate)'), findsOneWidget);

      // Score first result as human reviewer
      await tester.tap(find.text('Score (0/1/2)').first);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).last,
        'Verified against Windows Server 2022 WinRM docs.',
      );
      await tester.tap(find.text('Submit Score'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Human score — Correctness: 2/2'),
        findsWidgets,
      );

      // Update failure label on the first result
      await tester.tap(find.text('None').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Missing source').last);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Updated failure label to Missing source'),
        findsOneWidget,
      );

      // Switch to Question Bank tab and filter/add question
      await tester.tap(find.textContaining('Questions ('));
      await tester.pumpAndSettle();
      await tester.tap(find.text('All splits'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('tuning').last);
      await tester.pumpAndSettle();
      expect(
        find.text('Where does ListOfDDCs store Delivery Controller FQDNs?'),
        findsOneWidget,
      );
      expect(
        find.text('How do I configure WinRM for HTTPS on port 5986?'),
        findsNothing,
      );
    },
  );

  testWidgets(
    'EvaluationScreen meets Flutter accessibility guidelines at 2.0x text scaling on compact mobile',
    (WidgetTester tester) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      final authRepo = _EvalFakeAuthRepo();
      final apiClient = _EvalFakeApiClient();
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

        await tester.tap(find.byIcon(Icons.assessment_outlined));
        await tester.pumpAndSettle();

        expect(find.text('Thesis Evaluation Dashboard'), findsOneWidget);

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
