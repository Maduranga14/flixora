import 'package:dio/dio.dart';

import '../../../../core/errors/app_failure.dart';
import '../../../../core/errors/result.dart';
import '../../../../core/logging/app_logger.dart';
import '../../../discovery/domain/media_item.dart';
import '../../domain/authorized_embed_playback_config.dart';
import '../../domain/dynamic_provider_spec.dart';
import '../../domain/dynamic_provider_spec_validator.dart';
import '../../domain/embed_origin_policy.dart';
import '../../domain/playable_source.dart';
import '../../domain/streaming_provider_adapter.dart';
import 'dynamic_http_source_provider.dart';

/// Configuration-driven [StreamingProviderAdapter] for `dynamic_embed_template`
/// providers with `auth_mode: "none"`.
///
/// Produces authorized [SourceType.embeddedDeferred] candidates only when both
/// the provider config and a matching `authorized_playback_endpoints` record are
/// enabled with a verified `license_policy`. Never routes embeds to MediaKit.
class DynamicEmbedSourceProvider implements StreamingProviderAdapter {
  DynamicEmbedSourceProvider({
    required this.registration,
    required this.logger,
  });

  final DynamicProviderRegistration registration;
  final AppLogger logger;

  @override
  String get providerName => registration.config.name;

  @override
  StreamingProviderConfig get providerConfig => StreamingProviderConfig(
        providerId: registration.config.id,
        providerName: registration.config.name,
        enabled: registration.config.enabled,
        supportedMediaTypes: _parseMediaTypes(registration.config.supportedTypes),
        supportedFormats:
            _parseSourceTypes(registration.config.supportedFormats),
        priority: registration.config.priority,
      );

  @override
  bool supports(MediaItem item) =>
      providerConfig.supportedMediaTypes.contains(item.mediaType);

  @override
  Future<Result<List<PlayableSource>>> resolveSources({
    required MediaItem item,
    int? seasonNumber,
    int? episodeNumber,
    CancelToken? cancelToken,
  }) async {
    if (!registration.config.enabled) {
      return const FailureResult<List<PlayableSource>>(
        ValidationFailure(
          message: 'Embed provider is disabled.',
          code: 'provider_disabled',
        ),
      );
    }

    final spec = registration.spec;
    if (spec.integrationType !=
        ProviderIntegrationType.dynamicEmbedTemplate) {
      return const FailureResult<List<PlayableSource>>(
        ValidationFailure(
          message: 'Provider is not configured for dynamic_embed_template.',
          code: 'invalid_integration_type',
        ),
      );
    }

    if (spec.authMode != ProviderAuthMode.none) {
      return const FailureResult<List<PlayableSource>>(
        ValidationFailure(
          message: 'Server-proxied embed authentication is not enabled.',
          code: 'unsupported_auth_mode',
        ),
      );
    }

    final endpoint = registration.authorizedEndpointFor(item.mediaType);
    if (endpoint == null) {
      return const FailureResult<List<PlayableSource>>(
        ValidationFailure(
          message: 'No authorized embed endpoint configured for this media type.',
          code: 'unauthorized_endpoint',
        ),
      );
    }

    final template = endpoint.embedUrlTemplate.trim();
    if (!DynamicProviderSpecValidator.isSafeHttpsUrl(
      template,
      allowTemplatePlaceholders: true,
    )) {
      return const FailureResult<List<PlayableSource>>(
        ValidationFailure(
          message: 'Embed URL template failed HTTPS safety validation.',
          code: 'unsafe_embed_template',
        ),
      );
    }

    final placeholders = _buildPlaceholders(
      item: item,
      seasonNumber: seasonNumber,
      episodeNumber: episodeNumber,
    );

    final resolved = DynamicProviderSpecValidator.substitutePlaceholders(
      template,
      placeholders,
    );
    if (resolved == null) {
      return const FailureResult<List<PlayableSource>>(
        ValidationFailure(
          message:
              'Missing or invalid metadata identifiers for embed template.',
          code: 'invalid_template_params',
        ),
      );
    }

    if (!DynamicProviderSpecValidator.isSafeHttpsUrl(resolved)) {
      return const FailureResult<List<PlayableSource>>(
        ValidationFailure(
          message: 'Resolved embed URL failed HTTPS safety validation.',
          code: 'unsafe_embed_url',
        ),
      );
    }

    final uri = Uri.tryParse(resolved);
    final primaryOrigin = EmbedOriginPolicy.normalizeOrigin(uri);
    if (uri == null || primaryOrigin == null) {
      return const FailureResult<List<PlayableSource>>(
        ValidationFailure(
          message: 'Resolved embed URL has an invalid origin.',
          code: 'unsafe_embed_url',
        ),
      );
    }

    final isAuthorized = registration.config.enabled &&
        endpoint.enabled &&
        DynamicProviderSpecValidator.isAuthorizedLicensePolicy(
          endpoint.licensePolicy,
        );

    final source = PlayableSource(
      id: '${registration.config.id}_${endpoint.contentType}_embed',
      providerName: providerName,
      type: SourceType.embeddedDeferred,
      uri: uri,
      label: '${registration.config.name} (Embed)',
      subtitles: const <SubtitleTrack>[],
      license: SourceLicenseInfo(
        name: endpoint.licensePolicy,
        isAuthorized: isAuthorized,
      ),
    );

    logger.debug(
      'DynamicEmbedProvider',
      'Resolved embed source for provider=${registration.config.id} origin=$primaryOrigin',
    );

    return Success<List<PlayableSource>>(<PlayableSource>[source]);
  }

