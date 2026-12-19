import 'dart:convert';

import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../../../core/logging/app_logger.dart';
import '../domain/media_item.dart';

/// Drift-backed cache for provider metadata JSON payloads.
///
/// Supports fresh cache hits, stale fallback when offline/network fails,
/// and strict rejection of malformed JSON payloads.
class MetadataCacheStore {
  MetadataCacheStore({
    required AppDatabase database,
    required this.logger,
    DateTime Function()? clock,
  }) : _db = database,
       _clock = clock ?? (() => DateTime.now().toUtc());

  final AppDatabase _db;
  final AppLogger logger;
  final DateTime Function() _clock;

  Future<Map<String, dynamic>?> getValid(String cacheKey) async {
    final row = await _getRow(cacheKey);
    if (row == null) return null;
    if (!_clock().isBefore(row.expiresAt)) {
      return null;
    }
    return _decodeMap(row.payloadJson, cacheKey);
  }

  Future<Map<String, dynamic>?> getStale(String cacheKey) async {
    final row = await _getRow(cacheKey);
    if (row == null) return null;
    return _decodeMap(row.payloadJson, cacheKey);
  }

  Future<void> put({
    required String cacheKey,
    required MetadataProviderId provider,
    required String mediaType,
    required Map<String, dynamic> payload,
    required Duration ttl,
  }) async {
    if (payload.isEmpty) return;
    final now = _clock();
    try {
      final encoded = jsonEncode(payload);
      await _db
          .into(_db.mediaCacheEntries)
          .insert(
            MediaCacheEntriesCompanion(
              cacheKey: Value(cacheKey),
              provider: Value(provider.name),
              mediaType: Value(mediaType),
              payloadJson: Value(encoded),
              fetchedAt: Value(now),
              expiresAt: Value(now.add(ttl)),
            ),
            mode: InsertMode.insertOrReplace,
          );
    } catch (e, st) {
      logger.warning(
        'MetadataCache',
        'Failed to write cache for $cacheKey',
        e,
        st,
      );
    }
  }

  Future<int> purgeExpired() async {
    final now = _clock();
    return (_db.delete(
      _db.mediaCacheEntries,
    )..where((t) => t.expiresAt.isSmallerOrEqualValue(now))).go();
  }

  Future<MediaCacheEntry?> _getRow(String cacheKey) {
    return (_db.select(
      _db.mediaCacheEntries,
    )..where((t) => t.cacheKey.equals(cacheKey))).getSingleOrNull();
  }

  Map<String, dynamic>? _decodeMap(String raw, String cacheKey) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
      return null;
    } catch (e, st) {
      logger.warning(
        'MetadataCache',
        'Corrupted cache payload for $cacheKey',
        e,
        st,
      );
      return null;
    }
  }
}
