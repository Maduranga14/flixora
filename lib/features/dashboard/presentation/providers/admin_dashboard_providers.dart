import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../app/providers.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../playback/presentation/providers/playback_providers.dart';
import '../../data/supabase_admin_repository.dart';
import '../../domain/admin_dashboard_models.dart';
import '../../domain/admin_repository.dart';

/// Provides [AdminRepository] only when Supabase is initialized and the active
/// account holds `'admin'` role. Returns `null` for guests and standard users.
final adminRepositoryProvider = Provider<AdminRepository?>((ref) {
  final bootstrap = ref.watch(supabaseBootstrapStatusProvider);
  final isAdmin = ref.watch(isAdminProvider);
  ref.watch(activeAccountIdProvider);
  if (!bootstrap.initialized || !isAdmin) {
    return null;
  }
  return SupabaseAdminRepository(
    gateway: SupabaseAdminGateway(client: Supabase.instance.client),
    logger: ref.watch(appLoggerProvider),
  );
});

AdminRepository _requireAdminRepo(Ref ref) {
  final isAdmin = ref.watch(isAdminProvider);
  if (!isAdmin) {
    throw const AdminFailure(
      AdminFailureCode.forbidden,
      'Administrator privileges are required.',
    );
  }
  final repo = ref.watch(adminRepositoryProvider);
  if (repo == null) {
    throw const AdminFailure(
      AdminFailureCode.unavailable,
      'Admin services are unavailable while offline or unconfigured.',
    );
  }
  return repo;
}

Duration? _adminRetryPolicy(int retryCount, Object error) {
  if (error is AdminFailure) return null;
  return retryCount < 2 ? const Duration(milliseconds: 250) : null;
}

final adminDashboardStatsProvider = FutureProvider<AdminDashboardStats>(
  (ref) async {
    ref.watch(activeAccountIdProvider);
    return _requireAdminRepo(ref).fetchDashboardStats();
  },
  retry: _adminRetryPolicy,
);

final adminUsersProvider =
    FutureProvider.family<List<AdminUserSummary>, String>(
      (ref, search) async {
        ref.watch(activeAccountIdProvider);
        return _requireAdminRepo(ref).listUsers(search: search);
      },
      retry: _adminRetryPolicy,
    );

final adminProviderConfigsProvider =
    FutureProvider<List<AdminProviderConfig>>(
      (ref) async {
        ref.watch(activeAccountIdProvider);
        return _requireAdminRepo(ref).listProviderConfigs();
      },
      retry: _adminRetryPolicy,
    );

final adminPlaybackEndpointsProvider =
    FutureProvider.family<List<AdminPlaybackEndpoint>, String?>(
      (ref, providerId) async {
        ref.watch(activeAccountIdProvider);
        return _requireAdminRepo(ref).listPlaybackEndpoints(
          providerId: providerId,
        );
      },
      retry: _adminRetryPolicy,
    );

final adminAppSettingsProvider = FutureProvider<List<AppSettingEntry>>(
  (ref) async {
    ref.watch(activeAccountIdProvider);
    return _requireAdminRepo(ref).listAppSettings();
  },
  retry: _adminRetryPolicy,
);

final adminAuditLogsProvider = FutureProvider<List<AuditLogEntry>>(
  (ref) async {
    ref.watch(activeAccountIdProvider);
    return _requireAdminRepo(ref).listAuditLogs();
  },
  retry: _adminRetryPolicy,
);

final adminAuditLogsPageProvider =
    FutureProvider.family<List<AuditLogEntry>, ({int limit, int offset})>(
      (ref, page) async {
        ref.watch(activeAccountIdProvider);
        return _requireAdminRepo(ref).listAuditLogs(
          limit: page.limit,
          offset: page.offset,
        );
      },
      retry: _adminRetryPolicy,
    );

class AdminMutationState {
  const AdminMutationState({
    this.isLoading = false,
    this.error,
    this.successMessage,
  });

  final bool isLoading;
  final AdminFailure? error;
  final String? successMessage;
}

class AdminMutationController extends Notifier<AdminMutationState> {
  @override
  AdminMutationState build() {
    ref.watch(activeAccountIdProvider);
    ref.watch(isAdminProvider);
    return const AdminMutationState();
  }

  Future<bool> setUserRole({
    required String targetUserId,
    required String role,
  }) {
    return _run(
      'User role updated.',
      (repo) => repo.setUserRole(targetUserId: targetUserId, role: role),
      onSuccess: () {
        ref.invalidate(adminUsersProvider);
        ref.invalidate(adminDashboardStatsProvider);
        ref.invalidate(adminAuditLogsProvider);
      },
    );
  }

  Future<bool> upsertProviderConfig(AdminProviderConfig config) {
    return _run(
      'Provider configuration saved.',
      (repo) => repo.upsertProviderConfig(config),
      onSuccess: () {
        ref.invalidate(adminProviderConfigsProvider);
        ref.invalidate(adminDashboardStatsProvider);
        ref.invalidate(adminAuditLogsProvider);
        unawaited(ref.read(providerCatalogSyncProvider)());
      },
    );
  }

