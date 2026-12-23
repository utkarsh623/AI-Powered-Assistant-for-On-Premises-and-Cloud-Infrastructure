import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:infra_assist/core/config/app_config.dart';
import 'package:infra_assist/core/models/api_models.dart';
import 'package:infra_assist/core/network/api_client.dart';
import 'package:infra_assist/features/auth/email_links.dart';

enum AuthStatus { loading, unauthenticated, authenticated, passwordRecovery }

enum AuthEventKind {
  signedIn,
  signedOut,
  passwordRecovery,
  tokenRefreshed,
  linkFailed,
}

class AuthEventNotice {
  const AuthEventNotice({required this.kind, this.userId, this.email});

  final AuthEventKind kind;
  final String? userId;
  final String? email;
}

class AuthSessionState {
  const AuthSessionState({
    required this.status,
    this.userId,
    this.email,
    this.profileBundle,
    this.profileLoading = false,
    this.profileError,
    this.linkError,
  });

  const AuthSessionState.loading() : this(status: AuthStatus.loading);

  final AuthStatus status;
  final String? userId;
  final String? email;
  final UserProfileBundle? profileBundle;
  final bool profileLoading;
  final ApiFailure? profileError;
  final String? linkError;

  bool get isAuthenticated =>
      status == AuthStatus.authenticated ||
      status == AuthStatus.passwordRecovery;

  bool get isAdmin => profileBundle?.user.isAdmin ?? false;

  AuthSessionState copyWith({
    AuthStatus? status,
    String? userId,
    String? email,
    UserProfileBundle? profileBundle,
    bool? profileLoading,
    ApiFailure? profileError,
    bool clearProfileError = false,
    bool clearProfileBundle = false,
  }) {
    return AuthSessionState(
      status: status ?? this.status,
      userId: userId ?? this.userId,
      email: email ?? this.email,
      profileBundle: clearProfileBundle
          ? null
          : (profileBundle ?? this.profileBundle),
      profileLoading: profileLoading ?? this.profileLoading,
      profileError: clearProfileError
          ? null
          : (profileError ?? this.profileError),
    );
  }
}

/// Auth-only repository (the app talks to Supabase strictly for Auth).
abstract class AuthRepository {
  Stream<AuthEventNotice> get authEvents;
  Future<String?> getAccessToken();
  bool get hasCurrentSession;
  String? get currentUserId;
  String? get currentUserEmail;

  Future<void> signInWithPassword({
    required String email,
    required String password,
  });

  Future<bool> signUp({
    required String name,
    required String email,
    required String password,
  });

  Future<void> sendPasswordResetEmail({required String email});

  Future<void> resendConfirmation({required String email});

  Future<void> updatePassword({required String newPassword});

  Future<void> signOut();

  void dispose();
}

// Use the configured site root so signup works with the default web allowlist.
String buildConfirmationRedirectUrl({bool? overrideIsWeb, Uri? baseUri}) =>
    (overrideIsWeb ?? kIsWeb)
    ? '${(baseUri ?? Uri.base).origin}/'
    : 'io.infraassist.app://confirm-email';

String buildPasswordResetRedirectUrl({bool? overrideIsWeb, Uri? baseUri}) =>
    (overrideIsWeb ?? kIsWeb)
    ? '${(baseUri ?? Uri.base).origin}/auth/update-password'
    : 'io.infraassist.app://reset-password';

final authLinkStorage = EmailLinkStorage(SharedPreferencesGotrueAsyncStorage());

