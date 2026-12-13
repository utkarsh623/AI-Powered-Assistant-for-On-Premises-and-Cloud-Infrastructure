import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infra_assist/core/config/app_config.dart';
import 'package:infra_assist/core/models/api_models.dart';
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
