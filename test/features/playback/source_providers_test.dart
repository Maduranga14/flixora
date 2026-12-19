import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flixora/core/config/app_config.dart';
import 'package:flixora/core/logging/app_logger.dart';
import 'package:flixora/features/discovery/domain/media_item.dart';
import 'package:flixora/features/playback/data/internet_archive/internet_archive_source_provider.dart';
import 'package:flixora/features/playback/data/peertube/peertube_source_provider.dart';
import 'package:flixora/features/playback/domain/playable_source.dart';
import 'package:flutter_test/flutter_test.dart';

class _MockAdapter implements HttpClientAdapter {
  _MockAdapter(this.onFetch);

  final Future<ResponseBody> Function(RequestOptions options) onFetch;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      onFetch(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Map<String, dynamic> body, [int status = 200]) =>
    ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );

void main() {
  const sampleItem = MediaItem(
    externalId: '1',
    provider: MetadataProviderId.tmdb,
    mediaType: MediaType.movie,
    title: 'Popeye',
    runtimeMinutes: 7,
  );

  test('InternetArchiveSourceProvider resolves authorized MP4 + subtitles and filters restricted', () async {
    final dio = Dio()
      ..httpClientAdapter = _MockAdapter((options) async {
        if (options.path.contains('advancedsearch.php')) {
          return _json({
            'response': {
              'docs': [
                {
                  'identifier': 'popeye_taxi',
                  'licenseurl': 'https://creativecommons.org/publicdomain/mark/1.0/',
                  'access-restricted-item': 'false',
                },
                {
                  'identifier': 'restricted_item',
                  'licenseurl': 'https://creativecommons.org/publicdomain/mark/1.0/',
                  'access-restricted-item': 'true',
                },
                {
                  'identifier': 'unknown_rights_item',
                  'rights': 'Copyrighted',
                },
              ],
            },
          });
        }
        return _json({
          'server': 'ia.example.org',
          'dir': '/0/items/popeye_taxi',
          'metadata': {
            'title': 'Popeye',
            'licenseurl': 'https://creativecommons.org/publicdomain/mark/1.0/',
            'language': 'eng',
          },
          'files': [
            {'name': 'popeye_512kb.mp4', 'format': '512Kb MPEG4', 'length': '410.5'},
            {'name': 'popeye_trailer.mp4', 'format': 'MPEG4', 'length': '60'},
            {'name': 'private_orig.mp4', 'format': 'MPEG4', 'private': 'true'},
            {'name': 'popeye_en.vtt', 'format': 'WebVTT', 'language': 'en'},
            {'name': 'popeye_meta.xml', 'format': 'Metadata'},
          ],
        });
      });
    addTearDown(dio.close);

    final provider = InternetArchiveSourceProvider(
      dio: dio,
      config: AppConfig.fromEnvironment(),
      logger: StructuredAppLogger(verbose: false),
    );

    final res = await provider.resolveSources(item: sampleItem);
    expect(res.isSuccess, isTrue);
    final sources = res.valueOrNull!;
    expect(sources, hasLength(2));
    final full = sources.firstWhere((s) => s.id.contains('popeye_512kb'));
    final trailer = sources.firstWhere((s) => s.id.contains('popeye_trailer'));
    expect(full.contentKind, SourceContentKind.fullMovie);
    expect(full.duration, const Duration(seconds: 411));
    expect(trailer.contentKind, SourceContentKind.trailer);
    expect(full.subtitles, hasLength(1));
    expect(full.license.isAuthorized, isTrue);
  });

  test('PeerTubeSourceProvider resolves HLS and direct files while handling failed instances and unauthorized videos', () async {
    final dio = Dio()
      ..httpClientAdapter = _MockAdapter((options) async {
        if (options.uri.host == 'down.example') {
          throw DioException.connectionError(
            requestOptions: options,
            reason: 'unreachable',
          );
        }
        if (options.path.endsWith('/api/v1/search/videos')) {
          return _json({
            'data': [
              {'uuid': 'auth-uuid'},
              {'uuid': 'unauth-uuid'},
              {'uuid': 'transcoding-uuid'},
            ],
          });
        }
        if (options.path.endsWith('/transcoding-uuid')) {
          return _json({
            'uuid': 'transcoding-uuid',
            'nsfw': false,
            'isLive': false,
            'state': {'id': 2},
            'licence': {'id': 1, 'label': 'Attribution'},
            'privacy': {'id': 1},
            'files': [
              {'fileUrl': 'https://ok.example/videos/transcoding.mp4'},
            ],
          });
        }
        if (options.path.endsWith('/auth-uuid')) {
          return _json({
            'uuid': 'auth-uuid',
            'nsfw': false,
            'isLive': false,
            'state': {'id': 1},
            'licence': {'id': 1, 'label': 'Attribution'},
            'privacy': {'id': 1},
            'channel': {'displayName': 'OpenChannel'},
            'language': {'id': 'en'},
            'streamingPlaylists': [
              {
                'playlistUrl': 'https://ok.example/hls/master.m3u8',
                'files': [
                  {
                    'resolution': {'id': 1080, 'label': '1080p'},
                  },
                ],
              },
            ],
            'files': [
              {
                'fileUrl': 'https://ok.example/videos/720.mp4',
                'resolution': {'id': 720, 'label': '720p'},
              },
            ],
          });
        }
        return _json({
          'uuid': 'unauth-uuid',
          'licence': {'id': 0, 'label': 'Unknown'},
          'privacy': {'id': 1},
        });
      });
    addTearDown(dio.close);

    final provider = PeerTubeSourceProvider(
      dio: dio,
      logger: StructuredAppLogger(verbose: false),
      instanceConfig: const PeerTubeInstanceConfig(
        instances: ['https://down.example', 'https://ok.example'],
      ),
    );

    final res = await provider.resolveSources(item: sampleItem);
    expect(res.isSuccess, isTrue);
    final sources = res.valueOrNull!;
    expect(sources, hasLength(2));
    expect(sources.where((s) => s.type == SourceType.hls).single.qualityHeight, 1080);
    expect(
      sources.where((s) => s.type == SourceType.directHttp).single.qualityHeight,
      720,
    );
  });
}
