import 'playable_source.dart';

/// Integration mechanism for a configured provider in `provider_configs.public_settings`.
enum ProviderIntegrationType {
  native('native'),
  dynamicHttpJson('dynamic_http_json'),
  dynamicEmbedTemplate('dynamic_embed_template');

  const ProviderIntegrationType(this.wireValue);
  final String wireValue;

  static ProviderIntegrationType? tryParse(Object? raw) {
    final value = raw?.toString().trim();
    for (final item in values) {
      if (item.wireValue == value) return item;
    }
    return null;
  }
}

/// Authentication mode for a provider, orthogonal to [ProviderIntegrationType].
enum ProviderAuthMode {
  none('none'),
  serverProxy('server_proxy');

  const ProviderAuthMode(this.wireValue);
  final String wireValue;

  static ProviderAuthMode? tryParse(Object? raw) {
    if (raw == null) return ProviderAuthMode.none;
    final value = raw.toString().trim();
    for (final item in values) {
      if (item.wireValue == value) return item;
    }
    return null;
  }
}

enum DynamicHttpMethod {
  get('GET'),
  post('POST');

  const DynamicHttpMethod(this.wireValue);
  final String wireValue;

  static DynamicHttpMethod? tryParse(Object? raw) {
    final value = raw?.toString().trim().toUpperCase();
    for (final item in values) {
      if (item.wireValue == value) return item;
    }
    return null;
  }
}

enum DynamicPaginationMode {
  query('query'),
  path('path'),
  body('body');

  const DynamicPaginationMode(this.wireValue);
  final String wireValue;

  static DynamicPaginationMode? tryParse(Object? raw) {
    if (raw == null) return DynamicPaginationMode.query;
    final value = raw.toString().trim();
    for (final item in values) {
      if (item.wireValue == value) return item;
    }
    return null;
  }
}

enum FormatDetectionStrategy {
  auto('auto'),
  fieldMap('field_map'),
  fixed('fixed');

  const FormatDetectionStrategy(this.wireValue);
  final String wireValue;

  static FormatDetectionStrategy? tryParse(Object? raw) {
    if (raw == null) return FormatDetectionStrategy.auto;
    final value = raw.toString().trim();
    for (final item in values) {
      if (item.wireValue == value) return item;
    }
    return null;
  }
}

SourceType? tryParseSpecSourceType(Object? raw) {
  switch (raw?.toString().trim()) {
    case 'direct_http':
    case 'directHttp':
      return SourceType.directHttp;
    case 'hls':
      return SourceType.hls;
    case 'embedded_deferred':
    case 'embeddedDeferred':
      return SourceType.embeddedDeferred;
    default:
      return null;
  }
}

String sourceTypeToSpecWire(SourceType type) {
  switch (type) {
    case SourceType.directHttp:
      return 'direct_http';
    case SourceType.hls:
      return 'hls';
    case SourceType.embeddedDeferred:
      return 'embedded_deferred';
    case SourceType.torrentDeferred:
      return 'torrent_deferred';
  }
}

class DynamicProviderLimits {
  const DynamicProviderLimits({
    this.timeoutMs = 8000,
    this.maxResponseBytes = 524288,
    this.maxResults = 20,
    this.maxRedirects = 0,
  });

  final int timeoutMs;
  final int maxResponseBytes;
  final int maxResults;
  final int maxRedirects;

  factory DynamicProviderLimits.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const DynamicProviderLimits();
    return DynamicProviderLimits(
      timeoutMs: _asInt(json['timeout_ms'], 8000),
      maxResponseBytes: _asInt(json['max_response_bytes'], 524288),
      maxResults: _asInt(json['max_results'], 20),
      maxRedirects: _asInt(json['max_redirects'], 0),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'timeout_ms': timeoutMs,
        'max_response_bytes': maxResponseBytes,
        'max_results': maxResults,
        'max_redirects': maxRedirects,
      };
}

