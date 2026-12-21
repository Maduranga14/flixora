import 'admin_dashboard_models.dart';

/// Contract for server-side Admin Dashboard operations.
///
/// All authorization is enforced server-side via PostgreSQL RLS, `SECURITY DEFINER`
/// RPCs, and Edge Functions. Provider secrets are write-only via Edge Function
/// and are never retrieved, cached, or logged on the client.
abstract class AdminRepository {
  Future<AdminDashboardStats> fetchDashboardStats();

  Future<List<AdminUserSummary>> listUsers({
    int limit = 50,
    int offset = 0,
    String? search,
  });

  Future<void> setUserRole({
    required String targetUserId,
    required String role,
  });

  Future<List<AdminProviderConfig>> listProviderConfigs();

  Future<AdminProviderConfig> upsertProviderConfig(AdminProviderConfig config);

  Future<AdminProviderBundleResult> upsertProviderBundle({
    required AdminProviderConfig config,
    required List<AdminPlaybackEndpoint> endpoints,
    bool disableObsoleteEndpoints = true,
  });

  Future<void> deleteProviderConfig(String providerId);

  Future<List<AdminPlaybackEndpoint>> listPlaybackEndpoints({
    String? providerId,
  });

  Future<AdminPlaybackEndpoint> upsertPlaybackEndpoint(
    AdminPlaybackEndpoint endpoint,
  );

  Future<void> deletePlaybackEndpoint(String endpointId);

  /// Stores or rotates write-only credentials for [providerId] via the
  /// `admin-provider-secret` Edge Function.
  Future<void> upsertProviderSecret({
    required String providerId,
    required Map<String, String> credentials,
  });

  /// Deletes stored credentials for [providerId] via `admin-provider-secret`.
  Future<void> deleteProviderSecret(String providerId);

  Future<List<AppSettingEntry>> listAppSettings();

  Future<AppSettingEntry> upsertAppSetting(AppSettingEntry setting);

  Future<void> deleteAppSetting(String key);

  Future<List<AuditLogEntry>> listAuditLogs({
    int limit = 100,
    int offset = 0,
  });
}