  Future<bool> upsertProviderBundle({
    required AdminProviderConfig config,
    required List<AdminPlaybackEndpoint> endpoints,
    bool disableObsoleteEndpoints = true,
  }) {
    return _run(
      'Provider configuration and endpoints saved.',
      (repo) => repo.upsertProviderBundle(
        config: config,
        endpoints: endpoints,
        disableObsoleteEndpoints: disableObsoleteEndpoints,
      ),
      onSuccess: () {
        ref.invalidate(adminProviderConfigsProvider);
        ref.invalidate(adminPlaybackEndpointsProvider);
        ref.invalidate(adminDashboardStatsProvider);
        ref.invalidate(adminAuditLogsProvider);
        unawaited(ref.read(providerCatalogSyncProvider)());
      },
    );
  }

  Future<bool> deleteProviderConfig(String providerId) {
    return _run(
      'Provider configuration deleted.',
      (repo) => repo.deleteProviderConfig(providerId),
      onSuccess: () {
        ref.invalidate(adminProviderConfigsProvider);
        ref.invalidate(adminPlaybackEndpointsProvider);
        ref.invalidate(adminDashboardStatsProvider);
        ref.invalidate(adminAuditLogsProvider);
        unawaited(ref.read(providerCatalogSyncProvider)());
      },
    );
  }

  Future<bool> upsertPlaybackEndpoint(AdminPlaybackEndpoint endpoint) {
    return _run(
      'Playback endpoint saved.',
      (repo) => repo.upsertPlaybackEndpoint(endpoint),
      onSuccess: () {
        ref.invalidate(adminPlaybackEndpointsProvider);
        ref.invalidate(adminDashboardStatsProvider);
        ref.invalidate(adminAuditLogsProvider);
        unawaited(ref.read(providerCatalogSyncProvider)());
      },
    );
  }

  Future<bool> deletePlaybackEndpoint(String endpointId) {
    return _run(
      'Playback endpoint deleted.',
      (repo) => repo.deletePlaybackEndpoint(endpointId),
      onSuccess: () {
        ref.invalidate(adminPlaybackEndpointsProvider);
        ref.invalidate(adminDashboardStatsProvider);
        ref.invalidate(adminAuditLogsProvider);
        unawaited(ref.read(providerCatalogSyncProvider)());
      },
    );
  }

  Future<bool> upsertProviderSecret({
    required String providerId,
    required Map<String, String> credentials,
  }) {
    return _run(
      'Provider credentials updated.',
      (repo) => repo.upsertProviderSecret(
        providerId: providerId,
        credentials: credentials,
      ),
      onSuccess: () {
        ref.invalidate(adminAuditLogsProvider);
      },
    );
  }

  Future<bool> deleteProviderSecret(String providerId) {
    return _run(
      'Provider credentials deleted.',
      (repo) => repo.deleteProviderSecret(providerId),
      onSuccess: () {
        ref.invalidate(adminAuditLogsProvider);
      },
    );
  }

  Future<bool> upsertAppSetting(AppSettingEntry setting) {
    return _run(
      'Application setting saved.',
      (repo) => repo.upsertAppSetting(setting),
      onSuccess: () {
        ref.invalidate(adminAppSettingsProvider);
        ref.invalidate(adminAuditLogsProvider);
      },
    );
  }

  Future<bool> deleteAppSetting(String key) {
    return _run(
      'Application setting deleted.',
      (repo) => repo.deleteAppSetting(key),
      onSuccess: () {
        ref.invalidate(adminAppSettingsProvider);
        ref.invalidate(adminAuditLogsProvider);
      },
    );
  }

  void clearStatus() {
    state = const AdminMutationState();
  }

  Future<bool> _run(
    String successMessage,
    Future<void> Function(AdminRepository repo) action, {
    required void Function() onSuccess,
  }) async {
    if (!ref.read(isAdminProvider)) {
      state = const AdminMutationState(
        error: AdminFailure(
          AdminFailureCode.forbidden,
          'Administrator privileges are required.',
        ),
      );
      return false;
    }
    final repo = ref.read(adminRepositoryProvider);
    if (repo == null) {
      state = const AdminMutationState(
        error: AdminFailure(
          AdminFailureCode.unavailable,
          'Admin services are unavailable while offline or unconfigured.',
        ),
      );
      return false;
    }

    state = const AdminMutationState(isLoading: true);
    try {
      await action(repo);
      onSuccess();
      state = AdminMutationState(successMessage: successMessage);
      return true;
    } on AdminFailure catch (e) {
      state = AdminMutationState(error: e);
      return false;
    } catch (_) {
      state = const AdminMutationState(
        error: AdminFailure(
          AdminFailureCode.unknown,
          'Unable to complete the admin request.',
        ),
      );
      return false;
    }
  }
}

final adminMutationControllerProvider =
    NotifierProvider<AdminMutationController, AdminMutationState>(
      AdminMutationController.new,
    );
