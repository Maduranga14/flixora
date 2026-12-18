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
  final bool enableVerboseLogging;
  final Duration connectTimeout;
  final Duration receiveTimeout;

  bool get isRelease => environment == AppEnvironment.release;
  bool get hasTmdbKey => tmdbApiKey.trim().isNotEmpty;
}
