/// Typed failure codes for Admin Dashboard operations.
enum AdminFailureCode {
  unauthenticated,
  forbidden,
  notFound,
  validation,
  selfDemotionForbidden,
  lastAdminProtected,
  network,
  server,
  unavailable,
  unknown,
}

/// Sanitized, user-facing failure for Admin Dashboard operations.
class AdminFailure implements Exception {
  const AdminFailure(this.code, this.message);

  final AdminFailureCode code;
  final String message;

  @override
  String toString() => 'AdminFailure($code): $message';
}

/// Platform-wide counts returned by `admin_get_dashboard_stats()`.
class AdminDashboardStats {
  const AdminDashboardStats({
    this.totalUsers = 0,
    this.adminCount = 0,
    this.totalProviders = 0,
    this.enabledProviders = 0,
    this.totalEndpoints = 0,
    this.enabledEndpoints = 0,
    this.auditLogCount = 0,
  });

  factory AdminDashboardStats.fromJson(Map<String, dynamic> json) {
    return AdminDashboardStats(
      totalUsers: _asInt(json['total_users']),
      adminCount: _asInt(json['admin_count']),
      totalProviders: _asInt(json['total_providers']),
      enabledProviders: _asInt(json['enabled_providers']),
      totalEndpoints: _asInt(json['total_endpoints']),
      enabledEndpoints: _asInt(json['enabled_endpoints']),
      auditLogCount: _asInt(json['audit_log_count']),
    );
  }

  final int totalUsers;
  final int adminCount;
  final int totalProviders;
  final int enabledProviders;
  final int totalEndpoints;
  final int enabledEndpoints;
  final int auditLogCount;
}

/// User summary row returned by `admin_list_users()`.
class AdminUserSummary {
  const AdminUserSummary({
    required this.userId,
    required this.role,
    this.email,
    this.displayName,
    this.avatarUrl,
    this.createdAt,
    this.lastSignInAt,
  });

  factory AdminUserSummary.fromJson(Map<String, dynamic> json) {
    final userId = json['user_id']?.toString().trim() ?? '';
    if (userId.isEmpty) {
      throw const AdminFailure(
        AdminFailureCode.server,
        'Received user record without user_id.',
      );
    }
    final rawRole = json['role']?.toString().trim().toLowerCase();
    return AdminUserSummary(
      userId: userId,
      email: _nullableString(json['email']),
      displayName: _nullableString(json['display_name']),
      avatarUrl: _nullableString(json['avatar_url']),
      role: rawRole == 'admin' ? 'admin' : 'user',
      createdAt: _nullableDateTime(json['created_at']),
      lastSignInAt: _nullableDateTime(json['last_sign_in_at']),
    );
  }

  final String userId;
  final String? email;
  final String? displayName;
  final String? avatarUrl;
  final String role;
  final DateTime? createdAt;
  final DateTime? lastSignInAt;

  bool get isAdmin => role == 'admin';
}

/// Client-readable provider configuration from `public.provider_configs`.
///
/// Never contains provider secret values.
class AdminProviderConfig {
  const AdminProviderConfig({
    required this.id,
    required this.name,
    this.description = '',
    this.enabled = true,
    this.supportedTypes = const <String>[],
    this.supportedFormats = const <String>[],
    this.publicSettings = const <String, dynamic>{},
    this.priority = 100,
    this.lastHealthStatus = 'unknown',
    this.lastHealthCheckedAt,
    this.lastError,
    this.updatedAt,
    this.updatedBy,
  });

