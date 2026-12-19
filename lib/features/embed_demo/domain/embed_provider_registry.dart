import 'embed_provider.dart';

/// In-memory registry of manually configured [EmbedProvider]s.
class EmbedProviderRegistry {
  EmbedProviderRegistry([List<EmbedProvider>? initial]) {
    if (initial != null) {
      for (final p in initial) {
        _providers[p.id] = p;
      }
    }
  }

  final Map<String, EmbedProvider> _providers = <String, EmbedProvider>{};

  List<EmbedProvider> get allProviders =>
      _providers.values.toList(growable: false);

  List<EmbedProvider> get enabledProviders =>
      _providers.values.where((p) => p.enabled).toList(growable: false);

  List<EmbedProvider> activeFor(EmbedContentType type) => _providers.values
      .where((p) => p.enabled && p.supportedContentTypes.contains(type))
      .toList(growable: false);

  EmbedProvider? byId(String id) => _providers[id];

  void addOrUpdate(EmbedProvider provider) {
    _providers[provider.id] = provider;
  }

  bool remove(String id) => _providers.remove(id) != null;

  void setEnabled(String id, bool enabled) {
    final existing = _providers[id];
    if (existing == null) return;
    _providers[id] = existing.copyWith(enabled: enabled);
  }

  void replaceAll(List<EmbedProvider> providers) {
    _providers
      ..clear()
      ..addEntries(providers.map((p) => MapEntry(p.id, p)));
  }
}
