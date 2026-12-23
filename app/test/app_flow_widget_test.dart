import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infra_assist/core/config/app_config.dart';
import 'package:infra_assist/core/models/admin_models.dart';
import 'package:infra_assist/core/models/api_models.dart';
import 'package:infra_assist/core/models/evaluation_models.dart';
import 'package:infra_assist/core/models/log_models.dart';
import 'package:infra_assist/core/network/api_client.dart';
import 'package:infra_assist/core/network/sse_parser.dart';
import 'package:infra_assist/core/routing/app_router.dart';
import 'package:infra_assist/features/auth/auth_repository.dart';
import 'package:infra_assist/features/chat/chat_controller.dart';
import 'package:infra_assist/features/logs/logs_controller.dart';
import 'package:infra_assist/main.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthException;

class _FakeAuthRepository implements AuthRepository {
  _FakeAuthRepository({bool startSignedIn = false}) : _signedIn = startSignedIn;

  final _controller = StreamController<AuthEventNotice>.broadcast();
  bool _signedIn;
  String? lastPasswordResetEmail;
  String? updatedPassword;
  AuthException? signupError;
  int signups = 0;

  @override
  Stream<AuthEventNotice> get authEvents => _controller.stream;

  @override
  bool get hasCurrentSession => _signedIn;

  @override
  String? get currentUserId => _signedIn ? 'user-1' : null;

  @override
  String? get currentUserEmail => _signedIn ? 'operator@example.com' : null;

  @override
  Future<String?> getAccessToken() async => _signedIn ? 'token-abc' : null;

  @override
  Future<void> signInWithPassword({
    required String email,
    required String password,
  }) async {
    _signedIn = true;
    _controller.add(
      AuthEventNotice(
        kind: AuthEventKind.signedIn,
        userId: 'user-1',
        email: email,
      ),
    );
  }

  @override
  Future<void> resendConfirmation({required String email}) async {
    resentTo = email;
  }

  String? resentTo;

  @override
  Future<bool> signUp({
    required String name,
    required String email,
    required String password,
  }) async {
    signups++;
    if (signupError != null) throw signupError!;
    return false;
  }

  @override
  Future<void> sendPasswordResetEmail({required String email}) async {
    lastPasswordResetEmail = email;
  }

  void triggerPasswordRecovery() {
    _signedIn = true;
    _controller.add(
      const AuthEventNotice(
        kind: AuthEventKind.passwordRecovery,
        userId: 'user-1',
        email: 'operator@example.com',
      ),
    );
  }

  @override
  Future<void> updatePassword({required String newPassword}) async {
    updatedPassword = newPassword;
  }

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

class _FakeApiClient implements InfraApiClient {
  _FakeApiClient({this.isAdmin = false});

  final bool isAdmin;
  bool failNextChatWithWakingUp = false;
  bool truncate = false;
  Completer<void>? pause;
  int feedbackCalls = 0;
  int? lastFeedbackRating;
  String? lastFeedbackComment;
  String? renamedTitle;
  bool deletedConv = false;

  final List<ConversationSummary> _conversations = <ConversationSummary>[
    ConversationSummary(
      id: 'conv-existing',
      title: 'DNS Forwarder Check',
      productFilter: 'Windows Server',
      versionFilter: '2022',
      createdAt: DateTime(2026, 12, 13, 10),
      updatedAt: DateTime(2026, 12, 13, 10, 30),
    ),
  ];

  @override
  Future<UserProfileBundle> fetchMe() async {
    return UserProfileBundle(
      user: UserProfile(
        id: 'user-1',
        email: 'operator@example.com',
        name: isAdmin ? 'Admin Operator' : 'Standard Operator',
        role: isAdmin ? 'admin' : 'user',
      ),
      quota: const QuotaStatus(
        dailyLimit: 50,
        usedToday: 3,
        remainingToday: 47,
      ),
    );
  }

  @override
  Future<List<ConversationSummary>> listConversations({
    int limit = 30,
    int offset = 0,
  }) async {
    return List<ConversationSummary>.from(_conversations);
  }

  @override
  Future<ConversationSummary> renameConversation({
    required String conversationId,
    required String title,
  }) async {
    renamedTitle = title;
    final idx = _conversations.indexWhere((c) => c.id == conversationId);
    final updated = _conversations[idx].copyWith(title: title);
    _conversations[idx] = updated;
    return updated;
  }

