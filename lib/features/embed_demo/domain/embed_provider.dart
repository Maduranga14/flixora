/// Content types supported by a demo [EmbedProvider].
enum EmbedContentType { movie, tv }

/// Configuration for a single provider API feed endpoint.
class EmbedFeedEndpointConfig {
  const EmbedFeedEndpointConfig({
    required this.path,
    this.method = 'GET',
    this.supportsPagination = false,
  });

  final String path;
  final String method;
  final bool supportsPagination;

  EmbedFeedEndpointConfig copyWith({
    String? path,
    String? method,
    bool? supportsPagination,
  }) {
    return EmbedFeedEndpointConfig(
      path: path ?? this.path,
      method: method ?? this.method,
      supportsPagination: supportsPagination ?? this.supportsPagination,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'path': path,
    'method': method,
    'supportsPagination': supportsPagination,
  };

  static EmbedFeedEndpointConfig? fromJson(Object? raw) {
    if (raw is! Map<String, dynamic>) return null;
    final path = raw['path']?.toString().trim() ?? '';
    if (path.isEmpty) return null;
    final method = (raw['method']?.toString().toUpperCase() ?? 'GET') == 'POST'
        ? 'POST'
        : 'GET';
    return EmbedFeedEndpointConfig(
      path: path,
      method: method,
      supportsPagination: raw['supportsPagination'] == true,
    );
  }
}

/// Configuration for a manually configurable demo embed + API feed provider.
class EmbedProvider {
  const EmbedProvider({
    required this.id,
    required this.name,
    this.description = '',
    this.apiBaseUrl = '',
    this.movieNewEndpoint = const EmbedFeedEndpointConfig(
      path: '/vapi/movie/new/{page}',
      supportsPagination: true,
    ),
    this.movieAddEndpoint = const EmbedFeedEndpointConfig(
      path: '/vapi/movie/add',
    ),
    this.tvNewEndpoint = const EmbedFeedEndpointConfig(path: '/vapi/tv/new'),
    this.tvAddEndpoint = const EmbedFeedEndpointConfig(
      path: '/vapi/tv/add/{page}',
      supportsPagination: true,
    ),
    this.episodeLatestEndpoint = const EmbedFeedEndpointConfig(
      path: '/vapi/episode/latest',
    ),
    required this.movieUrlTemplate,
    required this.tvUrlTemplate,
    this.enabled = true,
    this.supportedContentTypes = const <EmbedContentType>{
      EmbedContentType.movie,
      EmbedContentType.tv,
    },
  });

  final String id;
  final String name;
  final String description;
  final String apiBaseUrl;
  final EmbedFeedEndpointConfig movieNewEndpoint;
  final EmbedFeedEndpointConfig movieAddEndpoint;
  final EmbedFeedEndpointConfig tvNewEndpoint;
  final EmbedFeedEndpointConfig tvAddEndpoint;
  final EmbedFeedEndpointConfig episodeLatestEndpoint;
  final String movieUrlTemplate;
  final String tvUrlTemplate;
  final bool enabled;
  final Set<EmbedContentType> supportedContentTypes;

