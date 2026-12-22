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
import 'package:infra_assist/features/admin/admin_controller.dart';
import 'package:infra_assist/features/auth/auth_repository.dart';
import 'package:infra_assist/main.dart';

class _AdminFakeAuthRepo implements AuthRepository {
  _AdminFakeAuthRepo();

  final _controller = StreamController<AuthEventNotice>.broadcast();

  @override
  Stream<AuthEventNotice> get authEvents => _controller.stream;

  @override
  Future<String?> getAccessToken() async => 'jwt-admin-token';

  @override
  bool get hasCurrentSession => true;

  @override
  String? get currentUserId => 'user-admin';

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

class _AdminFakeApiClient implements InfraApiClient {
  _AdminFakeApiClient({required this.isAdmin});

  final bool isAdmin;

  final List<AdminDocumentItem> docs = <AdminDocumentItem>[
    AdminDocumentItem(
      id: 'doc-initial',
      title: 'DNS Client Timeouts Guide',
      sourceUrl: 'https://learn.microsoft.com/dns-timeouts',
      product: 'Windows Server',
      version: '2022',
      docType: 'html',
      status: 'ready',
      contentHash: '11112222333344445555666677778888',
      updatedAt: DateTime(2026, 12, 13, 9),
    ),
    AdminDocumentItem(
      id: 'doc-failed',
      title: 'Broken Citrix VDA Export',
      product: 'Citrix',
      version: '2402 LTSR',
      docType: 'pdf',
      status: 'failed',
      contentHash: 'aaaa222233334444555566667777bbbb',
      updatedAt: DateTime(2026, 12, 13, 8),
    ),
  ];

  final List<IngestionJobItem> jobs = <IngestionJobItem>[
    IngestionJobItem(
      id: 'job-failed-1',
      documentId: 'doc-failed',
      status: 'failed',
      stage: 'embed',
      processedChunks: 2,
      totalChunks: 5,
      errorMessage: 'Gemini embedding quota throttled on batch 2.',
      createdAt: DateTime(2026, 12, 13, 8, 5),
    ),
  ];

  final Map<String, List<DocumentChunkPreview>> chunksByDoc =
      <String, List<DocumentChunkPreview>>{
        'doc-initial': List<DocumentChunkPreview>.generate(
          22,
          (i) => DocumentChunkPreview(
            id: 'chunk-$i',
            documentId: 'doc-initial',
            position: i,
            headingPath: 'DNS > Step ${i + 1}',
            content: 'Chunk content paragraph #${i + 1} for DNS checks.',
            tokenCount: 120 + i,
          ),
        ),
      };

  final List<AdminFeedbackItem> feedbackItems = <AdminFeedbackItem>[
    AdminFeedbackItem(
      id: 'fb-neg-1',
      messageId: 'msg-9',
      userId: 'user-2',
      rating: -1,
      comment: 'Did not mention ListOfDDCs registry key.',
      messageContent: 'Restart Citrix Desktop Service and re-check firewall.',
      messageMode: 'rag',
      messageStatus: 'answered',
      messageModel: 'gemini-3.8-flash',
      citationsVerified: false,
      createdAt: DateTime(2026, 12, 13, 11),
    ),
    AdminFeedbackItem(
      id: 'fb-pos-1',
      messageId: 'msg-8',
      userId: 'user-3',
      rating: 1,
      comment: 'Clear command ordering.',
      messageContent: 'Run Resolve-DnsName with -TcpOnly first.',
      messageMode: 'rag',
      messageStatus: 'answered',
      messageModel: 'gemini-3.8-flash',
      citationsVerified: true,
      createdAt: DateTime(2026, 12, 13, 10),
    ),
  ];

  Completer<void>? uploadGate;
  bool reindexedCalled = false;
  bool urlImportCalled = false;

