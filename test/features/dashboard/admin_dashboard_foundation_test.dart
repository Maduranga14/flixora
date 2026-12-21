import 'package:flixora/core/logging/app_logger.dart';
import 'package:flixora/features/auth/domain/auth_models.dart';
import 'package:flixora/features/auth/presentation/providers/auth_providers.dart';
import 'package:flixora/features/dashboard/data/supabase_admin_repository.dart';
import 'package:flixora/features/dashboard/domain/admin_dashboard_models.dart';
import 'package:flixora/features/dashboard/domain/admin_repository.dart';
import 'package:flixora/features/dashboard/presentation/providers/admin_dashboard_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _RecordingLogger implements AppLogger {
  final List<String> messages = <String>[];

  @override
  void debug(String tag, String message) => messages.add('[$tag] $message');

  @override
  void info(String tag, String message) => messages.add('[$tag] $message');

  @override
  void warning(String tag, String message, [Object? error, StackTrace? stackTrace]) {
    messages.add('[$tag] $message');
  }

  @override
  void error(String tag, String message, [Object? error, StackTrace? stackTrace]) {
    messages.add('[$tag] $message');
  }
}

class _FakeAdminRemoteGateway implements AdminRemoteGateway {
  @override
  String? currentUserId = 'admin-uuid-1';

  dynamic Function(String fn, Map<String, dynamic>? params)? onRpc;
  List<Map<String, dynamic>> Function(String table)? onSelect;
  Map<String, dynamic> Function(String table, Map<String, dynamic> values)? onUpsert;
  void Function(String table, Map<String, dynamic> equals)? onDelete;
  void Function(String fn, Map<String, dynamic> body)? onInvoke;

  @override
  Future<dynamic> rpc(String fn, {Map<String, dynamic>? params}) async {
    if (onRpc != null) return onRpc!(fn, params);
    return null;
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
    if (onSelect != null) return onSelect!(table);
    return const <Map<String, dynamic>>[];
  }

  @override
  Future<Map<String, dynamic>> upsertRow(
    String table,
    Map<String, dynamic> values, {
    String? onConflict,
  }) async {
    if (onUpsert != null) return onUpsert!(table, values);
    return values;
  }

  @override
  Future<void> deleteWhere(String table, Map<String, dynamic> equals) async {
    onDelete?.call(table, equals);
  }

  @override
  Future<void> invokeFunction(
    String functionName, {
    required Map<String, dynamic> body,
  }) async {
    onInvoke?.call(functionName, body);
  }
}

class _FakeAdminRepository implements AdminRepository {
  int statsCalls = 0;
  int roleCalls = 0;
  Object? nextError;

  @override
  Future<AdminDashboardStats> fetchDashboardStats() async {
    statsCalls++;
    if (nextError != null) throw nextError!;
    return const AdminDashboardStats(
      totalUsers: 12,
      adminCount: 2,
      totalProviders: 3,
      enabledProviders: 2,
      totalEndpoints: 4,
      enabledEndpoints: 3,
      auditLogCount: 25,
    );
  }

  @override
  Future<List<AdminUserSummary>> listUsers({
    int limit = 50,
    int offset = 0,
    String? search,
  }) async {
    if (nextError != null) throw nextError!;
    return const <AdminUserSummary>[
      AdminUserSummary(
        userId: 'u1',
        email: 'user@example.com',
        displayName: 'User One',
        role: 'user',
      ),
    ];
  }

  @override
  Future<void> setUserRole({
    required String targetUserId,
    required String role,
  }) async {
    roleCalls++;
    if (nextError != null) throw nextError!;
  }

  @override
  Future<List<AdminProviderConfig>> listProviderConfigs() async {
    return const <AdminProviderConfig>[];
  }

  @override
  Future<AdminProviderConfig> upsertProviderConfig(
    AdminProviderConfig config,
  ) async {
    return config;
  }