  factory AdminProviderConfig.fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString().trim() ?? '';
    final name = json['name']?.toString().trim() ?? '';
    if (id.isEmpty || name.isEmpty) {
      throw const AdminFailure(
        AdminFailureCode.server,
        'Received invalid provider configuration record.',
      );
    }
    return AdminProviderConfig(
      id: id,
      name: name,
      description: json['description']?.toString() ?? '',
      enabled: json['enabled'] == true,
      supportedTypes: _asStringList(json['supported_types']),
      supportedFormats: _asStringList(json['supported_formats']),
      publicSettings: _asMap(json['public_settings']),
      priority: _asInt(json['priority'], fallback: 100),
      lastHealthStatus:
          _nullableString(json['last_health_status']) ?? 'unknown',
      lastHealthCheckedAt: _nullableDateTime(json['last_health_checked_at']),
      lastError: _nullableString(json['last_error']),
      updatedAt: _nullableDateTime(json['updated_at']),
      updatedBy: _nullableString(json['updated_by']),
    );
  }

  Map<String, dynamic> toUpsertJson({String? updatedBy}) {
    return <String, dynamic>{
      'id': id.trim(),
      'name': name.trim(),
      'description': description,
      'enabled': enabled,
      'supported_types': supportedTypes,
      'supported_formats': supportedFormats,
      'public_settings': publicSettings,
      'priority': priority,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
      if (updatedBy != null && updatedBy.trim().isNotEmpty)
        'updated_by': updatedBy.trim(),
    };
  }

  final String id;
  final String name;
  final String description;
  final bool enabled;
  final List<String> supportedTypes;
  final List<String> supportedFormats;
  final Map<String, dynamic> publicSettings;
  final int priority;
  final String lastHealthStatus;
  final DateTime? lastHealthCheckedAt;
  final String? lastError;
  final DateTime? updatedAt;
  final String? updatedBy;
}

/// Result of an atomic `admin_upsert_provider_bundle` RPC call.
class AdminProviderBundleResult {
  const AdminProviderBundleResult({
    required this.provider,
    required this.endpoints,
  });

  factory AdminProviderBundleResult.fromJson(Map<String, dynamic> json) {
    final rawProvider = _asMap(json['provider']);
    final rawEndpoints = json['endpoints'] is List
        ? (json['endpoints'] as List)
            .whereType<Map>()
            .map(
              (e) => AdminPlaybackEndpoint.fromJson(
                Map<String, dynamic>.from(e),
              ),
            )
            .toList(growable: false)
        : const <AdminPlaybackEndpoint>[];
    return AdminProviderBundleResult(
      provider: AdminProviderConfig.fromJson(rawProvider),
      endpoints: rawEndpoints,
    );
  }

  final AdminProviderConfig provider;
  final List<AdminPlaybackEndpoint> endpoints;
}

/// Authorized playback endpoint from `public.authorized_playback_endpoints`.
class AdminPlaybackEndpoint {
  const AdminPlaybackEndpoint({
    required this.id,
    required this.providerId,
    required this.contentType,
    required this.apiBaseUrl,
    required this.embedUrlTemplate,
    this.feedEndpoints = const <String, dynamic>{},
    this.licensePolicy = 'explicit',
    this.enabled = true,
    this.updatedAt,
  });

  factory AdminPlaybackEndpoint.fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString().trim() ?? '';
    final providerId = json['provider_id']?.toString().trim() ?? '';
    final contentType = json['content_type']?.toString().trim() ?? '';
    final apiBaseUrl = json['api_base_url']?.toString().trim() ?? '';
    final embedUrlTemplate =
        json['embed_url_template']?.toString().trim() ?? '';
    if (id.isEmpty ||
        providerId.isEmpty ||
        contentType.isEmpty ||
        apiBaseUrl.isEmpty ||
        embedUrlTemplate.isEmpty) {
      throw const AdminFailure(
        AdminFailureCode.server,
        'Received incomplete authorized playback endpoint record.',
      );
    }
    return AdminPlaybackEndpoint(
      id: id,
      providerId: providerId,
      contentType: contentType,
      apiBaseUrl: apiBaseUrl,
      embedUrlTemplate: embedUrlTemplate,
      feedEndpoints: _asMap(json['feed_endpoints']),
      licensePolicy: _nullableString(json['license_policy']) ?? 'explicit',
      enabled: json['enabled'] == true,
      updatedAt: _nullableDateTime(json['updated_at']),
    );
  }

  Map<String, dynamic> toUpsertJson() {
    return <String, dynamic>{
      'id': id.trim(),
      'provider_id': providerId.trim(),
      'content_type': contentType.trim(),
      'api_base_url': apiBaseUrl.trim(),
      'embed_url_template': embedUrlTemplate.trim(),
      'feed_endpoints': feedEndpoints,
      'license_policy': licensePolicy.trim(),
      'enabled': enabled,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    };
  }

  final String id;
  final String providerId;
  final String contentType;
  final String apiBaseUrl;
  final String embedUrlTemplate;
  final Map<String, dynamic> feedEndpoints;
  final String licensePolicy;
  final bool enabled;
  final DateTime? updatedAt;
}

