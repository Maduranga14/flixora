import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../core/errors/app_failure.dart';
import '../../../../core/errors/result.dart';
import '../../../library/domain/library_models.dart';
import '../../data/anilist/anilist_metadata_repository.dart';
import '../../data/metadata_cache_store.dart';
import '../../data/tmdb/tmdb_metadata_repository.dart';
import '../../domain/media_item.dart';
import '../../domain/metadata_repository.dart';

final metadataCacheStoreProvider = Provider<MetadataCacheStore>((ref) {
  return MetadataCacheStore(
    database: ref.watch(appDatabaseProvider),
    logger: ref.watch(appLoggerProvider),
  );
});

final tmdbMetadataRepositoryProvider = Provider<MetadataRepository>((ref) {
  return TmdbMetadataRepository(
    dio: ref.watch(dioProvider),
    config: ref.watch(appConfigProvider),
    cache: ref.watch(metadataCacheStoreProvider),
    logger: ref.watch(appLoggerProvider),
  );
});

final anilistMetadataRepositoryProvider = Provider<MetadataRepository>((ref) {
  return AniListMetadataRepository(
    dio: ref.watch(dioProvider),
    config: ref.watch(appConfigProvider),
    cache: ref.watch(metadataCacheStoreProvider),
    logger: ref.watch(appLoggerProvider),
  );
});

/// Snapshot of the Discovery home sections.
class DiscoveryFeedState {
  const DiscoveryFeedState({
    required this.trending,
    required this.popularMovies,
    required this.popularTv,
    required this.popularAnime,
    required this.trendingAnime,
  });

  final Result<PagedMediaResult> trending;
  final Result<PagedMediaResult> popularMovies;
  final Result<PagedMediaResult> popularTv;
  final Result<PagedMediaResult> popularAnime;
  final Result<PagedMediaResult> trendingAnime;
}

final watchHistoryStreamProvider = StreamProvider<List<WatchHistoryItem>>((
  ref,
) {
  return ref.watch(libraryRepositoryProvider).watchHistory();
});

final watchHistoryEventsStreamProvider =
    StreamProvider<List<WatchHistoryEvent>>((ref) {
      return ref.watch(libraryRepositoryProvider).watchHistoryEvents();
    });

final accountPreferencesProvider = FutureProvider<Map<String, dynamic>>((
  ref,
) async {
  final res = await ref.watch(libraryRepositoryProvider).getAccountPreferences();
  return res.valueOrNull ?? const <String, dynamic>{};
});

final discoveryFeedProvider = FutureProvider.autoDispose<DiscoveryFeedState>((
  ref,
) async {
  final tmdb = ref.watch(tmdbMetadataRepositoryProvider);
  final anilist = ref.watch(anilistMetadataRepositoryProvider);
  final cancelToken = CancelToken();
  ref.onDispose(cancelToken.cancel);

  final results = await Future.wait([
    tmdb.getTrending(page: 1, cancelToken: cancelToken),
    tmdb.getPopular(type: MediaType.movie, page: 1, cancelToken: cancelToken),
    tmdb.getPopular(type: MediaType.tv, page: 1, cancelToken: cancelToken),
    anilist.getPopular(
      type: MediaType.anime,
      page: 1,
      cancelToken: cancelToken,
    ),
    anilist.getTrending(page: 1, cancelToken: cancelToken),
  ]);

  final tmdbTrending = results[0];
  final animeTrending = results[4];

  final combinedTrendingItems = <MediaItem>[
    ...?tmdbTrending.valueOrNull?.items.take(10),
    ...?animeTrending.valueOrNull?.items.take(10),
  ];

  final Result<PagedMediaResult> mergedTrending;
  if (combinedTrendingItems.isNotEmpty) {
    mergedTrending = Success<PagedMediaResult>(
      PagedMediaResult(
        items: combinedTrendingItems,
        page: 1,
        hasNextPage: true,
        fromCache:
            (tmdbTrending.valueOrNull?.fromCache ?? false) ||
            (animeTrending.valueOrNull?.fromCache ?? false),
      ),
    );
  } else {
    mergedTrending = FailureResult<PagedMediaResult>(
      tmdbTrending.failureOrNull ??
          animeTrending.failureOrNull ??
          const UnexpectedFailure(message: 'Unable to load trending titles.'),
    );
  }

  return DiscoveryFeedState(
    trending: mergedTrending,
    popularMovies: results[1],
    popularTv: results[2],
    popularAnime: results[3],
    trendingAnime: animeTrending,
  );
});

enum SearchProviderFilter { all, tmdb, anilist }

class DiscoverySearchState {
  const DiscoverySearchState({
    this.query = '',
    this.filter = SearchProviderFilter.all,
    this.isLoading = false,
    this.items = const <MediaItem>[],
    this.error,
    this.hasSearched = false,
  });

