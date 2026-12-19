import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../data/default_playback_coordinator.dart';
import '../../data/internet_archive/internet_archive_source_provider.dart';
import '../../data/media_kit/media_kit_video_backend.dart';
import '../../data/peertube/peertube_source_provider.dart';
import '../../data/provider_preferences_store.dart';
import '../../domain/playback_coordinator.dart';
import '../../domain/provider_health.dart';
import '../../domain/source_provider.dart';
import '../../domain/streaming_provider_adapter.dart';
import '../../domain/streaming_provider_registry.dart';
import '../../domain/video_player_backend.dart';

final peerTubeInstanceConfigProvider = Provider<PeerTubeInstanceConfig>((ref) {
  return const PeerTubeInstanceConfig();
});

final internetArchiveSourceProvider = Provider<SourceProvider>((ref) {
  return InternetArchiveSourceProvider(
    dio: ref.watch(dioProvider),
    config: ref.watch(appConfigProvider),
    logger: ref.watch(appLoggerProvider),
  );
});

final peerTubeSourceProvider = Provider<SourceProvider>((ref) {
  return PeerTubeSourceProvider(
    dio: ref.watch(dioProvider),
    logger: ref.watch(appLoggerProvider),
    instanceConfig: ref.watch(peerTubeInstanceConfigProvider),
  );
});

final sourceProvidersProvider = Provider<List<SourceProvider>>((ref) {
  return <SourceProvider>[
    ref.watch(internetArchiveSourceProvider),
    ref.watch(peerTubeSourceProvider),
  ];
});

final providerPreferencesStoreProvider =
    Provider<ProviderPreferencesStore>((ref) {
  return ProviderPreferencesStore(
    database: ref.watch(appDatabaseProvider),
    logger: ref.watch(appLoggerProvider),
  );
});

final streamingProviderRegistryProvider =
    Provider<StreamingProviderRegistry>((ref) {
  final registry = StreamingProviderRegistry();
  for (final provider in ref.watch(sourceProvidersProvider)) {
    if (provider is StreamingProviderAdapter) {
      registry.register(provider);
    } else {
      registry.register(
        ConfiguredSourceProviderAdapter(
          delegate: provider,
          providerConfig: StreamingProviderConfig(
            providerId: provider.providerName
                .toLowerCase()
                .replaceAll(RegExp(r'\s+'), '_'),
            providerName: provider.providerName,
          ),
        ),
      );
    }
  }
  final store = ref.watch(providerPreferencesStoreProvider);
  unawaited(store.restoreInto(registry));
  ref.onDispose(registry.dispose);
  return registry;
});

final providerHealthReportsProvider =
    StreamProvider<Map<String, ProviderStatusReport>>((ref) async* {
  final registry = ref.watch(streamingProviderRegistryProvider);
  yield registry.healthReports;
  yield* registry.healthStream;
});

class ProviderManagementController {
  const ProviderManagementController({
    required this.registry,
    required this.store,
  });

  final StreamingProviderRegistry registry;
  final ProviderPreferencesStore store;

  Future<void> setProviderEnabled(String providerId, bool enabled) async {
    registry.setEnabled(providerId, enabled);
    await store.setEnabled(providerId, enabled);
  }
}

final providerManagementControllerProvider =
    Provider<ProviderManagementController>((ref) {
  return ProviderManagementController(
    registry: ref.watch(streamingProviderRegistryProvider),
    store: ref.watch(providerPreferencesStoreProvider),
  );
});

final videoPlayerBackendProvider =
    Provider.autoDispose<VideoPlayerBackend>((ref) {
  return MediaKitVideoBackend(logger: ref.watch(appLoggerProvider));
});

final playbackCoordinatorProvider =
    Provider.autoDispose<PlaybackCoordinator>((ref) {
  final coordinator = DefaultPlaybackCoordinator(
    providers: ref.watch(sourceProvidersProvider),
    registry: ref.watch(streamingProviderRegistryProvider),
    backend: ref.watch(videoPlayerBackendProvider),
    logger: ref.watch(appLoggerProvider),
  );
  ref.onDispose(coordinator.dispose);
  return coordinator;
});
