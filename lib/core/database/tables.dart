import 'package:drift/drift.dart';

/// Cached metadata payloads from discovery providers (TMDB, AniList)
/// to support offline-first browsing and rate-limit reduction.
///
/// Intentionally shared across accounts (non-PII public catalog data).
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

/// Account-scoped user watchlist entries with soft-delete tombstones.
class WatchlistEntries extends Table {
  TextColumn get id => text()();
  TextColumn get accountId => text().withDefault(const Constant('guest'))();
  TextColumn get externalId => text()();
  TextColumn get provider => text()();
  TextColumn get mediaType => text()();
  TextColumn get title => text()();
  TextColumn get posterUrl => text().nullable()();
  TextColumn get status => text().withDefault(const Constant('planned'))();
  DateTimeColumn get updatedAt => dateTime()();
  DateTimeColumn get deletedAt => dateTime().nullable()();
  TextColumn get syncState => text().withDefault(const Constant('local_only'))();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
        {accountId, provider, mediaType, externalId},
      ];
}

/// Account-scoped playback progress (maps to PostgreSQL `watch_progress`).
class WatchHistoryEntries extends Table {
  TextColumn get id => text()();
  TextColumn get accountId => text().withDefault(const Constant('guest'))();
  TextColumn get externalId => text()();
  TextColumn get provider => text()();
  TextColumn get mediaType => text()();
  TextColumn get title => text()();
  IntColumn get seasonNumber => integer().nullable()();
  IntColumn get episodeNumber => integer().nullable()();
  IntColumn get positionSeconds => integer().withDefault(const Constant(0))();
  IntColumn get durationSeconds => integer().withDefault(const Constant(0))();
  BoolColumn get completed => boolean().withDefault(const Constant(false))();
  IntColumn get progressEpoch => integer().withDefault(const Constant(0))();
  DateTimeColumn get updatedAt => dateTime()();
  DateTimeColumn get deletedAt => dateTime().nullable()();
  TextColumn get syncState => text().withDefault(const Constant('local_only'))();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Account-scoped favourites (separate from watchlist, maps to PostgreSQL `favourites`).
class FavouritesEntries extends Table {
  TextColumn get id => text()();
  TextColumn get accountId => text().withDefault(const Constant('guest'))();
  TextColumn get externalId => text()();
  TextColumn get provider => text()();
  TextColumn get mediaType => text()();
  TextColumn get title => text()();
  TextColumn get posterUrl => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  DateTimeColumn get deletedAt => dateTime().nullable()();
  TextColumn get syncState => text().withDefault(const Constant('local_only'))();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
        {accountId, provider, mediaType, externalId},
      ];
}

/// Genuine viewing-session history events (maps to PostgreSQL `watch_history`).
class WatchHistoryEvents extends Table {
  TextColumn get id => text()();
  TextColumn get accountId => text().withDefault(const Constant('guest'))();
  TextColumn get externalId => text()();
  TextColumn get provider => text()();
  TextColumn get mediaType => text()();
  TextColumn get title => text()();
  IntColumn get seasonNumber => integer().nullable()();
  IntColumn get episodeNumber => integer().nullable()();
  DateTimeColumn get watchedAt => dateTime()();
  IntColumn get durationWatchedSeconds =>
      integer().withDefault(const Constant(0))();
  TextColumn get syncState => text().withDefault(const Constant('local_only'))();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Device-level key-value store for playback and provider preferences.
class SourcePreferences extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {key};
}

/// Account-scoped preferences (maps to PostgreSQL `user_preferences`).
class AccountPreferences extends Table {
  TextColumn get accountId => text()();
  TextColumn get preferencesJson => text().withDefault(const Constant('{}'))();
  DateTimeColumn get updatedAt => dateTime()();
  TextColumn get syncState => text().withDefault(const Constant('local_only'))();

  @override
  Set<Column<Object>> get primaryKey => {accountId};
}

/// Persistent outbox queue for future cloud synchronization (Stage 5).
class PendingSyncOutbox extends Table {
  TextColumn get id => text()();
  TextColumn get accountId => text()();
  TextColumn get entityType => text()();
  TextColumn get entityId => text()();
  TextColumn get operation => text()();
  TextColumn get payloadJson => text()();
  DateTimeColumn get createdAt => dateTime()();
  IntColumn get attemptCount => integer().withDefault(const Constant(0))();
  TextColumn get lastError => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}
