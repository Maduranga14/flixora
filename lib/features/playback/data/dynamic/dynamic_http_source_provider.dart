import 'dart:convert';

import 'package:dio/dio.dart';

import '../../../../core/errors/app_failure.dart';
import '../../../../core/errors/result.dart';
import '../../../../core/logging/app_logger.dart';
import '../../../../core/network/dio_client.dart';
import '../../../dashboard/domain/admin_dashboard_models.dart';
import '../../../discovery/domain/media_item.dart';
import '../../domain/dynamic_provider_spec.dart';
import '../../domain/dynamic_provider_spec_validator.dart';
import '../../domain/playable_source.dart';
import '../../domain/safe_json_path.dart';
import '../../domain/streaming_provider_adapter.dart';

/// Pairs a validated `provider_configs` record with its parsed
/// [DynamicProviderSpec] and enabled `authorized_playback_endpoints`.
class DynamicProviderRegistration {
  const DynamicProviderRegistration({
    required this.config,
    required this.spec,
    required this.endpoints,
  });

  final AdminProviderConfig config;
  final DynamicProviderSpec spec;
  final List<AdminPlaybackEndpoint> endpoints;

  AdminPlaybackEndpoint? authorizedEndpointFor(MediaType mediaType) {
    final target = mediaType.name;
    for (final ep in endpoints) {
      if (ep.enabled &&
          ep.contentType.trim().toLowerCase() == target &&
          DynamicProviderSpecValidator.isAuthorizedLicensePolicy(
            ep.licensePolicy,
          )) {
        return ep;
      }
    }
    return null;
  }
}

/// Configuration-driven [StreamingProviderAdapter] for `dynamic_http_json`
/// providers with `auth_mode: "none"`.
class DynamicHttpSourceProvider implements StreamingProviderAdapter {
  DynamicHttpSourceProvider({
    required this.registration,
    required this.dio,
    required this.logger,
  });

  static const int maxSubtitlesPerSource = 20;