class SupabaseAuthRepository implements AuthRepository {
  SupabaseAuthRepository(this._client, this._linkStorage) {
    _sub = _client.auth.onAuthStateChange.listen(
      (data) {
        final session = data.session;
        final user = session?.user;
        if (data.event == AuthChangeEvent.passwordRecovery && session != null) {
          _controller.add(
            AuthEventNotice(
              kind: AuthEventKind.passwordRecovery,
              userId: user?.id,
              email: user?.email,
            ),
          );
        } else if (data.event == AuthChangeEvent.signedOut || session == null) {
          _controller.add(const AuthEventNotice(kind: AuthEventKind.signedOut));
        } else if (data.event == AuthChangeEvent.tokenRefreshed) {
          _controller.add(
            AuthEventNotice(
              kind: AuthEventKind.tokenRefreshed,
              userId: user?.id,
              email: user?.email,
            ),
          );
        } else if (data.event == AuthChangeEvent.signedIn ||
            data.event == AuthChangeEvent.initialSession) {
          _controller.add(
            AuthEventNotice(
              kind: AuthEventKind.signedIn,
              userId: user?.id,
              email: user?.email,
            ),
          );
        }
      },
      onError: (Object error) {
        // Expired links and PKCE links opened on another device arrive here.
        if (!_controller.isClosed && !hasCurrentSession) {
          _controller.add(
            const AuthEventNotice(kind: AuthEventKind.linkFailed),
          );
        }
      },
    );
  }

  final SupabaseClient _client;
  final EmailLinkStorage _linkStorage;
  final StreamController<AuthEventNotice> _controller =
      StreamController<AuthEventNotice>.broadcast();
  late final StreamSubscription<AuthState> _sub;

  @override
  Stream<AuthEventNotice> get authEvents => _controller.stream;

  @override
  bool get hasCurrentSession => _client.auth.currentSession != null;

  @override
  String? get currentUserId => _client.auth.currentUser?.id;

  @override
  String? get currentUserEmail => _client.auth.currentUser?.email;

  @override
  Future<String?> getAccessToken() async =>
      _client.auth.currentSession?.accessToken;

  @override
  Future<void> signInWithPassword({
    required String email,
    required String password,
  }) async {
    await _client.auth.signInWithPassword(
      email: email.trim(),
      password: password,
    );
  }

  @override
  Future<bool> signUp({
    required String name,
    required String email,
    required String password,
  }) async {
    final res = await _linkStorage.protect(
      () => _client.auth.signUp(
        email: email.trim(),
        password: password,
        data: <String, dynamic>{'name': name.trim()},
        emailRedirectTo: buildConfirmationRedirectUrl(),
      ),
    );
    // Returns true if session was granted immediately; false if email verification is required.
    return res.session != null;
  }

  @override
  Future<void> resendConfirmation({required String email}) async {
    await _linkStorage.protect(
      () => _client.auth.resend(
        type: OtpType.signup,
        email: email.trim(),
        emailRedirectTo: buildConfirmationRedirectUrl(),
      ),
    );
  }

  @override
  Future<void> sendPasswordResetEmail({required String email}) async {
    await _linkStorage.protect(
      () => _client.auth.resetPasswordForEmail(
        email.trim(),
        redirectTo: buildPasswordResetRedirectUrl(),
      ),
    );
  }

  @override
  Future<void> updatePassword({required String newPassword}) async {
    await _client.auth.updateUser(UserAttributes(password: newPassword));
  }

  @override
  Future<void> signOut() async {
    await _client.auth.signOut();
  }

  @override
  void dispose() {
    unawaited(_sub.cancel());
    unawaited(_controller.close());
  }
}

final appConfigProvider = Provider<AppConfig>((ref) {
  throw UnimplementedError('appConfigProvider must be overridden at root');
});

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  final repo = SupabaseAuthRepository(
    Supabase.instance.client,
    authLinkStorage,
  );
  ref.onDispose(repo.dispose);
  return repo;
});

final apiClientProvider = Provider<InfraApiClient>((ref) {
  final config = ref.watch(appConfigProvider);
  final authRepo = ref.watch(authRepositoryProvider);
  return DioInfraApiClient(
    config: config,
    readAccessToken: authRepo.getAccessToken,
  );
});

class AuthController extends Notifier<AuthSessionState> {
  int _profileRequest = 0;
  StreamSubscription<AuthEventNotice>? _subscription;
  late AuthRepository _authRepo;
  late InfraApiClient _apiClient;