class DynamicPaginationConfig {
  const DynamicPaginationConfig({
    this.enabled = false,
    this.mode = DynamicPaginationMode.query,
    this.paramName = 'page',
    this.startPage = 1,
  });

  final bool enabled;
  final DynamicPaginationMode mode;
  final String paramName;
  final int startPage;

  factory DynamicPaginationConfig.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const DynamicPaginationConfig();
    return DynamicPaginationConfig(
      enabled: json['enabled'] == true,
      mode: DynamicPaginationMode.tryParse(json['mode']) ??
          DynamicPaginationMode.query,
      paramName: (json['param_name']?.toString().trim().isNotEmpty ?? false)
          ? json['param_name'].toString().trim()
          : 'page',
      startPage: _asInt(json['start_page'], 1),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'enabled': enabled,
        'mode': mode.wireValue,
        'param_name': paramName,
        'start_page': startPage,
      };
}

class DynamicRequestSpec {
  const DynamicRequestSpec({
    required this.method,
    required this.pathTemplate,
    this.queryTemplate = const <String, String>{},
    this.bodyTemplate,
    this.headers = const <String, String>{},
    this.pagination = const DynamicPaginationConfig(),
  });

  final DynamicHttpMethod method;
  final String pathTemplate;
  final Map<String, String> queryTemplate;
  final Map<String, dynamic>? bodyTemplate;
  final Map<String, String> headers;
  final DynamicPaginationConfig pagination;

  static DynamicRequestSpec? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final method = DynamicHttpMethod.tryParse(map['method']);
    final pathTemplate = map['path_template']?.toString().trim() ?? '';
    if (method == null || pathTemplate.isEmpty) return null;

    final queryTemplate = <String, String>{};
    if (map['query_template'] is Map) {
      (map['query_template'] as Map).forEach((k, v) {
        if (k != null && v != null) {
          queryTemplate[k.toString()] = v.toString();
        }
      });
    }

    Map<String, dynamic>? bodyTemplate;
    if (map['body_template'] is Map) {
      bodyTemplate = Map<String, dynamic>.from(map['body_template'] as Map);
    }

    final headers = <String, String>{};
    if (map['headers'] is Map) {
      (map['headers'] as Map).forEach((k, v) {
        if (k != null && v != null) {
          headers[k.toString()] = v.toString();
        }
      });
    }

    final pagination = map['pagination'] is Map
        ? DynamicPaginationConfig.fromJson(
            Map<String, dynamic>.from(map['pagination'] as Map),
          )
        : const DynamicPaginationConfig();

    return DynamicRequestSpec(
      method: method,
      pathTemplate: pathTemplate,
      queryTemplate: queryTemplate,
      bodyTemplate: bodyTemplate,
      headers: headers,
      pagination: pagination,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'method': method.wireValue,
        'path_template': pathTemplate,
        if (queryTemplate.isNotEmpty) 'query_template': queryTemplate,
        if (bodyTemplate != null) 'body_template': bodyTemplate,
        if (headers.isNotEmpty) 'headers': headers,
        'pagination': pagination.toJson(),
      };
}

class DynamicSuccessCheck {
  const DynamicSuccessCheck({required this.path, required this.equals});

  final String path;
  final Object equals;

  static DynamicSuccessCheck? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final path = raw['path']?.toString().trim() ?? '';
    final equals = raw['equals'];
    if (path.isEmpty || equals == null) return null;
    return DynamicSuccessCheck(path: path, equals: equals);
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'path': path,
        'equals': equals,
      };
}

class DynamicResponseFieldMappings {
  const DynamicResponseFieldMappings({
    required this.url,
    this.sourceId,
    this.title,
    this.quality,
    this.formatHint,
    this.isEmbed,
    this.season,
    this.episode,
    this.externalId,
    this.subtitlesPath,
    this.subtitleUrl,
    this.subtitleLang,
    this.subtitleLabel,
  });

  final String url;
  final String? sourceId;
  final String? title;
  final String? quality;
  final String? formatHint;
  final String? isEmbed;
  final String? season;
  final String? episode;
  final String? externalId;
  final String? subtitlesPath;
  final String? subtitleUrl;
  final String? subtitleLang;
  final String? subtitleLabel;

