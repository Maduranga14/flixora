import 'package:flixora/features/embed_demo/domain/embed_provider.dart';
import 'package:flixora/features/embed_demo/domain/embed_url_builder.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const builder = EmbedUrlBuilder();
  final demoProvider = kDefaultDemoEmbedProviders.first;

  group('EmbedUrlBuilder', () {
    test('constructs valid HTTPS movie embed URL', () {
      final res = builder.build(
        provider: demoProvider,
        request: const EmbedUrlRequest(
          tmdbId: '550',
          contentType: EmbedContentType.movie,
        ),
      );

      expect(res.isSuccess, isTrue);
      expect(res.valueOrNull.toString(), 'https://example.com/embed/movie/550');
    });

    test('constructs valid HTTPS TV episode embed URL', () {
      final res = builder.build(
        provider: demoProvider,
        request: const EmbedUrlRequest(
          tmdbId: '1399',
          contentType: EmbedContentType.tv,
          season: 1,
          episode: 2,
        ),
      );

      expect(res.isSuccess, isTrue);
      expect(
        res.valueOrNull.toString(),
        'https://example.com/embed/tv/1399/1/2',
      );
    });

    test('rejects invalid or missing TMDB ID and TV parameters', () {
      expect(
        builder
            .build(
              provider: demoProvider,
              request: const EmbedUrlRequest(
                tmdbId: '',
                contentType: EmbedContentType.movie,
              ),
            )
            .failureOrNull
            ?.code,
        'invalid_tmdb_id',
      );

      expect(
        builder
            .build(
              provider: demoProvider,
              request: const EmbedUrlRequest(
                tmdbId: 'abc@evil.com',
                contentType: EmbedContentType.movie,
              ),
            )
            .failureOrNull
            ?.code,
        'invalid_tmdb_id',
      );

      expect(
        builder
            .build(
              provider: demoProvider,
              request: const EmbedUrlRequest(
                tmdbId: '1399',
                contentType: EmbedContentType.tv,
                season: null,
                episode: 1,
              ),
            )
            .failureOrNull
            ?.code,
        'invalid_tv_episode',
      );

      expect(
        builder
            .build(
              provider: demoProvider,
              request: const EmbedUrlRequest(
                tmdbId: '1399',
                contentType: EmbedContentType.tv,
                season: 1,
                episode: 0,
              ),
            )
            .failureOrNull
            ?.code,
        'invalid_tv_episode',
      );
    });

    test(
      'enforces HTTPS templates, placeholders, and enabled/supported state',
      () {
        expect(
          builder
              .validateTemplate(
                template: 'http://example.com/embed/movie/{tmdb_id}',
                contentType: EmbedContentType.movie,
              )
              .failureOrNull
              ?.code,
          'invalid_https_template',
        );

        expect(
          builder
              .validateTemplate(
                template: 'https://user:pass@example.com/embed/movie/{tmdb_id}',
                contentType: EmbedContentType.movie,
              )
              .failureOrNull
              ?.code,
          'invalid_https_template',
        );

        expect(
          builder
              .validateTemplate(
                template: 'https://example.com/embed/movie/fixed',
                contentType: EmbedContentType.movie,
              )
              .failureOrNull
              ?.code,
          'missing_tmdb_placeholder',
        );

        expect(
          builder
              .validateTemplate(
                template: 'https://example.com/embed/tv/{tmdb_id}/{season}',
                contentType: EmbedContentType.tv,
              )
              .failureOrNull
              ?.code,
          'missing_tv_placeholders',
        );

        final disabled = demoProvider.copyWith(enabled: false);
        expect(
          builder
              .build(
                provider: disabled,
                request: const EmbedUrlRequest(
                  tmdbId: '550',
                  contentType: EmbedContentType.movie,
                ),
              )
              .failureOrNull
              ?.code,
          'provider_disabled',
        );

        final movieOnly = demoProvider.copyWith(
          supportedContentTypes: {EmbedContentType.movie},
        );
        expect(
          builder
              .build(
                provider: movieOnly,
                request: const EmbedUrlRequest(
                  tmdbId: '1399',
                  contentType: EmbedContentType.tv,
                  season: 1,
                  episode: 1,
                ),
              )
              .failureOrNull
              ?.code,
          'unsupported_content_type',
        );
      },
    );

    test('preserves exact configured path including duplicate slashes', () {
      final doubleSlashProvider = demoProvider.copyWith(
        movieUrlTemplate: 'https://example.com//embed/movie/{tmdb_id}',
        tvUrlTemplate: 'https://example.com//embed/tv/{tmdb_id}/{season}/{episode}?ref=https://origin.test',
      );

      final movieRes = builder.build(
        provider: doubleSlashProvider,
        request: const EmbedUrlRequest(
          tmdbId: '969681',
          contentType: EmbedContentType.movie,
        ),
      );
      expect(movieRes.isSuccess, isTrue);
      expect(
        movieRes.valueOrNull.toString(),
        'https://example.com//embed/movie/969681',
      );

      final tvRes = builder.build(
        provider: doubleSlashProvider,
        request: const EmbedUrlRequest(
          tmdbId: '1399',
          contentType: EmbedContentType.tv,
          season: 1,
          episode: 5,
        ),
      );
      expect(tvRes.isSuccess, isTrue);
      expect(
        tvRes.valueOrNull.toString(),
        'https://example.com//embed/tv/1399/1/5?ref=https://origin.test',
      );
    });
  });
}
