import 'dart:convert';

import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../../../core/logging/app_logger.dart';
import '../domain/embed_provider.dart';

/// Persists manually configured [EmbedProvider]s in Drift's existing
/// [SourcePreferences] table without introducing an extra database or table.
class EmbedProviderStore {
  EmbedProviderStore({
    required AppDatabase database,
    required this.logger,
    DateTime Function()? clock,
  }) : _db = database,
       _clock = clock ?? (() => DateTime.now().toUtc());

  final AppDatabase _db;
  final AppLogger logger;
  final DateTime Function() _clock;

  static const String storageKey = 'embed_demo.providers.v1';

  Future<List<EmbedProvider>> loadProviders() async {
    try {
      final row = await (_db.select(
        _db.sourcePreferences,
      )..where((t) => t.key.equals(storageKey))).getSingleOrNull();
      if (row == null || row.value.trim().isEmpty) {
        return List<EmbedProvider>.from(kDefaultDemoEmbedProviders);
      }

      final decoded = jsonDecode(row.value);
      if (decoded is! List) {
        logger.warning(
          'EmbedStore',
          'Corrupted provider list JSON; using defaults',
        );
        return List<EmbedProvider>.from(kDefaultDemoEmbedProviders);
      }

      final parsed = <EmbedProvider>[];
      for (final item in decoded.whereType<Map<String, dynamic>>()) {
        final provider = EmbedProvider.fromJson(item);
        if (provider != null) {
          parsed.add(provider);
        }
      }

      return parsed;
    } catch (e, st) {
      logger.error('EmbedStore', 'Failed loading embed providers', e, st);
      return List<EmbedProvider>.from(kDefaultDemoEmbedProviders);
    }
  }

  Future<void> saveProviders(List<EmbedProvider> providers) async {
    try {
      final encoded = jsonEncode(providers.map((p) => p.toJson()).toList());
      await _db
          .into(_db.sourcePreferences)
          .insert(
            SourcePreferencesCompanion(
              key: const Value(storageKey),
              value: Value(encoded),
              updatedAt: Value(_clock()),
            ),
            mode: InsertMode.insertOrReplace,
          );
    } catch (e, st) {
      logger.error('EmbedStore', 'Failed saving embed providers', e, st);
    }
  }
}
