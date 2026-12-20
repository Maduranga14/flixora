/// Base sealed failure type for domain and data layers.
sealed class AppFailure {
  const AppFailure({
    required this.message,
    this.code,
    this.cause,
  });

  final String message;
  final String? code;
  final Object? cause;

  @override
  String toString() => '$runtimeType(code=$code, message=$message)';
}

final class NetworkFailure extends AppFailure {
  const NetworkFailure({
    required super.message,
    super.code,
    super.cause,
    this.statusCode,
    this.isRetryable = false,
  });

  final int? statusCode;
  final bool isRetryable;
}

final class DatabaseFailure extends AppFailure {
  const DatabaseFailure({
    required super.message,
    super.code,
    super.cause,
  });
}

final class PlaybackFailure extends AppFailure {
  const PlaybackFailure({
    required super.message,
    super.code,
    super.cause,
  });
}

final class NotFoundFailure extends AppFailure {
  const NotFoundFailure({
    required super.message,
    super.code,
    super.cause,
  });
}

final class ValidationFailure extends AppFailure {
  const ValidationFailure({
    required super.message,
    super.code,
    super.cause,
  });
}

final class AuthFailure extends AppFailure {
  const AuthFailure({
    required super.message,
    super.code,
    super.cause,
  });
}

final class UnexpectedFailure extends AppFailure {
  const UnexpectedFailure({
    required super.message,
    super.code,
    super.cause,
  });
}