  final DynamicProviderRegistration registration;
  final Dio dio;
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
    return resolveSourcesPage(
      item: item,
      seasonNumber: seasonNumber,
      episodeNumber: episodeNumber,
      page: registration.spec.request?.pagination.startPage ?? 1,
      cancelToken: cancelToken,
    );
  }

  /// Resolves sources for a specific [page] when pagination is configured.
  Future<Result<List<PlayableSource>>> resolveSourcesPage({
    required MediaItem item,
    int? seasonNumber,
    int? episodeNumber,
    required int page,
    CancelToken? cancelToken,
  }) async {
    final spec = registration.spec;
    if (spec.integrationType != ProviderIntegrationType.dynamicHttpJson) {
      return const FailureResult<List<PlayableSource>>(
        ValidationFailure(
          message: 'Provider is not configured for dynamic_http_json.',
          code: 'invalid_integration_type',
        ),
      );
    }

    if (spec.authMode != ProviderAuthMode.none) {
      return const FailureResult<List<PlayableSource>>(
        ValidationFailure(
          message: 'Server-proxied authentication is not enabled in this build.',
          code: 'unsupported_auth_mode',
        ),
      );
    }

    final endpoint = registration.authorizedEndpointFor(item.mediaType);
    if (endpoint == null) {
      return const FailureResult<List<PlayableSource>>(
        ValidationFailure(
          message: 'No authorized playback endpoint configured for this media type.',
          code: 'unauthorized_endpoint',
        ),
      );
    }

    final baseUrl = endpoint.apiBaseUrl.trim().isNotEmpty
        ? endpoint.apiBaseUrl.trim()
        : (spec.apiBaseUrl ?? '');
    if (!DynamicProviderSpecValidator.isSafeHttpsUrl(baseUrl)) {
      return const FailureResult<List<PlayableSource>>(
        ValidationFailure(
          message: 'Endpoint api_base_url failed HTTPS safety validation.',
          code: 'unsafe_api_base_url',
        ),
      );
    }

    final reqSpec = spec.request!;
    final mapping = spec.responseMapping!;

    final placeholders = _buildPlaceholders(
      item: item,
      seasonNumber: seasonNumber,
      episodeNumber: episodeNumber,
      page: page,
    );

    final resolvedPath = DynamicProviderSpecValidator.substitutePlaceholders(
      reqSpec.pathTemplate,
      placeholders,
    );
    if (resolvedPath == null) {
      return const FailureResult<List<PlayableSource>>(
        ValidationFailure(
          message: 'Missing or invalid template parameters for request path.',
          code: 'invalid_template_params',
        ),
      );
    }

    final baseUri = Uri.parse(baseUrl);
    final queryParams = <String, String>{};
    for (final entry in reqSpec.queryTemplate.entries) {
      final substituted = DynamicProviderSpecValidator.substitutePlaceholders(
        entry.value,
        placeholders,
        urlEncodeValues: false,
      );
      if (substituted == null) {
        return const FailureResult<List<PlayableSource>>(
          ValidationFailure(
            message: 'Missing or invalid template parameters for query.',
            code: 'invalid_template_params',
          ),
        );
      }
      queryParams[entry.key] = substituted;
    }

    if (reqSpec.pagination.enabled &&
        reqSpec.pagination.mode == DynamicPaginationMode.query &&
        !queryParams.containsKey(reqSpec.pagination.paramName)) {
      queryParams[reqSpec.pagination.paramName] = page.toString();
    }

    final targetUri = baseUri.resolve(resolvedPath).replace(
          queryParameters: queryParams.isEmpty ? null : queryParams,
        );
    if (targetUri.host.toLowerCase() != baseUri.host.toLowerCase() ||
        !DynamicProviderSpecValidator.isSafeHttpsUrl(targetUri.toString())) {
      return const FailureResult<List<PlayableSource>>(
        ValidationFailure(
          message: 'Resolved request URL failed same-origin HTTPS validation.',
          code: 'unsafe_request_url',
        ),
      );
    }

    Object? bodyPayload;
    if (reqSpec.method == DynamicHttpMethod.post) {
      if (reqSpec.bodyTemplate != null) {
        bodyPayload = _substituteBody(reqSpec.bodyTemplate!, placeholders);
        if (bodyPayload == null) {
          return const FailureResult<List<PlayableSource>>(
            ValidationFailure(
              message: 'Missing or invalid template parameters for POST body.',
              code: 'invalid_template_params',
            ),
          );
        }
      }
      if (reqSpec.pagination.enabled &&
          reqSpec.pagination.mode == DynamicPaginationMode.body) {
        if (bodyPayload == null) {
          bodyPayload = <String, dynamic>{
            reqSpec.pagination.paramName: page,
          };
        } else if (bodyPayload is Map<String, dynamic>) {
          bodyPayload[reqSpec.pagination.paramName] = page;
        }
      }
    }

    final timeout = Duration(milliseconds: spec.limits.timeoutMs);
    try {
      final response = await dio.requestUri<List<int>>(
        targetUri,
        data: bodyPayload,
        options: Options(
          method: reqSpec.method.wireValue,
          headers: reqSpec.headers.isEmpty ? null : reqSpec.headers,
          responseType: ResponseType.bytes,
          followRedirects: false,
          maxRedirects: 0,
          receiveTimeout: timeout,
          sendTimeout: timeout,
          validateStatus: (status) => status != null && status < 400,
        ),
        cancelToken: cancelToken,
      );

      final statusCode = response.statusCode ?? 0;
      if (statusCode >= 300 && statusCode < 400) {
        return const FailureResult<List<PlayableSource>>(
          ValidationFailure(
            message: 'Provider redirects are disabled for security.',
            code: 'redirect_blocked',
          ),
        );
      }

      final bytes = response.data ?? const <int>[];
      if (bytes.length > spec.limits.maxResponseBytes) {
        return const FailureResult<List<PlayableSource>>(
          ValidationFailure(
            message: 'Provider response exceeded maximum allowed size.',
            code: 'response_too_large',
          ),
        );
      }

      final Object? decoded;
      try {
        decoded = jsonDecode(utf8.decode(bytes));
      } catch (_) {
        return const FailureResult<List<PlayableSource>>(
          ValidationFailure(
            message: 'Provider returned malformed JSON.',
            code: 'invalid_api_response',
          ),
        );
      }

      if (mapping.successCheck != null) {
        final actual =
            SafeJsonPath.extract(decoded, mapping.successCheck!.path);
        if (actual != mapping.successCheck!.equals) {
          return const FailureResult<List<PlayableSource>>(
            ValidationFailure(
              message: 'Provider response failed success check.',
              code: 'provider_unsuccessful_status',
            ),
          );
        }
      }

      final rawItems = SafeJsonPath.extract(decoded, mapping.itemsPath);
      if (rawItems is! List) {
        return const Success<List<PlayableSource>>(<PlayableSource>[]);
      }

      final sources = <PlayableSource>[];
      for (final rawItem in rawItems) {
        if (sources.length >= spec.limits.maxResults) break;
        final mapped = _mapItemToSource(
          rawItem: rawItem,
          index: sources.length,
          mapping: mapping,
          endpoint: endpoint,
          supportedFormats: providerConfig.supportedFormats,
        );
        if (mapped != null) {
          sources.add(mapped);
        }
      }

      return Success<List<PlayableSource>>(sources);
    } on DioException catch (e) {
      logger.warning(
        'DynamicHttpProvider',
        'Request failed for provider=${registration.config.id}',
      );
      return FailureResult<List<PlayableSource>>(mapDioExceptionToFailure(e));
    }
  }

  Map<String, String?> _buildPlaceholders({
    required MediaItem item,
    required int? seasonNumber,
    required int? episodeNumber,
    required int page,
  }) {
    final extId = item.externalId.trim();
    final isTmdb = item.provider == MetadataProviderId.tmdb;
    final isImdb = extId.startsWith('tt');
    return <String, String?>{
      'tmdb_id': isTmdb ? extId : null,
      'imdb_id': isImdb ? extId : null,
      'media_type': item.mediaType.name,
      'season': seasonNumber?.toString(),
      'episode': episodeNumber?.toString(),
      'query': item.title,
      'page': page.toString(),
    };
  }

  Object? _substituteBody(
    Object? template,
    Map<String, String?> placeholders,
  ) {
    if (template is String) {
      return DynamicProviderSpecValidator.substitutePlaceholders(
        template,
        placeholders,
        urlEncodeValues: false,
      );
    }
    if (template is Map) {
      final out = <String, dynamic>{};
      for (final entry in template.entries) {
        final substituted = _substituteBody(entry.value, placeholders);
        if (substituted == null) return null;
        out[entry.key.toString()] = substituted;
      }
      return out;
    }
    if (template is List) {
      final out = <dynamic>[];
      for (final item in template) {
        final substituted = _substituteBody(item, placeholders);
        if (substituted == null) return null;
        out.add(substituted);
      }
      return out;
    }
    return template;
  }

  PlayableSource? _mapItemToSource({
    required Object? rawItem,
    required int index,
    required DynamicResponseMapping mapping,
    required AdminPlaybackEndpoint endpoint,
    required Set<SourceType> supportedFormats,
  }) {
    final fields = mapping.fields;
    final rawUrl = SafeJsonPath.extractString(rawItem, fields.url);
    if (rawUrl == null ||
        !DynamicProviderSpecValidator.isSafeHttpsUrl(rawUrl)) {
      return null;
    }

    final uri = Uri.tryParse(rawUrl);
    if (uri == null) return null;

    final sourceType = _detectSourceType(
      rawItem: rawItem,
      uri: uri,
      mapping: mapping,
    );
    if (sourceType == null || !supportedFormats.contains(sourceType)) {
      return null;
    }

    final sourceId = SafeJsonPath.extractString(rawItem, fields.sourceId) ??
        '${registration.config.id}_$index';
    final title =
        SafeJsonPath.extractString(rawItem, fields.title) ?? providerName;
    final quality = SafeJsonPath.extractString(rawItem, fields.quality);

    final subtitles = _extractSubtitles(rawItem, fields);

    return PlayableSource(
      id: sourceId,
      providerName: providerName,
      type: sourceType,
      uri: uri,
      label: quality ?? title,
      qualityHeight: _parseQualityHeight(quality),
      subtitles: subtitles,
      license: SourceLicenseInfo(
        name: endpoint.licensePolicy,
        isAuthorized: endpoint.enabled &&
            DynamicProviderSpecValidator.isAuthorizedLicensePolicy(
              endpoint.licensePolicy,
            ),
      ),
    );
  }

  SourceType? _detectSourceType({
    required Object? rawItem,
    required Uri uri,
    required DynamicResponseMapping mapping,
  }) {
    final isEmbedRaw = SafeJsonPath.extract(rawItem, mapping.fields.isEmbed ?? '');
    if (isEmbedRaw == true) return SourceType.embeddedDeferred;

    final fd = mapping.formatDetection;
    switch (fd.strategy) {
      case FormatDetectionStrategy.fixed:
        return fd.fixedFormat;
      case FormatDetectionStrategy.fieldMap:
        final hint =
            SafeJsonPath.extractString(rawItem, mapping.fields.formatHint)
                ?.toLowerCase();
        if (hint != null && fd.valueMap.containsKey(hint)) {
          return fd.valueMap[hint];
        }
        return _inferFromUri(uri);
      case FormatDetectionStrategy.auto:
        return _inferFromUri(uri);
    }
  }

  SourceType? _inferFromUri(Uri uri) {
    final lowerPath = uri.path.toLowerCase();
    if (lowerPath.endsWith('.m3u8')) return SourceType.hls;
    if (lowerPath.endsWith('.mp4') ||
        lowerPath.endsWith('.webm') ||
        lowerPath.endsWith('.mkv') ||
        lowerPath.endsWith('.mov')) {
      return SourceType.directHttp;
    }
    return null;
  }

  List<SubtitleTrack> _extractSubtitles(
    Object? rawItem,
    DynamicResponseFieldMappings fields,
  ) {
    final subPath = fields.subtitlesPath;
    if (subPath == null) return const <SubtitleTrack>[];
    final rawSubs = SafeJsonPath.extract(rawItem, subPath);
    if (rawSubs is! List) return const <SubtitleTrack>[];

    final out = <SubtitleTrack>[];
    for (final entry in rawSubs) {
      if (out.length >= maxSubtitlesPerSource) break;
      final urlStr = SafeJsonPath.extractString(
        entry,
        fields.subtitleUrl ?? 'url',
      );
      if (urlStr == null ||
          !DynamicProviderSpecValidator.isSafeHttpsUrl(urlStr)) {
        continue;
      }
      final uri = Uri.tryParse(urlStr);
      if (uri == null) continue;
      final lang = SafeJsonPath.extractString(
            entry,
            fields.subtitleLang ?? 'lang',
          ) ??
          'und';
      final label = SafeJsonPath.extractString(
            entry,
            fields.subtitleLabel ?? 'label',
          ) ??
          lang.toUpperCase();
      out.add(SubtitleTrack(uri: uri, label: label, language: lang));
    }
    return out;
  }

  static int? _parseQualityHeight(String? quality) {
    if (quality == null) return null;
    final m = RegExp(r'([0-9]{3,4})p?').firstMatch(quality.toLowerCase());
    return m == null ? null : int.tryParse(m.group(1)!);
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
        ? const <SourceType>{SourceType.directHttp, SourceType.hls}
        : out;
  }
}
