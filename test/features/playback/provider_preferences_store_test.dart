import 'package:drift/drift.dart' hide isNotNull;
import 'package:drift/native.dart';
import 'package:flixora/core/database/app_database.dart';
import 'package:flixora/core/errors/app_failure.dart';
import 'package:flixora/core/errors/result.dart';
import 'package:flixora/core/logging/app_logger.dart';
import 'package:flixora/features/discovery/domain/media_item.dart';
import 'package:flixora/features/playback/data/provider_preferences_store.dart';
import 'package:flixora/features/playback/domain/playable_source.dart';
import 'package:flixora/features/playback/domain/provider_health.dart';
import 'package:flixora/features/playback/domain/streaming_provider_adapter.dart';
import 'package:flixora/features/playback/domain/streaming_provider_registry.dart';
import 'package:flutter_test/flutter_test.dart';

class _StubAdapter implements StreamingProviderAdapter {
  _StubAdapter(this.providerConfig);

  @override
  final StreamingProviderConfig providerConfig;

  @override
  String get providerName => providerConfig.providerName;

  @override
  bool supports(MediaItem item) =>
      providerConfig.enabled &&
      providerConfig.supportedMediaTypes.contains(item.mediaType);

  @override
  Future<Result<List<PlayableSource>>> resolveSources({
    required MediaItem item,
    int? seasonNumber,
    int? episodeNumber,
    dynamic cancelToken,
  }) async =>
      const Success<List<PlayableSource>>([]);
}

void main() {
  late AppDatabase db;
  late ProviderPreferencesStore store;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    store = ProviderPreferencesStore(
      database: db,
      logger: StructuredAppLogger(verbose: false),
    );
  });

  tearDown(() async {
    await db.close();
  });

  test('preserves first-launch defaults when no stored preferences exist', () async {
    final registry = StreamingProviderRegistry();
    addTearDown(registry.dispose);

    registry.register(
      _StubAdapter(
        const StreamingProviderConfig(
          providerId: 'ia',
          providerName: 'Internet Archive',
          enabled: true,
        ),
      ),
    );

    await store.restoreInto(registry);
    expect(registry.getConfig('ia')?.enabled, isTrue);
  });

  test('saves and restores enabled state without persisting temporary health metrics', () async {
    final registry1 = StreamingProviderRegistry();
    addTearDown(registry1.dispose);
    registry1.register(
      _StubAdapter(
        const StreamingProviderConfig(
          providerId: 'peertube',
          providerName: 'PeerTube',
        ),
      ),
    );

    registry1.recordFailure('peertube', const NetworkFailure(message: 'down'));
    await store.setEnabled('peertube', false);

    // Simulate fresh app restart with a new registry
    final registry2 = StreamingProviderRegistry();
    addTearDown(registry2.dispose);
    registry2.register(
      _StubAdapter(
        const StreamingProviderConfig(
          providerId: 'peertube',
          providerName: 'PeerTube',
        ),
      ),
    );

    await store.restoreInto(registry2);
    expect(registry2.getConfig('peertube')?.enabled, isFalse);
    expect(
      registry2.healthReports['peertube']?.status,
      ProviderHealthStatus.unknown,
    );
  });

  test('handles invalid or outdated stored provider configurations safely', () async {
    await db.into(db.sourcePreferences).insert(
          SourcePreferencesCompanion(
            key: const Value('provider.enabled.ia'),
            value: const Value('not_a_boolean'),
            updatedAt: Value(DateTime.utc(2026, 1, 1)),
          ),
        );
    await db.into(db.sourcePreferences).insert(
          SourcePreferencesCompanion(
            key: const Value('provider.enabled.removed_provider'),
            value: const Value('false'),
            updatedAt: Value(DateTime.utc(2026, 1, 1)),
          ),
        );

    final registry = StreamingProviderRegistry();
    addTearDown(registry.dispose);
    registry.register(
      _StubAdapter(
        const StreamingProviderConfig(
          providerId: 'ia',
          providerName: 'Internet Archive',
          enabled: true,
        ),
      ),
    );

    await store.restoreInto(registry);
    // Invalid value ignored -> keeps default true; outdated provider ignored safely
    expect(registry.getConfig('ia')?.enabled, isTrue);
    expect(registry.registeredAdapters, hasLength(1));
  });
}
