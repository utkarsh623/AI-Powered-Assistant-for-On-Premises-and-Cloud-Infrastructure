import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:infra_assist/features/auth/auth_repository.dart';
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

  // Exercise the real SDK request and callback handling without sending mail.
  for (final action in ['signup', 'resend', 'recover']) {
    test(
      '$action sends the right redirect and produces the right session',
      () async {
        final recovery = action == 'recover';
        final requests = <Uri>[];
        final client = SupabaseClient(
          'https://example.supabase.co',
          'test-key',
          authOptions: AuthClientOptions(
            autoRefreshToken: false,
            pkceAsyncStorage: _MemoryStorage(),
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
        final repo = SupabaseAuthRepository(client);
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
}
