import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:infra_assist/core/models/api_models.dart';
import 'package:infra_assist/core/widgets/responsive_shell.dart';
import 'package:infra_assist/features/admin/admin_placeholder_screen.dart';
import 'package:infra_assist/features/auth/auth_repository.dart';
import 'package:infra_assist/features/auth/login_screen.dart';
import 'package:infra_assist/features/auth/reset_password_screen.dart';
import 'package:infra_assist/features/auth/signup_screen.dart';
import 'package:infra_assist/features/auth/splash_screen.dart';
import 'package:infra_assist/features/chat/chat_screen.dart';
import 'package:infra_assist/features/history/history_screen.dart';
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

  return GoRouter(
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
        if (location == '/auth/update-password') {
          return '/auth/reset-password';
        }
        return isPublicAuthRoute ? null : '/login';
      }

      // Authenticated user routing guards
      if (location == '/splash' || isPublicAuthRoute) {
        return '/chat';
      }

      if ((location.startsWith('/admin') ||
              location.startsWith('/evaluation')) &&
          authState.profileBundle != null &&
          !authState.isAdmin) {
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
            path: '/admin',
            builder: (context, state) => const PhasePlaceholderScreen(
              title: 'Admin Knowledge Sources',
              phaseLabel: 'Scheduled for Phase 8',
              description:
                  'Document upload, URL import, chunk inspection, reindexing, coverage analysis, and feedback review will arrive in Phase 8.',
            ),
          ),
          GoRoute(
            path: '/evaluation',
            builder: (context, state) => const PhasePlaceholderScreen(
              title: 'Thesis Evaluation Dashboard',
              phaseLabel: 'Scheduled for Phase 9',
              description:
                  'Benchmark runs across keyword, LLM-only, semantic, and hybrid modes with metrics and CSV export will arrive in Phase 9.',
            ),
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
});
