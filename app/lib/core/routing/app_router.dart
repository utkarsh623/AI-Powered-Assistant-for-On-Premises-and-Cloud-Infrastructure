import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:infra_assist/core/models/api_models.dart';
import 'package:infra_assist/core/widgets/responsive_shell.dart';
import 'package:infra_assist/features/admin/admin_screen.dart';
import 'package:infra_assist/features/auth/auth_repository.dart';
import 'package:infra_assist/features/auth/login_screen.dart';
import 'package:infra_assist/features/auth/reset_password_screen.dart';
import 'package:infra_assist/features/auth/signup_screen.dart';
import 'package:infra_assist/features/auth/splash_screen.dart';
import 'package:infra_assist/features/chat/chat_screen.dart';
import 'package:infra_assist/features/evaluation/evaluation_screen.dart';
import 'package:infra_assist/features/history/history_screen.dart';
import 'package:infra_assist/features/logs/logs_screen.dart';
import 'package:infra_assist/features/sources/source_detail_screen.dart';

class _RouterRefreshNotifier extends ChangeNotifier {
  _RouterRefreshNotifier(Ref ref) {
    _sub = ref.listen<AuthSessionState>(
      authControllerProvider,
      (prev, next) => notifyListeners(),
    );
  }

  late final ProviderSubscription<AuthSessionState> _sub;

  @override
  void dispose() {
    _sub.close();
    super.dispose();
  }
}

final goRouterProvider = Provider<GoRouter>((ref) {
  final refreshNotifier = _RouterRefreshNotifier(ref);
  ref.onDispose(refreshNotifier.dispose);

  final router = GoRouter(
    initialLocation: '/splash',
    refreshListenable: refreshNotifier,
    redirect: (context, state) {
      final authState = ref.read(authControllerProvider);
      final location = state.matchedLocation;

      final isPublicAuthRoute =
          location == '/login' ||
          location == '/signup' ||
          location == '/auth/reset-password';

      if (authState.status == AuthStatus.loading) {
        return location == '/splash' ? null : '/splash';
      }

      if (authState.status == AuthStatus.passwordRecovery) {
        return location == '/auth/update-password'
            ? null
            : '/auth/update-password';
      }

      if (authState.status == AuthStatus.unauthenticated) {
        return isPublicAuthRoute ? null : '/login';
      }

      // Authenticated user routing guards
      // Older signup emails also point at /auth/update-password. Only a
      // Supabase recovery event above can activate that form.
      if (location == '/splash' && state.uri.queryParameters['next'] != null) {
        if (authState.profileLoading) return null;
        final next = state.uri.queryParameters['next'];
        return authState.isAdmin && (next == '/admin' || next == '/evaluation')
            ? next
            : '/chat';
      }
      if (location == '/splash' ||
          location == '/auth/update-password' ||
          isPublicAuthRoute) {
        return '/chat';
      }

      if ((location.startsWith('/admin') ||
              location.startsWith('/evaluation')) &&
          !authState.isAdmin) {
        if (authState.profileLoading) return '/splash?next=$location';
        return '/chat';
      }

      return null;
    },
    routes: <RouteBase>[
      GoRoute(
        path: '/splash',
        builder: (context, state) => const SplashScreen(),
      ),
      GoRoute(path: '/login', builder: (context, state) => const LoginScreen()),
      GoRoute(
        path: '/signup',
        builder: (context, state) => const SignUpScreen(),
      ),
      GoRoute(
        path: '/auth/reset-password',
        builder: (context, state) =>
            const ResetPasswordScreen(isRecoveryMode: false),
      ),
      GoRoute(
        path: '/auth/update-password',
        builder: (context, state) =>
            const ResetPasswordScreen(isRecoveryMode: true),
      ),
      ShellRoute(
        builder: (context, state, child) =>
            ResponsiveShell(currentPath: state.matchedLocation, child: child),
        routes: <RouteBase>[
          GoRoute(path: '/', redirect: (context, state) => '/chat'),
          GoRoute(
            path: '/chat',
            builder: (context, state) => ChatScreen(
              initialConversationId:
                  state.uri.queryParameters['conversationId'],
            ),
          ),
          GoRoute(
            path: '/history',
            builder: (context, state) => const HistoryScreen(),
          ),
          GoRoute(
            path: '/logs',
            builder: (context, state) => const LogsScreen(),
          ),
          GoRoute(
            path: '/admin',
            builder: (context, state) => const AdminScreen(),
          ),
          GoRoute(
            path: '/evaluation',
            builder: (context, state) => const EvaluationScreen(),
          ),
        ],
      ),
      GoRoute(
        path: '/sources/:chunkId',
        builder: (context, state) {
          final chunkId = state.pathParameters['chunkId'] ?? '';
          final initialCitation = state.extra is CitationItem
              ? state.extra as CitationItem
              : null;
          return SourceDetailScreen(
            chunkId: chunkId,
            initialCitation: initialCitation,
          );
        },
      ),
    ],
    errorBuilder: (context, state) {
      return Scaffold(
        appBar: AppBar(title: const Text('Page Not Found')),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('The requested route could not be opened.'),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () {
                  if (kDebugMode) {
                    unawaited(Future<void>.value());
                  }
                  context.go('/chat');
                },
                child: const Text('Go to Assistant'),
              ),
            ],
          ),
        ),
      );
    },
  );
  ref.onDispose(router.dispose);
  return router;
});