  static DynamicResponseFieldMappings? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final url = raw['url']?.toString().trim() ?? '';
    if (url.isEmpty) return null;
    return DynamicResponseFieldMappings(
      url: url,
      sourceId: _optStr(raw['source_id']),
      title: _optStr(raw['title']),
      quality: _optStr(raw['quality']),
      formatHint: _optStr(raw['format_hint']),
      isEmbed: _optStr(raw['is_embed']),
      season: _optStr(raw['season']),
      episode: _optStr(raw['episode']),
      externalId: _optStr(raw['external_id']),
      subtitlesPath: _optStr(raw['subtitles_path']),
      subtitleUrl: _optStr(raw['subtitle_url']),
      subtitleLang: _optStr(raw['subtitle_lang']),
      subtitleLabel: _optStr(raw['subtitle_label']),
    );
  }

  List<String> get nonEmptyPaths => <String>[
        url,
        ?sourceId,
        ?title,
        ?quality,
        ?formatHint,
        ?isEmbed,
        ?season,
        ?episode,
        ?externalId,
        ?subtitlesPath,
        ?subtitleUrl,
        ?subtitleLang,
        ?subtitleLabel,
      ];

  Map<String, dynamic> toJson() => <String, dynamic>{
        'url': url,
        if (sourceId != null) 'source_id': sourceId,
        if (title != null) 'title': title,
        if (quality != null) 'quality': quality,
        if (formatHint != null) 'format_hint': formatHint,
        if (isEmbed != null) 'is_embed': isEmbed,
        if (season != null) 'season': season,
        if (episode != null) 'episode': episode,
        if (externalId != null) 'external_id': externalId,
        if (subtitlesPath != null) 'subtitles_path': subtitlesPath,
        if (subtitleUrl != null) 'subtitle_url': subtitleUrl,
        if (subtitleLang != null) 'subtitle_lang': subtitleLang,
        if (subtitleLabel != null) 'subtitle_label': subtitleLabel,
      };
}

class DynamicFormatDetection {
  const DynamicFormatDetection({
    this.strategy = FormatDetectionStrategy.auto,
    this.fixedFormat,
    this.valueMap = const <String, SourceType>{},
  });

  final FormatDetectionStrategy strategy;
  final SourceType? fixedFormat;
  final Map<String, SourceType> valueMap;

  static DynamicFormatDetection? tryFromJson(Object? raw) {
    if (raw == null) return const DynamicFormatDetection();
    if (raw is! Map) return null;
    final strategy = FormatDetectionStrategy.tryParse(raw['strategy']);
    if (strategy == null) return null;
    final fixed = raw['fixed_format'] != null
        ? tryParseSpecSourceType(raw['fixed_format'])
        : null;
    if (raw['fixed_format'] != null && fixed == null) return null;

    final map = <String, SourceType>{};
    if (raw['value_map'] is Map) {
      for (final entry in (raw['value_map'] as Map).entries) {
        final parsed = tryParseSpecSourceType(entry.value);
        if (parsed == null) return null;
        map[entry.key.toString().toLowerCase()] = parsed;
      }
    }
    return DynamicFormatDetection(
      strategy: strategy,
      fixedFormat: fixed,
      valueMap: map,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'strategy': strategy.wireValue,
        if (fixedFormat != null) 'fixed_format': sourceTypeToSpecWire(fixedFormat!),
        if (valueMap.isNotEmpty)
          'value_map': valueMap.map(
            (k, v) => MapEntry<String, String>(k, sourceTypeToSpecWire(v)),
          ),
      };
}

class DynamicResponseMapping {
  const DynamicResponseMapping({
    required this.itemsPath,
    required this.fields,
    this.successCheck,
    this.formatDetection = const DynamicFormatDetection(),
  });

