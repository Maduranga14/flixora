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

class _FakeAdminProvidersRepository implements AdminRepository {
  final List<AdminProviderConfig> providers = <AdminProviderConfig>[
    const AdminProviderConfig(
      id: 'vidsrc_pro',
      name: 'VidSrc Pro',
      description: 'Primary embed source',
      enabled: true,
      supportedTypes: <String>['movie', 'tv'],
      supportedFormats: <String>['embed'],
      publicSettings: <String, dynamic>{'region': 'global'},
      priority: 10,
    ),
  ];

  int upsertCalls = 0;
  Object? nextListError;
  Object? nextUpsertError;
  Completer<List<AdminProviderConfig>>? pendingList;

  @override
  Future<AdminDashboardStats> fetchDashboardStats() async =>
      AdminDashboardStats(totalProviders: providers.length);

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
  Future<List<AdminProviderConfig>> listProviderConfigs() async {
    if (pendingList != null) return pendingList!.future;
    if (nextListError != null) throw nextListError!;
    return List<AdminProviderConfig>.of(providers)
      ..sort((a, b) => a.priority.compareTo(b.priority));
  }

  @override
  Future<AdminProviderConfig> upsertProviderConfig(
    AdminProviderConfig config,
  ) async {
    upsertCalls++;
    if (nextUpsertError != null) throw nextUpsertError!;
    final idx = providers.indexWhere((p) => p.id == config.id);
    if (idx >= 0) {
      providers[idx] = config;
    } else {
      providers.add(config);
    }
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

  Future<void> openProvidersSection(
    WidgetTester tester,
    _FakeAdminProvidersRepository repo, {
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

    await tester.ensureVisible(find.text('Providers'));
    await tester.tap(find.text('Providers'));
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
    }
  }

  testWidgets('renders provider list, empty state, loading and error retry', (
    tester,
  ) async {
    final repo = _FakeAdminProvidersRepository();
    repo.pendingList = Completer<List<AdminProviderConfig>>();
    await openProvidersSection(tester, repo, settle: false);

    expect(find.text('Loading providers...'), findsOneWidget);

    repo.pendingList!.completeError(
      const AdminFailure(AdminFailureCode.server, 'Provider load failed.'),
    );
    repo.pendingList = null;
    await tester.pumpAndSettle();
    expect(find.text('Provider load failed.'), findsOneWidget);

    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(find.text('VidSrc Pro'), findsOneWidget);
    expect(find.text('(vidsrc_pro)'), findsOneWidget);
    expect(find.text('Priority: 10'), findsOneWidget);
    expect(find.text('Enabled'), findsOneWidget);
    // Ensure postponed Test Provider action is NOT exposed
    expect(find.text('Test Provider'), findsNothing);

    // Empty state
    repo.providers.clear();
    await tester.tap(find.byTooltip('Refresh providers'));
    await tester.pumpAndSettle();
    expect(find.text('No embed providers configured yet.'), findsOneWidget);
  });

  testWidgets('validates required fields and duplicate IDs, and creates provider', (
    tester,
  ) async {
    final repo = _FakeAdminProvidersRepository();
    await openProvidersSection(tester, repo);

    await tester.tap(find.text('Add Provider'));
    await tester.pumpAndSettle();

    // Required validation
    await tester.tap(find.text('Create Provider'));
    await tester.pumpAndSettle();
    expect(find.text('Provider ID is required.'), findsOneWidget);
    expect(find.text('Provider name is required.'), findsOneWidget);

    // Duplicate ID validation
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Provider ID'),
      'vidsrc_pro',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Provider Name'),
      'Duplicate',
    );
    await tester.tap(find.text('Create Provider'));
    await tester.pumpAndSettle();
    expect(
      find.text('A provider with this ID already exists.'),
      findsOneWidget,
    );
    expect(repo.upsertCalls, 0);

    // Valid creation
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Provider ID'),
      'superembed',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Provider Name'),
      'SuperEmbed',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Priority'),
      '5',
    );
    await tester.tap(find.text('Create Provider'));
    await tester.pumpAndSettle();

    expect(repo.upsertCalls, 1);
    expect(find.text('SuperEmbed'), findsOneWidget);
    expect(find.text('Priority: 5'), findsOneWidget);
  });

  testWidgets('edits provider preserving publicSettings and toggles enabled with confirmation', (
    tester,
  ) async {
    final repo = _FakeAdminProvidersRepository();
    await openProvidersSection(tester, repo, size: const Size(420, 800));

    // Edit priority & name
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Provider Name'),
      'VidSrc Pro HD',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Priority'),
      '25',
    );
    await tester.tap(find.text('Save Changes'));
    await tester.pumpAndSettle();

    expect(find.text('VidSrc Pro HD'), findsOneWidget);
    expect(find.text('Priority: 25'), findsOneWidget);
    expect(repo.providers.single.publicSettings['region'], 'global');

    // Disable with confirmation
    await tester.tap(find.text('Disable'));
    await tester.pumpAndSettle();
    expect(find.text('Disable Provider?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Disable'));
    await tester.pumpAndSettle();
    expect(find.text('Disabled'), findsOneWidget);

    // Permission denied on re-enable -> no false UI success
    repo.nextUpsertError = const AdminFailure(
      AdminFailureCode.forbidden,
      'Administrator privileges are required for this action.',
    );
    await tester.tap(find.text('Enable'));
    await tester.pumpAndSettle();
    expect(
      find.text('Administrator privileges are required for this action.'),
      findsWidgets,
    );
    expect(find.text('Disabled'), findsOneWidget);
  });
}
