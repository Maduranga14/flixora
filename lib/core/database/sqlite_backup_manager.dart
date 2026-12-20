import 'dart:io';

import 'package:sqlite3/sqlite3.dart' as sql;

/// Result of a WAL-safe pre-migration backup and migration verification run.
class MigrationBackupResult {
  const MigrationBackupResult({
    required this.backupCreated,
    required this.migrated,
    required this.restoredFromBackup,
    this.backupPath,
    this.error,
  });

  final bool backupCreated;
  final bool migrated;
  final bool restoredFromBackup;
  final String? backupPath;
  final Object? error;
}

/// Manages WAL-safe SQLite backups (`PRAGMA wal_checkpoint(TRUNCATE)` +
/// `VACUUM INTO` outside any transaction) and backup restoration on failure.
class SqliteBackupManager {
  const SqliteBackupManager();

  /// Creates a standalone, verified SQLite backup using `VACUUM INTO` outside
  /// any active transaction, after quiescing connections and truncating WAL.
  Future<File> createVerifiedBackup({
    required File dbFile,
    required File backupFile,
    Future<void> Function()? quiesceConnections,
  }) async {
    if (!await dbFile.exists()) {
      throw StateError('Database file does not exist: ${dbFile.path}');
    }

    if (quiesceConnections != null) {
      await quiesceConnections();
    }

    if (!await backupFile.parent.exists()) {
      await backupFile.parent.create(recursive: true);
    }
    if (await backupFile.exists()) {
      await backupFile.delete();
    }

    final db = sql.sqlite3.open(dbFile.path);
    try {
      // Must run outside any transaction.
      final checkpointRows = db.select('PRAGMA wal_checkpoint(TRUNCATE);');
      if (checkpointRows.isNotEmpty) {
        final busy = checkpointRows.first['busy'] as int? ?? 0;
        if (busy != 0) {
          throw StateError(
            'WAL checkpoint reported busy=$busy connections; aborting backup.',
          );
        }
      }

      final escapedPath = backupFile.path.replaceAll("'", "''");
      db.execute("VACUUM INTO '$escapedPath';");
    } finally {
      db.close();
    }

    verifyDatabaseIntegrity(backupFile);
    return backupFile;
  }

  /// Verifies SQLite file integrity via `PRAGMA quick_check`.
  void verifyDatabaseIntegrity(File file) {
    final checkDb = sql.sqlite3.open(file.path, mode: sql.OpenMode.readOnly);
    try {
      final rows = checkDb.select('PRAGMA quick_check;');
      if (rows.isEmpty) {
        throw StateError('PRAGMA quick_check returned no rows for ${file.path}');
      }
      final status = rows.first.values.first?.toString().toLowerCase();
      if (status != 'ok') {
        throw StateError(
          'PRAGMA quick_check failed for ${file.path}: $status',
        );
      }
    } finally {
      checkDb.close();
    }
  }

  /// Reads `PRAGMA user_version` from an existing SQLite file.
  int readUserVersion(File dbFile) {
    final db = sql.sqlite3.open(dbFile.path, mode: sql.OpenMode.readOnly);
    try {
      final rows = db.select('PRAGMA user_version;');
      return rows.first.values.first as int;
    } finally {
      db.close();
    }
  }

  /// Restores [backupFile] over [dbFile], deleting any `-wal` and `-shm`
  /// sidecar files first so stale WAL frames are never replayed.
  Future<void> restoreBackup({
    required File dbFile,
    required File backupFile,
  }) async {
    if (!await backupFile.exists()) {
      throw StateError('Backup file missing: ${backupFile.path}');
    }

    verifyDatabaseIntegrity(backupFile);

    await _deleteIfExists(File('${dbFile.path}-wal'));
    await _deleteIfExists(File('${dbFile.path}-shm'));
    await _deleteIfExists(dbFile);

    await backupFile.copy(dbFile.path);
    verifyDatabaseIntegrity(dbFile);
  }

  /// Runs the full WAL-safe pre-migration backup, invokes [runMigration],
  /// verifies integrity and schema version, and restores [backupFile] on failure.
  Future<MigrationBackupResult> runSafeMigration({
    required File dbFile,
    required int targetSchemaVersion,
    required Future<void> Function() runMigration,
    Future<void> Function()? quiesceConnections,
    Future<void> Function()? closeAfterFailure,
    Future<void> Function()? verifyMigratedRecords,
    File? backupFileOverride,
  }) async {
    if (!await dbFile.exists()) {
      await runMigration();
      return const MigrationBackupResult(
        backupCreated: false,
        migrated: true,
        restoredFromBackup: false,
      );
    }

    final currentVersion = readUserVersion(dbFile);
    if (currentVersion >= targetSchemaVersion || currentVersion == 0) {
      await runMigration();
      return MigrationBackupResult(
        backupCreated: false,
        migrated: currentVersion < targetSchemaVersion,
        restoredFromBackup: false,
      );
    }

    final backupFile = backupFileOverride ??
        File('${dbFile.path}.v$currentVersion.bak');

    await createVerifiedBackup(
      dbFile: dbFile,
      backupFile: backupFile,
      quiesceConnections: quiesceConnections,
    );

    try {
      await runMigration();

      // Verify migrated database integrity, schema version, and expected records.
      verifyDatabaseIntegrity(dbFile);
      final migratedVersion = readUserVersion(dbFile);
      if (migratedVersion != targetSchemaVersion) {
        throw StateError(
          'Expected schema version $targetSchemaVersion after migration, '
          'found $migratedVersion.',
        );
      }
      if (verifyMigratedRecords != null) {
        await verifyMigratedRecords();
      }

      // Retain backup until verification succeeds, then clean up.
      await _deleteIfExists(backupFile);

      return const MigrationBackupResult(
        backupCreated: true,
        migrated: true,
        restoredFromBackup: false,
      );
    } catch (e) {
      if (closeAfterFailure != null) {
        await closeAfterFailure();
      }
      await restoreBackup(dbFile: dbFile, backupFile: backupFile);
      return MigrationBackupResult(
        backupCreated: true,
        migrated: false,
        restoredFromBackup: true,
        backupPath: backupFile.path,
        error: e,
      );
    }
  }

  Future<void> _deleteIfExists(File file) async {
    if (await file.exists()) {
      await file.delete();
    }
  }
}
