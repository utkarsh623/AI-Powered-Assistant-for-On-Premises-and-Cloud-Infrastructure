import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

bool isEmailThrottle(Object error) =>
    error is AuthException &&
    (error.code == 'over_email_send_rate_limit' ||
        error.code == 'over_request_rate_limit' ||
        error.statusCode == '429');

int? _reportedWait(AuthException error) {
  final seconds = RegExp(
    r'after (\d+) seconds?',
    caseSensitive: false,
  ).firstMatch(error.message)?.group(1);
  return seconds == null ? null : int.tryParse(seconds);
}

String emailRequestError(Object error, String fallback) {
  if (error is! AuthException || !isEmailThrottle(error)) return fallback;
  if (_reportedWait(error) != null) {
    return 'Please wait before requesting another link. Check your inbox and spam folder for the last email.';
  }
  if (error.code == 'over_email_send_rate_limit' ||
      error.message.toLowerCase().contains('email rate limit')) {
    return 'Email sending limit reached. Check your inbox and spam for a previous link. If none arrived, try again later. The limit can last up to an hour.';
  }
  return 'Email requests are temporarily limited. Check your inbox and spam folder before trying again later.';
}

class EmailSendState {
  const EmailSendState({this.sending = false, this.waits = const {}});

  final bool sending;
  final Map<String, int> waits;

  int remaining(String email) {
    final global = waits['*'] ?? 0;
    final personal = waits[email.trim().toLowerCase()] ?? 0;
    return global > personal ? global : personal;
  }

  bool blocked(String email) => sending || remaining(email) > 0;
}

// Keep the timer outside individual forms so navigation cannot restart it.
final emailSendsProvider = NotifierProvider<EmailSends, EmailSendState>(
  EmailSends.new,
);

class EmailSends extends Notifier<EmailSendState> {
  Timer? _timer;

  @override
  EmailSendState build() {
    ref.onDispose(() => _timer?.cancel());
    return const EmailSendState();
  }

  Future<T> send<T>(String email, Future<T> Function() request) async {
    if (state.blocked(email)) {
      throw const AuthException('Please wait before requesting another link.');
    }
    state = EmailSendState(sending: true, waits: state.waits);
    var key = email.trim().toLowerCase();
    var seconds = 0;
    try {
      final result = await request();
      seconds = 60;
      return result;
    } on AuthException catch (err) {
      if (isEmailThrottle(err)) {
        final reported = _reportedWait(err);
        // Without a per-address retry time, honor the service-wide backoff.
        if (reported == null) key = '*';
        seconds = (reported ?? 60).clamp(1, 3600);
      }
      rethrow;
    } finally {
      if (ref.mounted) {
        state = EmailSendState(
          waits: {...state.waits, if (seconds > 0) key: seconds},
        );
        if (state.waits.isNotEmpty && _timer == null) _startTimer();
      }
    }
  }

  void _startTimer() {
    var lastTick = 0;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      final elapsed = timer.tick - lastTick;
      lastTick = timer.tick;
      state = EmailSendState(
        sending: state.sending,
        waits: {
          for (final entry in state.waits.entries)
            if (entry.value > elapsed) entry.key: entry.value - elapsed,
        },
      );
      if (state.waits.isEmpty) {
        timer.cancel();
        _timer = null;
      }
    });
  }
}

// GoTrue writes a new PKCE verifier before it sends the request. A rejected
// resend must leave the previously delivered link usable on this device.
class EmailLinkStorage implements GotrueAsyncStorage {
  EmailLinkStorage(this._storage);
  final GotrueAsyncStorage _storage;
  bool _requestActive = false;
  ({String key, String? previous, String replacement})? _write;

  Future<T> protect<T>(Future<T> Function() request) async {
    if (_requestActive) {
      throw const AuthException('An email request is already in progress.');
    }
    _requestActive = true;
    try {
      return await request();
    } on AuthException catch (err) {
      final write = _write;
      if (isEmailThrottle(err) &&
          write != null &&
          await getItem(key: write.key) == write.replacement) {
        final previous = write.previous;
        if (previous == null) {
          await removeItem(key: write.key);
        } else {
          await _storage.setItem(key: write.key, value: previous);
        }
      }
      rethrow;
    } finally {
      _write = null;
      _requestActive = false;
    }
  }

  @override
  Future<void> setItem({required String key, required String value}) async {
    if (_requestActive) {
      _write = (
        key: key,
        previous: await getItem(key: key),
        replacement: value,
      );
    }
    await _storage.setItem(key: key, value: value);
  }

  @override
  Future<String?> getItem({required String key}) => _storage.getItem(key: key);

  @override
  Future<void> removeItem({required String key}) =>
      _storage.removeItem(key: key);
}
