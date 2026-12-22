import 'dart:async';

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

class _SmokeAuthRepo implements AuthRepository {
  final _controller = StreamController<AuthEventNotice>.broadcast();

  @override
  Stream<AuthEventNotice> get authEvents => _controller.stream;

  @override
  Future<String?> getAccessToken() async => null;

  @override
  bool get hasCurrentSession => false;

  @override
  String? get currentUserId => null;

  @override
  String? get currentUserEmail => null;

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
  }) async => false;

  @override
  Future<void> sendPasswordResetEmail({required String email}) async {}

  @override
  Future<void> updatePassword({required String newPassword}) async {}

  @override
  Future<void> signOut() async {}

  @override
  void dispose() {
    unawaited(_controller.close());
  }
}

class _SmokeApiClient implements InfraApiClient {
  @override
  Future<UserProfileBundle> fetchMe() => throw UnimplementedError();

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
  Future<List<AdminDocumentItem>> listAdminDocuments({
    String? status,
    String? product,
    int limit = 50,
  }) async => const [];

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
  }) async => const [];

  @override
  Future<IngestionOutcome> resumeAdminIngestionJob(String jobId) =>
      throw UnimplementedError();

  @override
  Future<CoverageReportData> fetchAdminCoverage() => throw UnimplementedError();

  @override
  Future<List<AdminFeedbackItem>> listAdminFeedback({
    int? rating,
    int limit = 50,
  }) async => const [];

  @override
  Future<List<EvalQuestionItem>> listEvalQuestions({
    String? split,
    String? category,
  }) async => const [];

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
  Future<List<EvalRunItem>> listEvalRuns() async => const [];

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
    dynamic cancelToken,
    void Function()? onServerWakingUp,
  }) => const Stream.empty();
}

void main() {
  testWidgets(
    'Unauthenticated InfraAssistApp guards routes and renders Sign in screen',
    (WidgetTester tester) async {
      final config = AppConfig.fromValues(
        supabaseUrl: 'https://example.supabase.co',
        supabasePublishableKey: 'sb_publishable_test_key',
        apiBaseUrl: 'http://localhost:8080',
      );
      final fakeAuth = _SmokeAuthRepo();
      addTearDown(fakeAuth.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appConfigProvider.overrideWithValue(config),
            authRepositoryProvider.overrideWithValue(fakeAuth),
            apiClientProvider.overrideWithValue(_SmokeApiClient()),
          ],
          child: const InfraAssistApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Sign in to InfraAssist'), findsOneWidget);
      expect(find.text('Create account'), findsOneWidget);
    },
  );
}
