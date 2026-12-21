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

class _FakeAdminUsersRepository implements AdminRepository {
  final List<AdminUserSummary> users = <AdminUserSummary>[
    AdminUserSummary(
      userId: 'admin-1',
      email: 'admin@flixora.test',
      displayName: 'Primary Admin',
      role: 'admin',
      createdAt: DateTime.utc(2026, 12, 1),
    ),
    AdminUserSummary(
      userId: 'user-2',
      email: 'alice@flixora.test',
      displayName: 'Alice Viewer',
      role: 'user',
      createdAt: DateTime.utc(2026, 12, 10),
    ),
  ];

  int listCalls = 0;
  int setRoleCalls = 0;
  Object? nextListError;
  Object? nextRoleError;

  @override
  Future<AdminDashboardStats> fetchDashboardStats() async =>
      AdminDashboardStats(totalUsers: users.length, adminCount: 1);

  @override
  Future<List<AdminUserSummary>> listUsers({
    int limit = 50,
    int offset = 0,
    String? search,
  }) async {
    listCalls++;
    if (nextListError != null) throw nextListError!;
    final q = search?.trim().toLowerCase() ?? '';
    if (q.isEmpty) return List<AdminUserSummary>.of(users);
    return users
        .where(
          (u) =>
              (u.email?.toLowerCase().contains(q) ?? false) ||
              (u.displayName?.toLowerCase().contains(q) ?? false),
        )
        .toList();
  }

  @override
  Future<void> setUserRole({
    required String targetUserId,
    required String role,
  }) async {
    setRoleCalls++;
    if (nextRoleError != null) throw nextRoleError!;
    final idx = users.indexWhere((u) => u.userId == targetUserId);
    if (idx >= 0) {
      final old = users[idx];
      users[idx] = AdminUserSummary(
        userId: old.userId,
        email: old.email,
        displayName: old.displayName,
        role: role,
        createdAt: old.createdAt,
      );
    }
  }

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

  Future<void> openUsersSection(
    WidgetTester tester,
    _FakeAdminUsersRepository repo, {
    Size size = const Size(1100, 800),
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

    await tester.tap(find.text('Users'));
    await tester.pumpAndSettle();
  }

  testWidgets('renders user list, debounced search, empty results, and error retry', (
    tester,
  ) async {
    final repo = _FakeAdminUsersRepository();
    await openUsersSection(tester, repo);

    expect(find.text('User Management'), findsOneWidget);
    expect(find.text('Primary Admin'), findsOneWidget);
    expect(find.text('Alice Viewer'), findsOneWidget);
    expect(find.text('alice@flixora.test'), findsOneWidget);
    expect(find.text('You'), findsOneWidget);

    // Search by email/name (debounced)
    await tester.enterText(find.byType(TextField), 'alice');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Alice Viewer'), findsOneWidget);
    expect(find.text('Primary Admin'), findsNothing);

    // Empty search results
    await tester.enterText(find.byType(TextField), 'nobody-here');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('No users match "nobody-here".'), findsOneWidget);

    // Search error + retry
    repo.nextListError = const AdminFailure(
      AdminFailureCode.server,
      'Failed to search users.',
    );
    await tester.enterText(find.byType(TextField), 'error-query');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Failed to search users.'), findsOneWidget);

    repo.nextListError = null;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    expect(find.text('Primary Admin'), findsOneWidget);
  });

  testWidgets('requires confirmation and updates role without optimistic falsehoods', (
    tester,
  ) async {
    final repo = _FakeAdminUsersRepository();
    await openUsersSection(tester, repo);

    // Tap Promote to Admin for Alice Viewer; cancel first
    await tester.tap(find.text('Promote to Admin'));
    await tester.pumpAndSettle();
    expect(find.text('Confirm Role Change'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(repo.setRoleCalls, 0);

    // Confirm promotion
    await tester.tap(find.text('Promote to Admin'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Promote to Admin'));
    await tester.pumpAndSettle();

    expect(repo.setRoleCalls, 1);
    expect(find.text('User role updated.'), findsOneWidget);
    // Both users are now admin -> two "Demote to User" buttons
    expect(find.text('Demote to User'), findsNWidgets(2));
  });

  testWidgets('handles self-demotion, last-admin, and permission-denied errors cleanly', (
    tester,
  ) async {
    final repo = _FakeAdminUsersRepository();
    await openUsersSection(tester, repo, size: const Size(420, 800));

    // Self-demotion rejection
    repo.nextRoleError = const AdminFailure(
      AdminFailureCode.selfDemotionForbidden,
      'Administrators cannot demote their own account.',
    );
    await tester.tap(find.text('Demote to User').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Demote to User'));
    await tester.pumpAndSettle();

    expect(
      find.text('Administrators cannot demote their own account.'),
      findsWidgets,
    );
    // Role must still be admin (no false optimistic update)
    expect(find.text('Promote to Admin'), findsOneWidget);

    // Last-admin protection
    repo.nextRoleError = const AdminFailure(
      AdminFailureCode.lastAdminProtected,
      'Cannot remove the last remaining administrator.',
    );
    await tester.tap(find.text('Demote to User').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Demote to User'));
    await tester.pumpAndSettle();
    expect(
      find.text('Cannot remove the last remaining administrator.'),
      findsWidgets,
    );

    // Permission-denied response
    ScaffoldMessenger.of(
      tester.element(find.text('User Management')),
    ).clearSnackBars();
    await tester.pumpAndSettle();
    repo.nextRoleError = const AdminFailure(
      AdminFailureCode.forbidden,
      'Administrator privileges are required for this action.',
    );
    await tester.drag(find.byType(ListView), const Offset(0, -150));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Promote to Admin'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Promote to Admin'));
    await tester.pumpAndSettle();
    expect(
      find.text('Administrator privileges are required for this action.'),
      findsWidgets,
    );
  });
}
