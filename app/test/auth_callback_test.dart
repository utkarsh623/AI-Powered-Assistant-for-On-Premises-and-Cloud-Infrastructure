import 'dart:convert';
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:infra_assist/features/auth/auth_repository.dart';
import 'package:infra_assist/features/auth/email_links.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _MemoryStorage implements GotrueAsyncStorage {
  final _values = <String, String>{};

  @override
  Future<String?> getItem({required String key}) async => _values[key];

  @override
  Future<void> setItem({required String key, required String value}) async {
    _values[key] = value;
  }

  @override
  Future<void> removeItem({required String key}) async {
    _values.remove(key);
  }
}

void main() {
  const email = 'operator@example.com';
  const user = {'id': 'test-user', 'email': email};

  testWidgets(
    'only one request runs and an explicit wait applies to its address',
    (tester) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final sends = container.read(emailSendsProvider.notifier);
      final request = Completer<void>();
      final pending = sends.send(email, () => request.future);
      await expectLater(
        sends.send('other@example.com', () async => fail('duplicate')),
        throwsA(isA<AuthException>()),
      );
      final result = expectLater(pending, throwsA(isA<AuthException>()));
      request.completeError(
        const AuthException(
          'For security purposes, you can only request this after 17 seconds.',
          statusCode: '429',
          code: 'over_email_send_rate_limit',
        ),
      );
      await result;
      final state = container.read(emailSendsProvider);
      expect(state.remaining(email.toUpperCase()), 17);
      expect(state.blocked('other@example.com'), isFalse);
      await tester.pump(const Duration(seconds: 16));
      expect(container.read(emailSendsProvider).remaining(email), 1);
      await tester.pump(const Duration(seconds: 1));
      expect(container.read(emailSendsProvider).blocked(email), isFalse);
    },
  );

  // Exercise the real SDK request and callback handling without sending mail.
  for (final action in ['signup', 'resend', 'recover']) {
    test(
      '$action sends the right redirect and produces the right session',
      () async {
        final recovery = action == 'recover';
        final requests = <Uri>[];
        final storage = EmailLinkStorage(_MemoryStorage());
        final client = SupabaseClient(
          'https://example.supabase.co',
          'test-key',
          authOptions: AuthClientOptions(
            autoRefreshToken: false,
            pkceAsyncStorage: storage,
            authFlowType: AuthFlowType.pkce,
          ),
          httpClient: MockClient((request) async {
            requests.add(request.url);
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            if (request.url.path == '/auth/v1/token') {
              expect(body['auth_code'], 'test-code');
              expect(body['code_verifier'], isNotEmpty);
              return http.Response(
                jsonEncode({
                  'user': user,
                  'access_token': 'fixture',
                  'token_type': 'bearer',
                }),
                200,
              );
            }
            expect(request.url.path, '/auth/v1/$action');
            expect(body['email'], email);
            if (action == 'resend') expect(body['type'], 'signup');
            return http.Response(
              action == 'signup' ? jsonEncode(user) : '{}',
              200,
            );
          }),
        );
        addTearDown(client.dispose);
        final repo = SupabaseAuthRepository(client, storage);
        addTearDown(repo.dispose);
        switch (action) {
          case 'signup':
            expect(
              await repo.signUp(
                name: 'Operator',
                email: email,
                password: 'test-only',
              ),
              isFalse,
            );
          case 'resend':
            await repo.resendConfirmation(email: email);
          case 'recover':
            await repo.sendPasswordResetEmail(email: email);
        }

        final redirect = requests.single.queryParameters['redirect_to'];
        expect(
          redirect,
          recovery
              ? buildPasswordResetRedirectUrl()
              : buildConfirmationRedirectUrl(),
        );
        final event = repo.authEvents.first;
        await client.auth.getSessionFromUrl(
          Uri.parse('$redirect?code=test-code'),
        );
        expect(
          (await event).kind,
          recovery ? AuthEventKind.passwordRecovery : AuthEventKind.signedIn,
        );
        expect(repo.currentUserId, user['id']);
      },
    );
  }

  test('a throttled resend keeps the first signup link usable', () async {
    final memory = _MemoryStorage();
    final storage = EmailLinkStorage(memory);
    String? original;
    final client = SupabaseClient(
      'https://example.supabase.co',
      'test-key',
      authOptions: AuthClientOptions(
        autoRefreshToken: false,
        pkceAsyncStorage: storage,
        authFlowType: AuthFlowType.pkce,
      ),
      httpClient: MockClient((request) async {
        switch (request.url.path) {
          case '/auth/v1/signup':
            original = memory._values.values.single;
            return http.Response(jsonEncode(user), 200);
          case '/auth/v1/resend':
            expect(memory._values.values.single, isNot(original));
            return http.Response(
              '{"code":429,"error_code":"over_email_send_rate_limit","msg":"email rate limit exceeded"}',
              429,
            );
          case '/auth/v1/token':
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            expect(body['code_verifier'], original);
            return http.Response(
              jsonEncode({
                'user': user,
                'access_token': 'fixture',
                'token_type': 'bearer',
              }),
              200,
            );
          default:
            fail('Unexpected request');
        }
      }),
    );
    addTearDown(client.dispose);
    final repo = SupabaseAuthRepository(client, storage);
    addTearDown(repo.dispose);
    await repo.signUp(name: 'Operator', email: email, password: 'test-only');
    await expectLater(
      repo.resendConfirmation(email: email),
      throwsA(
        isA<AuthException>().having((err) => err.statusCode, 'status', '429'),
      ),
    );
    expect(memory._values.values.single, original);
    final event = repo.authEvents.first;
    await client.auth.getSessionFromUrl(
      Uri.parse('${buildConfirmationRedirectUrl()}?code=first-link'),
    );
    expect((await event).kind, AuthEventKind.signedIn);
    expect(memory._values, isEmpty);
  });
}
