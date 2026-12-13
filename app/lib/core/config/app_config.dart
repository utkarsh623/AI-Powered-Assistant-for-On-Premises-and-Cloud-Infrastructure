class AppConfig {
  const AppConfig({
    required this.supabaseUrl,
    required this.supabasePublishableKey,
    required this.apiBaseUrl,
  });

  final String supabaseUrl;
  final String supabasePublishableKey;
  final String apiBaseUrl;

  static const String _rawSupabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const String _rawSupabasePublishableKey = String.fromEnvironment(
    'SUPABASE_PUBLISHABLE_KEY',
  );
  static const String _rawApiBaseUrl = String.fromEnvironment('API_BASE_URL');

  factory AppConfig.requireFromEnvironment() {
    return AppConfig.fromValues(
      supabaseUrl: _rawSupabaseUrl,
      supabasePublishableKey: _rawSupabasePublishableKey,
      apiBaseUrl: _rawApiBaseUrl,
    );
  }

  factory AppConfig.fromValues({
    required String supabaseUrl,
    required String supabasePublishableKey,
    required String apiBaseUrl,
  }) {
    final errors = <String>[];

    final trimmedUrl = supabaseUrl.trim();
    final parsedSupabaseUri = Uri.tryParse(trimmedUrl);
    if (trimmedUrl.isEmpty ||
        parsedSupabaseUri == null ||
        !parsedSupabaseUri.hasScheme ||
        parsedSupabaseUri.host.isEmpty) {
      errors.add('SUPABASE_URL must be a valid URL');
    }

    final trimmedKey = supabasePublishableKey.trim();
    if (trimmedKey.isEmpty) {
      errors.add('SUPABASE_PUBLISHABLE_KEY must be provided');
    }

    final trimmedApiUrl = apiBaseUrl.trim();
    final parsedApiUri = Uri.tryParse(trimmedApiUrl);
    if (trimmedApiUrl.isEmpty ||
        parsedApiUri == null ||
        !parsedApiUri.hasScheme ||
        parsedApiUri.host.isEmpty) {
      errors.add('API_BASE_URL must be a valid URL');
    }

    if (errors.isNotEmpty) {
      throw StateError(
        'Invalid or missing Flutter compile-time environment defines '
        '(--dart-define-from-file): ${errors.join('; ')}',
      );
    }

    return AppConfig(
      supabaseUrl: trimmedUrl,
      supabasePublishableKey: trimmedKey,
      apiBaseUrl: trimmedApiUrl,
    );
  }
}
