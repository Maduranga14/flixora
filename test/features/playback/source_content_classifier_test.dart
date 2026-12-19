import 'package:flixora/features/discovery/domain/media_item.dart';
import 'package:flixora/features/playback/domain/playable_source.dart';
import 'package:flixora/features/playback/domain/source_content_classifier.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const classifier = SourceContentClassifier();

  const featureMovie = MediaItem(
    externalId: '550',
    provider: MetadataProviderId.tmdb,
    mediaType: MediaType.movie,
    title: 'Night of the Living Dead',
    runtimeMinutes: 96,
  );

  const shortFilm = MediaItem(
    externalId: '999',
    provider: MetadataProviderId.tmdb,
    mediaType: MediaType.movie,
    title: 'Popeye Taxi-Turvey',
    runtimeMinutes: 7,
  );

  const noRuntimeMovie = MediaItem(
    externalId: '1000',
    provider: MetadataProviderId.tmdb,
    mediaType: MediaType.movie,
    title: 'Unknown Runtime Film',
  );

  group('SourceContentClassifier', () {
    test('classifies full-length movie when title and duration match expected runtime', () {
      final res = classifier.classify(
        item: featureMovie,
        sourceTitle: 'Night of the Living Dead (1968)',
        fileName: 'night_of_the_living_dead.mp4',
        actualDuration: const Duration(minutes: 95),
      );
      expect(res.kind, SourceContentKind.fullMovie);
    });

    test('classifies trailers, teasers, clips, and promotional videos', () {
      expect(
        classifier
            .classify(
              item: featureMovie,
              sourceTitle: 'Night of the Living Dead - Official Trailer',
              actualDuration: const Duration(minutes: 2),
            )
            .kind,
        SourceContentKind.trailer,
      );
      expect(
        classifier
            .classify(
              item: featureMovie,
              sourceTitle: 'Sneak Peek Teaser',
              actualDuration: const Duration(seconds: 45),
            )
            .kind,
        SourceContentKind.teaser,
      );
      expect(
        classifier
            .classify(
              item: featureMovie,
              description: 'Promotional commercial spot',
              actualDuration: const Duration(seconds: 30),
            )
            .kind,
        SourceContentKind.promotional,
      );
      expect(
        classifier
            .classify(
              item: featureMovie,
              tags: const ['preview', 'excerpt'],
              actualDuration: const Duration(minutes: 3),
            )
            .kind,
        SourceContentKind.clip,
      );
    });

    test('does not automatically reject shorter films when expected runtime matches', () {
      final res = classifier.classify(
        item: shortFilm,
        sourceTitle: 'Popeye Taxi-Turvey',
        fileName: 'popeye_taxi-turvey_512kb.mp4',
        actualDuration: const Duration(minutes: 6, seconds: 45),
      );
      expect(res.kind, SourceContentKind.fullMovie);
    });

    test('treats unknown duration or duration without expected runtime as unknown', () {
      final unknownDur = classifier.classify(
        item: featureMovie,
        sourceTitle: 'Night of the Living Dead',
        actualDuration: null,
      );
      expect(unknownDur.kind, SourceContentKind.unknown);

      final durationAlone = classifier.classify(
        item: noRuntimeMovie,
        sourceTitle: 'Unknown Runtime Film',
        actualDuration: const Duration(minutes: 95),
      );
      expect(durationAlone.kind, SourceContentKind.unknown);
    });

    test('handles misleading filenames even with feature-length duration', () {
      final misleadingTrailer = classifier.classify(
        item: featureMovie,
        sourceTitle: 'Night of the Living Dead',
        fileName: 'Night.of.the.Living.Dead.1968.trailer.mp4',
        actualDuration: const Duration(minutes: 96),
      );
      expect(misleadingTrailer.kind, SourceContentKind.trailer);

      final misleadingSample = classifier.classify(
        item: featureMovie,
        sourceTitle: 'Night of the Living Dead',
        fileName: 'night_full_movie_sample.mp4',
        actualDuration: const Duration(minutes: 96),
      );
      expect(misleadingSample.kind, SourceContentKind.clip);
    });
  });
}
