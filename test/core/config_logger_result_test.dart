import 'package:flixora/core/config/app_config.dart';
import 'package:flixora/core/config/app_environment.dart';
import 'package:flixora/core/config/supabase_bootstrap.dart';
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
      expect(config.hasSupabaseConfig, isFalse);
    });

    test('hasSupabaseConfig validates URL and anonKey', () {
      const valid = AppConfig(
        environment: AppEnvironment.development,
        tmdbApiKey: '',
        tmdbBaseUrl: 'https://api.themoviedb.org/3',
        anilistGraphqlUrl: 'https://graphql.anilist.co',
        internetArchiveBaseUrl: 'https://archive.org',
        supabaseUrl: 'https://xyz.supabase.co',
        supabaseAnonKey: 'anon_key_value',
        enableVerboseLogging: true,
        connectTimeout: Duration(seconds: 15),
        receiveTimeout: Duration(seconds: 20),
      );
      const invalidUrl = AppConfig(
        environment: AppEnvironment.development,
        tmdbApiKey: '',
        tmdbBaseUrl: 'https://api.themoviedb.org/3',
        anilistGraphqlUrl: 'https://graphql.anilist.co',
        internetArchiveBaseUrl: 'https://archive.org',
        supabaseUrl: 'not-a-url',
        supabaseAnonKey: 'anon_key_value',
        enableVerboseLogging: true,
        connectTimeout: Duration(seconds: 15),
        receiveTimeout: Duration(seconds: 20),
      );

      expect(valid.hasSupabaseConfig, isTrue);
      expect(invalidUrl.hasSupabaseConfig, isFalse);
      expect(
        AppConfig.normalizeSupabaseUrl(
          'https://https//epumkfvewaoubkhsbhrc.supabase.co/rest/v1/',
        ),
        'https://epumkfvewaoubkhsbhrc.supabase.co',
      );
      expect(
        AppConfig.normalizeSupabaseUrl('https//example.supabase.co/auth/v1/'),
        'https://example.supabase.co',
      );
      expect(
        AppConfig.normalizeSupabaseUrl('http://127.0.0.1:54321/rest/v1'),
        'http://127.0.0.1:54321',
      );
      expect(AppConfig.normalizeSupabaseUrl('https://https'), isEmpty);
    });
  });

  group('initializeSupabaseGracefully', () {
    test('falls back to guest mode when unconfigured without calling initializer',
        () async {
      final entries = <LogEntry>[];
      final logger = StructuredAppLogger(verbose: true, sink: entries.add);
      var called = false;

      final status = await initializeSupabaseGracefully(
        config: AppConfig.fromEnvironment(),
        logger: logger,
        initializer: ({required url, required anonKey}) async {
          called = true;
        },
      );

      expect(called, isFalse);
      expect(status.configured, isFalse);
      expect(status.initialized, isFalse);
      expect(status.isGuestFallback, isTrue);
    });

    test('initializes when configured and falls back gracefully on failure',
        () async {
      final entries = <LogEntry>[];
      final logger = StructuredAppLogger(verbose: true, sink: entries.add);
      const config = AppConfig(
        environment: AppEnvironment.development,
        tmdbApiKey: '',
        tmdbBaseUrl: 'https://api.themoviedb.org/3',
        anilistGraphqlUrl: 'https://graphql.anilist.co',
        internetArchiveBaseUrl: 'https://archive.org',
        supabaseUrl: 'https://xyz.supabase.co',
        supabaseAnonKey: 'sb_publishable_abc123',
        enableVerboseLogging: true,
        connectTimeout: Duration(seconds: 15),
        receiveTimeout: Duration(seconds: 20),
      );

      final okStatus = await initializeSupabaseGracefully(
        config: config,
        logger: logger,
        initializer: ({required url, required anonKey}) async {},
      );
      expect(okStatus.initialized, isTrue);
      expect(okStatus.isGuestFallback, isFalse);

      final failStatus = await initializeSupabaseGracefully(
        config: config,
        logger: logger,
        initializer: ({required url, required anonKey}) async {
          throw Exception('Network failed with anon_key=sb_publishable_abc123');
        },
      );
      expect(failStatus.configured, isTrue);
      expect(failStatus.initialized, isFalse);
      expect(failStatus.isGuestFallback, isTrue);
      expect(failStatus.errorMessage, isNot(contains('sb_publishable_abc123')));
    });
  });

  group('StructuredAppLogger', () {
    test('redacts query params, auth headers, JSON bodies, JWTs, and Supabase keys',
        () {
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
        'Payload {"password":"mypassword","access_token":"tok_999","anonKey":"sb_publishable_123"}',
        Exception(
          'Failed with secret=topsecret and jwt eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjMifQ.sig_value_123',
        ),
      );

      expect(entries, hasLength(2));
      expect(
        entries[0].message,
        'GET /movie?api_key=***&token=*** Authorization: Bearer ***',
      );
      expect(
        entries[1].message,
        'Payload {"password":"***","access_token":"***","anonKey":"***"}',
      );
      expect(
        entries[1].error,
        'Exception: Failed with secret=*** and jwt ***',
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
