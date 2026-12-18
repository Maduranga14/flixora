import 'package:drift/drift.dart';

/// Cached metadata payloads from discovery providers (TMDB, AniList)
/// to support offline-first browsing and rate-limit reduction.
class MediaCacheEntries extends Table {
  TextColumn get cacheKey => text()();
  TextColumn get provider => text()();
  TextColumn get mediaType => text()();
  TextColumn get payloadJson => text()();
  DateTimeColumn get fetchedAt => dateTime()();
  DateTimeColumn get expiresAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {cacheKey};
}

/// Local user watchlist entries (works offline; syncState enables future optional cloud sync).
class WatchlistEntries extends Table {
  TextColumn get id => text()();
  TextColumn get externalId => text()();
  TextColumn get provider => text()();
  TextColumn get mediaType => text()();
  TextColumn get title => text()();
  TextColumn get posterUrl => text().nullable()();
  TextColumn get status => text().withDefault(const Constant('planned'))();
  DateTimeColumn get updatedAt => dateTime()();
  TextColumn get syncState => text().withDefault(const Constant('local_only'))();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
        {provider, mediaType, externalId},
      ];
}

/// Local playback progress and watch history.
class WatchHistoryEntries extends Table {
  TextColumn get id => text()();
  TextColumn get externalId => text()();
  TextColumn get provider => text()();
  TextColumn get mediaType => text()();
  TextColumn get title => text()();
  IntColumn get seasonNumber => integer().nullable()();
  IntColumn get episodeNumber => integer().nullable()();
  IntColumn get positionSeconds => integer().withDefault(const Constant(0))();
  IntColumn get durationSeconds => integer().withDefault(const Constant(0))();
  BoolColumn get completed => boolean().withDefault(const Constant(false))();
  DateTimeColumn get updatedAt => dateTime()();
  TextColumn get syncState => text().withDefault(const Constant('local_only'))();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Key-value store for user playback and source ranking preferences.
class SourcePreferences extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {key};
}
