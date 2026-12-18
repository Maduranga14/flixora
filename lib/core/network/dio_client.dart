import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';

import '../config/app_config.dart';
import '../errors/app_failure.dart';
import '../logging/app_logger.dart';

/// Creates configured [Dio] instances with centralized timeouts, logging,
/// and transient retry handling.
class DioClientFactory {
  const DioClientFactory({
    required this.config,
    required this.logger,
  });

  final AppConfig config;
  final AppLogger logger;

  Dio create({
    String? baseUrl,
    Duration retryBaseDelay = const Duration(milliseconds: 400),
    Duration maxRetryDelay = const Duration(seconds: 10),
    int maxRetries = 2,
  }) {
    final dio = Dio(
      BaseOptions(
        baseUrl: baseUrl ?? '',
        connectTimeout: config.connectTimeout,
        receiveTimeout: config.receiveTimeout,
        sendTimeout: config.connectTimeout,
        headers: const <String, Object?>{
          'Accept': 'application/json',
          'User-Agent': 'Flixora/1.0',
        },
      ),
    );

    dio.interceptors.addAll([
      _RedactingLogInterceptor(logger),
      _RetryInterceptor(
        dio: dio,
        logger: logger,
        baseDelay: retryBaseDelay,
        maxRetryDelay: maxRetryDelay,
        maxRetries: maxRetries,
      ),
    ]);

    return dio;
  }
}

/// Maps [DioException] instances to domain [NetworkFailure]s without
/// exposing sensitive request headers or query parameters in [AppFailure.message].
NetworkFailure mapDioExceptionToFailure(DioException error) {
  final status = error.response?.statusCode;
  switch (error.type) {
    case DioExceptionType.connectionTimeout:
    case DioExceptionType.sendTimeout:
    case DioExceptionType.receiveTimeout:
    case DioExceptionType.transformTimeout:
      return NetworkFailure(
        message: 'Network request timed out.',
        code: 'network_timeout',
        statusCode: status,
        isRetryable: true,
        cause: error,
      );
    case DioExceptionType.connectionError:
      return NetworkFailure(
        message: 'Unable to reach remote server. Check your connection.',
        code: 'connection_error',
        statusCode: status,
        isRetryable: true,
        cause: error,
      );
    case DioExceptionType.badResponse:
      final retryable = status == 429 || (status != null && status >= 500);
      return NetworkFailure(
        message: 'Server returned HTTP ${status ?? 'unknown'}.',
        code: status == 429 ? 'rate_limited' : 'http_error',
        statusCode: status,
        isRetryable: retryable,
        cause: error,
      );
    case DioExceptionType.cancel:
      return NetworkFailure(
        message: 'Request was cancelled.',
        code: 'cancelled',
        statusCode: status,
        isRetryable: false,
        cause: error,
      );
    case DioExceptionType.badCertificate:
      return NetworkFailure(
        message: 'TLS certificate validation failed.',
        code: 'bad_certificate',
        statusCode: status,
        isRetryable: false,
        cause: error,
      );
    case DioExceptionType.unknown:
      return NetworkFailure(
        message: 'Unexpected network error.',
        code: 'network_unknown',
        statusCode: status,
        isRetryable: false,
        cause: error,
      );
  }
}

class _RedactingLogInterceptor extends Interceptor {
  _RedactingLogInterceptor(this._logger);

  final AppLogger _logger;

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    _logger.debug('HTTP', '--> ${options.method} ${options.uri}');
    handler.next(options);
  }

  @override
  void onResponse(
    Response<dynamic> response,
    ResponseInterceptorHandler handler,
  ) {
    _logger.debug(
      'HTTP',
      '<-- ${response.statusCode} ${response.requestOptions.uri}',
    );
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    _logger.warning(
      'HTTP',
      'x-- ${err.type.name} (${err.response?.statusCode}) ${err.requestOptions.uri}',
    );
    handler.next(err);
  }
}

class _RetryInterceptor extends Interceptor {
  _RetryInterceptor({
    required this.dio,
    required this.logger,
    required this.baseDelay,
    required this.maxRetryDelay,
    required this.maxRetries,
  });

  final Dio dio;
  final AppLogger logger;
  final Duration baseDelay;
  final Duration maxRetryDelay;
  final int maxRetries;

  static const _retryAttemptKey = '_flixora_retry_attempt';
  static const _idempotentExtraKey = 'idempotent';
  static const _idempotentMethods = <String>{'GET', 'HEAD', 'OPTIONS'};

  bool _isEligibleMethod(RequestOptions options) {
    if (options.extra[_idempotentExtraKey] == true) return true;
    return _idempotentMethods.contains(options.method.toUpperCase());
  }

  Duration _computeDelay(DioException err, int attempt) {
    if (err.response?.statusCode == 429) {
      final rawRetryAfter = err.response?.headers.value('retry-after');
      final retryAfter = _parseRetryAfter(rawRetryAfter);
      if (retryAfter != null) {
        return retryAfter > maxRetryDelay ? maxRetryDelay : retryAfter;
      }
    }

    final exponentialMs = baseDelay.inMilliseconds * (1 << attempt);
    final cappedMs = exponentialMs.clamp(0, maxRetryDelay.inMilliseconds);
    return Duration(milliseconds: cappedMs);
  }

  Duration? _parseRetryAfter(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final trimmed = raw.trim();
    final seconds = int.tryParse(trimmed);
    if (seconds != null) {
      return seconds <= 0 ? Duration.zero : Duration(seconds: seconds);
    }
    try {
      final target = HttpDate.parse(trimmed).toUtc();
      final diff = target.difference(DateTime.now().toUtc());
      return diff.isNegative ? Duration.zero : diff;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> onError(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    if (CancelToken.isCancel(err) ||
        (err.requestOptions.cancelToken?.isCancelled ?? false)) {
      handler.next(err);
      return;
    }

    final attempt = (err.requestOptions.extra[_retryAttemptKey] as int?) ?? 0;
    final failure = mapDioExceptionToFailure(err);

    if (!failure.isRetryable ||
        !_isEligibleMethod(err.requestOptions) ||
        attempt >= maxRetries) {
      handler.next(err);
      return;
    }

    final nextAttempt = attempt + 1;
    final delay = _computeDelay(err, attempt);
    logger.debug(
      'HTTP',
      'Retrying ($nextAttempt/$maxRetries) after ${delay.inMilliseconds}ms: ${err.requestOptions.uri}',
    );
    await Future<void>.delayed(delay);

    if (err.requestOptions.cancelToken?.isCancelled ?? false) {
      handler.next(err);
      return;
    }

    final options = err.requestOptions;
    options.extra[_retryAttemptKey] = nextAttempt;

    try {
      final response = await dio.fetch<dynamic>(options);
      handler.resolve(response);
    } on DioException catch (retryErr) {
      handler.next(retryErr);
    }
  }
}