  final String itemsPath;
  final DynamicResponseFieldMappings fields;
  final DynamicSuccessCheck? successCheck;
  final DynamicFormatDetection formatDetection;

  static DynamicResponseMapping? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final itemsPath = raw['items_path']?.toString().trim() ?? '';
    final fields = DynamicResponseFieldMappings.tryFromJson(raw['fields']);
    if (itemsPath.isEmpty || fields == null) return null;

    final successCheck = raw['success_check'] != null
        ? DynamicSuccessCheck.tryFromJson(raw['success_check'])
        : null;
    if (raw['success_check'] != null && successCheck == null) return null;

    final formatDetection =
        DynamicFormatDetection.tryFromJson(raw['format_detection']);
    if (formatDetection == null) return null;

    return DynamicResponseMapping(
      itemsPath: itemsPath,
      fields: fields,
      successCheck: successCheck,
      formatDetection: formatDetection,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        if (successCheck != null) 'success_check': successCheck!.toJson(),
        'items_path': itemsPath,
        'fields': fields.toJson(),
        'format_detection': formatDetection.toJson(),
      };
}

enum EmbedMode {
  directNavigation('direct_navigation'),
  iframeWrapper('iframe_wrapper');

  const EmbedMode(this.wireValue);
  final String wireValue;

  static EmbedMode? tryParse(Object? raw) {
    if (raw == null) return EmbedMode.directNavigation;
    final value = raw.toString().trim();
    for (final item in values) {
      if (item.wireValue == value) return item;
    }
    return null;
  }
}

class DynamicEmbedTemplateSpec {
  const DynamicEmbedTemplateSpec({
    this.requireAuthorizedEndpoint = true,
    this.defaultSourceType = SourceType.embeddedDeferred,
    this.allowedOrigins = const <String>[],
    this.allowJavaScript = false,
    this.allowSubframeHttps = false,
    this.allowedSubframeOrigins = const <String>[],
    this.blockPopups = false,
    this.blockAdOverlays = false,
    this.adOverlaySelectors = const <String>[],
    this.embedMode = EmbedMode.directNavigation,
  });

  final bool requireAuthorizedEndpoint;
  final SourceType defaultSourceType;
  final List<String> allowedOrigins;
  final bool allowJavaScript;
  final bool allowSubframeHttps;
  final List<String> allowedSubframeOrigins;
  final bool blockPopups;
  final bool blockAdOverlays;
  final List<String> adOverlaySelectors;
  final EmbedMode embedMode;

  static DynamicEmbedTemplateSpec? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final embedMode = EmbedMode.tryParse(raw['embed_mode']);
    if (embedMode == null) return null;
    final origins = <String>[];
    if (raw['allowed_origins'] is List) {
      for (final item in raw['allowed_origins'] as List) {
        final s = item?.toString().trim() ?? '';
        if (s.isNotEmpty) origins.add(s);
      }
    }
    final subframeOrigins = <String>[];
    if (raw['allowed_subframe_origins'] is List) {
      for (final item in raw['allowed_subframe_origins'] as List) {
        final s = item?.toString().trim() ?? '';
        if (s.isNotEmpty) subframeOrigins.add(s);
      }
    }
    final adSelectors = <String>[];
    if (raw['ad_overlay_selectors'] is List) {
      for (final item in raw['ad_overlay_selectors'] as List) {
        adSelectors.add(item?.toString().trim() ?? '');
      }
    }
    return DynamicEmbedTemplateSpec(
      requireAuthorizedEndpoint: raw['require_authorized_endpoint'] == true,
      defaultSourceType:
          tryParseSpecSourceType(raw['default_source_type']) ??
              SourceType.embeddedDeferred,
      allowedOrigins: origins,
      allowJavaScript: raw['allow_javascript'] == true,
      allowSubframeHttps: raw['allow_subframe_https'] == true,
      allowedSubframeOrigins: subframeOrigins,
      blockPopups: raw['block_popups'] == true,
      blockAdOverlays: raw['block_ad_overlays'] == true,
      adOverlaySelectors: adSelectors,
      embedMode: embedMode,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'require_authorized_endpoint': requireAuthorizedEndpoint,
        'default_source_type': sourceTypeToSpecWire(defaultSourceType),
        if (allowedOrigins.isNotEmpty) 'allowed_origins': allowedOrigins,
        if (allowJavaScript) 'allow_javascript': true,
        if (allowSubframeHttps) 'allow_subframe_https': true,
        if (allowedSubframeOrigins.isNotEmpty)
          'allowed_subframe_origins': allowedSubframeOrigins,
        if (blockPopups) 'block_popups': true,
        if (blockAdOverlays) 'block_ad_overlays': true,
        if (adOverlaySelectors.isNotEmpty)
          'ad_overlay_selectors': adOverlaySelectors,
        if (embedMode != EmbedMode.directNavigation)
          'embed_mode': embedMode.wireValue,
      };
}

/// Versioned (`spec_version: "1.0"`) declarative specification stored in
/// `provider_configs.public_settings`.
class DynamicProviderSpec {
  const DynamicProviderSpec({
    required this.specVersion,
    required this.integrationType,
    this.authMode = ProviderAuthMode.none,
    this.nativeAdapterKey,
    this.apiBaseUrl,
    this.limits = const DynamicProviderLimits(),
    this.request,
    this.responseMapping,
    this.embedTemplate,
  });

