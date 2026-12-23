import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infra_assist/features/auth/account_privacy.dart';

void main() {
  testWidgets('a sign-out redirect during deletion keeps the login screen', (
    tester,
  ) async {
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deleteAccountProvider.overrideWithValue((id, email, password) async {
            nav.currentState!
                .pushAndRemoveUntil<void>(
                  MaterialPageRoute<void>(
                    builder: (_) => const Scaffold(body: Text('Sign in')),
                  ),
                  (_) => false,
                )
                .ignore();
          }),
        ],
        child: MaterialApp(
          navigatorKey: nav,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => const AccountPrivacyDialog(
                    id: 'test',
                    email: 'test@example.com',
                    admin: false,
                  ),
                ),
                child: const Text('Account'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete account'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'temporary');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete permanently'));
    await tester.pumpAndSettle();
    expect(find.text('Sign in'), findsOneWidget);
    expect(find.byType(AccountPrivacyDialog), findsNothing);
  });

  testWidgets('requires a password and explicit confirmation before deleting', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deleteAccountProvider.overrideWithValue((id, email, password) async {
            calls++;
            expect(id, 'test');
            expect(email, 'test@example.com');
            expect(password, 'temporary');
            if (calls == 1) throw StateError('failed');
          }),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => const AccountPrivacyDialog(
                    id: 'test',
                    email: 'test@example.com',
                    admin: false,
                  ),
                ),
                child: const Text('Account'),
              ),
            ),
          ),
        ),
      ),
    );
    Future<void> tap(String text) async {
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    await tap('Account');
    await tap('Delete account');
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await tap('Cancel');
    expect(calls, 0);
    await tap('Account');
    await tap('Delete account');
    await tester.enterText(find.byType(TextField), 'temporary');
    await tester.pumpAndSettle();
    await tap('Delete permanently');
    expect(calls, 1);
    expect(find.textContaining('Could not confirm'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await tester.enterText(find.byType(TextField), 'temporary');
    await tester.pumpAndSettle();
    await tap('Delete permanently');
    expect(calls, 2);
    expect(find.text('Your account has been deleted.'), findsOneWidget);
  });
}
