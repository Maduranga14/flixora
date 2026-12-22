import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flixora/core/errors/app_failure.dart';
import 'package:flixora/core/errors/result.dart';
import 'package:flixora/core/logging/app_logger.dart';
import 'package:flixora/features/updates/data/release_asset_selector.dart';
import 'package:flixora/features/updates/data/update_download_service.dart';
import 'package:flixora/features/updates/domain/app_release_info.dart';
import 'package:flixora/features/updates/domain/semantic_version.dart';
import 'package:flixora/features/updates/domain/update_state.dart';
import 'package:flutter_test/flutter_test.dart';

class _DownloadMockAdapter implements HttpClientAdapter {
  _DownloadMockAdapter(this._handler);

  final Future<ResponseBody> Function(RequestOptions options) _handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      _handler(options);

  @override
  void close({bool force = false}) {}
}

void main() {
  final logger = StructuredAppLogger(verbose: false);
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('flixora_updates_test_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  final sampleBytes = Uint8List.fromList(utf8.encode('FLIXORA-INSTALLER-PAYLOAD'));
  final sampleHash = sha256.convert(sampleBytes).toString();

  final release = AppReleaseInfo(
    tagName: 'v0.6.0',
    version: SemanticVersion.tryParse('v0.6.0')!,
    name: 'Flixora v0.6.0',
    releaseNotes: 'Notes',
    isDraft: false,
    isPrerelease: false,
    assets: const <ReleaseAssetInfo>[],
  );

  final setupAsset = ReleaseAssetInfo(
    name: 'flixora-v0.6.0-windows-x64-setup.exe',
    downloadUrl: Uri.parse(
      'https://github.com/Maduranga14/flixora/releases/download/v0.6.0/flixora-v0.6.0-windows-x64-setup.exe',
    ),
    sizeBytes: sampleBytes.length,
  );

  final checksumAsset = ReleaseAssetInfo(
    name: 'SHA256SUMS.txt',
    downloadUrl: Uri.parse(
      'https://github.com/Maduranga14/flixora/releases/download/v0.6.0/SHA256SUMS.txt',
    ),
    sizeBytes: 128,
  );

  group('Sha256SumsParser', () {
    test('extracts matching hash and ignores non-matching lines', () {
      final manifest =
          '0000000000000000000000000000000000000000000000000000000000000000  other.zip\r\n'
          '${sampleHash.toUpperCase()} *release-assets/flixora-v0.6.0-windows-x64-setup.exe\r\n';
      final extracted = Sha256SumsParser.extractExpectedHash(
        manifestContent: manifest,
        targetFileName: 'flixora-v0.6.0-windows-x64-setup.exe',
      );
      expect(extracted, sampleHash);
    });

    test('rejects duplicate matching entries, empty manifest, and missing target entry', () {
      final dupManifest =
          '$sampleHash  flixora-v0.6.0-windows-x64-setup.exe\n'
          '${'b' * 64}  release-assets/flixora-v0.6.0-windows-x64-setup.exe\n';
      expect(
        Sha256SumsParser.extractExpectedHash(
          manifestContent: dupManifest,
          targetFileName: 'flixora-v0.6.0-windows-x64-setup.exe',
        ),
        isNull,
      );

      expect(
        Sha256SumsParser.extractExpectedHash(
          manifestContent: '   \r\n  ',
          targetFileName: 'flixora-v0.6.0-windows-x64-setup.exe',
        ),
        isNull,
      );

      expect(
        Sha256SumsParser.extractExpectedHash(
          manifestContent: '$sampleHash  other-file.zip\n',
          targetFileName: 'flixora-v0.6.0-windows-x64-setup.exe',
        ),
        isNull,
      );
    });
  });

  group('UpdateDownloadProgress', () {
    test('handles null, zero, and clamped receivedBytes > totalBytes', () {
      expect(
        const UpdateDownloadProgress(receivedBytes: 50, totalBytes: null).fraction,
        isNull,
      );
      expect(
        const UpdateDownloadProgress(receivedBytes: 50, totalBytes: 0).fraction,
        isNull,
      );
      expect(
        const UpdateDownloadProgress(receivedBytes: 150, totalBytes: 100).fraction,
        1.0,
      );
    });
  });

  group('UpdateDownloadService', () {
    test('follows approved GitHub CDN redirect, verifies SHA-256, and reports progress', () async {
      final dio = Dio()
        ..httpClientAdapter = _DownloadMockAdapter((options) async {
          if (options.uri.path.endsWith('SHA256SUMS.txt')) {
            return ResponseBody.fromString(
              '$sampleHash  flixora-v0.6.0-windows-x64-setup.exe\n',
              200,
            );
          }
          if (options.method == 'HEAD' && options.uri.host == 'github.com') {
            return ResponseBody.fromString(
              '',
              302,
              headers: <String, List<String>>{
                'location': <String>[
                  'https://objects.githubusercontent.com/github-production-release-asset/setup.exe',
                ],
              },
            );
          }
          if (options.method == 'HEAD' &&
              options.uri.host == 'objects.githubusercontent.com') {
            return ResponseBody.fromString('', 200);
          }
          if (options.method == 'GET' &&
              options.uri.host == 'objects.githubusercontent.com') {
            return ResponseBody.fromBytes(
              sampleBytes,
              200,
              headers: <String, List<String>>{
                Headers.contentLengthHeader: <String>['${sampleBytes.length}'],
              },
            );
          }
          return ResponseBody.fromString('Unexpected', 500);
        });

      final service = UpdateDownloadService(
        dio: dio,
        logger: logger,
        tempDirectoryProvider: () async => tempDir,
      );

      final progressEvents = <UpdateDownloadProgress>[];
      var verifyingCalled = false;

      final result = await service.downloadAndVerify(
        release: release,
        asset: setupAsset,
        checksumAsset: checksumAsset,
        onProgress: progressEvents.add,
        onVerifying: () => verifyingCalled = true,
      );

      expect(result, isA<Success<VerifiedUpdateArtifact>>());
      final artifact = (result as Success<VerifiedUpdateArtifact>).value;
      expect(artifact.sha256Hex, sampleHash);
      expect(artifact.sizeBytes, sampleBytes.length);
      expect(File(artifact.filePath).existsSync(), isTrue);
      expect(verifyingCalled, isTrue);
      expect(progressEvents, isNotEmpty);
      expect(progressEvents.last.fraction, 1.0);
    });

    test('rejects unapproved redirect host without downloading', () async {
      final dio = Dio()
        ..httpClientAdapter = _DownloadMockAdapter((options) async {
          if (options.uri.path.endsWith('SHA256SUMS.txt')) {
            return ResponseBody.fromString(
              '$sampleHash  flixora-v0.6.0-windows-x64-setup.exe\n',
              200,
            );
          }
          return ResponseBody.fromString(
            '',
            302,
            headers: <String, List<String>>{
              'location': <String>['https://evil.example.com/setup.exe'],
            },
          );
        });

      final service = UpdateDownloadService(
        dio: dio,
        logger: logger,
        tempDirectoryProvider: () async => tempDir,
      );

      final result = await service.downloadAndVerify(
        release: release,
        asset: setupAsset,
        checksumAsset: checksumAsset,
      );

      expect(result, isA<FailureResult<VerifiedUpdateArtifact>>());
      expect(
        (result as FailureResult<VerifiedUpdateArtifact>).failure.code,
        'unapproved_redirect_url',
      );
    });

    test('discards temp file on SHA-256 mismatch', () async {
      final wrongHash = 'a' * 64;
      final dio = Dio()
        ..httpClientAdapter = _DownloadMockAdapter((options) async {
          if (options.uri.path.endsWith('SHA256SUMS.txt')) {
            return ResponseBody.fromString(
              '$wrongHash  flixora-v0.6.0-windows-x64-setup.exe\n',
              200,
            );
          }
          if (options.method == 'HEAD') {
            return ResponseBody.fromString('', 200);
          }
          return ResponseBody.fromBytes(sampleBytes, 200);
        });

      final service = UpdateDownloadService(
        dio: dio,
        logger: logger,
        tempDirectoryProvider: () async => tempDir,
      );

      final result = await service.downloadAndVerify(
        release: release,
        asset: setupAsset,
        checksumAsset: checksumAsset,
      );

      expect(result, isA<FailureResult<VerifiedUpdateArtifact>>());
      final failure = (result as FailureResult<VerifiedUpdateArtifact>).failure;
      expect(failure, isA<ValidationFailure>());
      expect(failure.code, 'checksum_mismatch');

      final updatesDir = Directory('${tempDir.path}/flixora_updates');
      expect(updatesDir.listSync(), isEmpty);
    });

    test('cleans up temp file on download failure and cancellation', () async {
      final cancelToken = CancelToken();
      final dio = Dio()
        ..httpClientAdapter = _DownloadMockAdapter((options) async {
          if (options.uri.path.endsWith('SHA256SUMS.txt')) {
            return ResponseBody.fromString(
              '$sampleHash  flixora-v0.6.0-windows-x64-setup.exe\n',
              200,
            );
          }
          if (options.method == 'HEAD') {
            cancelToken.cancel('User cancelled');
            return ResponseBody.fromString('', 200);
          }
          return ResponseBody.fromString('Server error', 500);
        });

      final service = UpdateDownloadService(
        dio: dio,
        logger: logger,
        tempDirectoryProvider: () async => tempDir,
      );

      final cancelResult = await service.downloadAndVerify(
        release: release,
        asset: setupAsset,
        checksumAsset: checksumAsset,
        cancelToken: cancelToken,
      );

      expect(cancelResult, isA<FailureResult<VerifiedUpdateArtifact>>());
      expect(
        (cancelResult as FailureResult<VerifiedUpdateArtifact>).failure.code,
        'cancelled',
      );
      final updatesDir = Directory('${tempDir.path}/flixora_updates');
      if (updatesDir.existsSync()) {
        expect(updatesDir.listSync(), isEmpty);
      }
    });

    test('removes .part file when binary GET stream returns HTTP 500', () async {
      final dio = Dio()
        ..httpClientAdapter = _DownloadMockAdapter((options) async {
          if (options.uri.path.endsWith('SHA256SUMS.txt')) {
            return ResponseBody.fromString(
              '$sampleHash  flixora-v0.6.0-windows-x64-setup.exe\n',
              200,
            );
          }
          if (options.method == 'HEAD') {
            return ResponseBody.fromString('', 200);
          }
          return ResponseBody.fromString('Internal Server Error', 500);
        });

      final service = UpdateDownloadService(
        dio: dio,
        logger: logger,
        tempDirectoryProvider: () async => tempDir,
      );

      final result = await service.downloadAndVerify(
        release: release,
        asset: setupAsset,
        checksumAsset: checksumAsset,
      );

      expect(result, isA<FailureResult<VerifiedUpdateArtifact>>());
      final failure = (result as FailureResult<VerifiedUpdateArtifact>).failure;
      expect(failure, isA<NetworkFailure>());
      expect((failure as NetworkFailure).statusCode, 500);

      final updatesDir = Directory('${tempDir.path}/flixora_updates');
      if (updatesDir.existsSync()) {
        expect(updatesDir.listSync(), isEmpty);
      }
    });

    test('concurrent downloads use distinct .part files without overwriting each other', () async {
      final bytesA = Uint8List.fromList(utf8.encode('PAYLOAD-A'));
      final hashA = sha256.convert(bytesA).toString();
      final bytesB = Uint8List.fromList(utf8.encode('PAYLOAD-B-LONGER'));
      final hashB = sha256.convert(bytesB).toString();

      final assetA = ReleaseAssetInfo(
        name: 'flixora-v0.6.0-windows-x64-setup.exe',
        downloadUrl: Uri.parse(
          'https://github.com/Maduranga14/flixora/releases/download/v0.6.0/flixora-v0.6.0-windows-x64-setup.exe',
        ),
        sizeBytes: bytesA.length,
      );
      final assetB = ReleaseAssetInfo(
        name: 'flixora-v0.6.0-android-arm64.apk',
        downloadUrl: Uri.parse(
          'https://github.com/Maduranga14/flixora/releases/download/v0.6.0/flixora-v0.6.0-android-arm64.apk',
        ),
        sizeBytes: bytesB.length,
      );

      final dio = Dio()
        ..httpClientAdapter = _DownloadMockAdapter((options) async {
          if (options.uri.path.endsWith('SHA256SUMS.txt')) {
            return ResponseBody.fromString(
              '$hashA  flixora-v0.6.0-windows-x64-setup.exe\n'
              '$hashB  flixora-v0.6.0-android-arm64.apk\n',
              200,
            );
          }
          if (options.method == 'HEAD') {
            return ResponseBody.fromString('', 200);
          }
          if (options.uri.path.endsWith('.exe')) {
            await Future<void>.delayed(const Duration(milliseconds: 25));
            return ResponseBody.fromBytes(bytesA, 200);
          }
          return ResponseBody.fromBytes(bytesB, 200);
        });

      final service = UpdateDownloadService(
        dio: dio,
        logger: logger,
        tempDirectoryProvider: () async => tempDir,
      );

      final results = await Future.wait([
        service.downloadAndVerify(
          release: release,
          asset: assetA,
          checksumAsset: checksumAsset,
        ),
        service.downloadAndVerify(
          release: release,
          asset: assetB,
          checksumAsset: checksumAsset,
        ),
      ]);

      expect(results[0], isA<Success<VerifiedUpdateArtifact>>());
      expect(results[1], isA<Success<VerifiedUpdateArtifact>>());
      final artA = (results[0] as Success<VerifiedUpdateArtifact>).value;
      final artB = (results[1] as Success<VerifiedUpdateArtifact>).value;
      expect(artA.sha256Hex, hashA);
      expect(artB.sha256Hex, hashB);
      expect(artA.filePath, isNot(artB.filePath));
    });
  });
}
