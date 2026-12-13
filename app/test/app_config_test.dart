import 'package:flutter_test/flutter_test.dart';
import 'package:infra_assist/core/config/app_config.dart';

void main() {
  group('AppConfig.fromValues', () {
    test('accepts valid environment values', () {
      final config = AppConfig.fromValues(
        supabaseUrl: 'https://example.supabase.co',
        supabasePublishableKey: 'sb_publishable_test_key',
        apiBaseUrl: 'http://localhost:8080',
      );

      expect(config.supabaseUrl, 'https://example.supabase.co');
      expect(config.supabasePublishableKey, 'sb_publishable_test_key');
      expect(config.apiBaseUrl, 'http://localhost:8080');
    });

    test('throws StateError when required values are missing or invalid', () {
      expect(
        () => AppConfig.fromValues(
          supabaseUrl: '',
          supabasePublishableKey: '   ',
          apiBaseUrl: 'not-a-url',
        ),
        throwsStateError,
      );
    });
  });
}
