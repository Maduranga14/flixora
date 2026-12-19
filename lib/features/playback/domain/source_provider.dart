import 'package:dio/dio.dart';

import '../../../core/errors/result.dart';
import '../../discovery/domain/media_item.dart';
import 'playable_source.dart';

/// Contract for content source providers (e.g. Internet Archive, PeerTube).
///
/// Providers operate independently of [PlaybackCoordinator].
abstract interface class SourceProvider {
  String get providerName;

  Future<Result<List<PlayableSource>>> resolveSources({
    required MediaItem item,
    int? seasonNumber,
    int? episodeNumber,
    CancelToken? cancelToken,
  });
}
