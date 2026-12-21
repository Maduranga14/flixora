import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/logging/app_logger.dart';
import '../domain/admin_dashboard_models.dart';
import '../domain/admin_repository.dart';

/// Thin remote transport interface over Supabase RPC, PostgREST, and Edge
/// Functions so [SupabaseAdminRepository] can be unit-tested deterministically.
abstract class AdminRemoteGateway {
  String? get currentUserId;

  Future<dynamic> rpc(String fn, {Map<String, dynamic>? params});

  Future<List<Map<String, dynamic>>> selectTable(
    String table, {
    String? orderBy,
    bool ascending = true,
    Map<String, dynamic>? equals,
    int? limit,
    int? offset,
  });

  Future<Map<String, dynamic>> upsertRow(
    String table,
    Map<String, dynamic> values, {
    String? onConflict,
  });

  Future<void> deleteWhere(String table, Map<String, dynamic> equals);

  Future<void> invokeFunction(
    String functionName, {
    required Map<String, dynamic> body,
  });
}

/// Live Supabase implementation of [AdminRemoteGateway].
class SupabaseAdminGateway implements AdminRemoteGateway {
  SupabaseAdminGateway({required this._client});

  final SupabaseClient _client;

  @override
  String? get currentUserId => _client.auth.currentUser?.id;

  @override
  Future<dynamic> rpc(String fn, {Map<String, dynamic>? params}) {
    return _client.rpc<dynamic>(fn, params: params);
  }

  @override
  Future<List<Map<String, dynamic>>> selectTable(
    String table, {
    String? orderBy,
    bool ascending = true,
    Map<String, dynamic>? equals,
    int? limit,
    int? offset,
  }) async {
    dynamic query = _client.from(table).select();
    if (equals != null) {
      for (final entry in equals.entries) {
        query = query.eq(entry.key, entry.value);
      }
    }
    if (orderBy != null && orderBy.isNotEmpty) {
      query = query.order(orderBy, ascending: ascending);
    }
    if (limit != null && offset != null) {
      query = query.range(offset, offset + limit - 1);
    } else if (limit != null) {
      query = query.limit(limit);
    }
    final rows = await query;
    return List<Map<String, dynamic>>.from(rows as List<dynamic>);
  }

  @override
  Future<Map<String, dynamic>> upsertRow(
    String table,
    Map<String, dynamic> values, {
    String? onConflict,
  }) async {
    final row = await _client
        .from(table)
        .upsert(values, onConflict: onConflict)
        .select()
        .single();
    return Map<String, dynamic>.from(row as Map);
  }

  @override
  Future<void> deleteWhere(String table, Map<String, dynamic> equals) async {
    dynamic query = _client.from(table).delete();
    for (final entry in equals.entries) {
      query = query.eq(entry.key, entry.value);
    }
    await query;
  }

  @override
  Future<void> invokeFunction(
    String functionName, {
    required Map<String, dynamic> body,
  }) async {
    final response = await _client.functions.invoke(functionName, body: body);
    if (response.status >= 400) {
      throw FunctionException(
        status: response.status,
        details: response.data,
        reasonPhrase: 'Edge function returned status ${response.status}',
      );
    }
  }
}

/// Supabase-backed [AdminRepository] enforcing strict input validation,
/// sanitized error mapping, and zero secret retention.
class SupabaseAdminRepository implements AdminRepository {
  SupabaseAdminRepository({
    required this._gateway,
    required this._logger,
  });

  final AdminRemoteGateway _gateway;
  final AppLogger _logger;

  static final RegExp _providerIdRegex = RegExp(r'^[a-z0-9][a-z0-9_-]{0,63}$');

  @override
  Future<AdminDashboardStats> fetchDashboardStats() async {
    return _guard('fetchDashboardStats', () async {
      final raw = await _gateway.rpc('admin_get_dashboard_stats');
      if (raw is! Map) {
        throw const AdminFailure(
          AdminFailureCode.server,
          'Unexpected response from dashboard statistics.',
        );
      }
      return AdminDashboardStats.fromJson(
        Map<String, dynamic>.from(raw),
      );
    });
  }

