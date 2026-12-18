import 'package:drift/drift.dart';

import 'tables.dart';

part 'app_database.g.dart';

/// Primary SQLite database for Flixora's offline-first local state.
@DriftDatabase(
  tables: [
    MediaCacheEntries,
    WatchlistEntries,
    WatchHistoryEntries,
    SourcePreferences,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor);

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (Migrator m) async {
          await m.createAll();
        },
        onUpgrade: (Migrator m, int from, int to) async {
          // Explicit versioned migration hooks will be added here
          // whenever schemaVersion is incremented.
        },
        beforeOpen: (OpeningDetails details) async {
          await customStatement('PRAGMA foreign_keys = ON');
        },
      );
}
