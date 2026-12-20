import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

import 'app_database.dart';
import 'sqlite_backup_manager.dart';

/// Runs the WAL-safe pre-migration backup, Drift v1-to-v2 migration, and
/// post-migration verification (with automatic backup recovery on failure)
/// before the application opens the database for normal use.
Future<void> prepareDatabaseFileForApp({
  required File dbFile,
  SqliteBackupManager backupManager = const SqliteBackupManager(),
  Future<void> Function(File dbFile)? migrationRunnerOverride,
}) async {
  if (!await dbFile.exists()) return;

  final currentVersion = backupManager.readUserVersion(dbFile);
  if (currentVersion <= 0 || currentVersion >= AppDatabase.currentSchemaVersion) {
    return;
  }

  AppDatabase? migrationDb;
  final result = await backupManager.runSafeMigration(
    dbFile: dbFile,
    targetSchemaVersion: AppDatabase.currentSchemaVersion,
    runMigration: () async {
      if (migrationRunnerOverride != null) {
        await migrationRunnerOverride(dbFile);
        return;
      }
      final prevDontWarn = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      try {
        migrationDb = AppDatabase(NativeDatabase(dbFile));
      } finally {
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = prevDontWarn;
      }
      await migrationDb!.customSelect('SELECT 1').get();
      await migrationDb!.close();
      migrationDb = null;
    },
    closeAfterFailure: () async {
      await migrationDb?.close();
      migrationDb = null;
    },
    verifyMigratedRecords: () async {
      final verifyDb =
          sql.sqlite3.open(dbFile.path, mode: sql.OpenMode.readOnly);
      try {
        final tables = verifyDb
            .select(
              "SELECT name FROM sqlite_master WHERE type = 'table' AND name IN ("
              "'watchlist_entries', 'watch_history_entries', 'favourites_entries', "
              "'watch_history_events', 'account_preferences', 'pending_sync_outbox');",
            )
            .map((r) => r['name'] as String)
            .toSet();
        if (tables.length != 6) {
          throw StateError(
            'Migrated database is missing expected v2 tables: $tables',
          );
        }
      } finally {
        verifyDb.close();
      }
    },
  );

  if (!result.migrated) {
    throw StateError(
      'Database migration failed '
      '(${result.restoredFromBackup ? 'restored from verified backup' : 'not restored'}): '
      '${result.error}',
    );
  }
}

/// Opens the SQLite database on a background isolate to prevent UI jank.
///
/// Runs [prepareDatabaseFileForApp] first so any pending schema upgrade uses
/// the full WAL-safe backup, verification, and recovery flow before opening.
QueryExecutor openAppDatabaseConnection({
  String fileName = 'flixora.sqlite',
  SqliteBackupManager backupManager = const SqliteBackupManager(),
  Future<Directory> Function()? directoryProvider,
  Future<void> Function(File dbFile)? migrationRunnerOverride,
}) {
  return LazyDatabase(() async {
    final dbDir = directoryProvider != null
        ? await directoryProvider()
        : Directory(p.join((await getApplicationSupportDirectory()).path, 'db'));
    if (!await dbDir.exists()) {
      await dbDir.create(recursive: true);
    }
    final file = File(p.join(dbDir.path, fileName));
    await prepareDatabaseFileForApp(
      dbFile: file,
      backupManager: backupManager,
      migrationRunnerOverride: migrationRunnerOverride,
    );
    return NativeDatabase.createInBackground(file);
  });
}
