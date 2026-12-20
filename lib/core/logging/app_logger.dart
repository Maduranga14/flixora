import 'dart:developer' as developer;

enum LogLevel { debug, info, warning, error }

/// Structured log entry emitted by [AppLogger].
class LogEntry {
  const LogEntry({
    required this.timestamp,
    required this.level,
    required this.tag,
    required this.message,
    this.error,
    this.stackTrace,
  });

  final DateTime timestamp;
  final LogLevel level;
  final String tag;
  final String message;
  final String? error;
  final StackTrace? stackTrace;

  @override
  String toString() {
    final errPart = error != null ? ' | error=$error' : '';
    return '[${timestamp.toIso8601String()}][${level.name.toUpperCase()}][$tag] $message$errPart';
  }
}

/// Centralized, redacting logger for Flixora.
abstract interface class AppLogger {
  void debug(String tag, String message);
  void info(String tag, String message);
  void warning(
    String tag,
    String message, [
    Object? error,
    StackTrace? stackTrace,
  ]);
  void error(
    String tag,
    String message, [
    Object? error,
    StackTrace? stackTrace,
  ]);
}

/// Default logger that filters verbose logs in release mode and redacts
/// sensitive credentials from messages and error strings.
class StructuredAppLogger implements AppLogger {
  StructuredAppLogger({
    required this.verbose,
    this.sink,
  });

  final bool verbose;
  final void Function(LogEntry entry)? sink;

  static final RegExp _secretQueryPattern = RegExp(
    r'(api_key|apikey|anon_key|anonkey|supabase_key|service_role|token|access_token|refresh_token|authorization|password|secret)=([^&\s]+)',
    caseSensitive: false,
  );

  static final RegExp _bearerHeaderPattern = RegExp(
    r'(authorization\s*[:=]\s*(?:bearer|basic)\s+)([^\s,;]+)|((?:bearer|basic)\s+)([A-Za-z0-9\-._~+/]+=*)',
    caseSensitive: false,
  );

  static final RegExp _jsonSecretPattern = RegExp(
    r'("(?:api_key|apikey|anon_key|anonKey|supabase_key|service_role|token|access_token|refresh_token|authorization|password|secret)"\s*:\s*")([^"]*)(")',
    caseSensitive: false,
  );

  static final RegExp _jwtOrSupabaseKeyPattern = RegExp(
    r'\b(eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}|sb_(?:publishable|secret)_[A-Za-z0-9_-]+)\b',
  );

  /// Redacts sensitive query parameters, auth headers, JSON fields, and JWTs.
  static String redact(String input) {
    var output = input.replaceAllMapped(
      _secretQueryPattern,
      (m) => '${m.group(1)}=***',
    );
    output = output.replaceAllMapped(_bearerHeaderPattern, (m) {
      if (m.group(1) != null) {
        return '${m.group(1)}***';
      }
      return '${m.group(3)}***';
    });
    output = output.replaceAllMapped(
      _jsonSecretPattern,
      (m) => '${m.group(1)}***${m.group(3)}',
    );
    output = output.replaceAll(_jwtOrSupabaseKeyPattern, '***');
    return output;
  }

  @override
  void debug(String tag, String message) {
    if (!verbose) return;
    _emit(LogLevel.debug, tag, message);
  }

  @override
  void info(String tag, String message) {
    _emit(LogLevel.info, tag, message);
  }

  @override
  void warning(
    String tag,
    String message, [
    Object? error,
    StackTrace? stackTrace,
  ]) {
    _emit(LogLevel.warning, tag, message, error, stackTrace);
  }

  @override
  void error(
    String tag,
    String message, [
    Object? error,
    StackTrace? stackTrace,
  ]) {
    _emit(LogLevel.error, tag, message, error, stackTrace);
  }

  void _emit(
    LogLevel level,
    String tag,
    String message, [
    Object? error,
    StackTrace? stackTrace,
  ]) {
    final redactedError = error != null ? redact(error.toString()) : null;
    final entry = LogEntry(
      timestamp: DateTime.now().toUtc(),
      level: level,
      tag: tag,
      message: redact(message),
      error: redactedError,
      stackTrace: stackTrace,
    );

    if (sink != null) {
      sink!(entry);
      return;
    }

    developer.log(
      entry.toString(),
      name: 'Flixora.$tag',
      error: redactedError,
      stackTrace: stackTrace,
    );
  }
}
