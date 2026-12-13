import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:infra_assist/core/config/app_config.dart';
import 'package:infra_assist/core/models/api_models.dart';
import 'package:infra_assist/core/network/api_client.dart';

enum AuthStatus { loading, unauthenticated, authenticated, passwordRecovery }

enum AuthEventKind { signedIn, signedOut, passwordRecovery, tokenRefreshed }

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
  });

  const AuthSessionState.loading() : this(status: AuthStatus.loading);

  final AuthStatus status;
  final String? userId;
  final String? email;
  final UserProfileBundle? profileBundle;
  final bool profileLoading;
  final ApiFailure? profileError;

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

  Future<void> updatePassword({required String newPassword});

  Future<void> signOut();

  void dispose();
}

String buildPasswordResetRedirectUrl({bool? overrideIsWeb, Uri? baseUri}) {
  final isWeb = overrideIsWeb ?? kIsWeb;
  if (isWeb) {
    final origin = (baseUri ?? Uri.base).origin;
    if (origin.isNotEmpty && origin != 'null') {
      return '$origin/auth/update-password';
    }
    return 'http://localhost:8080/auth/update-password';
  }
  return 'io.infraassist.app://reset-password';
}

class SupabaseAuthRepository implements AuthRepository {
  SupabaseAuthRepository(this._client) {
    _sub = _client.auth.onAuthStateChange.listen((data) {
      final session = data.session;
      final user = session?.user;
      if (data.event == AuthChangeEvent.passwordRecovery) {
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
      } else {
        _controller.add(
          AuthEventNotice(
            kind: AuthEventKind.signedIn,
            userId: user?.id,
            email: user?.email,
          ),
        );
      }
    });
  }

  final SupabaseClient _client;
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
    final res = await _client.auth.signUp(
      email: email.trim(),
      password: password,
      data: <String, dynamic>{'name': name.trim()},
      emailRedirectTo: buildPasswordResetRedirectUrl(),
    );
    // Returns true if session was granted immediately; false if email verification is required.
    return res.session != null;
  }

  @override
  Future<void> sendPasswordResetEmail({required String email}) async {
    await _client.auth.resetPasswordForEmail(
      email.trim(),
      redirectTo: buildPasswordResetRedirectUrl(),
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
  final repo = SupabaseAuthRepository(Supabase.instance.client);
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
      case AuthEventKind.passwordRecovery:
        state = state.copyWith(
          status: AuthStatus.passwordRecovery,
          userId: notice.userId,
          email: notice.email,
          clearProfileError: true,
        );
      case AuthEventKind.signedOut:
        state = const AuthSessionState(status: AuthStatus.unauthenticated);
      case AuthEventKind.signedIn:
        final hadUser =
            state.userId == notice.userId && state.profileBundle != null;
        state = state.copyWith(
          status: AuthStatus.authenticated,
          userId: notice.userId,
          email: notice.email,
          clearProfileError: true,
        );
        if (!hadUser) {
          unawaited(refreshProfile());
        }
      case AuthEventKind.tokenRefreshed:
        state = state.copyWith(userId: notice.userId, email: notice.email);
    }
  }

  Future<void> refreshProfile() async {
    if (!state.isAuthenticated) {
      return;
    }
    state = state.copyWith(profileLoading: true, clearProfileError: true);
    try {
      final bundle = await _apiClient.fetchMe();
      state = state.copyWith(
        profileBundle: bundle,
        profileLoading: false,
        clearProfileError: true,
      );
    } on ApiFailure catch (err) {
      if (err.kind == ApiFailureKind.unauthorized) {
        await _authRepo.signOut();
        state = const AuthSessionState(status: AuthStatus.unauthenticated);
        return;
      }
      state = state.copyWith(profileLoading: false, profileError: err);
    } catch (_) {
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
    await _authRepo.signOut();
    state = const AuthSessionState(status: AuthStatus.unauthenticated);
  }
}

final authControllerProvider =
    NotifierProvider<AuthController, AuthSessionState>(AuthController.new);

String formatAuthError(Object err) {
  if (err is AuthException) {
    return err.message;
  }
  if (err is ApiFailure) {
    return err.message;
  }
  return 'Authentication failed. Please check your details and connection.';
}