  @override
  Future<UserProfileBundle> fetchMe() async {
    return UserProfileBundle(
      user: UserProfile(
        id: isAdmin ? 'user-admin' : 'user-std',
        email: isAdmin ? 'admin@example.com' : 'user@example.com',
        name: isAdmin ? 'Admin Operator' : 'Standard User',
        role: isAdmin ? 'admin' : 'user',
      ),
      quota: const QuotaStatus(
        dailyLimit: 50,
        usedToday: 1,
        remainingToday: 49,
      ),
    );
  }

  @override
  Future<List<AdminDocumentItem>> listAdminDocuments({
    String? status,
    String? product,
    int limit = 50,
  }) async {
    return docs.where((d) {
      if (status != null && d.status != status) return false;
      if (product != null && d.product != product) return false;
      return true;
    }).toList();
  }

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
  }) async {
    onSendProgress?.call(50, 100);
    if (uploadGate != null) {
      await uploadGate!.future;
    }
    onSendProgress?.call(100, 100);

    final resolvedTitle = (title != null && title.isNotEmpty)
        ? title
        : 'Uploaded Kerberos Proxy Check';
    const docId = 'doc-uploaded-new';
    docs.insert(
      0,
      AdminDocumentItem(
        id: docId,
        title: resolvedTitle,
        sourceUrl: sourceUrl,
        product: product,
        version: version,
        docType: 'markdown',
        status: 'ready',
        contentHash: '99990000111122223333444455556666',
        updatedAt: DateTime(2026, 12, 13, 12),
      ),
    );
    chunksByDoc[docId] = const <DocumentChunkPreview>[
      DocumentChunkPreview(
        id: 'chunk-uploaded-1',
        documentId: docId,
        position: 0,
        headingPath: 'Kerberos > WinRM 5986',
        content: 'Configure HTTPS WinRM listener with netsh http show sslcert.',
        tokenCount: 180,
      ),
    ];

    return IngestionOutcome(
      action: 'indexed',
      documentId: docId,
      jobId: 'job-upload-1',
      title: resolvedTitle,
      docType: 'markdown',
      chunkCount: 1,
      totalTokens: 180,
    );
  }

  @override
  Future<IngestionOutcome> importAdminDocumentUrl({
    required String sourceUrl,
    required String product,
    required String version,
    String? title,
    bool forceReindex = false,
    int? targetTokens,
    int? overlapTokens,
  }) async {
    urlImportCalled = true;
    return IngestionOutcome(
      action: 'indexed',
      documentId: 'doc-url-1',
      jobId: 'job-url-1',
      title: title ?? 'Imported Learn Doc',
      docType: 'html',
      chunkCount: 3,
      totalTokens: 420,
    );
  }

  @override
  Future<AdminDocumentItem> updateAdminDocument({
    required String documentId,
    String? title,
    String? sourceUrl,
    bool clearSourceUrl = false,
    String? product,
    String? version,
  }) async {
    final idx = docs.indexWhere((d) => d.id == documentId);
    final updated = docs[idx].copyWith(
      title: title,
      sourceUrl: sourceUrl,
      clearSourceUrl: clearSourceUrl,
      product: product,
      version: version,
    );
    docs[idx] = updated;
    return updated;
  }

  @override
  Future<void> deleteAdminDocument(String documentId) async {
    docs.removeWhere((d) => d.id == documentId);
  }

  @override
  Future<IngestionOutcome?> reindexAdminDocument(String documentId) async {
    reindexedCalled = true;
    return const IngestionOutcome(
      action: 'reindexed',
      documentId: 'doc-initial',
      jobId: 'job-reindex-1',
      title: 'DNS Client Timeouts Guide',
      docType: 'html',
      chunkCount: 22,
      totalTokens: 2800,
    );
  }

  @override
  Future<DocumentChunksResponse> listAdminDocumentChunks({
    required String documentId,
    int limit = 50,
    int offset = 0,
  }) async {
    final all = chunksByDoc[documentId] ?? const <DocumentChunkPreview>[];
    final slice = all.skip(offset).take(limit).toList();
    final doc = docs.firstWhere((d) => d.id == documentId);
    return DocumentChunksResponse(
      documentTitle: doc.title,
      product: doc.product,
      version: doc.version,
      status: doc.status,
      chunks: slice,
    );
  }

  @override
  Future<List<IngestionJobItem>> listAdminIngestionJobs({
    String? documentId,
    String? status,
    int limit = 50,
  }) async {
    return jobs.where((j) => status == null || j.status == status).toList();
  }

  @override
  Future<IngestionOutcome> resumeAdminIngestionJob(String jobId) async {
    final jobIdx = jobs.indexWhere((j) => j.id == jobId);
    final docId = jobs[jobIdx].documentId;
    jobs[jobIdx] = IngestionJobItem(
      id: jobId,
      documentId: docId,
      status: 'completed',
      stage: 'done',
      processedChunks: 5,
      totalChunks: 5,
      createdAt: jobs[jobIdx].createdAt,
      completedAt: DateTime(2026, 12, 13, 12, 5),
    );
    final docIdx = docs.indexWhere((d) => d.id == docId);
    if (docIdx >= 0) {
      docs[docIdx] = docs[docIdx].copyWith(status: 'ready');
    }
    return const IngestionOutcome(
      action: 'indexed',
      documentId: 'doc-failed',
      jobId: 'job-failed-1',
      title: 'Broken Citrix VDA Export',
      docType: 'pdf',
      chunkCount: 5,
      totalTokens: 940,
    );
  }

  @override
  Future<CoverageReportData> fetchAdminCoverage() async {
    final readyCount = docs.where((d) => d.status == 'ready').length;
    return CoverageReportData(
      totals: CoverageTotals(
        documents: docs.length,
        readyDocuments: readyCount,
        pendingDocuments: 0,
        failedDocuments: docs.length - readyCount,
        chunks: 23,
        totalTokens: 3200,
      ),
      byDocType: const <String, int>{'html': 1, 'pdf': 1},
      byProduct: const <CoverageBucketItem>[
        CoverageBucketItem(
          product: 'Windows Server',
          version: '2022',
          documentCount: 1,
          readyCount: 1,
          chunkCount: 22,
          tokenCount: 2800,
        ),
      ],
      scenarioChecks: const <CoverageScenarioItem>[
        CoverageScenarioItem(
          scenario: 'DNS resolution failure',
          matchedProducts: <String>['Windows Server'],
          readyDocuments: 1,
          readyChunks: 22,
          covered: true,
        ),
        CoverageScenarioItem(
          scenario: 'Virtual desktop registration failure',
          matchedProducts: <String>['Citrix'],
          readyDocuments: 0,
          readyChunks: 0,
          covered: false,
        ),
      ],
    );
  }

  @override
  Future<List<AdminFeedbackItem>> listAdminFeedback({
    int? rating,
    int limit = 50,
  }) async {
    return feedbackItems
        .where((f) => rating == null || f.rating == rating)
        .toList();
  }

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
  Future<ChunkDetail> fetchChunkDetail(String chunkId) async {
    return const ChunkDetail(
      id: 'chunk-uploaded-1',
      documentId: 'doc-uploaded-new',
      documentTitle: 'Uploaded Kerberos Proxy Check',
      product: 'Windows Server',
      version: '2022',
      headingPath: 'Kerberos > WinRM 5986',
      content: 'Configure HTTPS WinRM listener with netsh http show sslcert.',
      tokenCount: 180,
    );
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
    final uploadedDoc = docs.firstWhere(
      (d) => d.id == 'doc-uploaded-new',
      orElse: () => docs.first,
    );
    yield const SseEvent(
      event: 'meta',
      data: <String, dynamic>{
        'conversationId': 'conv-live-doc',
        'userMessageId': 'msg-u-live',
      },
    );
    final answer =
        '## Summary\nFrom the newly indexed guide "${uploadedDoc.title}", check WinRM SSL bindings [S1].';
    yield SseEvent(event: 'token', data: <String, dynamic>{'text': answer});
    final citations = <Map<String, dynamic>>[
      <String, dynamic>{
        'citationLabel': 'S1',
        'chunkId': 'chunk-uploaded-1',
        'documentId': uploadedDoc.id,
        'documentTitle': uploadedDoc.title,
        'product': uploadedDoc.product,
        'version': uploadedDoc.version,
        'headingPath': 'Kerberos > WinRM 5986',
        'content':
            'Configure HTTPS WinRM listener with netsh http show sslcert.',
        'rank': 1,
        'score': 0.94,
      },
    ];
    yield SseEvent(
      event: 'citations',
      data: <String, dynamic>{
        'messageId': 'msg-a-live',
        'citations': citations,
        'citationsVerified': true,
        'invalidCitationsRemoved': const <String>[],
        'versionWarnings': const <Map<String, dynamic>>[],
      },
    );
    yield SseEvent(
      event: 'done',
      data: <String, dynamic>{
        'messageId': 'msg-a-live',
        'conversationId': 'conv-live-doc',
        'mode': mode,
        'status': 'answered',
        'model': 'gemini-3.8-flash',
        'latencyMs': 240,
        'citationsVerified': true,
        'content': answer,
        'citations': citations,
        'versionWarnings': const <Map<String, dynamic>>[],
      },
    );
  }
}

