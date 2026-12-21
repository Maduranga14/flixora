import 'package:dio/dio.dart';

import '../../../core/errors/result.dart';
import '../../discovery/domain/media_item.dart';
import 'playable_source.dart';
import 'source_provider.dart';

/// Immutable configuration describing a streaming provider's identity,
/// activation state, and supported media/format capabilities.
class StreamingProviderConfig {
  const StreamingProviderConfig({
    required this.providerId,
    required this.providerName,
    this.enabled = true,
    this.supportedMediaTypes = const <MediaType>{
      MediaType.movie,
      MediaType.tv,
      MediaType.anime,
    },
    this.supportedFormats = const <SourceType>{
      SourceType.hls,
      SourceType.directHttp,
    },
    this.priority = 100,
  });

  final String providerId;
  final String providerName;
  final bool enabled;
  final Set<MediaType> supportedMediaTypes;
  final Set<SourceType> supportedFormats;
  final int priority;

  StreamingProviderConfig copyWith({
    String? providerId,
    String? providerName,
    bool? enabled,
    Set<MediaType>? supportedMediaTypes,
    Set<SourceType>? supportedFormats,
    int? priority,
  }) {
    return StreamingProviderConfig(
      providerId: providerId ?? this.providerId,
      providerName: providerName ?? this.providerName,
      enabled: enabled ?? this.enabled,
      supportedMediaTypes: supportedMediaTypes ?? this.supportedMediaTypes,
      supportedFormats: supportedFormats ?? this.supportedFormats,
      priority: priority ?? this.priority,
    );
  }
}

/// Generic adapter contract for authorized streaming providers.
///
/// Extends [SourceProvider] so existing source-discovery and coordinator
/// interfaces remain compatible.
abstract interface class StreamingProviderAdapter implements SourceProvider {
  StreamingProviderConfig get providerConfig;

  bool supports(MediaItem item);
}

/// Wraps any [SourceProvider] with a [StreamingProviderConfig]
/// without altering the underlying provider implementation.
class ConfiguredSourceProviderAdapter implements StreamingProviderAdapter {
  ConfiguredSourceProviderAdapter({
    required this.delegate,
    required this.providerConfig,
  });

  final SourceProvider delegate;
  @override
  final StreamingProviderConfig providerConfig;

  @override
  String get providerName => providerConfig.providerName;

  @override
  bool supports(MediaItem item) =>
      providerConfig.enabled &&
      providerConfig.supportedMediaTypes.contains(item.mediaType);

  @override
  Future<Result<List<PlayableSource>>> resolveSources({
    required MediaItem item,
    int? seasonNumber,
    int? episodeNumber,
    CancelToken? cancelToken,
  }) {
    return delegate.resolveSources(
      item: item,
      seasonNumber: seasonNumber,
      episodeNumber: episodeNumber,
      cancelToken: cancelToken,
    );
  }
}
