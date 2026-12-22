import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flixora/core/errors/app_failure.dart';
import 'package:flixora/core/errors/result.dart';
import 'package:flixora/core/logging/app_logger.dart';
import 'package:flixora/core/platform/platform_info.dart';
import 'package:flixora/features/updates/data/github_release_client.dart';
import 'package:flixora/features/updates/domain/semantic_version.dart';
import 'package:flixora/features/updates/domain/update_state.dart';
import 'package:flutter_test/flutter_test.dart';

typedef _MockResponder = ResponseBody Function(RequestOptions options);

class _MockDioAdapter implements HttpClientAdapter {
  _MockDioAdapter(this._responder);

  final _MockResponder _responder;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return _responder(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(
  Object body, {
  int statusCode = 200,
  Map<String, List<String>>? headers,
}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: <String, List<String>>{
      Headers.contentTypeHeader: <String>['application/json; charset=utf-8'],
      ...?headers,
    },
  );
}

void main() {
  final logger = StructuredAppLogger(verbose: false);
  final current = SemanticVersion.tryParse('0.5.1+1')!;

  Map<String, dynamic> validReleasePayload({
    String tagName = 'v0.6.0',
    bool draft = false,
    bool prerelease = false,
    List<Map<String, dynamic>>? assets,
  }) {
    return <String, dynamic>{
      'tag_name': tagName,
      'name': 'Flixora $tagName',
      'body': 'Release notes for $tagName',
      'draft': draft,
      'prerelease': prerelease,
      'published_at': '2026-12-23T00:00:00Z',
      'html_url': 'https://github.com/Maduranga14/flixora/releases/tag/$tagName',
      'assets': assets ??
          <Map<String, dynamic>>[
            <String, dynamic>{
              'name': 'flixora-$tagName-android-arm64.apk',
              'browser_download_url':
                  'https://github.com/Maduranga14/flixora/releases/download/$tagName/flixora-$tagName-android-arm64.apk',
              'size': 1024,
            },
            <String, dynamic>{
              'name': 'flixora-$tagName-windows-x64.zip',
              'browser_download_url':
                  'https://github.com/Maduranga14/flixora/releases/download/$tagName/flixora-$tagName-windows-x64.zip',
              'size': 2048,
            },
            <String, dynamic>{
              'name': 'flixora-$tagName-windows-x64-setup.exe',
              'browser_download_url':
                  'https://github.com/Maduranga14/flixora/releases/download/$tagName/flixora-$tagName-windows-x64-setup.exe',
              'size': 3072,
            },
            <String, dynamic>{
              'name': 'SHA256SUMS.txt',
              'browser_download_url':
                  'https://github.com/Maduranga14/flixora/releases/download/$tagName/SHA256SUMS.txt',
              'size': 256,
            },
          ],
    };
  }

  GitHubReleaseClient makeClient(_MockResponder responder) {
    final dio = Dio()..httpClientAdapter = _MockDioAdapter(responder);
    return GitHubReleaseClient(dio: dio, logger: logger);
  }

  group('GitHubReleaseClient', () {
    test('selects Windows setup exe (never portable zip) when newer stable exists', () async {
      final client = makeClient((_) => _jsonResponse(validReleasePayload()));
      final res = await client.checkForUpdate(
        currentVersion: current,
        platform: AppPlatform.windows,
      );

      expect(res, isA<Success<UpdateCheckResult>>());
      final value = (res as Success<UpdateCheckResult>).value;
      expect(value, isA<UpdateAvailable>());
      final avail = value as UpdateAvailable;
      expect(avail.release.tagName, 'v0.6.0');
      expect(avail.platformAsset.name, 'flixora-v0.6.0-windows-x64-setup.exe');
      expect(avail.checksumAsset.name, 'SHA256SUMS.txt');
    });

    test('selects Android ARM64 APK when newer stable exists', () async {
      final client = makeClient((_) => _jsonResponse(validReleasePayload()));
      final res = await client.checkForUpdate(
        currentVersion: current,
        platform: AppPlatform.android,
      );

      final avail = (res as Success<UpdateCheckResult>).value as UpdateAvailable;
      expect(avail.platformAsset.name, 'flixora-v0.6.0-android-arm64.apk');
    });

    test('ignores draft and prerelease releases', () async {
      for (final payload in [
        validReleasePayload(draft: true),
        validReleasePayload(prerelease: true),
        validReleasePayload(tagName: 'v0.6.0-beta.1'),
      ]) {
        final client = makeClient((_) => _jsonResponse(payload));
        final res = await client.checkForUpdate(
          currentVersion: current,
          platform: AppPlatform.windows,
        );
        final value = (res as Success<UpdateCheckResult>).value;
        expect(value, isA<UpdateUpToDate>());
      }
    });

    test('treats same version with different build metadata as up to date', () async {
      final client = makeClient(
        (_) => _jsonResponse(validReleasePayload(tagName: 'v0.5.1+99')),
      );
      final res = await client.checkForUpdate(
        currentVersion: current,
        platform: AppPlatform.android,
      );
      expect((res as Success<UpdateCheckResult>).value, isA<UpdateUpToDate>());
    });

    test('returns up to date on 404 (no published stable release)', () async {
      final client = makeClient(
        (_) => _jsonResponse({'message': 'Not Found'}, statusCode: 404),
      );
      final res = await client.checkForUpdate(
        currentVersion: current,
        platform: AppPlatform.android,
      );
      expect((res as Success<UpdateCheckResult>).value, isA<UpdateUpToDate>());
    });

    test('maps rate limit 403/429 to retryable NetworkFailure', () async {
      final client = makeClient(
        (_) => _jsonResponse(
          {'message': 'API rate limit exceeded'},
          statusCode: 403,
          headers: <String, List<String>>{
            'x-ratelimit-remaining': <String>['0'],
          },
        ),
      );
      final res = await client.checkForUpdate(
        currentVersion: current,
        platform: AppPlatform.windows,
      );
      expect(res, isA<FailureResult<UpdateCheckResult>>());
      final failure = (res as FailureResult<UpdateCheckResult>).failure;
      expect(failure, isA<NetworkFailure>());
      expect(failure.code, 'github_rate_limited');
      expect((failure as NetworkFailure).isRetryable, isTrue);
    });

    test('rejects malformed response and invalid tag version', () async {
      final malformedClient = makeClient(
        (_) => ResponseBody.fromString('["not-a-map"]', 200),
      );
      final malformedRes = await malformedClient.checkForUpdate(
        currentVersion: current,
        platform: AppPlatform.windows,
      );
      expect(malformedRes, isA<FailureResult<UpdateCheckResult>>());

      final badTagClient = makeClient(
        (_) => _jsonResponse(validReleasePayload(tagName: 'latest')),
      );
      final badTagRes = await badTagClient.checkForUpdate(
        currentVersion: current,
        platform: AppPlatform.windows,
      );
      expect(badTagRes, isA<FailureResult<UpdateCheckResult>>());
      expect(
        (badTagRes as FailureResult<UpdateCheckResult>).failure.code,
        'invalid_release_version',
      );
    });

    test('fails when expected platform asset or SHA256SUMS.txt is missing or unapproved host', () async {
      final noExeClient = makeClient(
        (_) => _jsonResponse(
          validReleasePayload(
            assets: <Map<String, dynamic>>[
              <String, dynamic>{
                'name': 'flixora-v0.6.0-windows-x64.zip',
                'browser_download_url':
                    'https://github.com/Maduranga14/flixora/releases/download/v0.6.0/flixora-v0.6.0-windows-x64.zip',
                'size': 2048,
              },
              <String, dynamic>{
                'name': 'SHA256SUMS.txt',
                'browser_download_url':
                    'https://github.com/Maduranga14/flixora/releases/download/v0.6.0/SHA256SUMS.txt',
                'size': 256,
              },
            ],
          ),
        ),
      );
      final noExeRes = await noExeClient.checkForUpdate(
        currentVersion: current,
        platform: AppPlatform.windows,
      );
      expect(
        (noExeRes as FailureResult<UpdateCheckResult>).failure.code,
        'missing_platform_asset',
      );

      final unapprovedHostClient = makeClient(
        (_) => _jsonResponse(
          validReleasePayload(
            assets: <Map<String, dynamic>>[
              <String, dynamic>{
                'name': 'flixora-v0.6.0-windows-x64-setup.exe',
                'browser_download_url': 'https://evil.example.com/setup.exe',
                'size': 2048,
              },
              <String, dynamic>{
                'name': 'SHA256SUMS.txt',
                'browser_download_url':
                    'https://github.com/Maduranga14/flixora/releases/download/v0.6.0/SHA256SUMS.txt',
                'size': 256,
              },
            ],
          ),
        ),
      );
      final hostRes = await unapprovedHostClient.checkForUpdate(
        currentVersion: current,
        platform: AppPlatform.windows,
      );
      expect(
        (hostRes as FailureResult<UpdateCheckResult>).failure.code,
        'missing_platform_asset',
      );
    });

    test('rejects unsupported platform safely', () async {
      final client = makeClient((_) => _jsonResponse(validReleasePayload()));
      final res = await client.checkForUpdate(
        currentVersion: current,
        platform: AppPlatform.unsupported,
      );
      expect(res, isA<FailureResult<UpdateCheckResult>>());
      expect(
        (res as FailureResult<UpdateCheckResult>).failure.code,
        'unsupported_platform',
      );
    });
  });
}
