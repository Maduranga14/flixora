import 'dart:async';

import '../../../core/errors/app_failure.dart';
import '../../discovery/domain/media_item.dart';
import 'provider_health.dart';
import 'streaming_provider_adapter.dart';

/// Registry managing independent [StreamingProviderAdapter] instances,
/// their runtime configuration, and health/status reporting.
class StreamingProviderRegistry {
  StreamingProviderRegistry({
    DateTime Function()? clock,
  }) : _clock = clock ?? (() => DateTime.now().toUtc());

  final DateTime Function() _clock;
  final Map<String, _RegisteredEntry> _entries = <String, _RegisteredEntry>{};
  final StreamController<Map<String, ProviderStatusReport>> _healthController =
      StreamController<Map<String, ProviderStatusReport>>.broadcast();

  List<StreamingProviderAdapter> get registeredAdapters =>
      _entries.values.map((e) => e.adapter).toList(growable: false);

  List<StreamingProviderConfig> get configs =>
      _entries.values.map((e) => e.config).toList(growable: false);

  Map<String, ProviderStatusReport> get healthReports =>
      Map<String, ProviderStatusReport>.unmodifiable(
        _entries.map((k, v) => MapEntry(k, v.report)),
      );

  Stream<Map<String, ProviderStatusReport>> get healthStream =>
      _healthController.stream;

  void register(StreamingProviderAdapter adapter) {
    final id = adapter.providerConfig.providerId;
    final existing = _entries[id];
    _entries[id] = _RegisteredEntry(
      adapter: adapter,
      config: adapter.providerConfig,
      report: existing?.report.copyWith(enabled: adapter.providerConfig.enabled) ??
          ProviderStatusReport(
            providerId: id,
            providerName: adapter.providerConfig.providerName,
            enabled: adapter.providerConfig.enabled,
          ),
    );
    _emitHealth();
  }

  bool unregister(String providerId) {
    final removed = _entries.remove(providerId) != null;
    if (removed) {
      _emitHealth();
    }
    return removed;
  }

  void setEnabled(String providerId, bool enabled) {
    final entry = _entries[providerId];
    if (entry == null) return;
    entry.config = entry.config.copyWith(enabled: enabled);
    entry.report = entry.report.copyWith(enabled: enabled);
    _emitHealth();
  }

  void updateConfig(StreamingProviderConfig config) {
    final entry = _entries[config.providerId];
    if (entry == null) return;
    entry.config = config;
    entry.report = entry.report.copyWith(enabled: config.enabled);
    _emitHealth();
  }

  StreamingProviderConfig? getConfig(String providerId) =>
      _entries[providerId]?.config;

  /// Returns only enabled adapters whose [supportedMediaTypes] includes
  /// [item.mediaType], ordered by ascending [StreamingProviderConfig.priority].
  List<StreamingProviderAdapter> activeAdaptersFor(MediaItem item) {
    final active = _entries.values
        .where(
          (e) =>
              e.config.enabled &&
              e.config.supportedMediaTypes.contains(item.mediaType),
        )
        .toList();
    active.sort((a, b) => a.config.priority.compareTo(b.config.priority));
    return active.map((e) => e.adapter).toList(growable: false);
  }

  void recordSuccess(
    String providerId, {
    required int sourceCount,
    Duration? latency,
  }) {
    final entry = _entries[providerId];
    if (entry == null) return;
    entry.report = entry.report.copyWith(
      status: ProviderHealthStatus.healthy,
      lastCheckedAt: _clock(),
      lastLatency: latency,
      clearError: true,
      consecutiveFailures: 0,
      sourcesResolvedLastRun: sourceCount,
    );
    _emitHealth();
  }

  void recordFailure(
    String providerId,
    AppFailure failure, {
    Duration? latency,
  }) {
    final entry = _entries[providerId];
    if (entry == null) return;
    final failures = entry.report.consecutiveFailures + 1;
    final status = failures >= 3
        ? ProviderHealthStatus.unavailable
        : ProviderHealthStatus.degraded;
    entry.report = entry.report.copyWith(
      status: status,
      lastCheckedAt: _clock(),
      lastLatency: latency,
      lastError: failure,
      consecutiveFailures: failures,
      sourcesResolvedLastRun: 0,
    );
    _emitHealth();
  }

  void resetHealth(String providerId) {
    final entry = _entries[providerId];
    if (entry == null) return;
    entry.report = ProviderStatusReport(
      providerId: entry.config.providerId,
      providerName: entry.config.providerName,
      enabled: entry.config.enabled,
    );
    _emitHealth();
  }

  void _emitHealth() {
    if (!_healthController.isClosed) {
      _healthController.add(healthReports);
    }
  }

  Future<void> dispose() async {
    await _healthController.close();
  }
}

class _RegisteredEntry {
  _RegisteredEntry({
    required this.adapter,
    required this.config,
    required this.report,
  });

  final StreamingProviderAdapter adapter;
  StreamingProviderConfig config;
  ProviderStatusReport report;
}
