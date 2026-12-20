import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' hide isNotNull;
import 'package:drift/native.dart';
import 'package:flixora/app/providers.dart';
import 'package:flixora/core/database/app_database.dart';
import 'package:flixora/core/errors/result.dart';
import 'package:flixora/core/logging/app_logger.dart';
import 'package:flixora/features/discovery/domain/media_item.dart';
import 'package:flixora/features/discovery/domain/metadata_repository.dart';
import 'package:flixora/features/discovery/presentation/providers/discovery_providers.dart';
import 'package:flixora/features/embed_demo/data/embed_provider_store.dart';
import 'package:flixora/features/embed_demo/domain/embed_provider.dart';
import 'package:flixora/features/embed_demo/domain/embed_provider_registry.dart';
import 'package:flixora/features/embed_demo/domain/embed_url_builder.dart';
import 'package:flixora/features/embed_demo/presentation/pages/embed_demo_page.dart';
import 'package:flixora/features/embed_demo/presentation/pages/embed_playback_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late EmbedProviderStore store;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    store = EmbedProviderStore(
      database: db,
      logger: StructuredAppLogger(verbose: false),
    );
  });

  tearDown(() async {
    await db.close();
  });

  test('EmbedProviderStore returns defaults on first launch and saves/restores changes', () async {
    final initial = await store.loadProviders();
    expect(initial, hasLength(1));
    expect(initial.first.id, 'demo_provider');

    final custom = const EmbedProvider(
      id: 'custom_1',
      name: 'Custom Demo',
      movieUrlTemplate: 'https://demo.example.org/m/{tmdb_id}',
      tvUrlTemplate: 'https://demo.example.org/t/{tmdb_id}/{season}/{episode}',
    );
    await store.saveProviders([initial.first, custom]);

    final restored = await store.loadProviders();
    expect(restored.map((p) => p.id), ['demo_provider', 'custom_1']);
  });

  test('EmbedProviderStore handles corrupted JSON safely', () async {
    await db
        .into(db.sourcePreferences)
        .insert(
          SourcePreferencesCompanion(
            key: const Value(EmbedProviderStore.storageKey),
            value: const Value('{corrupt'),
            updatedAt: Value(DateTime.utc(2026, 1, 1)),
          ),
        );

    final loaded = await store.loadProviders();
    expect(loaded, hasLength(1));
    expect(loaded.first.id, 'demo_provider');
  });

  test('EmbedProviderRegistry supports add/update, disable, and remove', () {
    final registry = EmbedProviderRegistry(kDefaultDemoEmbedProviders);
    registry.setEnabled('demo_provider', false);
    expect(registry.enabledProviders, isEmpty);
    expect(registry.remove('demo_provider'), isTrue);
    expect(registry.allProviders, isEmpty);
  });

  testWidgets(
    'EmbedDemoPage builds Movie and TV URLs and validates bad input',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appDatabaseProvider.overrideWithValue(db)],
          child: const MaterialApp(home: EmbedDemoPage()),
        ),
      );
      await tester.pumpAndSettle();

      // Build default movie URL (550)
      await tester.tap(find.text('Build & Preview URL'));
      await tester.pumpAndSettle();
      expect(find.text('https://example.com/embed/movie/550'), findsOneWidget);

      // Switch to TV Episode and build (550, s1, e2)
      await tester.tap(find.text('TV Episode'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Build & Preview URL'));
      await tester.pumpAndSettle();
      expect(find.text('https://example.com/embed/tv/550/1/2'), findsOneWidget);

      // Invalid TMDB ID shows validation error
      await tester.enterText(
        find.widgetWithText(TextField, 'TMDB ID'),
        'invalid',
      );
      await tester.tap(find.text('Build & Preview URL'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('TMDB ID must be a positive numeric ID.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'EmbedPlaybackPage toggles fullscreen via button and Escape key',
    (tester) async {
      final channelCalls = <bool>[];
      final systemUiCalls = <String>[];
      const channel = MethodChannel('flixora/window_fullscreen');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'setFullscreen') {
          channelCalls.add(call.arguments as bool);
          return call.arguments as bool;
        }
        return false;
      });
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'SystemChrome.setEnabledSystemUIMode' &&
              call.arguments is String) {
            systemUiCalls.add(call.arguments as String);
          }
          return null;
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        );
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
      });

      final provider = kDefaultDemoEmbedProviders.first;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appLoggerProvider.overrideWithValue(
              StructuredAppLogger(verbose: false),
            ),
          ],
          child: MaterialApp(
            home: EmbedPlaybackPage(
              initialProvider: provider,
              request: const EmbedUrlRequest(
                tmdbId: '550',
                contentType: EmbedContentType.movie,
              ),
              availableProviders: [provider],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Movie • TMDB 550'), findsWidgets);
      expect(find.byIcon(Icons.fullscreen_rounded), findsOneWidget);

      final initialSurfaceElement = tester.element(
        find.byType(KeyedSubtree).last,
      );

      // 1. Enter fullscreen via UI button
      await tester.tap(find.byIcon(Icons.fullscreen_rounded));
      await tester.pump();
      if (Platform.isWindows) {
        expect(channelCalls, [true]);
      } else {
        expect(systemUiCalls, ['SystemUiMode.immersiveSticky']);
      }
      expect(find.byIcon(Icons.fullscreen_exit_rounded), findsOneWidget);
      expect(
        identical(
          initialSurfaceElement,
          tester.element(find.byType(KeyedSubtree).last),
        ),
        isTrue,
      );

      // 2. Exit fullscreen via Escape key
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      if (Platform.isWindows) {
        expect(channelCalls, [true, false]);
      } else {
        expect(systemUiCalls, [
          'SystemUiMode.immersiveSticky',
          'SystemUiMode.edgeToEdge',
        ]);
      }
      expect(find.byIcon(Icons.fullscreen_rounded), findsOneWidget);
      expect(
        identical(
          initialSurfaceElement,
          tester.element(find.byType(KeyedSubtree).last),
        ),
        isTrue,
      );

      // 3. Enter fullscreen via F11 key
      await tester.sendKeyEvent(LogicalKeyboardKey.f11);
      await tester.pump();
      if (Platform.isWindows) {
        expect(channelCalls, [true, false, true]);
      } else {
        expect(systemUiCalls, [
          'SystemUiMode.immersiveSticky',
          'SystemUiMode.edgeToEdge',
          'SystemUiMode.immersiveSticky',
        ]);
      }
      expect(find.byIcon(Icons.fullscreen_exit_rounded), findsOneWidget);

      // 4. Exit fullscreen via UI exit button
      await tester.tap(find.byIcon(Icons.fullscreen_exit_rounded));
      await tester.pump();
      if (Platform.isWindows) {
        expect(channelCalls, [true, false, true, false]);
      } else {
        expect(systemUiCalls, [
          'SystemUiMode.immersiveSticky',
          'SystemUiMode.edgeToEdge',
          'SystemUiMode.immersiveSticky',
          'SystemUiMode.edgeToEdge',
        ]);
      }
      expect(find.byIcon(Icons.fullscreen_rounded), findsOneWidget);
      expect(
        identical(
          initialSurfaceElement,
          tester.element(find.byType(KeyedSubtree).last),
        ),
        isTrue,
      );
    },
  );

  testWidgets(
    'EmbedPlaybackPage opens side episode panel for TV and switches episode',
    (tester) async {
      final provider = kDefaultDemoEmbedProviders.first;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appLoggerProvider.overrideWithValue(
              StructuredAppLogger(verbose: false),
            ),
            tmdbMetadataRepositoryProvider.overrideWithValue(_FakeTvRepo()),
          ],
          child: MaterialApp(
            home: EmbedPlaybackPage(
              initialProvider: provider,
              request: const EmbedUrlRequest(
                tmdbId: '1399',
                contentType: EmbedContentType.tv,
                season: 1,
                episode: 1,
              ),
              availableProviders: [provider],
              title: 'Pilot',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.playlist_play_rounded), findsOneWidget);
      expect(find.text('Pilot'), findsWidgets);

      await tester.tap(find.byIcon(Icons.playlist_play_rounded));
      await tester.pumpAndSettle();

      expect(find.text('Episodes'), findsOneWidget);
      expect(find.text('The Kingsroad'), findsOneWidget);

      await tester.tap(find.text('The Kingsroad'));
      await tester.pumpAndSettle();

      expect(find.text('The Kingsroad'), findsWidgets);
      expect(find.textContaining('TV • S1E2'), findsOneWidget);
    },
  );
}

