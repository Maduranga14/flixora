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
import 'package:flixora/features/dashboard/presentation/pages/user_dashboard_page.dart';
import 'package:flixora/features/dashboard/presentation/providers/admin_dashboard_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeAuthRepository implements AuthRepository {
  _FakeAuthRepository(this._account);

  AuthAccount _account;
  final StreamController<AuthAccount> _controller =
      StreamController<AuthAccount>.broadcast();
  int signOutCalls = 0;

  void emitAccount(AuthAccount account) {
    _account = account;
    _controller.add(account);
  }

  @override
  bool get isCloudAuthAvailable => true;

  @override
  AuthAccount get currentAccount => _account;

  @override
  Stream<AuthAccount> watchAuthState() => _controller.stream;

  @override
  Future<AuthAccount> refreshAccountRole() async => _account;

  @override
  Future<Result<void>> signOut() async {
    signOutCalls++;
    return const Success<void>(null);
  }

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
  Future<void> dispose() async => _controller.close();
}

class _FakeAdminRepository implements AdminRepository {
  Future<AdminDashboardStats> Function()? onFetchStats;

  @override
  Future<AdminDashboardStats> fetchDashboardStats() {
    if (onFetchStats != null) return onFetchStats!();
    return Future<AdminDashboardStats>.value(
      const AdminDashboardStats(
        totalUsers: 42,
        adminCount: 2,
        totalProviders: 3,
        enabledProviders: 2,
        totalEndpoints: 5,
        enabledEndpoints: 4,
        auditLogCount: 19,
      ),
    );
  }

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
  }) async => const <AuditLogEntry>[];
}

void main() {
  late AppDatabase db;
  late AppLogger logger;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    logger = StructuredAppLogger(verbose: false);
  });

  tearDown(() async {
    await db.close();
  });

  const adminAccount = AuthAccount(
    id: 'admin-1',
    email: 'admin@flixora.test',
    displayName: 'Admin',
    role: 'admin',
    isGuest: false,
  );
  const normalAccount = AuthAccount(
    id: 'user-1',
    email: 'user@flixora.test',
    displayName: 'Normal User',
    role: 'user',
    isGuest: false,
  );

  testWidgets('verified admin sees Open Admin Dashboard, normal user and guest do not', (
    tester,
  ) async {
    final adminAuth = _FakeAuthRepository(adminAccount);
    final adminContainer = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        appLoggerProvider.overrideWithValue(logger),
        authRepositoryProvider.overrideWithValue(adminAuth),
      ],
    );
    addTearDown(adminContainer.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: adminContainer,
        child: const MaterialApp(home: UserDashboardPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Open Admin Dashboard'), findsOneWidget);

    // Normal user
    final userAuth = _FakeAuthRepository(normalAccount);
    final userContainer = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        appLoggerProvider.overrideWithValue(logger),
        authRepositoryProvider.overrideWithValue(userAuth),
      ],
    );
    addTearDown(userContainer.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: userContainer,
        child: const MaterialApp(home: UserDashboardPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Open Admin Dashboard'), findsNothing);

    // Guest user
    final guestAuth = _FakeAuthRepository(const AuthAccount.guest());
    final guestContainer = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        appLoggerProvider.overrideWithValue(logger),
        authRepositoryProvider.overrideWithValue(guestAuth),
      ],
    );
    addTearDown(guestContainer.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: guestContainer,
        child: const MaterialApp(home: UserDashboardPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Open Admin Dashboard'), findsNothing);
  });

  testWidgets('admin opens AdminDashboardPage, views overview stats, and returns without signing out', (
    tester,
  ) async {
    final adminAuth = _FakeAuthRepository(adminAccount);
    final adminRepo = _FakeAdminRepository();
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        appLoggerProvider.overrideWithValue(logger),
        authRepositoryProvider.overrideWithValue(adminAuth),
        adminRepositoryProvider.overrideWithValue(adminRepo),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: UserDashboardPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open Admin Dashboard'));
    await tester.pumpAndSettle();

    expect(find.text('Flixora Admin'), findsOneWidget);
    expect(find.text('Platform Overview'), findsOneWidget);
    expect(find.text('42'), findsOneWidget);
    expect(find.text('Total Users'), findsOneWidget);
    expect(find.text('Postponed'), findsOneWidget);

    await tester.tap(find.text('Back to User Dashboard'));
    await tester.pumpAndSettle();

    expect(find.text('Welcome back, Admin'), findsOneWidget);
    expect(adminAuth.signOutCalls, 0);
  });

  testWidgets('non-admin direct navigation to AdminDashboardPage is denied', (
    tester,
  ) async {
    final userAuth = _FakeAuthRepository(normalAccount);
    final adminRepo = _FakeAdminRepository();
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        appLoggerProvider.overrideWithValue(logger),
        authRepositoryProvider.overrideWithValue(userAuth),
        adminRepositoryProvider.overrideWithValue(adminRepo),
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

    expect(find.text('Access Denied'), findsOneWidget);
    expect(find.text('Platform Overview'), findsNothing);
    expect(find.text('42'), findsNothing);
  });

  testWidgets('AdminDashboardPage handles loading and error states and invalidates on role demotion', (
    tester,
  ) async {
    final adminAuth = _FakeAuthRepository(adminAccount);
    final completer = Completer<AdminDashboardStats>();
    var failNext = true;
    final adminRepo = _FakeAdminRepository()
      ..onFetchStats = () {
        if (failNext) {
          return completer.future;
        }
        return Future<AdminDashboardStats>.value(
          const AdminDashboardStats(totalUsers: 7, adminCount: 1),
        );
      };

    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        appLoggerProvider.overrideWithValue(logger),
        authRepositoryProvider.overrideWithValue(adminAuth),
        adminRepositoryProvider.overrideWithValue(adminRepo),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AdminDashboardPage()),
      ),
    );
    await tester.pump();

    expect(find.text('Loading platform statistics...'), findsOneWidget);

    completer.completeError(
      const AdminFailure(AdminFailureCode.server, 'Stats temporarily unavailable.'),
    );
    await tester.pumpAndSettle();

    expect(find.text('Stats temporarily unavailable.'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);

    // Retry succeeds
    failNext = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('7'), findsOneWidget);

    // Role demotion immediately denies access
    adminAuth.emitAccount(normalAccount);
    await tester.pumpAndSettle();
    expect(find.text('Access Denied'), findsOneWidget);
    expect(find.text('Platform Overview'), findsNothing);
  });
}
