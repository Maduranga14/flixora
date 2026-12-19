import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flixora/app/app.dart';
import 'package:flixora/app/providers.dart';
import 'package:flixora/core/database/app_database.dart';
import 'package:flixora/core/errors/result.dart';
import 'package:flixora/features/discovery/domain/media_item.dart';
import 'package:flixora/features/discovery/domain/metadata_repository.dart';
import 'package:flixora/features/discovery/presentation/providers/discovery_providers.dart';
import 'package:flixora/features/playback/domain/playable_source.dart';
import 'package:flixora/features/playback/domain/source_provider.dart';
import 'package:flixora/features/playback/presentation/providers/playback_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

class _FakeTmdbRepo implements MetadataRepository {
  _FakeTmdbRepo(this.items);
  final List<MediaItem> items;

  @override
  MetadataProviderId get providerId => MetadataProviderId.tmdb;

  @override
  Future<Result<MediaItem>> getDetails({
    required String externalId,
    required MediaType type,
    CancelToken? cancelToken,
  }) async =>
      Success<MediaItem>(items.firstWhere((i) => i.externalId == externalId));

  @override
  Future<Result<PagedMediaResult>> getPopular({
    required MediaType type,
    int page = 1,
    CancelToken? cancelToken,
  }) async =>
      Success<PagedMediaResult>(
        PagedMediaResult(items: items, page: 1, hasNextPage: false),
      );

  @override
  Future<Result<PagedMediaResult>> getTrending({
    MediaType? type,
    int page = 1,
    CancelToken? cancelToken,
  }) async =>
      Success<PagedMediaResult>(
        PagedMediaResult(items: items, page: 1, hasNextPage: false),
      );

  @override
  Future<Result<List<EpisodeSummary>>> getTvSeasonDetails({
    required String tvId,
    required int seasonNumber,
    CancelToken? cancelToken,
  }) async =>
      const Success<List<EpisodeSummary>>([]);

  @override
  Future<Result<PagedMediaResult>> search({
    required String query,
    MediaType? type,
    int page = 1,
    CancelToken? cancelToken,
  }) async =>
      const Success<PagedMediaResult>(
        PagedMediaResult(items: [], page: 1, hasNextPage: false),
      );
}

class _SelectiveSourceProvider implements SourceProvider {
  @override
  String get providerName => 'Internet Archive';

  @override
  Future<Result<List<PlayableSource>>> resolveSources({
    required MediaItem item,
    int? seasonNumber,
    int? episodeNumber,
    CancelToken? cancelToken,
  }) async {
    if (item.externalId == 'no_sources_movie') {
      return const Success<List<PlayableSource>>([]);
    }
    return Success<List<PlayableSource>>([
      PlayableSource(
        id: 'ia:popeye_taxi-turvey',
        providerName: 'Internet Archive',
        type: SourceType.directHttp,
        uri: Uri.parse(
          'https://archive.org/download/popeye_taxi-turvey/popeye_taxi-turvey_512kb.mp4',
        ),
        license: const SourceLicenseInfo(
          name: 'Public Domain',
          isAuthorized: true,
        ),
        qualityHeight: 360,
      ),
    ]);
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  const noSourceMovie = MediaItem(
    externalId: 'no_sources_movie',
    provider: MetadataProviderId.tmdb,
    mediaType: MediaType.movie,
    title: 'Commercial Movie Without Free Sources',
  );

  const authorizedMovie = MediaItem(
    externalId: 'popeye_taxi',
    provider: MetadataProviderId.tmdb,
    mediaType: MediaType.movie,
    title: 'Popeye Taxi-Turvey',
  );

  testWidgets(
    'Real UI flow: shows error when no authorized sources exist, and plays + responds to controls when authorized source exists',
    (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            tmdbMetadataRepositoryProvider.overrideWithValue(
              _FakeTmdbRepo([noSourceMovie, authorizedMovie]),
            ),
            anilistMetadataRepositoryProvider.overrideWithValue(
              _FakeTmdbRepo(const []),
            ),
            sourceProvidersProvider.overrideWithValue([
              _SelectiveSourceProvider(),
            ]),
          ],
          child: const FlixoraApp(),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Flow A: No authorized sources -> must show explicit error, not silent black screen
      await tester.tap(find.text('Commercial Movie Without Free Sources').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Find & Play Authorized Sources'));
      await tester.pumpAndSettle();

      expect(
        find.text('No authorized playable sources found for this title.'),
        findsOneWidget,
      );
      expect(find.text('Retry'), findsOneWidget);

      // Navigate back to Discovery
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();

      // 2. Flow B: Authorized Internet Archive MP4 -> plays video & responds to UI controls
      await tester.tap(find.text('Popeye Taxi-Turvey').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Find & Play Authorized Sources'));
      await tester.pump();

      // Wait for Video widget and real playback frames
      final deadline = DateTime.now().add(const Duration(seconds: 30));
      var hasVideo = false;
      while (DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 250));
        if (find.byType(Video).evaluate().isNotEmpty &&
            find.byIcon(Icons.pause).evaluate().isNotEmpty) {
          hasVideo = true;
          break;
        }
      }
      expect(hasVideo, isTrue);

      // Test UI Pause button
      await tester.tap(find.byIcon(Icons.pause));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byIcon(Icons.play_arrow), findsOneWidget);

      // Test UI Play button
      await tester.tap(find.byIcon(Icons.play_arrow));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byIcon(Icons.pause), findsOneWidget);

      // Pop PlaybackPage cleanly
      await tester.pageBack();
      await tester.pumpAndSettle();
    },
  );
}