  @override
  Future<List<AdminUserSummary>> listUsers({
    int limit = 50,
    int offset = 0,
    String? search,
  }) async {
    return _guard('listUsers', () async {
      final trimmedSearch = search?.trim();
      final raw = await _gateway.rpc(
        'admin_list_users',
        params: <String, dynamic>{
          'p_limit': limit.clamp(1, 100),
          'p_offset': offset < 0 ? 0 : offset,
          'p_search':
              (trimmedSearch == null || trimmedSearch.isEmpty)
                  ? null
                  : trimmedSearch,
        },
      );
      if (raw is! List) {
        throw const AdminFailure(
          AdminFailureCode.server,
          'Unexpected response from user directory.',
        );
      }
      return raw
          .whereType<Map>()
          .map((row) => AdminUserSummary.fromJson(Map<String, dynamic>.from(row)))
          .toList(growable: false);
    });
  }

  @override
  Future<void> setUserRole({
    required String targetUserId,
    required String role,
  }) async {
    final normalizedId = targetUserId.trim();
    final normalizedRole = role.trim().toLowerCase();
    if (normalizedId.isEmpty) {
      throw const AdminFailure(
        AdminFailureCode.validation,
        'A valid target user ID is required.',
      );
    }
    if (normalizedRole != 'user' && normalizedRole != 'admin') {
      throw const AdminFailure(
        AdminFailureCode.validation,
        'Role must be either "user" or "admin".',
      );
    }

    return _guard('setUserRole', () async {
      await _gateway.rpc(
        'admin_set_user_role',
        params: <String, dynamic>{
          'p_target_user_id': normalizedId,
          'p_role': normalizedRole,
        },
      );
    });
  }

  @override
  Future<List<AdminProviderConfig>> listProviderConfigs() async {
    return _guard('listProviderConfigs', () async {
      final rows = await _gateway.selectTable(
        'provider_configs',
        orderBy: 'priority',
        ascending: true,
      );
      return rows.map(AdminProviderConfig.fromJson).toList(growable: false);
    });
  }

  @override
  Future<AdminProviderConfig> upsertProviderConfig(
    AdminProviderConfig config,
  ) async {
    final id = config.id.trim();
    if (!_providerIdRegex.hasMatch(id)) {
      throw const AdminFailure(
        AdminFailureCode.validation,
        'Provider ID must be 1–64 lowercase letters, digits, "_" or "-".',
      );
    }
    if (config.name.trim().isEmpty) {
      throw const AdminFailure(
        AdminFailureCode.validation,
        'Provider name is required.',
      );
    }

    return _guard('upsertProviderConfig', () async {
      final row = await _gateway.upsertRow(
        'provider_configs',
        config.toUpsertJson(updatedBy: _gateway.currentUserId),
        onConflict: 'id',
      );
      return AdminProviderConfig.fromJson(row);
    });
  }

  @override
  Future<AdminProviderBundleResult> upsertProviderBundle({
    required AdminProviderConfig config,
    required List<AdminPlaybackEndpoint> endpoints,
    bool disableObsoleteEndpoints = true,
  }) async {
    if (config.id.trim().isEmpty || config.name.trim().isEmpty) {
      throw const AdminFailure(
        AdminFailureCode.validation,
        'Provider ID and name are required.',
      );
    }
    if (config.priority < 0 || config.priority > 9999) {
      throw const AdminFailure(
        AdminFailureCode.validation,
        'Provider priority must be between 0 and 9999.',
      );
    }
    for (final ep in endpoints) {
      if (ep.id.trim().isEmpty || ep.providerId.trim() != config.id.trim()) {
        throw const AdminFailure(
          AdminFailureCode.validation,
          'Endpoint ID is required and must match the provider ID.',
        );
      }
      if (ep.contentType != 'movie' &&
          ep.contentType != 'tv' &&
          ep.contentType != 'anime') {
        throw const AdminFailure(
          AdminFailureCode.validation,
          'Content type must be movie, tv, or anime.',
        );
      }
    }

    return _guard('upsertProviderBundle', () async {
      final raw = await _gateway.rpc(
        'admin_upsert_provider_bundle',
        params: <String, dynamic>{
          'p_provider': config.toUpsertJson(updatedBy: _gateway.currentUserId),
          'p_endpoints': endpoints
              .map((e) => e.toUpsertJson())
              .toList(growable: false),
          'p_disable_obsolete_endpoints': disableObsoleteEndpoints,
        },
      );
      if (raw is! Map) {
        throw const AdminFailure(
          AdminFailureCode.server,
          'Unexpected response from admin_upsert_provider_bundle.',
        );
      }
      return AdminProviderBundleResult.fromJson(
        Map<String, dynamic>.from(raw),
      );
    });
  }

