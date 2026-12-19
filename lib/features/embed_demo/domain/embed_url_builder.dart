import '../../../core/errors/app_failure.dart';
import '../../../core/errors/result.dart';
import 'embed_provider.dart';

/// Input parameters for constructing a demo embed URL.
class EmbedUrlRequest {
  const EmbedUrlRequest({
    required this.tmdbId,
    required this.contentType,
    this.season,
    this.episode,
  });

  final String tmdbId;
  final EmbedContentType contentType;
  final int? season;
  final int? episode;
}

/// Validates URL templates and constructs HTTPS-only embed URLs from
/// TMDB IDs without permitting host injection or non-HTTPS schemes.
class EmbedUrlBuilder {
  const EmbedUrlBuilder();

  static final RegExp _positiveDigits = RegExp(r'^[1-9][0-9]*$');

  /// Validates an HTTPS URL template for [contentType].
  Result<Uri> validateTemplate({
    required String template,
    required EmbedContentType contentType,
  }) {
    final trimmed = template.trim();
    if (trimmed.isEmpty) {
      return const FailureResult<Uri>(
        ValidationFailure(
          message: 'URL template cannot be empty.',
          code: 'empty_template',
        ),
      );
    }

    if (!trimmed.contains('{tmdb_id}')) {
      return const FailureResult<Uri>(
        ValidationFailure(
          message: 'URL template must include {tmdb_id}.',
          code: 'missing_tmdb_placeholder',
        ),
      );
    }

    if (contentType == EmbedContentType.tv &&
        (!trimmed.contains('{season}') || !trimmed.contains('{episode}'))) {
      return const FailureResult<Uri>(
        ValidationFailure(
          message: 'TV URL template must include {season} and {episode}.',
          code: 'missing_tv_placeholders',
        ),
      );
    }

    // Substitute dummy values to validate scheme, host, and absence of credentials.
    final sample = trimmed
        .replaceAll('{tmdb_id}', '1')
        .replaceAll('{season}', '1')
        .replaceAll('{episode}', '1');
    final parsed = Uri.tryParse(sample);
    if (parsed == null ||
        parsed.scheme.toLowerCase() != 'https' ||
        parsed.host.isEmpty ||
        parsed.userInfo.isNotEmpty) {
      return const FailureResult<Uri>(
        ValidationFailure(
          message: 'Template must be a valid HTTPS URL with a host and no credentials.',
          code: 'invalid_https_template',
        ),
      );
    }

    return Success<Uri>(parsed);
  }

  /// Builds a validated HTTPS embed [Uri] for [provider] and [request].
  Result<Uri> build({
    required EmbedProvider provider,
    required EmbedUrlRequest request,
  }) {
    if (!provider.enabled) {
      return FailureResult<Uri>(
        ValidationFailure(
          message: 'Provider "${provider.name}" is disabled.',
          code: 'provider_disabled',
        ),
      );
    }

    if (!provider.supportedContentTypes.contains(request.contentType)) {
      return FailureResult<Uri>(
        ValidationFailure(
          message:
              'Provider "${provider.name}" does not support ${request.contentType.name}.',
          code: 'unsupported_content_type',
        ),
      );
    }

    final cleanTmdbId = request.tmdbId.trim();
    if (!_positiveDigits.hasMatch(cleanTmdbId)) {
      return const FailureResult<Uri>(
        ValidationFailure(
          message: 'TMDB ID must be a positive numeric ID.',
          code: 'invalid_tmdb_id',
        ),
      );
    }

    if (request.contentType == EmbedContentType.tv) {
      final season = request.season;
      final episode = request.episode;
      if (season == null || season < 1 || episode == null || episode < 1) {
        return const FailureResult<Uri>(
          ValidationFailure(
            message: 'TV episodes require positive season and episode numbers.',
            code: 'invalid_tv_episode',
          ),
        );
      }
    }

    final template = request.contentType == EmbedContentType.movie
        ? provider.movieUrlTemplate
        : provider.tvUrlTemplate;

    final templateValidation = validateTemplate(
      template: template,
      contentType: request.contentType,
    );
    if (templateValidation.isFailure) {
      return templateValidation;
    }
    final expectedHost = templateValidation.valueOrNull!.host.toLowerCase();

    var built = template.trim().replaceAll('{tmdb_id}', cleanTmdbId);
    if (request.contentType == EmbedContentType.tv) {
      built = built
          .replaceAll('{season}', '${request.season}')
          .replaceAll('{episode}', '${request.episode}');
    }

    final uri = Uri.tryParse(built);
    if (uri == null ||
        uri.scheme.toLowerCase() != 'https' ||
        uri.host.toLowerCase() != expectedHost ||
        uri.userInfo.isNotEmpty) {
      return const FailureResult<Uri>(
        ValidationFailure(
          message: 'Constructed URL failed HTTPS/domain validation.',
          code: 'invalid_constructed_url',
        ),
      );
    }

    return Success<Uri>(uri);
  }
}
