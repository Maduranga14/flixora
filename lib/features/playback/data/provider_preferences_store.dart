import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../../../core/logging/app_logger.dart';
import '../domain/streaming_provider_registry.dart';

/// Persists streaming provider enabled/disabled configuration in Drift's
/// [SourcePreferences] table without storing temporary health metrics.
class ProviderPreferencesStore {
  ProviderPreferencesStore({
    required AppDatabase database,
    required this.logger,
    DateTime Function()? clock,
  })  : _db = database,
        _clock = clock ?? (() => DateTime.now().toUtc());

  final AppDatabase _db;
  final AppLogger logger;
  final DateTime Function() _clock;

  static const String _enabledKeyPrefix = 'provider.enabled.';

  static String keyFor(String providerId) => '$_enabledKeyPrefix$providerId';

  /// Loads persisted `enabled` overrides for known providers.
  ///
  /// Missing, invalid, or outdated provider entries are safely ignored so
  /// first-launch defaults are preserved.
  Future<Map<String, bool>> loadEnabledOverrides() async {
    try {
      final rows = await (_db.select(_db.sourcePreferences)
            ..where((t) => t.key.like('$_enabledKeyPrefix%')))
          .get();

      final result = <String, bool>{};
      for (final row in rows) {
        final providerId = row.key.substring(_enabledKeyPrefix.length);
        if (providerId.isEmpty) continue;
        final normalized = row.value.trim().toLowerCase();
        if (normalized == 'true') {
          result[providerId] = true;
        } else if (normalized == 'false') {
          result[providerId] = false;
        } else {
          logger.warning(
            'ProviderPrefs',
            'Ignoring invalid stored value for $providerId',
          );
        }
      }
      return result;
    } catch (e, st) {
      logger.error(
        'ProviderPrefs',
        'Failed loading provider preferences',
        e,
        st,
      );
      return const <String, bool>{};
    }
  }

  Future<void> setEnabled(String providerId, bool enabled) async {
    try {
      await _db.into(_db.sourcePreferences).insert(
            SourcePreferencesCompanion(
              key: Value(keyFor(providerId)),
              value: Value(enabled.toString()),
              updatedAt: Value(_clock()),
            ),
            mode: InsertMode.insertOrReplace,
          );
    } catch (e, st) {
      logger.error(
        'ProviderPrefs',
        'Failed saving provider enabled state for $providerId',
        e,
        st,
      );
    }
  }

  /// Applies persisted overrides to [registry], leaving any providers without
  /// stored preferences at their default configuration.
  Future<void> restoreInto(StreamingProviderRegistry registry) async {
    final overrides = await loadEnabledOverrides();
    for (final entry in overrides.entries) {
      registry.setEnabled(entry.key, entry.value);
    }
  }
}