  @override
  Future<void> deleteProviderConfig(String providerId) async {
    final id = providerId.trim();
    if (id.isEmpty) {
      throw const AdminFailure(
        AdminFailureCode.validation,
        'Provider ID is required.',
      );
    }
    return _guard('deleteProviderConfig', () async {
      await _gateway.deleteWhere('provider_configs', <String, dynamic>{
        'id': id,
      });
    });
  }

  @override
  Future<List<AdminPlaybackEndpoint>> listPlaybackEndpoints({
    String? providerId,
  }) async {
    return _guard('listPlaybackEndpoints', () async {
      final trimmedProvider = providerId?.trim();
      final rows = await _gateway.selectTable(
        'authorized_playback_endpoints',
        orderBy: 'id',
        ascending: true,
        equals:
            (trimmedProvider != null && trimmedProvider.isNotEmpty)
                ? <String, dynamic>{'provider_id': trimmedProvider}
                : null,
      );
      return rows.map(AdminPlaybackEndpoint.fromJson).toList(growable: false);
    });
  }

  @override
  Future<AdminPlaybackEndpoint> upsertPlaybackEndpoint(
    AdminPlaybackEndpoint endpoint,
  ) async {
    if (endpoint.id.trim().isEmpty || endpoint.providerId.trim().isEmpty) {
      throw const AdminFailure(
        AdminFailureCode.validation,
        'Endpoint ID and provider ID are required.',
      );
    }
    if (endpoint.contentType != 'movie' &&
        endpoint.contentType != 'tv' &&
        endpoint.contentType != 'anime') {
      throw const AdminFailure(
        AdminFailureCode.validation,
        'Content type must be movie, tv, or anime.',
      );
    }
    return _guard('upsertPlaybackEndpoint', () async {
      final row = await _gateway.upsertRow(
        'authorized_playback_endpoints',
        endpoint.toUpsertJson(),
        onConflict: 'id',
      );
      return AdminPlaybackEndpoint.fromJson(row);
    });
  }

  @override
  Future<void> deletePlaybackEndpoint(String endpointId) async {
    final id = endpointId.trim();
    if (id.isEmpty) {
      throw const AdminFailure(
        AdminFailureCode.validation,
        'Endpoint ID is required.',
      );
    }
    return _guard('deletePlaybackEndpoint', () async {
      await _gateway.deleteWhere(
        'authorized_playback_endpoints',
        <String, dynamic>{'id': id},
      );
    });
  }

  @override
  Future<void> upsertProviderSecret({
    required String providerId,
    required Map<String, String> credentials,
  }) async {
    final id = providerId.trim();
    if (!_providerIdRegex.hasMatch(id)) {
      throw const AdminFailure(
        AdminFailureCode.validation,
        'Provider ID must be 1–64 lowercase letters, digits, "_" or "-".',
      );
    }
    final sanitized = <String, String>{};
    for (final entry in credentials.entries) {
      final k = entry.key.trim();
      final v = entry.value.trim();
      if (k.isNotEmpty && v.isNotEmpty) {
        sanitized[k] = v;
      }
    }
    if (sanitized.isEmpty) {
      throw const AdminFailure(
        AdminFailureCode.validation,
        'At least one non-empty credential key/value pair is required.',
      );
    }

    // Never log credential keys or values.
    return _guard('upsertProviderSecret', () async {
      await _gateway.invokeFunction(
        'admin-provider-secret',
        body: <String, dynamic>{
          'provider_id': id,
          'action': 'upsert',
          'credentials': sanitized,
        },
      );
    });
  }

  @override
  Future<void> deleteProviderSecret(String providerId) async {
    final id = providerId.trim();
    if (!_providerIdRegex.hasMatch(id)) {
      throw const AdminFailure(
        AdminFailureCode.validation,
        'Provider ID must be 1–64 lowercase letters, digits, "_" or "-".',
      );
    }
    return _guard('deleteProviderSecret', () async {
      await _gateway.invokeFunction(
        'admin-provider-secret',
        body: <String, dynamic>{
          'provider_id': id,
          'action': 'delete',
        },
      );
    });
  }

  @override
  Future<List<AppSettingEntry>> listAppSettings() async {
    return _guard('listAppSettings', () async {
      final rows = await _gateway.selectTable(
        'app_settings',
        orderBy: 'key',
        ascending: true,
      );
      return rows.map(AppSettingEntry.fromJson).toList(growable: false);
    });
  }

