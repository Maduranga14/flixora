import 'package:dio/dio.dart';

import '../../../../core/config/app_config.dart';
import '../../../../core/errors/result.dart';
import '../../../../core/logging/app_logger.dart';
import '../../../../core/network/dio_client.dart';
import '../../../discovery/domain/media_item.dart';
import '../../domain/playable_source.dart';
import '../../domain/source_authorization_policy.dart';
import '../../domain/source_content_classifier.dart';
import '../../domain/streaming_provider_adapter.dart';

/// Resolves authorized direct video streams from the Internet Archive.
class InternetArchiveSourceProvider implements StreamingProviderAdapter {
  InternetArchiveSourceProvider({
    required this.dio,
    required this.config,
    required this.logger,
    this.policy = const SourceAuthorizationPolicy(),
    this.classifier = const SourceContentClassifier(),
    this.providerConfig = const StreamingProviderConfig(
      providerId: 'internet_archive',
      providerName: 'Internet Archive',
      supportedFormats: <SourceType>{SourceType.directHttp},
    ),
  });

  final Dio dio;
  final AppConfig config;
  final AppLogger logger;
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
    final sanitizedTitle = item.title.replaceAll('"', '').trim();
    if (sanitizedTitle.isEmpty) {
      return const Success<List<PlayableSource>>(<PlayableSource>[]);
    }