  @override
  Future<AdminProviderBundleResult> upsertProviderBundle({
    required AdminProviderConfig config,
    required List<AdminPlaybackEndpoint> endpoints,
    bool disableObsoleteEndpoints = true,
  }) async =>
      AdminProviderBundleResult(provider: config, endpoints: endpoints);

  @override
  Future<void> deleteProviderConfig(String providerId) async {}

  @override
  Future<List<AdminPlaybackEndpoint>> listPlaybackEndpoints({
    String? providerId,
  }) async {
    return const <AdminPlaybackEndpoint>[];
  }

  @override
  Future<AdminPlaybackEndpoint> upsertPlaybackEndpoint(
    AdminPlaybackEndpoint endpoint,
  ) async {
    return endpoint;
  }

  @override
  Future<void> deletePlaybackEndpoint(String endpointId) async {}

  @override
  Future<void> upsertProviderSecret({
    required String providerId,
    required Map<String, String> credentials,
  }) async {}

  @override
  Future<void> deleteProviderSecret(String providerId) async {}

  @override
  Future<List<AppSettingEntry>> listAppSettings() async {
    return const <AppSettingEntry>[];
  }

  @override
  Future<AppSettingEntry> upsertAppSetting(AppSettingEntry setting) async {
    return setting;
  }

  @override
  Future<void> deleteAppSetting(String key) async {}

  @override
  Future<List<AuditLogEntry>> listAuditLogs({
    int limit = 100,
    int offset = 0,
  }) async {
    return const <AuditLogEntry>[];
  }
}

