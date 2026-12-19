import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flixora/core/errors/app_failure.dart';
import 'package:flixora/core/logging/app_logger.dart';
import 'package:flixora/features/embed_demo/data/embed_feed_client.dart';
import 'package:flixora/features/embed_demo/data/embed_feed_parser.dart';
import 'package:flixora/features/embed_demo/domain/embed_provider.dart';
import 'package:flutter_test/flutter_test.dart';

class _MockAdapter implements HttpClientAdapter {
  _MockAdapter(this.onFetch);

  final Future<ResponseBody> Function(RequestOptions options) onFetch;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => onFetch(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object body, [int status = 200]) => ResponseBody.fromString(
  jsonEncode(body),
  status,
  headers: {
    Headers.contentTypeHeader: ['application/json'],
  },
);

void main() {
  const parser = EmbedFeedParser();
  final demoProvider = kDefaultDemoEmbedProviders.first;

  group('EmbedFeedParser', () {
    test(
      'parses valid movie feed, ignores IMDb fields, and deduplicates entries',
      () {
        final res = parser.parse({
          'status': 200,
          'type': 'movie',
          'result': [
            {'tmdb_id': '927085', 'imdb_id': 'tt1234567', 'quality': '1080p'},
            {'tmdb_id': '927085', 'quality': '720p'},
            {'tmdb_id': null, 'imdb_id': 'tt9999999', 'quality': '1080p'},
            {'tmdb_id': 'not_numeric', 'quality': '720p'},
          ],
        }, fallbackType: EmbedContentType.movie);

        expect(res.isSuccess, isTrue);
        final parsed = res.valueOrNull!;
        expect(parsed.status, 200);
        expect(parsed.contentType, EmbedContentType.movie);
        expect(parsed.entries, hasLength(1));
        expect(parsed.entries.single.tmdbId, '927085');
        expect(parsed.entries.single.quality, '1080p');
      },
    );

    test(
      'parses TV episode entries and rejects malformed or non-200 responses',
      () {
        final tvRes = parser.parse({
          'status': 200,
          'type': 'tv',
          'result': [
            {'tmdb_id': 1399, 'season': 1, 'episode': 5, 'quality': 'HD'},
          ],
        }, fallbackType: EmbedContentType.tv);
        expect(tvRes.isSuccess, isTrue);
        expect(tvRes.valueOrNull!.entries.single.tmdbId, '1399');
        expect(tvRes.valueOrNull!.entries.single.season, 1);
        expect(tvRes.valueOrNull!.entries.single.episode, 5);

        expect(
          parser
              .parse({
                'status': 500,
                'result': [],
              }, fallbackType: EmbedContentType.movie)
              .failureOrNull
              ?.code,
          'invalid_api_response',
        );
        expect(
          parser
              .parse(['not_an_object'], fallbackType: EmbedContentType.movie)
              .failureOrNull
              ?.code,
          'invalid_api_response',
        );
        expect(
          parser
              .parse({
                'status': 200,
                'result': 'bad',
              }, fallbackType: EmbedContentType.movie)
              .failureOrNull
              ?.code,
          'invalid_api_response',
        );
      },
    );
  });

  group('EmbedFeedClient', () {
    test('constructs paginated HTTPS URLs, supports GET/POST, and distinguishes connection vs response failures', () async {
      RequestOptions? lastOptions;
      var failNetwork = false;
      var returnMalformed = false;

      final dio = Dio()
        ..httpClientAdapter = _MockAdapter((options) async {
          lastOptions = options;
          if (failNetwork) {
            throw DioException.connectionError(
              requestOptions: options,
              reason: 'offline',
            );
          }
          if (returnMalformed) {
            return ResponseBody.fromString('not-json', 200);
          }
          return _json({
            'status': 200,
            'type': 'movie',
            'result': [
              {'tmdb_id': '550', 'quality': '1080p'},
            ],
          });
        });
      addTearDown(dio.close);

      final client = EmbedFeedClient(
        dio: dio,
        logger: StructuredAppLogger(verbose: false),
      );

      // Paginated GET
      final res = await client.fetchFeed(
        provider: demoProvider,
        kind: EmbedFeedKind.movieNew,
        page: 3,
      );
      expect(res.isSuccess, isTrue);
      expect(
        lastOptions?.uri.toString(),
        'https://example.com/vapi/movie/new/3',
      );
      expect(lastOptions?.method, 'GET');

      // POST endpoint
      final postProvider = demoProvider.copyWith(
        movieAddEndpoint: const EmbedFeedEndpointConfig(
          path: '/vapi/movie/add',
          method: 'POST',
        ),
      );
      await client.fetchFeed(
        provider: postProvider,
        kind: EmbedFeedKind.movieAdd,
      );
      expect(lastOptions?.method, 'POST');

      // Malformed JSON -> ValidationFailure(invalid_api_response)
      returnMalformed = true;
      final badResp = await client.fetchFeed(
        provider: demoProvider,
        kind: EmbedFeedKind.movieNew,
      );
      expect(badResp.isFailure, isTrue);
      expect(badResp.failureOrNull?.code, 'invalid_api_response');

      // Connection failure -> NetworkFailure
      returnMalformed = false;
      failNetwork = true;
      final connResp = await client.fetchFeed(
        provider: demoProvider,
        kind: EmbedFeedKind.movieNew,
      );
      expect(connResp.isFailure, isTrue);
      expect(connResp.failureOrNull, isA<NetworkFailure>());

      // Rejects non-HTTPS API base URL
      final insecure = demoProvider.copyWith(apiBaseUrl: 'http://example.com');
      final uriRes = client.buildFeedUri(
        provider: insecure,
        kind: EmbedFeedKind.movieNew,
      );
      expect(uriRes.failureOrNull?.code, 'invalid_api_base_url');
    });
  });
}
