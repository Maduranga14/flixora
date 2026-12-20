import 'dart:io';

import 'package:drift/native.dart';
import 'package:flixora/app/providers.dart';
import 'package:flixora/core/database/app_database.dart' hide WatchHistoryEvent;
import 'package:flixora/core/database/database_connection.dart';
import 'package:flixora/core/database/sqlite_backup_manager.dart';
import 'package:flixora/core/logging/app_logger.dart';
import 'package:flixora/features/discovery/domain/media_item.dart';
import 'package:flixora/features/library/data/local_library_repository.dart';
import 'package:flixora/features/library/domain/library_models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sql;

void main() {
  group('Drift v1 -> v2 migration and WAL-safe backup/recovery', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('flixora_db_v2_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    File createV1Database(String name) {
      final dbFile = File(p.join(tempDir.path, name));
      final raw = sql.sqlite3.open(dbFile.path);
      try {
        raw.execute('PRAGMA journal_mode = WAL;');
        raw.execute('''
          CREATE TABLE media_cache_entries (
            cache_key TEXT NOT NULL PRIMARY KEY,
            provider TEXT NOT NULL,
            media_type TEXT NOT NULL,
            payload_json TEXT NOT NULL,
            fetched_at INTEGER NOT NULL,
            expires_at INTEGER NOT NULL
          );
        ''');
        raw.execute('''
          CREATE TABLE watchlist_entries (
            id TEXT NOT NULL PRIMARY KEY,
            external_id TEXT NOT NULL,
            provider TEXT NOT NULL,
            media_type TEXT NOT NULL,
            title TEXT NOT NULL,
            poster_url TEXT NULL,
            status TEXT NOT NULL DEFAULT 'planned',
            updated_at INTEGER NOT NULL,
            sync_state TEXT NOT NULL DEFAULT 'local_only',
            UNIQUE (provider, media_type, external_id)
          );
        ''');
        raw.execute('''
          CREATE TABLE watch_history_entries (
            id TEXT NOT NULL PRIMARY KEY,
            external_id TEXT NOT NULL,
            provider TEXT NOT NULL,
            media_type TEXT NOT NULL,
            title TEXT NOT NULL,
            season_number INTEGER NULL,
            episode_number INTEGER NULL,
            position_seconds INTEGER NOT NULL DEFAULT 0,
            duration_seconds INTEGER NOT NULL DEFAULT 0,
            completed INTEGER NOT NULL DEFAULT 0,
            updated_at INTEGER NOT NULL,
            sync_state TEXT NOT NULL DEFAULT 'local_only'
          );
        ''');
        raw.execute('''
          CREATE TABLE source_preferences (
            key TEXT NOT NULL PRIMARY KEY,
            value TEXT NOT NULL,
            updated_at INTEGER NOT NULL
          );
        ''');

        final ts = DateTime.utc(2026, 12, 1).millisecondsSinceEpoch ~/ 1000;
        raw.execute('''
          INSERT INTO watchlist_entries (
            id, external_id, provider, media_type, title, poster_url, status, updated_at, sync_state
          ) VALUES (
            'tmdb:movie:550', '550', 'tmdb', 'movie', 'Fight Club', NULL, 'watching', $ts, 'local_only'
          );
        ''');
        raw.execute('''
          INSERT INTO watch_history_entries (
            id, external_id, provider, media_type, title, season_number, episode_number,
            position_seconds, duration_seconds, completed, updated_at, sync_state
          ) VALUES (
            'tmdb:tv:1399:s1:e2', '1399', 'tmdb', 'tv', 'Game of Thrones', 1, 2,
            1240, 3200, 0, $ts, 'local_only'
          );
        ''');
        raw.execute('''
          INSERT INTO source_preferences (key, value, updated_at)
          VALUES ('provider_ia_enabled', 'true', $ts);
        ''');
        raw.execute('PRAGMA user_version = 1;');
      } finally {
        raw.close();
      }
      return dbFile;
    }

    test('backs up WAL DB, migrates v1->v2, preserves data under guest, and fabricates no events',
        () async {
      final dbFile = createV1Database('migrate_ok.sqlite');
      const manager = SqliteBackupManager();
      AppDatabase? migratedDb;

      final result = await manager.runSafeMigration(
        dbFile: dbFile,
        targetSchemaVersion: AppDatabase.currentSchemaVersion,
        runMigration: () async {
          migratedDb = AppDatabase(NativeDatabase(dbFile));
          // Trigger migration by running a query.
          await migratedDb!.select(migratedDb!.watchlistEntries).get();
        },
        verifyMigratedRecords: () async {
          final watchlist =
              await migratedDb!.select(migratedDb!.watchlistEntries).get();
          expect(watchlist, hasLength(1));
          expect(watchlist.single.accountId, kGuestAccountId);
          expect(watchlist.single.id, 'guest:tmdb:movie:550');
          expect(watchlist.single.title, 'Fight Club');

          final progress =
              await migratedDb!.select(migratedDb!.watchHistoryEntries).get();
          expect(progress, hasLength(1));
          expect(progress.single.accountId, kGuestAccountId);
          expect(progress.single.id, 'guest:tmdb:tv:1399:s1:e2');
          expect(progress.single.positionSeconds, 1240);
          expect(progress.single.durationSeconds, 3200);
          expect(progress.single.completed, isFalse);
          expect(progress.single.progressEpoch, 0);

          final events =
              await migratedDb!.select(migratedDb!.watchHistoryEvents).get();
          expect(events, isEmpty);

          final prefs =
              await migratedDb!.select(migratedDb!.sourcePreferences).get();
          expect(prefs, hasLength(1));
          expect(prefs.single.key, 'provider_ia_enabled');
        },
      );

      await migratedDb?.close();

      expect(result.backupCreated, isTrue);
      expect(result.migrated, isTrue);
      expect(result.restoredFromBackup, isFalse);
      expect(File('${dbFile.path}.v1.bak').existsSync(), isFalse);
      expect(manager.readUserVersion(dbFile), 2);
    });

    test('restores verified v1 backup and removes WAL/SHM sidecars when migration fails',
        () async {
      final dbFile = createV1Database('migrate_fail.sqlite');
      const manager = SqliteBackupManager();

      final result = await manager.runSafeMigration(
        dbFile: dbFile,
        targetSchemaVersion: AppDatabase.currentSchemaVersion,
        runMigration: () async {
          // Simulate a partial/corrupting migration failure with WAL sidecar.
          final raw = sql.sqlite3.open(dbFile.path);
          try {
            raw.execute('PRAGMA journal_mode = WAL;');
            raw.execute('DELETE FROM watchlist_entries;');
          } finally {
            raw.close();
          }
          throw StateError('Simulated migration crash');
        },
      );

      expect(result.backupCreated, isTrue);
      expect(result.migrated, isFalse);
      expect(result.restoredFromBackup, isTrue);
      expect(File(result.backupPath!).existsSync(), isTrue);
      expect(File('${dbFile.path}-wal').existsSync(), isFalse);
      expect(File('${dbFile.path}-shm').existsSync(), isFalse);
      expect(manager.readUserVersion(dbFile), 1);

      // Verify restored v1 database still contains original rows.
      final restored = sql.sqlite3.open(dbFile.path, mode: sql.OpenMode.readOnly);
      try {
        final wl = restored.select('SELECT id, title FROM watchlist_entries;');
        expect(wl, hasLength(1));
        expect(wl.first['id'], 'tmdb:movie:550');
      } finally {
        restored.close();
      }
    });

    test('app startup openAppDatabaseConnection runs full safe v1->v2 migration',
        () async {
      final dbFile = createV1Database('startup_ok.sqlite');
      final appDb = AppDatabase(
        openAppDatabaseConnection(
          fileName: 'startup_ok.sqlite',
          directoryProvider: () async => tempDir,
        ),
      );
      try {
        final watchlist = await appDb.select(appDb.watchlistEntries).get();
        expect(watchlist, hasLength(1));
        expect(watchlist.single.accountId, kGuestAccountId);
        expect(watchlist.single.id, 'guest:tmdb:movie:550');

        final progress = await appDb.select(appDb.watchHistoryEntries).get();
        expect(progress, hasLength(1));
        expect(progress.single.positionSeconds, 1240);
        expect(await appDb.select(appDb.watchHistoryEvents).get(), isEmpty);
      } finally {
        await appDb.close();
      }

      const manager = SqliteBackupManager();
      expect(manager.readUserVersion(dbFile), 2);
      expect(File('${dbFile.path}.v1.bak').existsSync(), isFalse);
    });

    test('app startup openAppDatabaseConnection recovers backup and surfaces error on migration failure',
        () async {
      final dbFile = createV1Database('startup_fail.sqlite');
      final appDb = AppDatabase(
        openAppDatabaseConnection(
          fileName: 'startup_fail.sqlite',
          directoryProvider: () async => tempDir,
          migrationRunnerOverride: (file) async {
            final raw = sql.sqlite3.open(file.path);
            try {
              raw.execute('PRAGMA journal_mode = WAL;');
              raw.execute('DELETE FROM watchlist_entries;');
            } finally {
              raw.close();
            }
            throw StateError('Injected startup migration failure');
          },
        ),
      );

      StateError? caughtError;
      try {
        await appDb.select(appDb.watchlistEntries).get();
      } on StateError catch (e) {
        caughtError = e;
      }
      expect(caughtError, isNotNull);
      expect(caughtError!.message, contains('Database migration failed'));
      expect(caughtError.message, contains('restored from verified backup'));
      expect(
        caughtError.message,
        contains('Injected startup migration failure'),
      );
      try {
        await appDb.close();
      } catch (_) {}

      expect(File('${dbFile.path}.v1.bak').existsSync(), isTrue);
      expect(File('${dbFile.path}-wal').existsSync(), isFalse);
      expect(File('${dbFile.path}-shm').existsSync(), isFalse);
      expect(const SqliteBackupManager().readUserVersion(dbFile), 1);

      final restored =
          sql.sqlite3.open(dbFile.path, mode: sql.OpenMode.readOnly);
      try {
        final wl = restored.select('SELECT id, title FROM watchlist_entries;');
        expect(wl, hasLength(1));
        expect(wl.first['id'], 'tmdb:movie:550');
      } finally {
        restored.close();
      }
    });
  });

  group('Account isolation, multi-account uniqueness & tombstones', () {
    late AppDatabase db;
    final logger = StructuredAppLogger(verbose: false);

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
    });

    tearDown(() async {
      await db.close();
    });

    test('isolates watchlist, favourites, progress, and events across accounts',
        () async {
      final guestRepo = LocalLibraryRepository(
        database: db,
        logger: logger,
        activeAccountId: 'guest',
      );
      final userARepo = LocalLibraryRepository(
        database: db,
        logger: logger,
        activeAccountId: 'user-a',
      );
      final userBRepo = LocalLibraryRepository(
        database: db,
        logger: logger,
        activeAccountId: 'user-b',
      );

      final now = DateTime.utc(2026, 12, 19);
      final sharedMovieWatchlist = WatchlistItem(
        id: WatchlistItem.buildId(
          provider: MetadataProviderId.tmdb,
          mediaType: MediaType.movie,
          externalId: '550',
        ),
        externalId: '550',
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.movie,
        title: 'Fight Club',
        status: WatchlistStatus.planned,
        updatedAt: now,
      );

      // Same media saved independently in guest, user-a, and user-b.
      expect((await guestRepo.upsertWatchlistItem(sharedMovieWatchlist)).isSuccess,
          isTrue);
      expect(
        (await userARepo.upsertWatchlistItem(
          WatchlistItem(
            id: sharedMovieWatchlist.id,
            externalId: '550',
            provider: MetadataProviderId.tmdb,
            mediaType: MediaType.movie,
            title: 'Fight Club',
            status: WatchlistStatus.watching,
            updatedAt: now,
          ),
        ))
            .isSuccess,
        isTrue,
      );
      expect((await userBRepo.upsertWatchlistItem(sharedMovieWatchlist)).isSuccess,
          isTrue);

      // Favourites & progress & events per account.
      expect(
        (await userARepo.upsertFavouriteItem(
          FavouriteItem(
            id: FavouriteItem.buildId(
              provider: MetadataProviderId.tmdb,
              mediaType: MediaType.movie,
              externalId: '550',
            ),
            externalId: '550',
            provider: MetadataProviderId.tmdb,
            mediaType: MediaType.movie,
            title: 'Fight Club',
            createdAt: now,
            updatedAt: now,
          ),
        ))
            .isSuccess,
        isTrue,
      );
      expect(
        (await userARepo.upsertWatchHistory(
          WatchHistoryItem(
            id: 'tmdb:movie:550',
            externalId: '550',
            provider: MetadataProviderId.tmdb,
            mediaType: MediaType.movie,
            title: 'Fight Club',
            positionSeconds: 900,
            durationSeconds: 3600,
            completed: false,
            updatedAt: now,
          ),
        ))
            .isSuccess,
        isTrue,
      );
      expect(
        (await userARepo.recordWatchHistoryEvent(
          WatchHistoryEvent(
            id: 'evt-a-1',
            externalId: '550',
            provider: MetadataProviderId.tmdb,
            mediaType: MediaType.movie,
            title: 'Fight Club',
            watchedAt: now,
            durationWatchedSeconds: 300,
          ),
        ))
            .isSuccess,
        isTrue,
      );

      expect((await guestRepo.watchWatchlist().first).single.status,
          WatchlistStatus.planned);
      expect((await userARepo.watchWatchlist().first).single.status,
          WatchlistStatus.watching);
      expect(await userBRepo.watchFavourites().first, isEmpty);
      expect(await guestRepo.watchFavourites().first, isEmpty);
      expect(await userBRepo.watchHistory().first, isEmpty);
      expect(await userBRepo.watchHistoryEvents().first, isEmpty);
      expect(await userARepo.watchFavourites().first, hasLength(1));
      expect(await userARepo.watchHistory().first, hasLength(1));
      expect(await userARepo.watchHistoryEvents().first, hasLength(1));

      // Tombstone removal in user-a hides item from user-a without affecting guest/user-b.
      expect(
          (await userARepo.removeWatchlistItem('tmdb:movie:550')).isSuccess, isTrue);
      expect(await userARepo.watchWatchlist().first, isEmpty);
      expect(await guestRepo.watchWatchlist().first, hasLength(1));
      expect(await userBRepo.watchWatchlist().first, hasLength(1));

      final rawUserARow = await (db.select(db.watchlistEntries)
            ..where((t) => t.accountId.equals('user-a')))
          .getSingle();
      expect(rawUserARow.deletedAt, isNotNull);
      expect(rawUserARow.syncState, 'pending_delete');

      // Re-adding clears tombstone.
      expect((await userARepo.upsertWatchlistItem(sharedMovieWatchlist)).isSuccess,
          isTrue);
      expect(await userARepo.watchWatchlist().first, hasLength(1));
    });

    test('Riverpod activeAccountIdProvider rebinds libraryRepositoryProvider',
        () async {
      final accountProvider =
          NotifierProvider<_TestAccountNotifier, String>(
              _TestAccountNotifier.new);
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          activeAccountIdProvider
              .overrideWith((ref) => ref.watch(accountProvider)),
        ],
      );
      addTearDown(container.dispose);

      final repoA = container.read(libraryRepositoryProvider);
      expect(repoA.activeAccountId, 'user-a');
      await repoA.upsertWatchlistItem(
        WatchlistItem(
          id: 'tmdb:movie:100',
          externalId: '100',
          provider: MetadataProviderId.tmdb,
          mediaType: MediaType.movie,
          title: 'Account A Only',
          updatedAt: DateTime.utc(2026, 12, 19),
        ),
      );

      container.read(accountProvider.notifier).setAccount('guest');
      final repoGuest = container.read(libraryRepositoryProvider);
      expect(repoGuest.activeAccountId, 'guest');
      expect(await repoGuest.watchWatchlist().first, isEmpty);
    });
  });
}

class _TestAccountNotifier extends Notifier<String> {
  @override
  String build() => 'user-a';

  void setAccount(String id) => state = id;
}