  @override
  Future<AppSettingEntry> upsertAppSetting(AppSettingEntry setting) async {
    if (setting.key.trim().isEmpty) {
      throw const AdminFailure(
        AdminFailureCode.validation,
        'Setting key is required.',
      );
    }
    return _guard('upsertAppSetting', () async {
      final row = await _gateway.upsertRow(
        'app_settings',
        setting.toUpsertJson(updatedBy: _gateway.currentUserId),
        onConflict: 'key',
      );
      return AppSettingEntry.fromJson(row);
    });
  }

  @override
  Future<void> deleteAppSetting(String key) async {
    final trimmed = key.trim();
    if (trimmed.isEmpty) {
      throw const AdminFailure(
        AdminFailureCode.validation,
        'Setting key is required.',
      );
    }
    return _guard('deleteAppSetting', () async {
      await _gateway.deleteWhere('app_settings', <String, dynamic>{
        'key': trimmed,
      });
    });
  }

  @override
  Future<List<AuditLogEntry>> listAuditLogs({
    int limit = 100,
    int offset = 0,
  }) async {
    return _guard('listAuditLogs', () async {
      final rows = await _gateway.selectTable(
        'audit_logs',
        orderBy: 'created_at',
        ascending: false,
        limit: limit.clamp(1, 200),
        offset: offset < 0 ? 0 : offset,
      );
      return rows.map(AuditLogEntry.fromJson).toList(growable: false);
    });
  }

  Future<T> _guard<T>(String operation, Future<T> Function() action) async {
    try {
      return await action();
    } on AdminFailure {
      rethrow;
    } on PostgrestException catch (e, st) {
      _logger.warning('Admin', '$operation failed (code=${e.code})', e, st);
      throw _mapPostgrestFailure(e);
    } on FunctionException catch (e, st) {
      _logger.warning('Admin', '$operation edge call failed (${e.status})', e, st);
      throw _mapFunctionFailure(e);
    } on AuthException catch (e, st) {
      _logger.warning('Admin', '$operation auth failed', e, st);
      throw const AdminFailure(
        AdminFailureCode.unauthenticated,
        'Your session has expired. Please sign in again.',
      );
    } catch (e, st) {
      _logger.warning('Admin', '$operation failed unexpectedly', e, st);
      throw const AdminFailure(
        AdminFailureCode.unknown,
        'Unable to complete the admin request. Please try again.',
      );
    }
  }

  AdminFailure _mapPostgrestFailure(PostgrestException e) {
    final code = e.code?.trim();
    final msg = e.message.toLowerCase();

    if (msg.contains('self_demotion_forbidden')) {
      return const AdminFailure(
        AdminFailureCode.selfDemotionForbidden,
        'Administrators cannot demote their own account.',
      );
    }
    if (msg.contains('last_admin_protected')) {
      return const AdminFailure(
        AdminFailureCode.lastAdminProtected,
        'Cannot remove the last remaining administrator.',
      );
    }
    if (code == '42501') {
      return const AdminFailure(
        AdminFailureCode.forbidden,
        'Administrator privileges are required for this action.',
      );
    }
    if (code == 'P0002') {
      return const AdminFailure(
        AdminFailureCode.notFound,
        'The requested record could not be found.',
      );
    }
    if (code == '22023' || code == '23514' || code == '23505' || code == '23503') {
      return const AdminFailure(
        AdminFailureCode.validation,
        'The submitted values failed server-side validation.',
      );
    }
    return const AdminFailure(
      AdminFailureCode.server,
      'Unable to complete the server operation.',
    );
  }

  AdminFailure _mapFunctionFailure(FunctionException e) {
    switch (e.status) {
      case 401:
        return const AdminFailure(
          AdminFailureCode.unauthenticated,
          'Your session has expired. Please sign in again.',
        );
      case 403:
        return const AdminFailure(
          AdminFailureCode.forbidden,
          'Administrator privileges are required for this action.',
        );
      case 404:
        return const AdminFailure(
          AdminFailureCode.notFound,
          'The target provider configuration was not found.',
        );
      case 400:
      case 413:
        return const AdminFailure(
          AdminFailureCode.validation,
          'Invalid secret management request.',
        );
      default:
        return const AdminFailure(
          AdminFailureCode.server,
          'Unable to update provider credentials.',
        );
    }
  }
}
