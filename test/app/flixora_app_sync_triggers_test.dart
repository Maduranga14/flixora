import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flixora/app/app.dart';
import 'package:flixora/app/providers.dart';
import 'package:flixora/core/database/app_database.dart' hide WatchHistoryEvent;
import 'package:flixora/core/errors/result.dart';
import 'package:flixora/features/discovery/domain/media_item.dart';
import 'package:flixora/features/discovery/domain/metadata_repository.dart';
import 'package:flixora/features/discovery/presentation/providers/discovery_providers.dart';
import 'package:flixora/features/discovery/presentation/widgets/media_details_chrome.dart';
import 'package:flixora/features/library/domain/library_models.dart';
import 'package:flixora/features/sync/domain/cloud_sync_port.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _EmptyMetadataRepo implements MetadataRepository {
  _EmptyMetadataRepo(this.providerId);

  @override
  final MetadataProviderId providerId;

  @override
  Future<Result<MediaItem>> getDetails({
    required String externalId,
    required MediaType type,
    CancelToken? cancelToken,
  }) async =>
      const Success<MediaItem>(
        MediaItem(
          externalId: '1',
          provider: MetadataProviderId.tmdb,
          mediaType: MediaType.movie,
          title: 'Sample',
        ),
      );

  @override
  Future<Result<PagedMediaResult>> getPopular({
    required MediaType type,
    int page = 1,
    CancelToken? cancelToken,
  }) async =>
      const Success<PagedMediaResult>(
        PagedMediaResult(items: [], page: 1, hasNextPage: false),
      );

  @override
  Future<Result<PagedMediaResult>> getTrending({
    MediaType? type,
    int page = 1,
    CancelToken? cancelToken,
  }) async =>
      const Success<PagedMediaResult>(
        PagedMediaResult(items: [], page: 1, hasNextPage: false),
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

class _SpySyncPort implements CloudSyncPort {
  int scheduledCount = 0;
  int directSyncCount = 0;

  @override
  bool get isEnabled => true;

  @override
  SyncStatusSnapshot get currentSyncStatus => const SyncStatusSnapshot();

  @override
  Stream<SyncStatusSnapshot> get syncStatusStream => const Stream.empty();

  @override
  Future<void> syncIfAvailable() async {
    directSyncCount++;
  }

  @override
  void scheduleDebouncedSync() {
    scheduledCount++;
  }

  @override
  Future<SyncFlushResult> flushPendingOperations(String accountId) async =>
      const SyncFlushResult(attempted: false, succeeded: true);
}

class _TestAccountNotifier extends Notifier<String> {
  @override
  String build() => kGuestAccountId;

  void setAccount(String id) => state = id;
}

void main() {
  testWidgets(
      'FlixoraApp triggers debounced sync on account switch and lifecycle resume, never in guest mode',
      (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    final spyPort = _SpySyncPort();
    final testAccountProvider =
        NotifierProvider<_TestAccountNotifier, String>(_TestAccountNotifier.new);
    addTearDown(db.close);

    late ProviderContainer container;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          cloudSyncPortProvider.overrideWithValue(spyPort),
          activeAccountIdProvider
              .overrideWith((ref) => ref.watch(testAccountProvider)),
          watchHistoryStreamProvider.overrideWith(
            (ref) => Stream.value(const <WatchHistoryItem>[]),
          ),
          watchlistStreamProvider.overrideWith(
            (ref) => Stream.value(const <WatchlistItem>[]),
          ),
          tmdbMetadataRepositoryProvider
              .overrideWithValue(_EmptyMetadataRepo(MetadataProviderId.tmdb)),
          anilistMetadataRepositoryProvider.overrideWithValue(
            _EmptyMetadataRepo(MetadataProviderId.anilist),
          ),
        ],
        child: Consumer(
          builder: (context, ref, child) {
            container = ProviderScope.containerOf(context);
            return const FlixoraApp();
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Guest startup and lifecycle resume must never trigger sync.
    expect(spyPort.scheduledCount, 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(spyPort.scheduledCount, 0);

    // Switching activeAccountIdProvider to an authenticated user triggers debounced sync.
    container.read(testAccountProvider.notifier).setAccount('user-a');
    await tester.pump();
    expect(spyPort.scheduledCount, 1);

    // Lifecycle resume while authenticated triggers debounced sync again.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(spyPort.scheduledCount, 2);
  });
}
