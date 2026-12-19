import 'package:dio/dio.dart';

import '../../../../core/errors/result.dart';
import '../../../../core/logging/app_logger.dart';
import '../../../../core/network/dio_client.dart';
import '../../../discovery/domain/media_item.dart';
import '../../domain/playable_source.dart';
import '../../domain/source_authorization_policy.dart';
import '../../domain/source_content_classifier.dart';
import '../../domain/streaming_provider_adapter.dart';

/// Replaceable configuration of PeerTube instances to query.
class PeerTubeInstanceConfig {
  const PeerTubeInstanceConfig({
    this.instances = const <String>[
      'https://framatube.org',
      'https://peertube.cpy.re',
    ],
  });

  final List<String> instances;
}

/// Resolves authorized HLS and direct video streams from configured
/// PeerTube instances.
class PeerTubeSourceProvider implements StreamingProviderAdapter {
  PeerTubeSourceProvider({
    required this.dio,
    required this.logger,
    this.instanceConfig = const PeerTubeInstanceConfig(),
    this.policy = const SourceAuthorizationPolicy(),
    this.classifier = const SourceContentClassifier(),
    this.providerConfig = const StreamingProviderConfig(
      providerId: 'peertube',
      providerName: 'PeerTube',
      supportedFormats: <SourceType>{SourceType.hls, SourceType.directHttp},
    ),
  });