  EmbedProvider copyWith({
    String? id,
    String? name,
    String? description,
    String? apiBaseUrl,
    EmbedFeedEndpointConfig? movieNewEndpoint,
    EmbedFeedEndpointConfig? movieAddEndpoint,
    EmbedFeedEndpointConfig? tvNewEndpoint,
    EmbedFeedEndpointConfig? tvAddEndpoint,
    EmbedFeedEndpointConfig? episodeLatestEndpoint,
    String? movieUrlTemplate,
    String? tvUrlTemplate,
    bool? enabled,
    Set<EmbedContentType>? supportedContentTypes,
  }) {
    return EmbedProvider(
      id: id ?? this.id,
      name: name ?? this.name,
      description: description ?? this.description,
      apiBaseUrl: apiBaseUrl ?? this.apiBaseUrl,
      movieNewEndpoint: movieNewEndpoint ?? this.movieNewEndpoint,
      movieAddEndpoint: movieAddEndpoint ?? this.movieAddEndpoint,
      tvNewEndpoint: tvNewEndpoint ?? this.tvNewEndpoint,
      tvAddEndpoint: tvAddEndpoint ?? this.tvAddEndpoint,
      episodeLatestEndpoint:
          episodeLatestEndpoint ?? this.episodeLatestEndpoint,
      movieUrlTemplate: movieUrlTemplate ?? this.movieUrlTemplate,
      tvUrlTemplate: tvUrlTemplate ?? this.tvUrlTemplate,
      enabled: enabled ?? this.enabled,
      supportedContentTypes:
          supportedContentTypes ?? this.supportedContentTypes,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'name': name,
      'description': description,
      'apiBaseUrl': apiBaseUrl,
      'movieNewEndpoint': movieNewEndpoint.toJson(),
      'movieAddEndpoint': movieAddEndpoint.toJson(),
      'tvNewEndpoint': tvNewEndpoint.toJson(),
      'tvAddEndpoint': tvAddEndpoint.toJson(),
      'episodeLatestEndpoint': episodeLatestEndpoint.toJson(),
      'movieUrlTemplate': movieUrlTemplate,
      'tvUrlTemplate': tvUrlTemplate,
      'enabled': enabled,
      'supportedContentTypes': supportedContentTypes
          .map((e) => e.name)
          .toList(),
    };
  }

  static EmbedProvider? fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString().trim() ?? '';
    final name = json['name']?.toString().trim() ?? '';
    if (id.isEmpty || name.isEmpty) return null;

    final rawTypes = json['supportedContentTypes'];
    final types = <EmbedContentType>{};
    if (rawTypes is List) {
      for (final t in rawTypes) {
        for (final value in EmbedContentType.values) {
          if (value.name == t.toString()) {
            types.add(value);
          }
        }
      }
    }

    return EmbedProvider(
      id: id,
      name: name,
      description: json['description']?.toString() ?? '',
      apiBaseUrl: json['apiBaseUrl']?.toString() ?? '',
      movieNewEndpoint:
          EmbedFeedEndpointConfig.fromJson(json['movieNewEndpoint']) ??
          const EmbedFeedEndpointConfig(
            path: '/vapi/movie/new/{page}',
            supportsPagination: true,
          ),
      movieAddEndpoint:
          EmbedFeedEndpointConfig.fromJson(json['movieAddEndpoint']) ??
          const EmbedFeedEndpointConfig(path: '/vapi/movie/add'),
      tvNewEndpoint:
          EmbedFeedEndpointConfig.fromJson(json['tvNewEndpoint']) ??
          const EmbedFeedEndpointConfig(path: '/vapi/tv/new'),
      tvAddEndpoint:
          EmbedFeedEndpointConfig.fromJson(json['tvAddEndpoint']) ??
          const EmbedFeedEndpointConfig(
            path: '/vapi/tv/add/{page}',
            supportsPagination: true,
          ),
      episodeLatestEndpoint:
          EmbedFeedEndpointConfig.fromJson(json['episodeLatestEndpoint']) ??
          const EmbedFeedEndpointConfig(path: '/vapi/episode/latest'),
      movieUrlTemplate: json['movieUrlTemplate']?.toString() ?? '',
      tvUrlTemplate: json['tvUrlTemplate']?.toString() ?? '',
      enabled: json['enabled'] is bool ? json['enabled'] as bool : true,
      supportedContentTypes: types.isEmpty
          ? const <EmbedContentType>{
              EmbedContentType.movie,
              EmbedContentType.tv,
            }
          : types,
    );
  }
}

/// Default placeholder demo configuration (example.com is not a real service).
const List<EmbedProvider> kDefaultDemoEmbedProviders = <EmbedProvider>[
  EmbedProvider(
    id: 'demo_provider',
    name: 'Demo Provider (Placeholder)',
    description: 'Placeholder template for testing API feeds and embed URL construction.',
    apiBaseUrl: 'https://example.com',
    movieUrlTemplate: 'https://example.com/embed/movie/{tmdb_id}',
    tvUrlTemplate: 'https://example.com/embed/tv/{tmdb_id}/{season}/{episode}',
    enabled: true,
  ),
];