void main() {
  group('Admin domain models', () {
    test('parses valid payloads and handles null/missing fields safely', () {
      final stats = AdminDashboardStats.fromJson(<String, dynamic>{
        'total_users': 10,
        'admin_count': 1,
        'total_providers': '4',
        'enabled_providers': 3,
      });
      expect(stats.totalUsers, 10);
      expect(stats.totalProviders, 4);
      expect(stats.auditLogCount, 0);

      final user = AdminUserSummary.fromJson(<String, dynamic>{
        'user_id': 'u-1',
        'role': 'ADMIN',
        'email': '  ',
      });
      expect(user.isAdmin, isTrue);
      expect(user.email, isNull);

      expect(
        () => AdminUserSummary.fromJson(<String, dynamic>{'role': 'user'}),
        throwsA(isA<AdminFailure>()),
      );
      expect(
        () => AdminProviderConfig.fromJson(<String, dynamic>{'id': 'p1'}),
        throwsA(isA<AdminFailure>()),
      );
      expect(
        () => AdminPlaybackEndpoint.fromJson(<String, dynamic>{'id': 'ep1'}),
        throwsA(isA<AdminFailure>()),
      );
      expect(
        () => AppSettingEntry.fromJson(<String, dynamic>{'key': ''}),
        throwsA(isA<AdminFailure>()),
      );
      expect(
        () => AuditLogEntry.fromJson(<String, dynamic>{'id': 'a1'}),
        throwsA(isA<AdminFailure>()),
      );
    });
  });

  group('SupabaseAdminRepository', () {
    late _FakeAdminRemoteGateway gateway;
    late _RecordingLogger logger;
    late SupabaseAdminRepository repo;

    setUp(() {
      gateway = _FakeAdminRemoteGateway();
      logger = _RecordingLogger();
      repo = SupabaseAdminRepository(gateway: gateway, logger: logger);
    });

    test('fetches dashboard stats, users, providers, endpoints, settings, and audits', () async {
      gateway.onRpc = (fn, params) {
        if (fn == 'admin_get_dashboard_stats') {
          return <String, dynamic>{
            'total_users': 5,
            'admin_count': 1,
            'total_providers': 2,
            'enabled_providers': 1,
            'total_endpoints': 3,
            'enabled_endpoints': 2,
            'audit_log_count': 9,
          };
        }
        if (fn == 'admin_list_users') {
          return <Map<String, dynamic>>[
            <String, dynamic>{
              'user_id': 'u-1',
              'email': 'a@example.com',
              'role': 'user',
            },
          ];
        }
        return null;
      };

      gateway.onSelect = (table) {
        switch (table) {
          case 'provider_configs':
            return <Map<String, dynamic>>[
              <String, dynamic>{'id': 'vidsrc', 'name': 'VidSrc', 'enabled': true},
            ];
          case 'authorized_playback_endpoints':
            return <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'ep1',
                'provider_id': 'vidsrc',
                'content_type': 'movie',
                'api_base_url': 'https://example.com',
                'embed_url_template': 'https://example.com/e/{tmdb_id}',
                'enabled': true,
              },
            ];
          case 'app_settings':
            return <Map<String, dynamic>>[
              <String, dynamic>{
                'key': 'maintenance_mode',
                'value': <String, dynamic>{'enabled': false},
                'is_public': true,
              },
            ];
          case 'audit_logs':
            return <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'log-1',
                'action': 'INSERT',
                'target_table': 'provider_configs',
                'target_id': 'vidsrc',
              },
            ];
          default:
            return const <Map<String, dynamic>>[];
        }
      };

      final stats = await repo.fetchDashboardStats();
      expect(stats.totalUsers, 5);
      expect(stats.auditLogCount, 9);

      final users = await repo.listUsers(search: 'a@example');
      expect(users.single.userId, 'u-1');

      final providers = await repo.listProviderConfigs();
      expect(providers.single.id, 'vidsrc');

      final endpoints = await repo.listPlaybackEndpoints(providerId: 'vidsrc');
      expect(endpoints.single.contentType, 'movie');

      final settings = await repo.listAppSettings();
      expect(settings.single.key, 'maintenance_mode');

      final logs = await repo.listAuditLogs();
      expect(logs.single.action, 'INSERT');
    });

    test('maps PostgrestException permission, self-demotion, last-admin, and validation errors', () async {
      gateway.onRpc = (_, _) => throw const PostgrestException(
        message: 'self_demotion_forbidden: administrators cannot demote themselves',
        code: '42501',
      );
      await expectLater(
        () => repo.setUserRole(targetUserId: 'u1', role: 'user'),
        throwsA(
          isA<AdminFailure>().having(
            (e) => e.code,
            'code',
            AdminFailureCode.selfDemotionForbidden,
          ),
        ),
      );

      gateway.onRpc = (_, _) => throw const PostgrestException(
        message: 'last_admin_protected: cannot remove the last administrator',
        code: '42501',
      );
      await expectLater(
        () => repo.setUserRole(targetUserId: 'u1', role: 'user'),
        throwsA(
          isA<AdminFailure>().having(
            (e) => e.code,
            'code',
            AdminFailureCode.lastAdminProtected,
          ),
        ),
      );

      gateway.onRpc = (_, _) => throw const PostgrestException(
        message: 'forbidden',
        code: '42501',
      );
      await expectLater(
        () => repo.fetchDashboardStats(),
        throwsA(
          isA<AdminFailure>().having(
            (e) => e.code,
            'code',
            AdminFailureCode.forbidden,
          ),
        ),
      );

      gateway.onUpsert = (_, _) => throw const PostgrestException(
        message: 'check constraint failed',
        code: '23514',
      );
      await expectLater(
        () => repo.upsertPlaybackEndpoint(
          const AdminPlaybackEndpoint(
            id: 'ep1',
            providerId: 'vidsrc',
            contentType: 'movie',
            apiBaseUrl: 'http://insecure.example',
            embedUrlTemplate: 'https://example.com/e/{tmdb_id}',
          ),
        ),
        throwsA(
          isA<AdminFailure>().having(
            (e) => e.code,
            'code',
            AdminFailureCode.validation,
          ),
        ),
      );
    });

    test('validates inputs before remote calls and never logs secret values', () async {
      await expectLater(
        () => repo.setUserRole(targetUserId: 'u1', role: 'superadmin'),
        throwsA(
          isA<AdminFailure>().having(
            (e) => e.code,
            'code',
            AdminFailureCode.validation,
          ),
        ),
      );

      await expectLater(
        () => repo.upsertProviderConfig(
          const AdminProviderConfig(id: 'Bad Id!', name: 'Test'),
        ),
        throwsA(
          isA<AdminFailure>().having(
            (e) => e.code,
            'code',
            AdminFailureCode.validation,
          ),
        ),
      );

      await expectLater(
        () => repo.upsertProviderSecret(
          providerId: 'vidsrc',
          credentials: const <String, String>{'api_key': '   '},
        ),
        throwsA(
          isA<AdminFailure>().having(
            (e) => e.code,
            'code',
            AdminFailureCode.validation,
          ),
        ),
      );

      gateway.onInvoke = (_, _) => throw const FunctionException(status: 403);
      await expectLater(
        () => repo.upsertProviderSecret(
          providerId: 'vidsrc',
          credentials: const <String, String>{'api_key': 'top-secret-123'},
        ),
        throwsA(
          isA<AdminFailure>().having(
            (e) => e.code,
            'code',
            AdminFailureCode.forbidden,
          ),
        ),
      );

      expect(logger.messages.join('\n'), isNot(contains('top-secret-123')));
    });
  });

  group('Admin Riverpod providers', () {
    test('blocks guest and normal-user sessions from reading or mutating admin data', () async {
      final fakeRepo = _FakeAdminRepository();
      final container = ProviderContainer(
        overrides: [
          currentAuthAccountProvider.overrideWithValue(
            const AuthAccount(
              id: 'user-1',
              email: 'user@example.com',
              role: 'user',
              isGuest: false,
            ),
          ),
          adminRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );
      addTearDown(container.dispose);

      final sub = container.listen(adminDashboardStatsProvider, (_, _) {});
      addTearDown(sub.close);

      await expectLater(
        container.read(adminDashboardStatsProvider.future),
        throwsA(
          isA<AdminFailure>().having(
            (e) => e.code,
            'code',
            AdminFailureCode.forbidden,
          ),
        ),
      );
      expect(fakeRepo.statsCalls, 0);

      final ok = await container
          .read(adminMutationControllerProvider.notifier)
          .setUserRole(targetUserId: 'u2', role: 'admin');
      expect(ok, isFalse);
      expect(fakeRepo.roleCalls, 0);
      expect(
        container.read(adminMutationControllerProvider).error?.code,
        AdminFailureCode.forbidden,
      );
    });

    test('allows verified admin to read stats and run mutations with state updates', () async {
      final fakeRepo = _FakeAdminRepository();
      final container = ProviderContainer(
        overrides: [
          currentAuthAccountProvider.overrideWithValue(
            const AuthAccount(
              id: 'admin-1',
              email: 'admin@example.com',
              role: 'admin',
              isGuest: false,
            ),
          ),
          adminRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );
      addTearDown(container.dispose);

      final stats = await container.read(adminDashboardStatsProvider.future);
      expect(stats.totalUsers, 12);
      expect(stats.adminCount, 2);

      final ok = await container
          .read(adminMutationControllerProvider.notifier)
          .setUserRole(targetUserId: 'u2', role: 'admin');
      expect(ok, isTrue);
      expect(fakeRepo.roleCalls, 1);
      expect(
        container.read(adminMutationControllerProvider).successMessage,
        'User role updated.',
      );

      fakeRepo.nextError = const AdminFailure(
        AdminFailureCode.lastAdminProtected,
        'Cannot remove the last remaining administrator.',
      );
      final failed = await container
          .read(adminMutationControllerProvider.notifier)
          .setUserRole(targetUserId: 'u2', role: 'user');
      expect(failed, isFalse);
      expect(
        container.read(adminMutationControllerProvider).error?.code,
        AdminFailureCode.lastAdminProtected,
      );
    });
  });
}
