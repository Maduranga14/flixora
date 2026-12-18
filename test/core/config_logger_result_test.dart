import 'package:flixora/core/config/app_config.dart';
import 'package:flixora/core/config/app_environment.dart';
import 'package:flixora/core/errors/app_failure.dart';
import 'package:flixora/core/errors/result.dart';
import 'package:flixora/core/logging/app_logger.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AppEnvironment & AppConfig', () {
    test('parses environment strings safely with development fallback', () {
      expect(AppEnvironment.fromString('release'), AppEnvironment.release);
      expect(AppEnvironment.fromString('PROD'), AppEnvironment.release);
      expect(AppEnvironment.fromString('development'), AppEnvironment.development);
      expect(AppEnvironment.fromString('unknown'), AppEnvironment.development);
    });

    test('default config has no embedded TMDB key and enables verbose logging in dev', () {
      final config = AppConfig.fromEnvironment();
      expect(config.environment, AppEnvironment.development);
      expect(config.hasTmdbKey, isFalse);
      expect(config.enableVerboseLogging, isTrue);
      expect(config.isRelease, isFalse);
    });

    test('release config disables verbose logging and reports isRelease', () {
      const config = AppConfig(
        environment: AppEnvironment.release,
        tmdbApiKey: 'test_key',
        tmdbBaseUrl: 'https://api.themoviedb.org/3',
        anilistGraphqlUrl: 'https://graphql.anilist.co',
        internetArchiveBaseUrl: 'https://archive.org',
        enableVerboseLogging: false,
        connectTimeout: Duration(seconds: 15),
        receiveTimeout: Duration(seconds: 20),
      );

      expect(config.isRelease, isTrue);
      expect(config.enableVerboseLogging, isFalse);
      expect(config.hasTmdbKey, isTrue);
    });
  });

  group('StructuredAppLogger', () {
    test('redacts query params, auth headers, JSON bodies, and error strings', () {
      final entries = <LogEntry>[];
      final logger = StructuredAppLogger(
        verbose: false,
        sink: entries.add,
      );

      logger.debug('Test', 'should be suppressed');
      logger.info(
        'HTTP',
        'GET /movie?api_key=secret123&token=abc456 Authorization: Bearer eyJhbGciOi',
      );
      logger.warning(
        'Auth',
        'Payload {"password":"mypassword","access_token":"tok_999"}',
        Exception('Failed with secret=topsecret and Bearer jwt_token_here'),
      );

      expect(entries, hasLength(2));
      expect(
        entries[0].message,
        'GET /movie?api_key=***&token=*** Authorization: Bearer ***',
      );
      expect(
        entries[1].message,
        'Payload {"password":"***","access_token":"***"}',
      );
      expect(
        entries[1].error,
        'Exception: Failed with secret=*** and Bearer ***',
      );
    });
  });

  group('Result', () {
    test('fold handles Success and FailureResult', () {
      const Result<int> ok = Success(42);
      const Result<int> err = FailureResult(
        ValidationFailure(message: 'Invalid input', code: 'bad_input'),
      );

      expect(ok.isSuccess, isTrue);
      expect(ok.valueOrNull, 42);
      expect(ok.fold(onSuccess: (v) => v + 1, onFailure: (_) => -1), 43);

      expect(err.isFailure, isTrue);
      expect(err.failureOrNull?.code, 'bad_input');
      expect(err.fold(onSuccess: (v) => v, onFailure: (_) => -1), -1);
    });
  });
}
