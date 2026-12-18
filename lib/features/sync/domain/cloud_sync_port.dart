/// Optional, replaceable cloud-sync port (e.g. future Supabase adapter).
///
/// Local features must operate without requiring an active implementation.
abstract interface class CloudSyncPort {
  bool get isEnabled;
  Future<void> syncIfAvailable();
}

/// Default no-op implementation for offline/local-only operation.
class NoOpCloudSyncPort implements CloudSyncPort {
  const NoOpCloudSyncPort();

  @override
  bool get isEnabled => false;

  @override
  Future<void> syncIfAvailable() async {}
}