  /// Builds an [AuthorizedEmbedPlaybackConfig] for explicit user selection,
  /// computing the validated `allowedOrigins` set from the resolved source
  /// origin and `spec.embedTemplate.allowedOrigins`.
  AuthorizedEmbedPlaybackConfig? buildPlaybackConfig({
    required PlayableSource source,
    required MediaItem item,
    int? seasonNumber,
    int? episodeNumber,
  }) {
    if (!source.isAuthorizedEmbed) return null;
    final primaryOrigin = EmbedOriginPolicy.normalizeOrigin(source.uri);
    if (primaryOrigin == null) return null;

    final embedSpec = registration.spec.embedTemplate;
    final configuredOrigins = EmbedOriginPolicy.validateAllowedOrigins(
      embedSpec?.allowedOrigins ?? const <String>[],
    );
    final allowedOrigins = Set<String>.unmodifiable(<String>{
      primaryOrigin,
      ...configuredOrigins,
    });
    final configuredSubframeOrigins = EmbedOriginPolicy.validateAllowedOrigins(
      embedSpec?.allowedSubframeOrigins ?? const <String>[],
    );
    final embedMode = embedSpec?.embedMode ?? EmbedMode.directNavigation;
    final allowSubframeHttps =
        (embedSpec?.allowSubframeHttps ?? false) ||
        embedMode == EmbedMode.iframeWrapper;
    final allowedSubframeOrigins = embedMode == EmbedMode.iframeWrapper
        ? Set<String>.unmodifiable(<String>{
            primaryOrigin,
            ...configuredSubframeOrigins,
          })
        : configuredSubframeOrigins;

    return AuthorizedEmbedPlaybackConfig(
      source: source,
      allowedOrigins: allowedOrigins,
      allowJavaScript: embedSpec?.allowJavaScript ?? false,
      allowSubframeHttps: allowSubframeHttps,
      allowedSubframeOrigins: allowedSubframeOrigins,
      blockPopups: embedSpec?.blockPopups ?? false,
      blockAdOverlays: embedSpec?.blockAdOverlays ?? false,
      adOverlaySelectors: List<String>.unmodifiable(
        embedSpec?.adOverlaySelectors ?? const <String>[],
      ),
      embedMode: embedMode,
      mediaTitle: item.title,
      seasonNumber: seasonNumber,
      episodeNumber: episodeNumber,
    );
  }

  Map<String, String?> _buildPlaceholders({
    required MediaItem item,
    required int? seasonNumber,
    required int? episodeNumber,
  }) {
    final extId = item.externalId.trim();
    // Never treat an AniList ID as a TMDB ID.
    final isTmdb = item.provider == MetadataProviderId.tmdb;
    final isImdb = extId.startsWith('tt');

    return <String, String?>{
      'tmdb_id': isTmdb ? extId : null,
      'imdb_id': isImdb ? extId : null,
      'media_type': item.mediaType.name,
      'season': (seasonNumber != null && seasonNumber > 0)
          ? seasonNumber.toString()
          : null,
      'episode': (episodeNumber != null && episodeNumber > 0)
          ? episodeNumber.toString()
          : null,
      'query': item.title,
    };
  }

  static Set<MediaType> _parseMediaTypes(List<String> raw) {
    final out = <MediaType>{};
    for (final item in raw) {
      for (final mt in MediaType.values) {
        if (mt.name == item.trim().toLowerCase()) out.add(mt);
      }
    }
    return out.isEmpty ? MediaType.values.toSet() : out;
  }

  static Set<SourceType> _parseSourceTypes(List<String> raw) {
    final out = <SourceType>{};
    for (final item in raw) {
      final parsed = tryParseSpecSourceType(item);
      if (parsed != null) out.add(parsed);
    }
    return out.isEmpty
        ? const <SourceType>{SourceType.embeddedDeferred}
        : out;
  }
}