  @override
  AuthSessionState build() {
    _authRepo = ref.watch(authRepositoryProvider);
    _apiClient = ref.watch(apiClientProvider);

    unawaited(_subscription?.cancel());
    _subscription = _authRepo.authEvents.listen(_handleAuthEvent);
    ref.onDispose(() {
      unawaited(_subscription?.cancel());
    });

    if (_authRepo.hasCurrentSession) {
      Future<void>.microtask(refreshProfile);
      return AuthSessionState(
        status: AuthStatus.authenticated,
        userId: _authRepo.currentUserId,
        email: _authRepo.currentUserEmail,
        profileLoading: true,
      );
    }

    return const AuthSessionState(status: AuthStatus.unauthenticated);
  }

  void _handleAuthEvent(AuthEventNotice notice) {
    switch (notice.kind) {
      case AuthEventKind.linkFailed:
        state = const AuthSessionState(
          status: AuthStatus.unauthenticated,
          linkError:
              'This link may have expired or opened on a different device. Try signing in, or request a new link and open it in the same browser or app.',
        );
      case AuthEventKind.passwordRecovery:
        _profileRequest++;
        state = AuthSessionState(
          status: AuthStatus.passwordRecovery,
          userId: notice.userId,
          email: notice.email,
        );
      case AuthEventKind.signedOut:
        _profileRequest++;
        state = const AuthSessionState(status: AuthStatus.unauthenticated);
      case AuthEventKind.signedIn:
        if (state.userId == notice.userId && state.isAuthenticated) return;
        state = AuthSessionState(
          status: AuthStatus.authenticated,
          userId: notice.userId,
          email: notice.email,
        );
        unawaited(refreshProfile());
      case AuthEventKind.tokenRefreshed:
        if (state.isAuthenticated && state.userId == notice.userId) {
          state = state.copyWith(email: notice.email);
        }
    }
  }

  Future<void> refreshProfile() async {
    if (!ref.mounted || state.status != AuthStatus.authenticated) {
      return;
    }
    final request = ++_profileRequest;
    bool current() => ref.mounted && request == _profileRequest;
    state = state.copyWith(profileLoading: true, clearProfileError: true);
    try {
      final bundle = await _apiClient.fetchMe();
      if (!current()) return;
      state = state.copyWith(
        profileBundle: bundle,
        profileLoading: false,
        clearProfileError: true,
      );
    } on ApiFailure catch (err) {
      if (!current()) return;
      if (err.kind == ApiFailureKind.unauthorized) {
        await signOut();
        return;
      }
      state = state.copyWith(profileLoading: false, profileError: err);
    } catch (_) {
      if (!current()) return;
      state = state.copyWith(
        profileLoading: false,
        profileError: const ApiFailure(
          kind: ApiFailureKind.serverError,
          message: 'Could not load user profile from API.',
        ),
      );
    }
  }

  void clearRecoveryToAuthenticated() {
    if (_authRepo.hasCurrentSession) {
      state = state.copyWith(status: AuthStatus.authenticated);
      unawaited(refreshProfile());
    } else {
      state = const AuthSessionState(status: AuthStatus.unauthenticated);
    }
  }

  Future<void> signOut() async {
    _profileRequest++;
    await _authRepo.signOut();
    if (ref.mounted && !_authRepo.hasCurrentSession) {
      state = const AuthSessionState(status: AuthStatus.unauthenticated);
    }
  }
}

final authControllerProvider =
    NotifierProvider<AuthController, AuthSessionState>(AuthController.new);

bool isValidEmail(String email) =>
    RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email.trim());

bool isUnconfirmedEmail(Object error) =>
    error is AuthException && error.code == 'email_not_confirmed';

String formatAuthError(Object err) {
  if (err is AuthException) {
    if (err.code == 'email_not_confirmed') {
      return 'Confirm your email before signing in. Check your inbox and spam folder.';
    }
    if (err.code == 'invalid_credentials') {
      return 'The email address or password is incorrect.';
    }
    if (err.statusCode == '429') {
      return 'Too many attempts. Wait a moment before trying again.';
    }
    return err.message;
  }
  if (err is ApiFailure) {
    return err.message;
  }
  return 'Authentication failed. Please check your details and connection.';
}
