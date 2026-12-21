import '../../dashboard/domain/admin_dashboard_models.dart';
import '../../playback/domain/dynamic_provider_spec.dart';
import 'embed_provider.dart';

/// Maps legacy [EmbedProvider] configurations (including all 5 feed endpoints,
/// pagination, movie/TV URL templates, enable/disable state, and content types)
/// to and from the Phase E1/E2 Supabase models ([AdminProviderConfig] +
/// [AdminPlaybackEndpoint]s + [DynamicProviderSpec]).
class EmbedProviderSpecMapper {
  const EmbedProviderSpecMapper._();

  static ({
    AdminProviderConfig config,
    DynamicProviderSpec spec,
    List<AdminPlaybackEndpoint> endpoints,
  }) toDynamicBundle(
    EmbedProvider provider, {
    int priority = 100,
    String licensePolicy = 'explicit',
  }) {
    final allowedOrigin = _originOf(provider.apiBaseUrl);
    final spec = DynamicProviderSpec(
      specVersion: DynamicProviderSpec.currentVersion,
      integrationType: ProviderIntegrationType.dynamicEmbedTemplate,
      authMode: ProviderAuthMode.none,
      apiBaseUrl: provider.apiBaseUrl.trim(),
      embedTemplate: DynamicEmbedTemplateSpec(
        requireAuthorizedEndpoint: true,
        allowedOrigins:
            allowedOrigin != null ? <String>[allowedOrigin] : const <String>[],
      ),
    );

    final config = AdminProviderConfig(
      id: provider.id,
      name: provider.name,
      description: provider.description,
      enabled: provider.enabled,
      supportedTypes:
          provider.supportedContentTypes.map((e) => e.name).toList(),
      supportedFormats: const <String>['embedded_deferred'],
      publicSettings: spec.toJson(),
      priority: priority,
    );

    final feedJson = <String, dynamic>{
      'movie_new': provider.movieNewEndpoint.toJson(),
      'movie_add': provider.movieAddEndpoint.toJson(),
      'tv_new': provider.tvNewEndpoint.toJson(),
      'tv_add': provider.tvAddEndpoint.toJson(),
      'episode_latest': provider.episodeLatestEndpoint.toJson(),
    };

    final endpoints = <AdminPlaybackEndpoint>[];
    if (provider.supportedContentTypes.contains(EmbedContentType.movie) &&
        provider.movieUrlTemplate.trim().isNotEmpty) {
      endpoints.add(
        AdminPlaybackEndpoint(
          id: '${provider.id}_movie',
          providerId: provider.id,
          contentType: 'movie',
          apiBaseUrl: provider.apiBaseUrl.trim(),
          embedUrlTemplate: provider.movieUrlTemplate.trim(),
          feedEndpoints: feedJson,
          licensePolicy: licensePolicy,
          enabled: provider.enabled,
        ),
      );
    }
    if (provider.supportedContentTypes.contains(EmbedContentType.tv) &&
        provider.tvUrlTemplate.trim().isNotEmpty) {
      endpoints.add(
        AdminPlaybackEndpoint(
          id: '${provider.id}_tv',
          providerId: provider.id,
          contentType: 'tv',
          apiBaseUrl: provider.apiBaseUrl.trim(),
          embedUrlTemplate: provider.tvUrlTemplate.trim(),
          feedEndpoints: feedJson,
          licensePolicy: licensePolicy,
          enabled: provider.enabled,
        ),
      );
    }

    return (config: config, spec: spec, endpoints: endpoints);
  }

  /// Reconstructs an [EmbedProvider] from an [AdminProviderConfig] and its
  /// [AdminPlaybackEndpoint]s, preserving feed endpoints, pagination, templates,
  /// enabled state, and content types. Returns `null` if no endpoints exist.
  static EmbedProvider? fromDynamicBundle({
    required AdminProviderConfig config,
    required List<AdminPlaybackEndpoint> endpoints,
  }) {
    final matching = endpoints
        .where(
          (e) =>
              e.providerId == config.id &&
              (!config.enabled || e.enabled),
        )
        .toList();
    if (matching.isEmpty) return null;

    AdminPlaybackEndpoint? movieEp;
    AdminPlaybackEndpoint? tvEp;
    for (final ep in matching) {
      if (ep.contentType == 'movie') movieEp ??= ep;
      if (ep.contentType == 'tv') tvEp ??= ep;
    }

    final primary = movieEp ?? tvEp ?? matching.first;
    final feeds = primary.feedEndpoints;

    final types = <EmbedContentType>{};
    if (movieEp != null) types.add(EmbedContentType.movie);
    if (tvEp != null) types.add(EmbedContentType.tv);
    if (types.isEmpty) return null;

    return EmbedProvider(
      id: config.id,
      name: config.name,
      description: config.description,
      apiBaseUrl: primary.apiBaseUrl,
      movieNewEndpoint:
          EmbedFeedEndpointConfig.fromJson(feeds['movie_new']) ??
              const EmbedFeedEndpointConfig(
                path: '/vapi/movie/new/{page}',
                supportsPagination: true,
              ),
      movieAddEndpoint:
          EmbedFeedEndpointConfig.fromJson(feeds['movie_add']) ??
              const EmbedFeedEndpointConfig(path: '/vapi/movie/add'),
      tvNewEndpoint:
          EmbedFeedEndpointConfig.fromJson(feeds['tv_new']) ??
              const EmbedFeedEndpointConfig(path: '/vapi/tv/new'),
      tvAddEndpoint:
          EmbedFeedEndpointConfig.fromJson(feeds['tv_add']) ??
              const EmbedFeedEndpointConfig(
                path: '/vapi/tv/add/{page}',
                supportsPagination: true,
              ),
      episodeLatestEndpoint:
          EmbedFeedEndpointConfig.fromJson(feeds['episode_latest']) ??
              const EmbedFeedEndpointConfig(path: '/vapi/episode/latest'),
      movieUrlTemplate: movieEp?.embedUrlTemplate ?? '',
      tvUrlTemplate: tvEp?.embedUrlTemplate ?? '',
      enabled: config.enabled,
      supportedContentTypes: types,
    );
  }

  static String? _originOf(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;
    final portPart = uri.hasPort ? ':${uri.port}' : '';
    return '${uri.scheme}://${uri.host}$portPart';
  }
}