  final Dio dio;
  final AppLogger logger;
  final PeerTubeInstanceConfig instanceConfig;
  final SourceAuthorizationPolicy policy;
  final SourceContentClassifier classifier;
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
  }) async {
    final query = item.title.trim();
    if (query.isEmpty || instanceConfig.instances.isEmpty) {
      return const Success<List<PlayableSource>>(<PlayableSource>[]);
    }

    final sources = <PlayableSource>[];
    DioException? lastError;

    for (final rawInstance in instanceConfig.instances) {
      final base = rawInstance.endsWith('/')
          ? rawInstance.substring(0, rawInstance.length - 1)
          : rawInstance;
      try {
        final searchResp = await dio.get<dynamic>(
          '$base/api/v1/search/videos',
          queryParameters: <String, Object?>{
            'search': query,
            'count': 5,
            'nsfw': 'false',
          },
          cancelToken: cancelToken,
        );

        final data = searchResp.data;
        if (data is! Map<String, dynamic>) continue;
        final list = data['data'];
        if (list is! List) continue;

        for (final entry in list.whereType<Map<String, dynamic>>()) {
          final uuid = entry['uuid']?.toString();
          if (uuid == null || uuid.isEmpty) continue;
          final videoSources = await _fetchVideoDetails(
            item: item,
            instanceBase: base,
            uuid: uuid,
            cancelToken: cancelToken,
          );
          sources.addAll(videoSources);
        }
      } on DioException catch (e) {
        if (CancelToken.isCancel(e)) {
          return FailureResult<List<PlayableSource>>(mapDioExceptionToFailure(e));
        }
        lastError = e;
        logger.warning('PeerTube', 'Instance $base failed during search', e);
      }
    }

    if (sources.isEmpty && lastError != null) {
      return FailureResult<List<PlayableSource>>(
        mapDioExceptionToFailure(lastError),
      );
    }
    return Success<List<PlayableSource>>(sources);
  }

  Future<List<PlayableSource>> _fetchVideoDetails({
    required MediaItem item,
    required String instanceBase,
    required String uuid,
    CancelToken? cancelToken,
  }) async {
    try {
      final resp = await dio.get<dynamic>(
        '$instanceBase/api/v1/videos/$uuid',
        cancelToken: cancelToken,
      );
      final data = resp.data;
      if (data is! Map<String, dynamic>) return const <PlayableSource>[];

      if (data['nsfw'] == true ||
          data['isLive'] == true ||
          data['blacklisted'] == true) {
        return const <PlayableSource>[];
      }
      final stateMap = data['state'];
      if (stateMap is Map<String, dynamic> && stateMap['id'] != 1) {
        return const <PlayableSource>[];
      }

      final licenceMap = data['licence'];
      final privacyMap = data['privacy'];
      final channelMap = data['channel'];
      final languageMap = data['language'];

      final licenseId =
          licenceMap is Map<String, dynamic> ? licenceMap['id'] as int? : null;
      final licenseLabel = licenceMap is Map<String, dynamic>
          ? licenceMap['label']?.toString()
          : null;
      final privacyId =
          privacyMap is Map<String, dynamic> ? privacyMap['id'] as int? : null;
      final channelName = channelMap is Map<String, dynamic>
          ? channelMap['displayName']?.toString()
          : null;
      final language = languageMap is Map<String, dynamic>
          ? languageMap['id']?.toString()
          : null;
      final instanceHost = Uri.tryParse(instanceBase)?.host ?? instanceBase;

      final license = policy.evaluatePeerTube(
        licenseId: licenseId,
        licenseLabel: licenseLabel,
        privacyId: privacyId,
        channelName: channelName,
        instanceHost: instanceHost,
      );
      if (!license.isAuthorized) {
        logger.debug(
          'PeerTube',
          'Skipping $uuid on $instanceHost: rights not authorized (${license.name})',
        );
        return const <PlayableSource>[];
      }

      final durationSec = (data['duration'] as num?)?.toInt();
      final actualDuration = (durationSec != null && durationSec > 0)
          ? Duration(seconds: durationSec)
          : null;
      final tags = (data['tags'] is List)
          ? (data['tags'] as List).map((e) => e.toString()).toList()
          : const <String>[];

      final classification = classifier.classify(
        item: item,
        sourceTitle: data['name']?.toString(),
        description: data['description']?.toString(),
        tags: tags,
        actualDuration: actualDuration,
      );

      final results = <PlayableSource>[];

      // 1. HLS playlists
      final playlists = data['streamingPlaylists'];
      if (playlists is List) {
        for (final pl in playlists.whereType<Map<String, dynamic>>()) {
          final playlistUrl = pl['playlistUrl']?.toString();
          if (playlistUrl == null || playlistUrl.isEmpty) continue;

          int? maxRes;
          final plFiles = pl['files'];
          if (plFiles is List) {
            for (final f in plFiles.whereType<Map<String, dynamic>>()) {
              final res = f['resolution'];
              final id = res is Map<String, dynamic> ? res['id'] as int? : null;
              if (id != null && (maxRes == null || id > maxRes)) {
                maxRes = id;
              }
            }
          }

          results.add(
            PlayableSource(
              id: 'pt:$instanceHost:$uuid:hls',
              providerName: providerName,
              type: SourceType.hls,
              uri: Uri.parse(playlistUrl),
              license: license,
              contentKind: classification.kind,
              classificationReason: classification.reason,
              duration: actualDuration,
              label: maxRes != null
                  ? 'PeerTube ($instanceHost) HLS up to ${maxRes}p'
                  : 'PeerTube ($instanceHost) HLS',
              qualityHeight: maxRes,
              language: language,
              reliabilityScore: 0.85,
            ),
          );
        }
      }

      // 2. Direct video files
      final files = data['files'];
      if (files is List) {
        for (final f in files.whereType<Map<String, dynamic>>()) {
          final fileUrl = f['fileUrl']?.toString();
          if (fileUrl == null || fileUrl.isEmpty) continue;
          final res = f['resolution'];
          final resId = res is Map<String, dynamic> ? res['id'] as int? : null;
          final resLabel = res is Map<String, dynamic>
              ? res['label']?.toString()
              : null;

          results.add(
            PlayableSource(
              id: 'pt:$instanceHost:$uuid:file:${resId ?? fileUrl.hashCode}',
              providerName: providerName,
              type: SourceType.directHttp,
              uri: Uri.parse(fileUrl),
              license: license,
              contentKind: classification.kind,
              classificationReason: classification.reason,
              duration: actualDuration,
              label: resLabel != null
                  ? 'PeerTube ($instanceHost) $resLabel Direct'
                  : 'PeerTube ($instanceHost) Direct',
              qualityHeight: resId,
              language: language,
              reliabilityScore: 0.78,
            ),
          );
        }
      }

      return results;
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) rethrow;
      logger.warning(
        'PeerTube',
        'Failed fetching video $uuid on $instanceBase',
        e,
      );
      return const <PlayableSource>[];
    }
  }
}
