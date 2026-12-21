import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../app/providers.dart';
import '../../../discovery/domain/media_item.dart';
import '../../data/default_playback_coordinator.dart';
import '../../data/dynamic/dynamic_embed_source_provider.dart';
import '../../data/dynamic/remote_provider_catalog_repository.dart';
import '../../data/internet_archive/internet_archive_source_provider.dart';
import '../../data/media_kit/media_kit_video_backend.dart';
import '../../data/peertube/peertube_source_provider.dart';
import '../../data/provider_preferences_store.dart';
import '../../domain/authorized_embed_playback_config.dart';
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

final remoteProviderCatalogRepositoryProvider =
    Provider<RemoteProviderCatalogRepository>((ref) {
  final bootstrap = ref.watch(supabaseBootstrapStatusProvider);
  final gateway = bootstrap.initialized
      ? SupabaseRemoteProviderCatalogGateway(Supabase.instance.client)
      : null;
  return RemoteProviderCatalogRepository(
    gateway: gateway,
    cache: DriftProviderCatalogCache(database: ref.watch(appDatabaseProvider)),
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
  final catalogRepo = ref.watch(remoteProviderCatalogRepositoryProvider);
  final dio = ref.watch(dioProvider);
  unawaited(
    catalogRepo
        .registerInto(registry, dio: dio)
        .then((_) => store.restoreInto(registry)),
  );
  ref.onDispose(registry.dispose);
  return registry;
});

/// Triggers a remote provider catalog refresh into [streamingProviderRegistryProvider],
/// falling back to [DriftProviderCatalogCache] if offline.
final providerCatalogSyncProvider = Provider<Future<void> Function()>((ref) {
  return () async {
    final registry = ref.read(streamingProviderRegistryProvider);
    final catalogRepo = ref.read(remoteProviderCatalogRepositoryProvider);
    final dio = ref.read(dioProvider);
    await catalogRepo.registerInto(registry, dio: dio);
    ref.invalidate(authorizedEmbedConfigsProvider);
  };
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

typedef EmbedResolutionQuery = ({
  String externalId,
  MetadataProviderId provider,
  MediaType mediaType,
  String title,
  int? seasonNumber,
  int? episodeNumber,
});

/// Resolves authorized [AuthorizedEmbedPlaybackConfig] options from the
/// unified [streamingProviderRegistryProvider] (Supabase + Drift cache).
///
/// Re-evaluates automatically whenever [providerHealthReportsProvider] emits
/// (including after async catalog registration or enable/disable toggles).
final authorizedEmbedConfigsProvider = FutureProvider.autoDispose
    .family<List<AuthorizedEmbedPlaybackConfig>, EmbedResolutionQuery>(
  (ref, query) async {
    final registry = ref.watch(streamingProviderRegistryProvider);
    ref.watch(providerHealthReportsProvider);

    final item = MediaItem(
      externalId: query.externalId,
      provider: query.provider,
      mediaType: query.mediaType,
      title: query.title,
    );

    final embedProviders = registry
        .activeAdaptersFor(item)
        .whereType<DynamicEmbedSourceProvider>()
        .toList(growable: false);
    if (embedProviders.isEmpty) {
      return const <AuthorizedEmbedPlaybackConfig>[];
    }

    final resolved = <AuthorizedEmbedPlaybackConfig>[];
    for (final provider in embedProviders) {
      final res = await provider.resolveSources(
        item: item,
        seasonNumber: query.seasonNumber,
        episodeNumber: query.episodeNumber,
      );
      res.fold(
        onSuccess: (sources) {
          for (final s in sources) {
            if (!s.isAuthorizedEmbed) continue;
            final cfg = provider.buildPlaybackConfig(
              source: s,
              item: item,
              seasonNumber: query.seasonNumber,
              episodeNumber: query.episodeNumber,
            );
            if (cfg != null) resolved.add(cfg);
          }
        },
        onFailure: (_) {},
      );
    }
    return List<AuthorizedEmbedPlaybackConfig>.unmodifiable(resolved);
  },
);