    try {
      final searchResp = await dio.get<dynamic>(
        '${config.internetArchiveBaseUrl}/advancedsearch.php',
        queryParameters: <String, Object?>{
          'q': 'title:("$sanitizedTitle") AND mediatype:(movies)',
          'fl[]': const [
            'identifier',
            'title',
            'year',
            'description',
            'subject',
            'collection',
            'licenseurl',
            'rights',
            'creator',
            'access-restricted-item',
          ],
          'rows': 6,
          'page': 1,
          'output': 'json',
        },
        cancelToken: cancelToken,
      );

      final searchData = searchResp.data;
      if (searchData is! Map<String, dynamic>) {
        return const Success<List<PlayableSource>>(<PlayableSource>[]);
      }
      final responseObj = searchData['response'];
      if (responseObj is! Map<String, dynamic>) {
        return const Success<List<PlayableSource>>(<PlayableSource>[]);
      }
      final docs = responseObj['docs'];
      if (docs is! List) {
        return const Success<List<PlayableSource>>(<PlayableSource>[]);
      }

      final sources = <PlayableSource>[];
      for (final doc in docs.whereType<Map<String, dynamic>>()) {
        final identifier = doc['identifier']?.toString();
        if (identifier == null || identifier.isEmpty) continue;

        final restricted = doc['access-restricted-item']?.toString() == 'true';
        final preLicense = policy.evaluateInternetArchive(
          licenseUrl: doc['licenseurl']?.toString(),
          rights: doc['rights']?.toString(),
          isAccessRestricted: restricted,
          creator: _firstString(doc['creator']),
        );
        if (!preLicense.isAuthorized) {
          logger.debug(
            'InternetArchive',
            'Skipping $identifier: rights not authorized (${preLicense.name})',
          );
          continue;
        }

        final itemSources = await _fetchItemSources(
          item: item,
          identifier: identifier,
          cancelToken: cancelToken,
        );
        sources.addAll(itemSources);
      }

      return Success<List<PlayableSource>>(sources);
    } on DioException catch (e) {
      return FailureResult<List<PlayableSource>>(mapDioExceptionToFailure(e));
    }
  }

  Future<List<PlayableSource>> _fetchItemSources({
    required MediaItem item,
    required String identifier,
    CancelToken? cancelToken,
  }) async {
    try {
      final resp = await dio.get<dynamic>(
        '${config.internetArchiveBaseUrl}/metadata/$identifier',
        cancelToken: cancelToken,
      );
      final data = resp.data;
      if (data is! Map<String, dynamic>) return const <PlayableSource>[];
      if (data['is_dark'] == true) return const <PlayableSource>[];

      final meta = data['metadata'];
      if (meta is! Map<String, dynamic>) return const <PlayableSource>[];

      final restricted = meta['access-restricted-item']?.toString() == 'true';
      final license = policy.evaluateInternetArchive(
        licenseUrl: meta['licenseurl']?.toString(),
        rights: meta['rights']?.toString(),
        isAccessRestricted: restricted,
        creator: _firstString(meta['creator']),
      );
      if (!license.isAuthorized) return const <PlayableSource>[];

      final server = data['server']?.toString();
      final dir = data['dir']?.toString();
      final files = data['files'];
      if (files is! List) return const <PlayableSource>[];

      final subtitles = <SubtitleTrack>[];
      for (final f in files.whereType<Map<String, dynamic>>()) {
        if (f['private']?.toString() == 'true') continue;
        final name = f['name']?.toString() ?? '';
        final lower = name.toLowerCase();
        if (lower.endsWith('.vtt') || lower.endsWith('.srt')) {
          final uri = _buildFileUri(
            identifier: identifier,
            fileName: name,
            server: server,
            dir: dir,
          );
          subtitles.add(
            SubtitleTrack(
              uri: uri,
              label: name,
              language: f['language']?.toString(),
            ),
          );
        }
      }

      final sourceTitle = _firstString(meta['title']) ?? identifier;
      final description = _firstString(meta['description']);
      final tags = _stringList(meta['subject']);
      final collections = _stringList(meta['collection']);
      final itemRuntime = _parseDuration(meta['runtime']);

      final result = <PlayableSource>[];
      for (final f in files.whereType<Map<String, dynamic>>()) {
        if (f['private']?.toString() == 'true') continue;
        final name = f['name']?.toString() ?? '';
        final format = f['format']?.toString() ?? '';
        if (!_isCompatibleVideo(name, format)) continue;

        final fileDuration = _parseDuration(f['length']) ?? itemRuntime;
        final classification = classifier.classify(
          item: item,
          sourceTitle: sourceTitle,
          description: description,
          fileName: name,
          tags: tags,
          collections: collections,
          actualDuration: fileDuration,
        );

        final uri = _buildFileUri(
          identifier: identifier,
          fileName: name,
          server: server,
          dir: dir,
        );
        final height = _parseHeight(f['height']) ?? _inferHeightFromName(name);
        final isDerivative = name.toLowerCase().contains('.ia.mp4') ||
            name.toLowerCase().contains('_512kb.mp4');

        result.add(
          PlayableSource(
            id: 'ia:$identifier:$name',
            providerName: providerName,
            type: SourceType.directHttp,
            uri: uri,
            license: license,
            contentKind: classification.kind,
            classificationReason: classification.reason,
            duration: fileDuration,
            label: height != null
                ? 'Internet Archive ${height}p (${_extLabel(name)})'
                : 'Internet Archive (${_extLabel(name)})',
            qualityHeight: height,
            language: _firstString(meta['language']),
            subtitles: subtitles,
            reliabilityScore: isDerivative ? 0.85 : 0.75,
          ),
        );
      }

      return result;
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) rethrow;
      logger.warning(
        'InternetArchive',
        'Metadata lookup failed for $identifier',
        e,
      );
      return const <PlayableSource>[];
    }
  }

  Uri _buildFileUri({
    required String identifier,
    required String fileName,
    String? server,
    String? dir,
  }) {
    final encodedName = fileName.split('/').map(Uri.encodeComponent).join('/');
    if (server != null &&
        server.isNotEmpty &&
        dir != null &&
        dir.isNotEmpty) {
      return Uri.parse('https://$server$dir/$encodedName');
    }
    return Uri.parse(
      '${config.internetArchiveBaseUrl}/download/$identifier/$encodedName',
    );
  }

  bool _isCompatibleVideo(String name, String format) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.mp4') ||
        lower.endsWith('.mkv') ||
        lower.endsWith('.webm')) {
      return true;
    }
    final fmt = format.toLowerCase();
    return fmt.contains('mpeg4') || fmt.contains('h.264');
  }

  Duration? _parseDuration(Object? raw) {
    if (raw == null) return null;
    if (raw is num) {
      return raw > 0 ? Duration(seconds: raw.round()) : null;
    }
    final str = raw.toString().trim();
    if (str.isEmpty) return null;
    final numeric = double.tryParse(str);
    if (numeric != null && numeric > 0) {
      return Duration(seconds: numeric.round());
    }
    // HH:MM:SS or MM:SS
    final parts = str.split(':').map(int.tryParse).toList();
    if (parts.any((p) => p == null)) return null;
    if (parts.length == 2) {
      return Duration(minutes: parts[0]!, seconds: parts[1]!);
    }
    if (parts.length == 3) {
      return Duration(hours: parts[0]!, minutes: parts[1]!, seconds: parts[2]!);
    }
    return null;
  }

  int? _parseHeight(Object? raw) {
    if (raw is int) return raw;
    if (raw is String) return int.tryParse(raw);
    return null;
  }

  int? _inferHeightFromName(String name) {
    final lower = name.toLowerCase();
    if (lower.contains('1080')) return 1080;
    if (lower.contains('720')) return 720;
    if (lower.contains('480')) return 480;
    if (lower.contains('512kb')) return 360;
    return null;
  }

  String _extLabel(String name) {
    final dot = name.lastIndexOf('.');
    if (dot == -1 || dot == name.length - 1) return 'VIDEO';
    return name.substring(dot + 1).toUpperCase();
  }

  String? _firstString(Object? value) {
    if (value is String && value.isNotEmpty) return value;
    if (value is List && value.isNotEmpty) return value.first?.toString();
    return null;
  }

  List<String> _stringList(Object? value) {
    if (value is String && value.isNotEmpty) return <String>[value];
    if (value is List) {
      return value.map((e) => e.toString()).where((s) => s.isNotEmpty).toList();
    }
    return const <String>[];
  }
}
