import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flixora/core/database/app_database.dart';
import 'package:flixora/core/logging/app_logger.dart';
import 'package:flixora/features/discovery/data/metadata_cache_store.dart';
import 'package:flixora/features/discovery/domain/media_item.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late DateTime now;
  late MetadataCacheStore cache;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime.utc(2026, 1, 1, 12);
    cache = MetadataCacheStore(
      database: db,
      logger: StructuredAppLogger(verbose: false),
      clock: () => now,
    );
  });

  tearDown(() async {
    await db.close();
  });

  test('returns valid cache before expiration and falls back to stale after expiration', () async {
    await cache.put(
      cacheKey: 'tmdb:movie:550',
      provider: MetadataProviderId.tmdb,
      mediaType: 'movie',
      payload: {'id': 550, 'title': 'Fight Club'},
      ttl: const Duration(hours: 1),
    );

    final fresh = await cache.getValid('tmdb:movie:550');
    expect(fresh, isNotNull);
    expect(fresh!['title'], 'Fight Club');

    // Advance clock past TTL
    now = now.add(const Duration(hours: 2));
    expect(await cache.getValid('tmdb:movie:550'), isNull);

    final stale = await cache.getStale('tmdb:movie:550');
    expect(stale, isNotNull);
    expect(stale!['title'], 'Fight Club');

    final purged = await cache.purgeExpired();
    expect(purged, 1);
    expect(await cache.getStale('tmdb:movie:550'), isNull);
  });

  test('ignores corrupted JSON payload safely', () async {
    await db.into(db.mediaCacheEntries).insert(
          MediaCacheEntriesCompanion(
            cacheKey: const Value('bad_json'),
            provider: const Value('tmdb'),
            mediaType: const Value('movie'),
            payloadJson: const Value('{not_valid_json'),
            fetchedAt: Value(now),
            expiresAt: Value(now.add(const Duration(hours: 1))),
          ),
        );

    expect(await cache.getValid('bad_json'), isNull);
    expect(await cache.getStale('bad_json'), isNull);
  });
}
