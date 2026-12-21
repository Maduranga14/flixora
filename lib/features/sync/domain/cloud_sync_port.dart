/// Result of attempting to flush pending local outbox operations to cloud.
class SyncFlushResult {
  const SyncFlushResult({
    required this.attempted,
    required this.succeeded,
    this.uploadedCount = 0,
    this.errorMessage,
  });

  final bool attempted;
  final bool succeeded;
  final int uploadedCount;
  final String? errorMessage;
}

/// Live synchronization status snapshot for UI telemetry.
class SyncStatusSnapshot {
  const SyncStatusSnapshot({
    this.isSyncing = false,
    this.lastSuccessfulSyncAt,
    this.lastError,
  });

  final bool isSyncing;
  final DateTime? lastSuccessfulSyncAt;
  final String? lastError;

  SyncStatusSnapshot copyWith({
    bool? isSyncing,
    DateTime? lastSuccessfulSyncAt,
    String? lastError,
    bool clearError = false,
  }) {
    return SyncStatusSnapshot(
      isSyncing: isSyncing ?? this.isSyncing,
      lastSuccessfulSyncAt: lastSuccessfulSyncAt ?? this.lastSuccessfulSyncAt,
      lastError: clearError ? null : (lastError ?? this.lastError),
    );
  }
}

/// Optional, replaceable cloud-sync port (Stage 5 Supabase adapter).
///
/// Local features must operate without requiring an active implementation.
abstract interface class CloudSyncPort {
  bool get isEnabled;
  SyncStatusSnapshot get currentSyncStatus;
  Stream<SyncStatusSnapshot> get syncStatusStream;
  Future<void> syncIfAvailable();

  /// Schedules a debounced background sync for the active authenticated account.
  ///
  /// No-op in guest mode or when cloud sync is disabled.
  void scheduleDebouncedSync();

  /// Attempts to upload all pending outbox operations for [accountId].
  ///
  /// When synchronization is unavailable or fails, returns `succeeded: false`
  /// so local data and pending outbox entries are retained.
  Future<SyncFlushResult> flushPendingOperations(String accountId);
}

/// Default no-op implementation when Stage 5 cloud sync is not active.
class NoOpCloudSyncPort implements CloudSyncPort {
  const NoOpCloudSyncPort();

  @override
  bool get isEnabled => false;

  @override
  SyncStatusSnapshot get currentSyncStatus => const SyncStatusSnapshot();

  @override
  Stream<SyncStatusSnapshot> get syncStatusStream => const Stream.empty();

  @override
  Future<void> syncIfAvailable() async {}

  @override
  void scheduleDebouncedSync() {}

  @override
  Future<SyncFlushResult> flushPendingOperations(String accountId) async {
    return const SyncFlushResult(
      attempted: false,
      succeeded: false,
      errorMessage: 'Cloud synchronization is not enabled.',
    );
  }
}