  static const String currentVersion = '1.0';

  final String specVersion;
  final ProviderIntegrationType integrationType;
  final ProviderAuthMode authMode;
  final String? nativeAdapterKey;
  final String? apiBaseUrl;
  final DynamicProviderLimits limits;
  final DynamicRequestSpec? request;
  final DynamicResponseMapping? responseMapping;
  final DynamicEmbedTemplateSpec? embedTemplate;

  factory DynamicProviderSpec.fromJson(Map<String, dynamic> json) {
    final specVersion = json['spec_version']?.toString().trim() ?? '';
    final integrationType =
        ProviderIntegrationType.tryParse(json['integration_type']);
    final authMode = ProviderAuthMode.tryParse(json['auth_mode']);

    if (specVersion.isEmpty || integrationType == null || authMode == null) {
      throw const FormatException('Invalid DynamicProviderSpec header fields.');
    }

    return DynamicProviderSpec(
      specVersion: specVersion,
      integrationType: integrationType,
      authMode: authMode,
      nativeAdapterKey: _optStr(json['native_adapter_key']),
      apiBaseUrl: _optStr(json['api_base_url']),
      limits: json['limits'] is Map
          ? DynamicProviderLimits.fromJson(
              Map<String, dynamic>.from(json['limits'] as Map),
            )
          : const DynamicProviderLimits(),
      request: json['request'] != null
          ? DynamicRequestSpec.tryFromJson(json['request'])
          : null,
      responseMapping: json['response_mapping'] != null
          ? DynamicResponseMapping.tryFromJson(json['response_mapping'])
          : null,
      embedTemplate: json['embed_template'] != null
          ? DynamicEmbedTemplateSpec.tryFromJson(json['embed_template'])
          : null,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'spec_version': specVersion,
        'integration_type': integrationType.wireValue,
        'auth_mode': authMode.wireValue,
        if (nativeAdapterKey != null) 'native_adapter_key': nativeAdapterKey,
        if (apiBaseUrl != null) 'api_base_url': apiBaseUrl,
        'limits': limits.toJson(),
        if (request != null) 'request': request!.toJson(),
        if (responseMapping != null)
          'response_mapping': responseMapping!.toJson(),
        if (embedTemplate != null) 'embed_template': embedTemplate!.toJson(),
      };
}

int _asInt(Object? raw, int fallback) {
  if (raw is int) return raw;
  if (raw is num) return raw.toInt();
  return int.tryParse(raw?.toString() ?? '') ?? fallback;
}

String? _optStr(Object? raw) {
  final s = raw?.toString().trim();
  return (s == null || s.isEmpty) ? null : s;
}
