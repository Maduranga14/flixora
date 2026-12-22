import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/errors/result.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/network/dio_client.dart';
import '../domain/app_release_info.dart';
import '../domain/update_state.dart';
import 'release_asset_selector.dart';

/// Downloads release artifacts and `SHA256SUMS.txt` strictly from approved
/// HTTPS GitHub hosts, validates redirects hop-by-hop, verifies SHA-256
/// before finalizing, and cleans up temporary `.part` files on failure/cancel.
class UpdateDownloadService {
  UpdateDownloadService({
    required this._dio,
    required this._logger,
    Future<Directory> Function()? tempDirectoryProvider,
    this.maxRedirects = 5,
    this.downloadReceiveTimeout = const Duration(minutes: 5),
  }) : _tempDirectoryProvider = tempDirectoryProvider ?? getTemporaryDirectory;

  static int _partSequence = 0;

  final Dio _dio;
  final AppLogger _logger;
  final Future<Directory> Function() _tempDirectoryProvider;
  final int maxRedirects;
  final Duration downloadReceiveTimeout;

  Future<Result<VerifiedUpdateArtifact>> downloadAndVerify({
    required AppReleaseInfo release,
    required ReleaseAssetInfo asset,
    required ReleaseAssetInfo checksumAsset,
    void Function(UpdateDownloadProgress progress)? onProgress,
    VoidCallback? onVerifying,
    CancelToken? cancelToken,
  }) async {
    if (!ApprovedReleaseUrlValidator.isApprovedDownloadUrl(asset.downloadUrl) ||
        !ApprovedReleaseUrlValidator.isApprovedDownloadUrl(
          checksumAsset.downloadUrl,
        )) {
      return const FailureResult(
        ValidationFailure(
          message: 'Download URL failed approved-host security validation.',
          code: 'unapproved_download_url',
        ),
      );
    }

    final safeFileName = _sanitizeFileName(asset.name);
    if (safeFileName == null) {
      return const FailureResult(
        ValidationFailure(
          message: 'Release asset filename is invalid.',
          code: 'invalid_asset_filename',
        ),
      );
    }

    final manifestResult = await _fetchChecksumManifest(
      checksumAsset.downloadUrl,
      cancelToken: cancelToken,
    );
    final String expectedSha256;
    switch (manifestResult) {
      case FailureResult<String>(:final failure):
        return FailureResult(failure);
      case Success<String>(:final value):
        final parsedHash = Sha256SumsParser.extractExpectedHash(
          manifestContent: value,
          targetFileName: safeFileName,
        );
        if (parsedHash == null) {
          return FailureResult(
            ValidationFailure(
              message:
                  'SHA256SUMS.txt does not contain a valid digest for $safeFileName.',
              code: 'missing_checksum_entry',
            ),
          );
        }
        expectedSha256 = parsedHash;
    }

    final baseTempDir = await _tempDirectoryProvider();
    final updatesDir = Directory(p.join(baseTempDir.path, 'flixora_updates'));
    if (!await updatesDir.exists()) {
      await updatesDir.create(recursive: true);
    }

    final finalFile = File(p.join(updatesDir.path, safeFileName));
    final partFile = File(
      p.join(
        updatesDir.path,
        '$safeFileName.${DateTime.now().microsecondsSinceEpoch}.${++_partSequence}.part',
      ),
    );

    try {
      final resolvedUriResult = await _resolveApprovedRedirectChain(
        asset.downloadUrl,
        cancelToken: cancelToken,
      );
      final Uri targetUri;
      switch (resolvedUriResult) {
        case FailureResult<Uri>(:final failure):
          return FailureResult(failure);
        case Success<Uri>(:final value):
          targetUri = value;
      }

      await _dio.downloadUri(
        targetUri,
        partFile.path,
        cancelToken: cancelToken,
        deleteOnError: true,
        options: Options(
          responseType: ResponseType.stream,
          followRedirects: false,
          connectTimeout: const Duration(seconds: 20),
          receiveTimeout: downloadReceiveTimeout,
          sendTimeout: const Duration(seconds: 20),
          validateStatus: (status) =>
              status != null && status >= 200 && status < 300,
        ),
        onReceiveProgress: (received, total) {
          onProgress?.call(
            UpdateDownloadProgress(
              receivedBytes: received,
              totalBytes: total > 0 ? total : (asset.sizeBytes > 0 ? asset.sizeBytes : null),
            ),
          );
        },
      );

      if (cancelToken?.isCancelled == true) {
        await _safeDelete(partFile);
        return const FailureResult(
          NetworkFailure(
            message: 'Update download was cancelled.',
            code: 'cancelled',
          ),
        );
      }

      onVerifying?.call();

      final actualSha256 = await _computeFileSha256(partFile);
      if (actualSha256 != expectedSha256) {
        await _safeDelete(partFile);
        _logger.warning(
          'UpdateDownloadService',
          'SHA-256 mismatch for $safeFileName; temporary file discarded.',
        );
        return const FailureResult(
          ValidationFailure(
            message:
                'Downloaded update failed SHA-256 integrity verification and was discarded.',
            code: 'checksum_mismatch',
          ),
        );
      }

      if (await finalFile.exists()) {
        await _safeDelete(finalFile);
      }
      final moved = await partFile.rename(finalFile.path);
      final sizeBytes = await moved.length();

      return Success(
        VerifiedUpdateArtifact(
          release: release,
          asset: asset,
          filePath: moved.path,
          sha256Hex: actualSha256,
          sizeBytes: sizeBytes,
        ),
      );
    } on DioException catch (e) {
      await _safeDelete(partFile);
      return FailureResult(mapDioExceptionToFailure(e));
    } catch (e) {
      await _safeDelete(partFile);
      return FailureResult(
        UnexpectedFailure(
          message: 'Failed to download or verify update package.',
          code: 'download_verification_error',
          cause: e,
        ),
      );
    }
  }

