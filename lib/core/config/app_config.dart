import 'app_environment.dart';

/// Immutable application configuration injected at startup.
///
/// Values are supplied via `--dart-define` or `--dart-define-from-file`
/// so no API keys or secrets are committed to source control.
///
/// **Security note:** Values compiled into a Flutter client via `--dart-define`
/// are embedded in the application binary and are extractable via reverse
/// engineering. Do not treat client-side API keys (such as `TMDB_API_KEY`) as
/// confidential secrets; for public/commercial releases, route privileged calls
/// through a backend proxy.
class AppConfig {
  const AppConfig({
    required this.environment,
    required this.tmdbApiKey,
    required this.tmdbBaseUrl,
    required this.anilistGraphqlUrl,
    required this.internetArchiveBaseUrl,
    required this.enableVerboseLogging,
    required this.connectTimeout,
    required this.receiveTimeout,
    this.supabaseUrl = '',
    this.supabaseAnonKey = '',
  });

  /// Builds configuration from compile-time `String.fromEnvironment` values.
  factory AppConfig.fromEnvironment() {
    const rawEnv = String.fromEnvironment(
      'FLIXORA_ENV',
      defaultValue: 'development',
    );
    final env = AppEnvironment.fromString(rawEnv);

    return AppConfig(
      environment: env,
      tmdbApiKey: const String.fromEnvironment('TMDB_API_KEY'),
      tmdbBaseUrl: const String.fromEnvironment(
        'TMDB_BASE_URL',
        defaultValue: 'https://api.themoviedb.org/3',
      ),
      anilistGraphqlUrl: const String.fromEnvironment(
        'ANILIST_GRAPHQL_URL',
        defaultValue: 'https://graphql.anilist.co',
      ),
      internetArchiveBaseUrl: const String.fromEnvironment(
        'IA_BASE_URL',
        defaultValue: 'https://archive.org',
      ),
      supabaseUrl: normalizeSupabaseUrl(
        const String.fromEnvironment('SUPABASE_URL'),
      ),
      supabaseAnonKey: const String.fromEnvironment('SUPABASE_ANON_KEY'),
      enableVerboseLogging: env == AppEnvironment.development,
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 20),
    );
  }

  final AppEnvironment environment;
  final String tmdbApiKey;
  final String tmdbBaseUrl;
  final String anilistGraphqlUrl;
  final String internetArchiveBaseUrl;
  final String supabaseUrl;
  final String supabaseAnonKey;
  final bool enableVerboseLogging;
  final Duration connectTimeout;
  final Duration receiveTimeout;

  bool get isRelease => environment == AppEnvironment.release;
  bool get hasTmdbKey => tmdbApiKey.trim().isNotEmpty;
  bool get hasSupabaseConfig =>
      normalizeSupabaseUrl(supabaseUrl).isNotEmpty &&
      supabaseAnonKey.trim().isNotEmpty;

  /// Normalizes a Supabase project URL to its base origin (`scheme://authority`),
  /// fixing accidental duplicated/broken schemes (e.g. `https://https//...`)
  /// and stripping copied service path suffixes (`/rest/v1`, `/auth/v1`, etc.).
  ///
  /// Returns an empty string if the input cannot be parsed into a valid
  /// `http`/`https` origin.
  static String normalizeSupabaseUrl(String raw) {
    var value = raw.trim();
    if (value.isEmpty) return '';

    // Strip accidental surrounding quotes from shell/env defines.
    if ((value.startsWith('"') && value.endsWith('"')) ||
        (value.startsWith("'") && value.endsWith("'"))) {
      value = value.substring(1, value.length - 1).trim();
    }

    // Collapse repeated or colon-less scheme prefixes like `https://https//` or `https//`.
    final repeatedScheme = RegExp(r'^(https?)(?::?//+)+', caseSensitive: false);
    String? detectedScheme;
    while (true) {
      final match = repeatedScheme.firstMatch(value);
      if (match == null) break;
      detectedScheme ??= match.group(1)!.toLowerCase();
      value = value.substring(match.end);
    }
    if (detectedScheme != null) {
      value = '$detectedScheme://$value';
    }

    final uri = Uri.tryParse(value);
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty) {
      return '';
    }
    if (!uri.host.contains('.') && uri.host.toLowerCase() != 'localhost') {
      return '';
    }

    return '${uri.scheme}://${uri.authority}';
  }
}
