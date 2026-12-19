import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../data/embed_feed_client.dart';
import '../../data/embed_provider_store.dart';
import '../../domain/embed_provider.dart';
import '../../domain/embed_provider_registry.dart';
import '../../domain/embed_url_builder.dart';

final embedUrlBuilderProvider = Provider<EmbedUrlBuilder>((ref) {
  return const EmbedUrlBuilder();
});

final embedFeedClientProvider = Provider<EmbedFeedClient>((ref) {
  return EmbedFeedClient(
    dio: ref.watch(dioProvider),
    logger: ref.watch(appLoggerProvider),
  );
});

final embedProviderStoreProvider = Provider<EmbedProviderStore>((ref) {
  return EmbedProviderStore(
    database: ref.watch(appDatabaseProvider),
    logger: ref.watch(appLoggerProvider),
  );
});

class EmbedProvidersNotifier extends Notifier<List<EmbedProvider>> {
  final EmbedProviderRegistry _registry = EmbedProviderRegistry(
    kDefaultDemoEmbedProviders,
  );

  @override
  List<EmbedProvider> build() {
    unawaited(_restore());
    return _registry.allProviders;
  }

  Future<void> _restore() async {
    final store = ref.read(embedProviderStoreProvider);
    final loaded = await store.loadProviders();
    _registry.replaceAll(loaded);
    state = _registry.allProviders;
  }

  Future<void> addOrUpdate(EmbedProvider provider) async {
    _registry.addOrUpdate(provider);
    state = _registry.allProviders;
    await ref.read(embedProviderStoreProvider).saveProviders(state);
  }

  Future<void> remove(String id) async {
    if (_registry.remove(id)) {
      state = _registry.allProviders;
      await ref.read(embedProviderStoreProvider).saveProviders(state);
    }
  }

  Future<void> setEnabled(String id, bool enabled) async {
    _registry.setEnabled(id, enabled);
    state = _registry.allProviders;
    await ref.read(embedProviderStoreProvider).saveProviders(state);
  }
}

final embedProvidersProvider =
    NotifierProvider<EmbedProvidersNotifier, List<EmbedProvider>>(
      EmbedProvidersNotifier.new,
    );
