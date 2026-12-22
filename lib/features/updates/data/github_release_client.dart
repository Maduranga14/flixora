import 'package:dio/dio.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/errors/result.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/network/dio_client.dart';
import '../../../core/platform/platform_info.dart';
import '../domain/app_release_info.dart';
import '../domain/semantic_version.dart';
import '../domain/update_state.dart';
import 'release_asset_selector.dart';

/// Queries GitHub Releases for `Maduranga14/flixora` and resolves eligible
/// stable updates without hardcoded version numbers or credentials.
class GitHubReleaseClient {
  GitHubReleaseClient({
    required this._dio,
    required this._logger,
    this.owner = defaultOwner,
    this.repo = defaultRepo,
    this._assetSelector = const ReleaseAssetSelector(),
  });

  static const String defaultOwner = 'Maduranga14';
  static const String defaultRepo = 'flixora';

  final Dio _dio;
  final AppLogger _logger;
  final String owner;
  final String repo;
  final ReleaseAssetSelector _assetSelector;

  Uri get latestReleaseApiUri => Uri.https(
        'api.github.com',
        '/repos/$owner/$repo/releases/latest',
      );

  /// Fetches the latest published, non-draft, non-prerelease GitHub release.
  /// Returns `Result.success(null)` if GitHub reports 404 (no published stable
  /// release) or if the latest release is a draft/prerelease.
  Future<Result<AppReleaseInfo?>> fetchLatestStableRelease({
    CancelToken? cancelToken,
  }) async {
    final Response<Object?> response;
    try {
      response = await _dio.getUri<Object?>(
        latestReleaseApiUri,
        cancelToken: cancelToken,
        options: Options(
          headers: const <String, Object?>{
            'Accept': 'application/vnd.github+json',
            'X-GitHub-Api-Version': '2022-11-28',
          },
          receiveTimeout: const Duration(seconds: 20),
          sendTimeout: const Duration(seconds: 15),
        ),
      );
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status == 404) {
        return const Success(null);
      }
      if (status == 403 || status == 429) {
        final remaining =
            e.response?.headers.value('x-ratelimit-remaining')?.trim();
        if (status == 429 || remaining == '0') {
          return FailureResult(
            NetworkFailure(
              message:
                  'GitHub update check rate limit reached. Please try again later.',
              code: 'github_rate_limited',
              statusCode: status,
              isRetryable: true,
              cause: e,
            ),
          );
        }
      }
      _logger.warning(
        'GitHubReleaseClient',
        'Update check failed (status=$status, type=${e.type.name}).',
      );
      return FailureResult(mapDioExceptionToFailure(e));
    } catch (e) {
      return FailureResult(
        UnexpectedFailure(
          message: 'Failed to inspect GitHub release metadata.',
          code: 'release_check_error',
          cause: e,
        ),
      );
    }

    final data = response.data;
    if (data is! Map<String, dynamic>) {
      return const FailureResult(
        ValidationFailure(
          message: 'Unexpected response format from GitHub Releases API.',
          code: 'malformed_release_response',
        ),
      );
    }

    final parsed = _parseRelease(data);
    return parsed.fold(
      onSuccess: (release) {
        if (!release.isEligibleStable) {
          return const Success(null);
        }
        return Success(release);
      },
      onFailure: FailureResult.new,
    );
  }

  /// Checks whether a newer published stable release is available for [platform]
  /// compared to [currentVersion].
  Future<Result<UpdateCheckResult>> checkForUpdate({
    required SemanticVersion currentVersion,
    required AppPlatform platform,
    CancelToken? cancelToken,
  }) async {
    final releaseResult = await fetchLatestStableRelease(
      cancelToken: cancelToken,
    );
    return releaseResult.fold(
      onSuccess: (release) {
        if (release == null || !release.version.isNewerThan(currentVersion)) {
          return Success(
            UpdateUpToDate(
              currentVersion: currentVersion,
              latestRelease: release,
            ),
          );
        }

        final selection = _assetSelector.select(
          release: release,
          platform: platform,
        );
        return selection.fold(
          onSuccess: (selected) => Success(
            UpdateAvailable(
              currentVersion: currentVersion,
              release: release,
              platformAsset: selected.platformAsset,
              checksumAsset: selected.checksumAsset,
            ),
          ),
          onFailure: FailureResult.new,
        );
      },
      onFailure: FailureResult.new,
    );
  }

  Result<AppReleaseInfo> _parseRelease(Map<String, dynamic> json) {
    final tagName = json['tag_name'];
    if (tagName is! String || tagName.trim().isEmpty) {
      return const FailureResult(
        ValidationFailure(
          message: 'GitHub release is missing a valid tag_name.',
          code: 'missing_tag_name',
        ),
      );
    }

    final version = SemanticVersion.tryParse(tagName);
    if (version == null) {
      return FailureResult(
        ValidationFailure(
          message: 'Release tag "$tagName" is not a valid semantic version.',
          code: 'invalid_release_version',
        ),
      );
    }

    final isDraft = json['draft'] == true;
    final isPrerelease = json['prerelease'] == true;
    final rawAssets = json['assets'];
    if (rawAssets is! List) {
      return const FailureResult(
        ValidationFailure(
          message: 'GitHub release is missing an assets list.',
          code: 'malformed_assets',
        ),
      );
    }

    final assets = <ReleaseAssetInfo>[];
    for (final item in rawAssets) {
      if (item is! Map<String, dynamic>) continue;
      final name = item['name'];
      final urlStr = item['browser_download_url'];
      final size = item['size'];
      if (name is! String || name.trim().isEmpty) continue;
      if (urlStr is! String) continue;
      final uri = Uri.tryParse(urlStr.trim());
      if (uri == null || !ApprovedReleaseUrlValidator.isApprovedDownloadUrl(uri)) {
        continue;
      }

      String? apiDigest;
      final rawDigest = item['digest'];
      if (rawDigest is String && rawDigest.startsWith('sha256:')) {
        final hex = rawDigest.substring('sha256:'.length).trim().toLowerCase();
        if (RegExp(r'^[0-9a-f]{64}$').hasMatch(hex)) {
          apiDigest = hex;
        }
      }

      assets.add(
        ReleaseAssetInfo(
          name: name.trim(),
          downloadUrl: uri,
          sizeBytes: size is int ? size : 0,
          contentType: item['content_type'] as String?,
          apiDigestSha256: apiDigest,
        ),
      );
    }

    final rawPublished = json['published_at'];
    final publishedAt =
        rawPublished is String ? DateTime.tryParse(rawPublished) : null;
    final rawHtmlUrl = json['html_url'];
    final htmlUrl = rawHtmlUrl is String ? Uri.tryParse(rawHtmlUrl) : null;

    return Success(
      AppReleaseInfo(
        tagName: tagName.trim(),
        version: version,
        name: (json['name'] as String?)?.trim().isNotEmpty == true
            ? (json['name'] as String).trim()
            : tagName.trim(),
        releaseNotes: (json['body'] as String?) ?? '',
        isDraft: isDraft,
        isPrerelease: isPrerelease,
        assets: List<ReleaseAssetInfo>.unmodifiable(assets),
        publishedAt: publishedAt,
        htmlUrl: (htmlUrl != null &&
                ApprovedReleaseUrlValidator.isApprovedDownloadUrl(htmlUrl))
            ? htmlUrl
            : null,
      ),
    );
  }
}