class _FakeTvRepo implements MetadataRepository {
  @override
  MetadataProviderId get providerId => MetadataProviderId.tmdb;

  @override
  Future<Result<MediaItem>> getDetails({
    required String externalId,
    required MediaType type,
    CancelToken? cancelToken,
  }) async => const Success<MediaItem>(
    MediaItem(
      externalId: '1399',
      provider: MetadataProviderId.tmdb,
      mediaType: MediaType.tv,
      title: 'Game of Thrones',
      seasons: [SeasonSummary(seasonNumber: 1, name: 'Season 1')],
    ),
  );

  @override
  Future<Result<PagedMediaResult>> getPopular({
    required MediaType type,
    int page = 1,
    CancelToken? cancelToken,
  }) async => const Success<PagedMediaResult>(
    PagedMediaResult(items: [], page: 1, hasNextPage: false),
  );

  @override
  Future<Result<PagedMediaResult>> getTrending({
    MediaType? type,
    int page = 1,
    CancelToken? cancelToken,
  }) async => const Success<PagedMediaResult>(
    PagedMediaResult(items: [], page: 1, hasNextPage: false),
  );

  @override
  Future<Result<List<EpisodeSummary>>> getTvSeasonDetails({
    required String tvId,
    required int seasonNumber,
    CancelToken? cancelToken,
  }) async => const Success<List<EpisodeSummary>>([
    EpisodeSummary(episodeNumber: 1, seasonNumber: 1, name: 'Pilot'),
    EpisodeSummary(episodeNumber: 2, seasonNumber: 1, name: 'The Kingsroad'),
  ]);

  @override
  Future<Result<PagedMediaResult>> search({
    required String query,
    MediaType? type,
    int page = 1,
    CancelToken? cancelToken,
  }) async => const Success<PagedMediaResult>(
    PagedMediaResult(items: [], page: 1, hasNextPage: false),
  );
}
