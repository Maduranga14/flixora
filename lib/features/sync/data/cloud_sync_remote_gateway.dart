/// Typed remote error thrown by [CloudSyncRemoteGateway] implementations so
/// [SupabaseCloudSyncAdapter] can apply retry, backoff, and permanent-failure rules
/// without depending on Supabase SDK exception classes.
class CloudSyncRemoteException implements Exception {
  const CloudSyncRemoteException({
    required this.message,
    this.statusCode,
    this.code,
    this.retryAfter,
    this.isTransient = false,
    this.isAuthExpired = false,
    this.isPermanent = false,
  });

  final String message;
  final int? statusCode;
  final String? code;
  final Duration? retryAfter;
  final bool isTransient;
  final bool isAuthExpired;
  final bool isPermanent;

  @override
  String toString() =>
      'CloudSyncRemoteException(status=$statusCode, code=$code, message=$message)';
}

/// Abstract remote persistence gateway for cloud synchronization.
abstract interface class CloudSyncRemoteGateway {
  Future<Map<String, dynamic>> upsertWatchlistRow(Map<String, dynamic> row);
  Future<List<Map<String, dynamic>>> fetchWatchlistRows(String userId);

  Future<Map<String, dynamic>> upsertFavouriteRow(Map<String, dynamic> row);
  Future<List<Map<String, dynamic>>> fetchFavouriteRows(String userId);

  Future<Map<String, dynamic>> upsertWatchProgressRpc(
    Map<String, dynamic> params,
  );
  Future<List<Map<String, dynamic>>> fetchWatchProgressRows(String userId);

  Future<void> upsertWatchHistoryEventRow(Map<String, dynamic> row);
  Future<List<Map<String, dynamic>>> fetchWatchHistoryEventRows(String userId);

  Future<void> upsertUserPreferencesRow(Map<String, dynamic> row);
  Future<Map<String, dynamic>?> fetchUserPreferencesRow(String userId);
}