  @override
  Future<void> deleteConversation(String conversationId) async {
    deletedConv = true;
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
    lastFeedbackRating = rating;
    lastFeedbackComment = comment;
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
  }) async => const DocumentChunksResponse(
    documentTitle: 'Doc',
    product: 'Windows Server',
    version: '2022',
    status: 'ready',
    chunks: <DocumentChunkPreview>[],
  );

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
  Future<CoverageReportData> fetchAdminCoverage() async =>
      const CoverageReportData(
        totals: CoverageTotals(
          documents: 0,
          readyDocuments: 0,
          pendingDocuments: 0,
          failedDocuments: 0,
          chunks: 0,
          totalTokens: 0,
        ),
        byDocType: <String, int>{},
        byProduct: <CoverageBucketItem>[],
        scenarioChecks: <CoverageScenarioItem>[],
      );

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
  Stream<SseEvent> streamChat({
    required String question,
    String? conversationId,
    String? productFilter,
    String? versionFilter,
    String mode = 'rag',
    CancelToken? cancelToken,
    void Function()? onServerWakingUp,
  }) async* {
    if (failNextChatWithWakingUp) {
      failNextChatWithWakingUp = false;
      throw const ApiFailure(
        kind: ApiFailureKind.serverWakingUp,
        code: 'SERVER_WAKING_UP',
        message: 'Server is waking up, please wait.',
      );
    }

    yield const SseEvent(
      event: 'meta',
      data: <String, dynamic>{
        'conversationId': 'conv-new',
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
    if (truncate) return;
    if (pause != null) await pause!.future;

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
        'conversationId': 'conv-new',
        'mode': mode,
        'status': 'answered',
        'model': 'gemini-3.8-flash',
        'latencyMs': 310,
        'citationsVerified': true,
        'content': markdown,
        'citations': citationsPayload,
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

  testWidgets('signup, resend and old confirmation URLs never open recovery', (
    tester,
  ) async {
    final repo = _FakeAuthRepository();
    addTearDown(repo.dispose);
    await tester.binding.setSurfaceSize(const Size(1100, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appConfigProvider.overrideWithValue(testConfig),
          authRepositoryProvider.overrideWithValue(repo),
          apiClientProvider.overrideWithValue(_FakeApiClient()),
        ],
        child: const InfraAssistApp(),
      ),
    );
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(InfraAssistApp)),
    );
    final router = container.read(goRouterProvider);
    router.go('/auth/update-password');
    await tester.pumpAndSettle();
    expect(find.text('Sign in to InfraAssist'), findsOneWidget);
    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'Test Operator');
    await tester.enterText(fields.at(1), 'operator@example.com');
    await tester.enterText(fields.at(2), 'Example123!');
    await tester.enterText(fields.at(3), 'Example123!');
    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();
    expect(find.text('Check your inbox'), findsOneWidget);
    expect(find.textContaining('Resend available in'), findsOneWidget);
    await tester.tap(find.textContaining('Resend available in'));
    await tester.pump();
    expect(repo.resentTo, isNull);
    await tester.pump(const Duration(seconds: 60));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resend confirmation email'));
    await tester.pumpAndSettle();
    expect(repo.resentTo, 'operator@example.com');
    expect(find.textContaining('Resend available in'), findsOneWidget);
    await repo.signInWithPassword(
      email: 'operator@example.com',
      password: 'Example123!',
    );
    await tester.pumpAndSettle();
    router.go('/auth/update-password?code=legacy');
    await tester.pumpAndSettle();
    expect(find.text('Ask an infrastructure question'), findsOneWidget);
    expect(find.text('Set New Password'), findsNothing);
    expect(repo.updatedPassword, isNull);
    await repo.signOut();
    repo._controller.add(const AuthEventNotice(kind: AuthEventKind.linkFailed));
    await tester.pumpAndSettle();
    expect(find.textContaining('link may have expired'), findsOneWidget);
  });

  testWidgets(
    'a blocked signup preserves the form and pauses email sends across screens',
    (tester) async {
      final repo = _FakeAuthRepository()
        ..signupError = const AuthException(
          'email rate limit exceeded',
          statusCode: '429',
          code: 'over_email_send_rate_limit',
        );
      addTearDown(repo.dispose);
      await tester.binding.setSurfaceSize(const Size(1100, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appConfigProvider.overrideWithValue(testConfig),
            authRepositoryProvider.overrideWithValue(repo),
            apiClientProvider.overrideWithValue(_FakeApiClient()),
          ],
          child: const InfraAssistApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create account'));
      await tester.pumpAndSettle();
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'Test Operator');
      await tester.enterText(fields.at(1), 'operator@example.com');
      await tester.enterText(fields.at(2), 'Example123!');
      await tester.enterText(fields.at(3), 'Example123!');
      await tester.tap(find.text('Create account'));
      await tester.pumpAndSettle();
      expect(find.textContaining('sending limit'), findsOneWidget);
      expect(find.text('operator@example.com'), findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(repo.signups, 1);
      expect(find.text('Check your inbox'), findsNothing);
      await tester.ensureVisible(find.text('Already have an account? Sign in'));
      await tester.tap(find.text('Already have an account? Sign in'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Forgot password?'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextFormField).first,
        'operator@example.com',
      );
      expect(find.textContaining('Send again in'), findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(repo.lastPasswordResetEmail, isNull);
      await tester.pump(const Duration(seconds: 60));
      await tester.pumpAndSettle();
      expect(find.text('Send reset link'), findsOneWidget);
    },
  );

  test(
    'cancelled streams and signed-out sessions cannot repopulate chat or logs',
    () async {
      final repo = _FakeAuthRepository(startSignedIn: true);
      final api = _FakeApiClient()..pause = Completer<void>();
      final container = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(repo),
          apiClientProvider.overrideWithValue(api),
        ],
      );
      addTearDown(repo.dispose);
      addTearDown(container.dispose);
      final chat = container.read(chatControllerProvider.notifier);
      final pending = chat.sendQuestion('Old question');
      await Future<void>.delayed(Duration.zero);
      expect(container.read(chatControllerProvider).isStreaming, isTrue);
      chat.startNewConversation();
      api.pause!.complete();
      await pending;
      expect(container.read(chatControllerProvider).messages, isEmpty);
      api.truncate = true;
      await chat.sendQuestion('Partial answer');
      expect(
        container.read(chatControllerProvider).messages.last.status,
        'error',
      );
      expect(container.read(chatControllerProvider).isStreaming, isFalse);
      container.listen(logsControllerProvider, (_, _) {});
      container
          .read(logsControllerProvider.notifier)
          .setProductFilter('Citrix');
      await container.read(authControllerProvider.notifier).signOut();
      await Future<void>.delayed(Duration.zero);
      expect(container.read(chatControllerProvider).messages, isEmpty);
      expect(container.read(logsControllerProvider).productFilter, isNull);
    },
  );

  testWidgets(
    'supports login, password reset flow, and responsive dark mode + text scaling',
    (WidgetTester tester) async {
      final authRepo = _FakeAuthRepository(startSignedIn: false);
      final apiClient = _FakeApiClient(isAdmin: false);
      addTearDown(authRepo.dispose);

      await tester.binding.setSurfaceSize(const Size(420, 820));
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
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

      // Navigate to Forgot Password and send reset link
      await tester.tap(find.text('Forgot password?'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextFormField).first,
        'operator@example.com',
      );
      await tester.tap(find.text('Send reset link'));
      await tester.pumpAndSettle();
      expect(authRepo.lastPasswordResetEmail, 'operator@example.com');
      expect(find.text('Reset email sent'), findsOneWidget);

      // Simulate deep-link recovery event -> Set New Password screen
      authRepo.triggerPasswordRecovery();
      await tester.pumpAndSettle();
      expect(find.text('Set New Password'), findsOneWidget);

      await tester.enterText(find.byType(TextFormField).at(0), 'NewPass123!');
      await tester.enterText(find.byType(TextFormField).at(1), 'NewPass123!');
      await tester.tap(find.text('Update password'));
      await tester.pumpAndSettle();
      expect(authRepo.updatedPassword, 'NewPass123!');
      expect(find.text('Ask an infrastructure question'), findsOneWidget);

      // Toggle Light/Dark theme cleanly on compact layout
      await tester.tap(find.byIcon(Icons.dark_mode_outlined));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsOneWidget);

      await tester.tap(find.byTooltip('Account and privacy'));
      await tester.pumpAndSettle();
      expect(find.text('Privacy policy'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      // Sign out returns to login
      await tester.tap(find.byIcon(Icons.logout_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Sign in to InfraAssist'), findsOneWidget);
    },
  );

  testWidgets(
    'executes full question-to-source flow, copy command, waking-up retry, feedback, and history CRUD',
    (WidgetTester tester) async {
      String? copiedClipboardText;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            final args = call.arguments as Map<dynamic, dynamic>;
            copiedClipboardText = args['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      final authRepo = _FakeAuthRepository(startSignedIn: true);
      final apiClient = _FakeApiClient(isAdmin: true)
        ..failNextChatWithWakingUp = true;
      addTearDown(authRepo.dispose);

      // Wide screen validates NavigationRail desktop responsiveness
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

      // Wide layout displays NavigationRail and admin sees LLM-only toggle
      expect(find.byType(NavigationRail), findsOneWidget);
      expect(find.text('LLM-only'), findsOneWidget);
      expect(find.text('47/50 left today'), findsOneWidget);

      // Tap first demo example question -> triggers cold-start waking-up banner, then retry succeeds
      await tester.tap(find.text('DNS Resolution Failure'));
      await tester.pumpAndSettle();
      expect(find.text('Server is waking up'), findsOneWidget);

      await tester.tap(find.text('Retry').first);
      await tester.pumpAndSettle();

      // Markdown answer & copy command verification
      expect(find.text('Answered'), findsOneWidget);
      await tester.ensureVisible(find.text('Copy command'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Copy command'));
      await tester.pump();
      expect(
        copiedClipboardText,
        'Resolve-DnsName example.com -Server 10.0.0.10',
      );

      // Expand Source Card to verify Title, Version, Date, Passage, and Official Link button
      final sourceTitleFinder = find.text(
        'Troubleshooting DNS Client Resolution Timeouts',
      );
      await tester.ensureVisible(sourceTitleFinder);
      await tester.pumpAndSettle();
      await tester.tap(sourceTitleFinder);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Official link'));
      await tester.pumpAndSettle();
      expect(find.text('Windows Server'), findsWidgets);
      expect(find.text('v2022'), findsOneWidget);
      expect(find.text('2026-12-13'), findsOneWidget);
      expect(find.text('Official link'), findsOneWidget);

      // Submit Thumbs Up feedback with optional comment
      await tester.ensureVisible(find.byIcon(Icons.thumb_up_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.thumb_up_outlined));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).last,
        'Clear steps and source!',
      );
      await tester.tap(find.text('Submit'));
      await tester.pumpAndSettle();
      expect(apiClient.feedbackCalls, 1);
      expect(apiClient.lastFeedbackRating, 1);
      expect(apiClient.lastFeedbackComment, 'Clear steps and source!');

      final flag = find.byTooltip('Report unsafe or offensive answer');
      await tester.ensureVisible(flag);
      await tester.pumpAndSettle();
      await tester.tap(flag);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Send report'));
      await tester.pumpAndSettle();
      expect(apiClient.lastFeedbackRating, -1);
      expect(apiClient.lastFeedbackComment, '[Safety report]');

      // Switch to History -> Rename and Delete conversation
      await tester.tap(find.text('History'));
      await tester.pumpAndSettle();
      expect(find.text('DNS Forwarder Check'), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, 'no-match');
      await tester.pumpAndSettle();
      expect(find.text('DNS Forwarder Check'), findsNothing);
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      expect(find.text('DNS Forwarder Check'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.edit_outlined).first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Renamed DNS Chat');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(apiClient.renamedTitle, 'Renamed DNS Chat');
      expect(find.text('Renamed DNS Chat'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.delete_outline).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(apiClient.deletedConv, isTrue);
      expect(find.text('No saved conversations yet'), findsOneWidget);
    },
  );

  testWidgets(
    'meets Flutter accessibility guidelines and 2.0x text scaling on compact mobile without overflow',
    (WidgetTester tester) async {
      final SemanticsHandle handle = tester.ensureSemantics();

      final authRepo = _FakeAuthRepository(startSignedIn: true);
      final apiClient = _FakeApiClient(isAdmin: true);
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

        // Compact screen at 2.0x text scale renders collapsible Filters button cleanly without overflow
        expect(find.text('Filters'), findsOneWidget);
        await tester.ensureVisible(find.text('DNS Resolution Failure'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.text('DNS Resolution Failure'),
          warnIfMissed: false,
        );
        await tester.pumpAndSettle();

        // Even if example card was partially scrolled, typing and asking via composer always works
        if (find.byType(ListView).evaluate().isEmpty) {
          await tester.enterText(
            find.byType(TextField).first,
            'How do I check DNS forwarders on Windows Server 2022?',
          );
          await tester.tap(find.text('Ask'));
          await tester.pumpAndSettle();
        }
        await tester.scrollUntilVisible(
          find.text('Answered'),
          150,
          scrollable: find
              .descendant(
                of: find.byType(ListView),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Answered'), findsOneWidget);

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
