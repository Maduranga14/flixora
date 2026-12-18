import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flixora/core/config/app_config.dart';
import 'package:flixora/core/logging/app_logger.dart';
import 'package:flixora/core/network/dio_client.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeHttpClientAdapter implements HttpClientAdapter {
  _FakeHttpClientAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options, int callCount)
      handler;
  int calls = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls++;
    return handler(options, calls);
  }

  @override
  void close({bool force = false}) {}
}

Dio _createTestDio(
  _FakeHttpClientAdapter adapter, {
  Duration retryBaseDelay = const Duration(milliseconds: 5),
  Duration maxRetryDelay = const Duration(milliseconds: 50),
  int maxRetries = 2,
}) {
  final dio = DioClientFactory(
    config: AppConfig.fromEnvironment(),
    logger: StructuredAppLogger(verbose: false),
  ).create(
    retryBaseDelay: retryBaseDelay,
    maxRetryDelay: maxRetryDelay,
    maxRetries: maxRetries,
  );
  dio.httpClientAdapter = adapter;
  return dio;
}

void main() {
  group('DioClientFactory & mapDioExceptionToFailure', () {
    test('configures timeouts and default headers', () {
      final config = AppConfig.fromEnvironment();
      final logger = StructuredAppLogger(verbose: false);
      final dio = DioClientFactory(config: config, logger: logger).create();

      expect(dio.options.connectTimeout, config.connectTimeout);
      expect(dio.options.receiveTimeout, config.receiveTimeout);
      expect(dio.options.headers['Accept'], 'application/json');
      dio.close();
    });

    test('maps timeout and HTTP 429 as retryable NetworkFailure without leaking URL/headers', () {
      final req = RequestOptions(
        path: 'https://api.example.com/search?api_key=secret123',
        headers: {'Authorization': 'Bearer secret_token'},
      );
      final timeoutErr = DioException(
        requestOptions: req,
        type: DioExceptionType.receiveTimeout,
      );
      final mappedTimeout = mapDioExceptionToFailure(timeoutErr);
      expect(mappedTimeout.code, 'network_timeout');
      expect(mappedTimeout.isRetryable, isTrue);
      expect(mappedTimeout.message, isNot(contains('secret123')));
      expect(mappedTimeout.message, isNot(contains('secret_token')));

      final rateLimitErr = DioException(
        requestOptions: req,
        type: DioExceptionType.badResponse,
        response: Response<void>(requestOptions: req, statusCode: 429),
      );
      final mappedRateLimit = mapDioExceptionToFailure(rateLimitErr);
      expect(mappedRateLimit.code, 'rate_limited');
      expect(mappedRateLimit.statusCode, 429);
      expect(mappedRateLimit.isRetryable, isTrue);
    });

    test('maps HTTP 404 as non-retryable NetworkFailure', () {
      final req = RequestOptions(path: '/missing');
      final notFoundErr = DioException(
        requestOptions: req,
        type: DioExceptionType.badResponse,
        response: Response<void>(requestOptions: req, statusCode: 404),
      );
      final mapped = mapDioExceptionToFailure(notFoundErr);
      expect(mapped.statusCode, 404);
      expect(mapped.isRetryable, isFalse);
    });
  });

  group('RetryInterceptor behavior', () {
    test('retries idempotent GET on 500 and succeeds', () async {
      final adapter = _FakeHttpClientAdapter((options, call) async {
        if (call == 1) {
          return ResponseBody.fromString('error', 500);
        }
        return ResponseBody.fromString('{"ok":true}', 200);
      });
      final dio = _createTestDio(adapter);
      addTearDown(dio.close);

      final resp = await dio.get<String>('https://example.com/test');
      expect(resp.statusCode, 200);
      expect(adapter.calls, 2);
    });

    test('does not retry non-idempotent POST on 500 unless marked idempotent', () async {
      final adapter = _FakeHttpClientAdapter(
        (options, call) async => ResponseBody.fromString('error', 500),
      );
      final dio = _createTestDio(adapter);
      addTearDown(dio.close);

      await expectLater(
        () => dio.post<String>('https://example.com/mutate'),
        throwsA(isA<DioException>()),
      );
      expect(adapter.calls, 1);
    });

    test('respects bounded Retry-After on HTTP 429 and avoids retry loops', () async {
      final adapter = _FakeHttpClientAdapter(
        (options, call) async => ResponseBody.fromString(
          'rate limited',
          429,
          headers: {
            'retry-after': ['120'],
          },
        ),
      );
      final dio = _createTestDio(
        adapter,
        maxRetryDelay: const Duration(milliseconds: 20),
        maxRetries: 2,
      );
      addTearDown(dio.close);

      final sw = Stopwatch()..start();
      await expectLater(
        () => dio.get<String>('https://example.com/rate-limited'),
        throwsA(isA<DioException>()),
      );
      sw.stop();

      expect(adapter.calls, 3); // 1 initial + 2 retries
      expect(sw.elapsedMilliseconds, lessThan(1000));
    });

    test('does not retry cancelled requests', () async {
      final cancelToken = CancelToken();
      final adapter = _FakeHttpClientAdapter((options, call) async {
        cancelToken.cancel('user cancelled');
        throw DioException.requestCancelled(
          requestOptions: options,
          reason: 'user cancelled',
        );
      });
      final dio = _createTestDio(adapter);
      addTearDown(dio.close);

      await expectLater(
        () => dio.get<String>(
          'https://example.com/cancel',
          cancelToken: cancelToken,
        ),
        throwsA(isA<DioException>()),
      );
      expect(adapter.calls, 1);
    });
  });
}
