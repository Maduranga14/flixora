import 'dart:async';

import 'package:drift/native.dart';
import 'package:flixora/app/providers.dart';
import 'package:flixora/core/database/app_database.dart';
import 'package:flixora/core/errors/result.dart';
import 'package:flixora/core/logging/app_logger.dart';
import 'package:flixora/features/auth/domain/auth_models.dart';
import 'package:flixora/features/auth/domain/auth_repository.dart';
import 'package:flixora/features/auth/presentation/providers/auth_providers.dart';
import 'package:flixora/features/dashboard/domain/admin_dashboard_models.dart';
import 'package:flixora/features/dashboard/domain/admin_repository.dart';
import 'package:flixora/features/dashboard/presentation/pages/admin_dashboard_page.dart';
import 'package:flixora/features/dashboard/presentation/providers/admin_dashboard_providers.dart';
import 'package:flixora/features/dashboard/presentation/widgets/admin_audit_logs_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeAuthRepository implements AuthRepository {
  _FakeAuthRepository(this._account);

  final AuthAccount _account;

  @override
  bool get isCloudAuthAvailable => true;

  @override
  AuthAccount get currentAccount => _account;

  @override
  Stream<AuthAccount> watchAuthState() => const Stream<AuthAccount>.empty();

  @override
  Future<AuthAccount> refreshAccountRole() async => _account;

  @override
  Future<Result<void>> signOut() async => const Success<void>(null);

  @override
  Future<Result<AuthAccount>> signInWithEmail({
    required String email,
    required String password,
  }) async => Success<AuthAccount>(_account);

  @override
  Future<Result<AuthAccount>> signUpWithEmail({
    required String email,
    required String password,
    String? displayName,
  }) async => Success<AuthAccount>(_account);

  @override
  Future<Result<void>> sendPasswordResetEmail({required String email}) async =>
      const Success<void>(null);

  @override
  Future<void> dispose() async {}
}

class _FakeAdminAuditRepository implements AdminRepository {
  final List<AuditLogEntry> logs = <AuditLogEntry>[
    AuditLogEntry(
      id: 'log-1',
      actorId: 'admin-1',
      action: 'UPSERT_SECRET',
      targetTable: 'provider_secrets',
      targetId: 'vidsrc_pro',
      metadata: const <String, dynamic>{
        'keys': <String>['api_key'],
        'nested': <String, dynamic>{'api_token': 'leak-should-redact'},
      },
      createdAt: DateTime.utc(2026, 12, 21, 10, 0),
    ),
    AuditLogEntry(
      id: 'log-2',
      actorId: 'admin-1',
      action: 'UPDATE',
      targetTable: 'provider_configs',
      targetId: 'superembed',
      metadata: const <String, dynamic>{'enabled': false},
      createdAt: DateTime.utc(2026, 12, 21, 9, 30),
    ),
    AuditLogEntry(
      id: 'log-3',
      actorId: null,
      action: 'INSERT',
      targetTable: 'app_settings',
      targetId: 'maintenance_mode',
      metadata: const <String, dynamic>{},
      createdAt: DateTime.utc(2026, 12, 21, 9, 0),
    ),
  ];

  Object? nextError;
  Completer<List<AuditLogEntry>>? pending;

  @override
  Future<AdminDashboardStats> fetchDashboardStats() async =>
      const AdminDashboardStats();

  @override
  Future<List<AdminUserSummary>> listUsers({
    int limit = 50,
    int offset = 0,
    String? search,
  }) async => const <AdminUserSummary>[];

  @override
  Future<void> setUserRole({
    required String targetUserId,
    required String role,
  }) async {}

  @override
  Future<List<AdminProviderConfig>> listProviderConfigs() async =>
      const <AdminProviderConfig>[];

  @override
  Future<AdminProviderConfig> upsertProviderConfig(
    AdminProviderConfig config,
  ) async => config;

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
  }) async => const <AdminPlaybackEndpoint>[];

  @override
  Future<AdminPlaybackEndpoint> upsertPlaybackEndpoint(
    AdminPlaybackEndpoint endpoint,
  ) async => endpoint;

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
  Future<List<AppSettingEntry>> listAppSettings() async =>
      const <AppSettingEntry>[];

  @override
  Future<AppSettingEntry> upsertAppSetting(AppSettingEntry setting) async =>
      setting;

  @override
  Future<void> deleteAppSetting(String key) async {}

  @override
  Future<List<AuditLogEntry>> listAuditLogs({
    int limit = 100,
    int offset = 0,
  }) async {
    if (pending != null) return pending!.future;
    if (nextError != null) throw nextError!;
    if (offset >= logs.length) return const <AuditLogEntry>[];
    final end = (offset + limit) > logs.length ? logs.length : offset + limit;
    return logs.sublist(offset, end);
  }
}