  Future<Result<String>> _fetchChecksumManifest(
    Uri url, {
    CancelToken? cancelToken,
  }) async {
    try {
      final resolved = await _resolveApprovedRedirectChain(
        url,
        cancelToken: cancelToken,
      );
      final Uri targetUri;
      switch (resolved) {
        case FailureResult<Uri>(:final failure):
          return FailureResult(failure);
        case Success<Uri>(:final value):
          targetUri = value;
      }

      final response = await _dio.getUri<String>(
        targetUri,
        cancelToken: cancelToken,
        options: Options(
          responseType: ResponseType.plain,
          followRedirects: false,
          connectTimeout: const Duration(seconds: 20),
          receiveTimeout: const Duration(seconds: 20),
          validateStatus: (status) =>
              status != null && status >= 200 && status < 300,
        ),
      );

      final body = response.data;
      if (body == null || body.trim().isEmpty) {
        return const FailureResult(
          ValidationFailure(
            message: 'SHA256SUMS.txt was empty.',
            code: 'empty_checksum_manifest',
          ),
        );
      }
      return Success(body);
    } on DioException catch (e) {
      return FailureResult(mapDioExceptionToFailure(e));
    }
  }

  /// Resolves HTTP 301/302/303/307/308 redirects manually so every hop is
  /// verified against [ApprovedReleaseUrlValidator] before following.
  Future<Result<Uri>> _resolveApprovedRedirectChain(
    Uri initialUri, {
    CancelToken? cancelToken,
  }) async {
    var currentUri = initialUri;
    for (var hop = 0; hop <= maxRedirects; hop++) {
      if (!ApprovedReleaseUrlValidator.isApprovedDownloadUrl(currentUri)) {
        return const FailureResult(
          ValidationFailure(
            message: 'Redirect target failed approved-host security validation.',
            code: 'unapproved_redirect_url',
          ),
        );
      }

      final response = await _dio.headUri<Object?>(
        currentUri,
        cancelToken: cancelToken,
        options: Options(
          followRedirects: false,
          connectTimeout: const Duration(seconds: 20),
          receiveTimeout: const Duration(seconds: 20),
          validateStatus: (status) => status != null && status < 400,
        ),
      );

      final status = response.statusCode ?? 0;
      if (status >= 300 && status < 400) {
        final location = response.headers.value('location');
        if (location == null || location.trim().isEmpty) {
          return FailureResult(
            NetworkFailure(
              message: 'Redirect response missing Location header.',
              code: 'invalid_redirect',
              statusCode: status,
            ),
          );
        }
        currentUri = currentUri.resolve(location.trim());
        continue;
      }

      return Success(currentUri);
    }

    return const FailureResult(
      NetworkFailure(
        message: 'Too many redirects while resolving update download.',
        code: 'too_many_redirects',
      ),
    );
  }

  Future<String> _computeFileSha256(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString().toLowerCase();
  }

  String? _sanitizeFileName(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty ||
        trimmed.contains('/') ||
        trimmed.contains('\\') ||
        trimmed.contains('..')) {
      return null;
    }
    return trimmed;
  }

  Future<void> _safeDelete(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // Best-effort cleanup of temp update artifacts.
    }
  }
}

typedef VoidCallback = void Function();