/// Global application setting from `public.app_settings`.
class AppSettingEntry {
  const AppSettingEntry({
    required this.key,
    this.value = const <String, dynamic>{},
    this.isPublic = false,
    this.updatedAt,
    this.updatedBy,
  });

  factory AppSettingEntry.fromJson(Map<String, dynamic> json) {
    final key = json['key']?.toString().trim() ?? '';
    if (key.isEmpty) {
      throw const AdminFailure(
        AdminFailureCode.server,
        'Received app_settings record without key.',
      );
    }
    return AppSettingEntry(
      key: key,
      value: _asMap(json['value']),
      isPublic: json['is_public'] == true,
      updatedAt: _nullableDateTime(json['updated_at']),
      updatedBy: _nullableString(json['updated_by']),
    );
  }

  Map<String, dynamic> toUpsertJson({String? updatedBy}) {
    return <String, dynamic>{
      'key': key.trim(),
      'value': value,
      'is_public': isPublic,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
      if (updatedBy != null && updatedBy.trim().isNotEmpty)
        'updated_by': updatedBy.trim(),
    };
  }

  final String key;
  final Map<String, dynamic> value;
  final bool isPublic;
  final DateTime? updatedAt;
  final String? updatedBy;
}

/// Immutable server-side audit event from `public.audit_logs`.
class AuditLogEntry {
  const AuditLogEntry({
    required this.id,
    required this.action,
    required this.targetTable,
    required this.targetId,
    this.actorId,
    this.metadata = const <String, dynamic>{},
    this.createdAt,
  });

  factory AuditLogEntry.fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString().trim() ?? '';
    final action = json['action']?.toString().trim() ?? '';
    final targetTable = json['target_table']?.toString().trim() ?? '';
    final targetId = json['target_id']?.toString().trim() ?? '';
    if (id.isEmpty || action.isEmpty || targetTable.isEmpty) {
      throw const AdminFailure(
        AdminFailureCode.server,
        'Received invalid audit log record.',
      );
    }
    return AuditLogEntry(
      id: id,
      actorId: _nullableString(json['actor_id']),
      action: action,
      targetTable: targetTable,
      targetId: targetId,
      metadata: _asMap(json['metadata']),
      createdAt: _nullableDateTime(json['created_at']),
    );
  }

  final String id;
  final String? actorId;
  final String action;
  final String targetTable;
  final String targetId;
  final Map<String, dynamic> metadata;
  final DateTime? createdAt;
}

int _asInt(dynamic value, {int fallback = 0}) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? fallback;
  return fallback;
}

String? _nullableString(dynamic value) {
  final s = value?.toString().trim();
  if (s == null || s.isEmpty) return null;
  return s;
}

DateTime? _nullableDateTime(dynamic value) {
  if (value == null) return null;
  if (value is DateTime) return value;
  return DateTime.tryParse(value.toString());
}

List<String> _asStringList(dynamic value) {
  if (value is List) {
    return value
        .map((e) => e?.toString().trim() ?? '')
        .where((e) => e.isNotEmpty)
        .toList(growable: false);
  }
  return const <String>[];
}

Map<String, dynamic> _asMap(dynamic value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) {
    return value.map((k, v) => MapEntry(k.toString(), v));
  }
  return const <String, dynamic>{};
}