void main() {
  late AppDatabase db;
  late AppLogger logger;

  const adminAccount = AuthAccount(
    id: 'admin-1',
    email: 'admin@flixora.test',
    displayName: 'Primary Admin',
    role: 'admin',
    isGuest: false,
  );

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    logger = StructuredAppLogger(verbose: false);
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> openAuditLogsFromDashboard(
    WidgetTester tester,
    _FakeAdminAuditRepository repo, {
    Size size = const Size(1100, 800),
    bool settle = true,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        appLoggerProvider.overrideWithValue(logger),
        authRepositoryProvider.overrideWithValue(
          _FakeAuthRepository(adminAccount),
        ),
        adminRepositoryProvider.overrideWithValue(repo),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AdminDashboardPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Audit Logs'));
    await tester.tap(find.text('Audit Logs'));
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
    }
  }

  testWidgets('lists read-only audit logs, handles loading/error/empty, and redacts metadata', (
    tester,
  ) async {
    final repo = _FakeAdminAuditRepository();
    repo.pending = Completer<List<AuditLogEntry>>();
    await openAuditLogsFromDashboard(tester, repo, settle: false);

    expect(find.text('Loading audit logs...'), findsOneWidget);

    repo.pending!.completeError(
      const AdminFailure(AdminFailureCode.forbidden, 'Access denied to audit logs.'),
    );
    repo.pending = null;
    await tester.pumpAndSettle();
    expect(find.text('Access denied to audit logs.'), findsOneWidget);

    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(find.text('Read-only'), findsOneWidget);
    expect(find.text('provider_secrets · vidsrc_pro'), findsOneWidget);
    expect(find.text('Edit'), findsNothing);
    expect(find.text('Delete'), findsNothing);

    // Expand metadata and verify recursive redaction
    await tester.tap(find.text('Show Metadata').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('leak-should-redact'), findsNothing);
    expect(find.textContaining('***'), findsOneWidget);

    // Filter by search & clear filters
    await tester.enterText(find.byType(TextField), 'superembed');
    await tester.pumpAndSettle();
    expect(find.text('provider_configs · superembed'), findsOneWidget);
    expect(find.text('provider_secrets · vidsrc_pro'), findsNothing);

    await tester.tap(find.text('Clear Filters'));
    await tester.pumpAndSettle();
    expect(find.text('provider_secrets · vidsrc_pro'), findsOneWidget);

    // Empty state
    repo.logs.clear();
    await tester.tap(find.byTooltip('Refresh audit logs'));
    await tester.pumpAndSettle();
    expect(find.text('No audit log entries found.'), findsOneWidget);
  });

  testWidgets('paginates audit logs and renders cleanly on 420px mobile layout', (
    tester,
  ) async {
    final repo = _FakeAdminAuditRepository();
    tester.view.physicalSize = const Size(420, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        appLoggerProvider.overrideWithValue(logger),
        authRepositoryProvider.overrideWithValue(
          _FakeAuthRepository(adminAccount),
        ),
        adminRepositoryProvider.overrideWithValue(repo),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              padding: EdgeInsets.all(16),
              child: AdminAuditLogsSection(pageSize: 2),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Page 1 (2 loaded)'), findsOneWidget);
    expect(find.text('provider_secrets · vidsrc_pro'), findsOneWidget);
    expect(find.text('app_settings · maintenance_mode'), findsNothing);

    await tester.ensureVisible(find.text('Next'));
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();

    expect(find.text('Page 2 (1 loaded)'), findsOneWidget);
    expect(find.text('app_settings · maintenance_mode'), findsOneWidget);

    await tester.tap(find.text('Previous'));
    await tester.pumpAndSettle();
    expect(find.text('Page 1 (2 loaded)'), findsOneWidget);
  });
}