  final String query;
  final SearchProviderFilter filter;
  final bool isLoading;
  final List<MediaItem> items;
  final AppFailure? error;
  final bool hasSearched;

  DiscoverySearchState copyWith({
    String? query,
    SearchProviderFilter? filter,
    bool? isLoading,
    List<MediaItem>? items,
    AppFailure? error,
    bool clearError = false,
    bool? hasSearched,
  }) {
    return DiscoverySearchState(
      query: query ?? this.query,
      filter: filter ?? this.filter,
      isLoading: isLoading ?? this.isLoading,
      items: items ?? this.items,
      error: clearError ? null : (error ?? this.error),
      hasSearched: hasSearched ?? this.hasSearched,
    );
  }
}

class DiscoverySearchController extends Notifier<DiscoverySearchState> {
  Timer? _debounce;
  CancelToken? _activeCancelToken;

  @override
  DiscoverySearchState build() {
    ref.onDispose(() {
      _debounce?.cancel();
      _activeCancelToken?.cancel('disposed');
    });
    return const DiscoverySearchState();
  }

  void updateQuery(
    String rawQuery, {
    Duration debounce = const Duration(milliseconds: 350),
  }) {
    final trimmed = rawQuery.trim();
    _debounce?.cancel();
    _activeCancelToken?.cancel('superseded');

    if (trimmed.isEmpty) {
      state = state.copyWith(
        query: '',
        isLoading: false,
        items: const <MediaItem>[],
        clearError: true,
        hasSearched: false,
      );
      return;
    }

    state = state.copyWith(query: rawQuery, isLoading: true, clearError: true);

    _debounce = Timer(debounce, () {
      unawaited(_executeSearch(trimmed, state.filter));
    });
  }

  void setFilter(SearchProviderFilter filter) {
    if (state.filter == filter) return;
    state = state.copyWith(filter: filter);
    final trimmed = state.query.trim();
    if (trimmed.isNotEmpty) {
      _debounce?.cancel();
      _activeCancelToken?.cancel('filter_changed');
      state = state.copyWith(isLoading: true, clearError: true);
      unawaited(_executeSearch(trimmed, filter));
    }
  }

  Future<void> _executeSearch(String query, SearchProviderFilter filter) async {
    final token = CancelToken();
    _activeCancelToken = token;

    final tmdb = ref.read(tmdbMetadataRepositoryProvider);
    final anilist = ref.read(anilistMetadataRepositoryProvider);

    final futures = <Future<Result<PagedMediaResult>>>[];
    if (filter == SearchProviderFilter.all ||
        filter == SearchProviderFilter.tmdb) {
      futures.add(tmdb.search(query: query, page: 1, cancelToken: token));
    }
    if (filter == SearchProviderFilter.all ||
        filter == SearchProviderFilter.anilist) {
      futures.add(anilist.search(query: query, page: 1, cancelToken: token));
    }

    final results = await Future.wait(futures);
    if (token.isCancelled) return;

    final items = <MediaItem>[];
    AppFailure? firstFailure;
    for (final res in results) {
      res.fold(
        onSuccess: (page) => items.addAll(page.items),
        onFailure: (f) => firstFailure ??= f,
      );
    }

    state = state.copyWith(
      isLoading: false,
      items: items,
      error: items.isEmpty ? firstFailure : null,
      clearError: items.isNotEmpty,
      hasSearched: true,
    );
  }
}

final discoverySearchControllerProvider =
    NotifierProvider.autoDispose<
      DiscoverySearchController,
      DiscoverySearchState
    >(DiscoverySearchController.new);

typedef MediaDetailsKey = ({
  MetadataProviderId provider,
  MediaType mediaType,
  String externalId,
});

final mediaDetailsProvider = FutureProvider.autoDispose
    .family<Result<MediaItem>, MediaDetailsKey>((ref, key) {
      final repo = key.provider == MetadataProviderId.tmdb
          ? ref.watch(tmdbMetadataRepositoryProvider)
          : ref.watch(anilistMetadataRepositoryProvider);
      final cancelToken = CancelToken();
      ref.onDispose(cancelToken.cancel);
      return repo.getDetails(
        externalId: key.externalId,
        type: key.mediaType,
        cancelToken: cancelToken,
      );
    });

typedef TvSeasonKey = ({String tvId, int seasonNumber});

final tvSeasonEpisodesProvider = FutureProvider.autoDispose
    .family<Result<List<EpisodeSummary>>, TvSeasonKey>((ref, key) {
      final repo = ref.watch(tmdbMetadataRepositoryProvider);
      final cancelToken = CancelToken();
      ref.onDispose(cancelToken.cancel);
      return repo.getTvSeasonDetails(
        tvId: key.tvId,
        seasonNumber: key.seasonNumber,
        cancelToken: cancelToken,
      );
    });
