/// Deployment environment for Flixora.
enum AppEnvironment {
  development,
  release;

  /// Parses an environment string from `--dart-define=FLIXORA_ENV=...`.
  static AppEnvironment fromString(String value) {
    switch (value.trim().toLowerCase()) {
      case 'release':
      case 'prod':
      case 'production':
        return AppEnvironment.release;
      case 'dev':
      case 'development':
      default:
        return AppEnvironment.development;
    }
  }
}
