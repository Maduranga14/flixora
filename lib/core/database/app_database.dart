import 'package:drift/drift.dart';

import 'tables.dart';

part 'app_database.g.dart';

/// Primary SQLite database for Flixora's offline-first local state.
@DriftDatabase(
  tables: [
    MediaCacheEntries,
    WatchlistEntries,
    WatchHistoryEntries,
    FavouritesEntries,
    WatchHistoryEvents,
    SourcePreferences,
    AccountPreferences,
    PendingSyncOutbox,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor);

  static const int currentSchemaVersion = 2;

  static const String _watchHistoryUniqueIndexSql = '''
CREATE UNIQUE INDEX IF NOT EXISTS uq_watch_history_account_natural
  ON watch_history_entries (
    account_id,
    provider,
    media_type,
    external_id,
    COALESCE(season_number, 0),
    COALESCE(episode_number, 0)
  );
''';

  @override
  int get schemaVersion => currentSchemaVersion;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (Migrator m) async {
          await m.createAll();
          await customStatement(_watchHistoryUniqueIndexSql);
          await _createSupportingIndexes();
        },
        onUpgrade: (Migrator m, int from, int to) async {
          if (from < 2) {
            await _migrateV1ToV2(m);
          }
        },
        beforeOpen: (OpeningDetails details) async {
          await customStatement('PRAGMA foreign_keys = ON');
        },
      );

  Future<void> _migrateV1ToV2(Migrator m) async {
    // 1. Rebuild watchlist_entries with account_id, deleted_at, and
    //    account-scoped natural uniqueness, assigning v1 rows to 'guest'.
    await customStatement('''
      CREATE TABLE watchlist_entries_v2 (
        id TEXT NOT NULL PRIMARY KEY,
        account_id TEXT NOT NULL DEFAULT 'guest',
        external_id TEXT NOT NULL,
        provider TEXT NOT NULL,
        media_type TEXT NOT NULL,
        title TEXT NOT NULL,
        poster_url TEXT NULL,
        status TEXT NOT NULL DEFAULT 'planned',
        updated_at INTEGER NOT NULL,
        deleted_at INTEGER NULL,
        sync_state TEXT NOT NULL DEFAULT 'local_only',
        UNIQUE (account_id, provider, media_type, external_id)
      );
    ''');
    await customStatement('''
      INSERT INTO watchlist_entries_v2 (
        id, account_id, external_id, provider, media_type, title,
        poster_url, status, updated_at, deleted_at, sync_state
      )
      SELECT
        'guest:' || id,
        'guest',
        external_id,
        provider,
        media_type,
        title,
        poster_url,
        status,
        updated_at,
        NULL,
        sync_state
      FROM watchlist_entries;
    ''');
    await customStatement('DROP TABLE watchlist_entries;');
    await customStatement(
      'ALTER TABLE watchlist_entries_v2 RENAME TO watchlist_entries;',
    );

    // 2. Rebuild watch_history_entries (playback progress) with account_id,
    //    progress_epoch, and deleted_at, preserving all progress fields under 'guest'.
    await customStatement('''
      CREATE TABLE watch_history_entries_v2 (
        id TEXT NOT NULL PRIMARY KEY,
        account_id TEXT NOT NULL DEFAULT 'guest',
        external_id TEXT NOT NULL,
        provider TEXT NOT NULL,
        media_type TEXT NOT NULL,
        title TEXT NOT NULL,
        season_number INTEGER NULL,
        episode_number INTEGER NULL,
        position_seconds INTEGER NOT NULL DEFAULT 0,
        duration_seconds INTEGER NOT NULL DEFAULT 0,
        completed INTEGER NOT NULL DEFAULT 0,
        progress_epoch INTEGER NOT NULL DEFAULT 0,
        updated_at INTEGER NOT NULL,
        deleted_at INTEGER NULL,
        sync_state TEXT NOT NULL DEFAULT 'local_only'
      );
    ''');
    await customStatement('''
      INSERT INTO watch_history_entries_v2 (
        id, account_id, external_id, provider, media_type, title,
        season_number, episode_number, position_seconds, duration_seconds,
        completed, progress_epoch, updated_at, deleted_at, sync_state
      )
      SELECT
        'guest:' || id,
        'guest',
        external_id,
        provider,
        media_type,
        title,
        season_number,
        episode_number,
        position_seconds,
        duration_seconds,
        completed,
        0,
        updated_at,
        NULL,
        sync_state
      FROM watch_history_entries;
    ''');
    await customStatement('DROP TABLE watch_history_entries;');
    await customStatement(
      'ALTER TABLE watch_history_entries_v2 RENAME TO watch_history_entries;',
    );
    await customStatement(_watchHistoryUniqueIndexSql);

    // 3. Create new v2 tables (do NOT fabricate WatchHistoryEvents from progress).
    await m.createTable(favouritesEntries);
    await m.createTable(watchHistoryEvents);
    await m.createTable(accountPreferences);
    await m.createTable(pendingSyncOutbox);

    await _createSupportingIndexes();
  }

  Future<void> _createSupportingIndexes() async {
    await customStatement('''
      CREATE INDEX IF NOT EXISTS idx_watchlist_account_updated
        ON watchlist_entries (account_id, updated_at DESC);
    ''');
    await customStatement('''
      CREATE INDEX IF NOT EXISTS idx_favourites_account_updated
        ON favourites_entries (account_id, updated_at DESC);
    ''');
    await customStatement('''
      CREATE INDEX IF NOT EXISTS idx_watch_history_account_updated
        ON watch_history_entries (account_id, updated_at DESC);
    ''');
    await customStatement('''
      CREATE INDEX IF NOT EXISTS idx_watch_events_account_watched
        ON watch_history_events (account_id, watched_at DESC);
    ''');
    await customStatement('''
      CREATE INDEX IF NOT EXISTS idx_outbox_account_created
        ON pending_sync_outbox (account_id, created_at ASC);
    ''');
  }
}