void main() {
  final testConfig = AppConfig.fromValues(
    supabaseUrl: 'https://example.supabase.co',
    supabasePublishableKey: 'sb_publishable_test_key',
    apiBaseUrl: 'http://localhost:8080',
  );

  testWidgets('non-admin user does not see Admin navigation item', (
    WidgetTester tester,
  ) async {
    final authRepo = _AdminFakeAuthRepo();
    final apiClient = _AdminFakeApiClient(isAdmin: false);
    addTearDown(authRepo.dispose);

    await tester.binding.setSurfaceSize(const Size(1200, 800));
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

    expect(find.text('Ask Assistant'), findsOneWidget);
    expect(find.text('Sources (Admin)'), findsNothing);
  });

  testWidgets(
    'admin manages upload with progress, filters, chunk preview, edit, reindex, delete, jobs, coverage, feedback, and chat searchability',
    (WidgetTester tester) async {
      final authRepo = _AdminFakeAuthRepo();
      final apiClient = _AdminFakeApiClient(isAdmin: true);
      addTearDown(authRepo.dispose);

      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appConfigProvider.overrideWithValue(testConfig),
            authRepositoryProvider.overrideWithValue(authRepo),
            apiClientProvider.overrideWithValue(apiClient),
            documentFilePickerProvider.overrideWithValue(
              () async => PickedDocFile(
                name: 'winrm-kerberos.md',
                bytes: Uint8List.fromList(
                  utf8.encode('# WinRM Kerberos Proxy'),
                ),
                sizeBytes: 22,
              ),
            ),
          ],
          child: const InfraAssistApp(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Sources (Admin)'));
      await tester.pumpAndSettle();

      expect(find.text('Admin Knowledge Sources'), findsOneWidget);
      expect(find.text('DNS Client Timeouts Guide'), findsOneWidget);
      expect(find.text('Broken Citrix VDA Export'), findsOneWidget);

      // 1. Upload with progress
      apiClient.uploadGate = Completer<void>();
      await tester.tap(find.text('Upload file'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose PDF, HTML, or Markdown file'));
      await tester.pumpAndSettle();
      expect(find.textContaining('winrm-kerberos.md'), findsWidgets);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Custom title (optional)'),
        'WinRM HTTPS Kerberos Guide',
      );
      await tester.tap(find.text('Upload & Index'));
      await tester.pump();
      expect(find.textContaining('Uploading file (50%)'), findsOneWidget);

      apiClient.uploadGate!.complete();
      await tester.pumpAndSettle();

      expect(find.text('WinRM HTTPS Kerberos Guide'), findsOneWidget);

      // 2. Document filters (status = ready hides failed doc)
      await tester.tap(find.text('All statuses'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ready').last);
      await tester.pumpAndSettle();
      expect(find.text('Broken Citrix VDA Export'), findsNothing);

      // Reset status filter back to All statuses
      await tester.tap(find.text('ready').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('All statuses').last);
      await tester.pumpAndSettle();
      expect(find.text('Broken Citrix VDA Export'), findsOneWidget);

      // 3. Edit metadata on first card
      await tester.tap(find.text('Edit metadata').first);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Title *'),
        'WinRM HTTPS Kerberos Guide Rev 2',
      );
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(find.text('WinRM HTTPS Kerberos Guide Rev 2'), findsOneWidget);

      // 4. Chunk preview + pagination on DNS Client Timeouts Guide (index 1)
      await tester.tap(find.text('Preview chunks').at(1));
      await tester.pumpAndSettle();
      expect(find.text('Chunk #1'), findsOneWidget);
      expect(find.text('Showing chunks 1–20'), findsOneWidget);
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text('Chunk #21'), findsOneWidget);
      expect(find.text('Showing chunks 21–22'), findsOneWidget);
      await tester.tap(find.byTooltip('Close chunk preview'));
      await tester.pumpAndSettle();

      // 5. Reindex
      await tester.tap(find.text('Reindex').at(1));
      await tester.pumpAndSettle();
      expect(apiClient.reindexedCalled, isTrue);

      // 6. Delete with in-app confirmation
      await tester.tap(find.text('Delete').at(1));
      await tester.pumpAndSettle();
      expect(find.text('Delete document?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('DNS Client Timeouts Guide'), findsOneWidget);

      await tester.tap(find.text('Delete').at(1));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(find.text('DNS Client Timeouts Guide'), findsNothing);

      // 7. Jobs tab: error display & resume
      await tester.tap(find.textContaining('Jobs ('));
      await tester.pumpAndSettle();
      expect(
        find.text('Gemini embedding quota throttled on batch 2.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Resume job'));
      await tester.pumpAndSettle();
      expect(find.text('Status: completed'), findsOneWidget);

      // 8. Coverage tab
      await tester.tap(find.text('Coverage'));
      await tester.pumpAndSettle();
      expect(find.text('Corpus Summary'), findsOneWidget);
      expect(find.text('DNS resolution failure'), findsOneWidget);
      expect(find.text('Covered'), findsOneWidget);

      // 9. Feedback tab & rating filter
      await tester.tap(find.textContaining('Feedback ('));
      await tester.pumpAndSettle();
      expect(
        find.text('Comment: Did not mention ListOfDDCs registry key.'),
        findsOneWidget,
      );
      await tester.tap(find.text('All ratings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Needs work (-1)').last);
      await tester.pumpAndSettle();
      expect(find.text('Comment: Clear command ordering.'), findsNothing);

      // 10. Newly uploaded document is immediately searchable in Chat without touching code
      await tester.tap(find.text('Ask Assistant'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).last,
        'How do I check WinRM SSL bindings?',
      );
      await tester.tap(find.text('Ask'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('WinRM HTTPS Kerberos Guide Rev 2'),
        findsWidgets,
      );
    },
  );

  testWidgets(
    'AdminScreen meets Flutter accessibility guidelines at 2.0x text scaling on compact mobile',
    (WidgetTester tester) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      final authRepo = _AdminFakeAuthRepo();
      final apiClient = _AdminFakeApiClient(isAdmin: true);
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

        // Navigate via bottom NavigationBar on compact mobile width
        await tester.tap(find.byIcon(Icons.admin_panel_settings_outlined));
        await tester.pumpAndSettle();

        expect(find.text('Admin Knowledge Sources'), findsOneWidget);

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
