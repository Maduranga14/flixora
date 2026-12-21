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

class _FakeAdminEndpointsRepository implements AdminRepository {
  final List<AdminProviderConfig> providers = <AdminProviderConfig>[
    const AdminProviderConfig(
      id: 'vidsrc_pro',
      name: 'VidSrc Pro',
      enabled: true,
      priority: 10,
    ),
    const AdminProviderConfig(
      id: 'superembed',
      name: 'SuperEmbed',
      enabled: true,
      priority: 20,
    ),
  ];

  final List<AdminPlaybackEndpoint> endpoints = <AdminPlaybackEndpoint>[
    const AdminPlaybackEndpoint(
      id: 'vidsrc_movie_v1',
      providerId: 'vidsrc_pro',
      contentType: 'movie',
      apiBaseUrl: 'https://vidsrc.example/api',
      embedUrlTemplate: 'https://vidsrc.example/embed/{tmdb_id}',
      feedEndpoints: <String, dynamic>{'trending': '/trending'},
      licensePolicy: 'explicit',
      enabled: true,
    ),
  ];

  int upsertCalls = 0;
  Object? nextUpsertError;
  Completer<List<AdminPlaybackEndpoint>>? pendingList;

  @override
  Future<AdminDashboardStats> fetchDashboardStats() async =>
      AdminDashboardStats(totalEndpoints: endpoints.length);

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
      List<AdminProviderConfig>.of(providers);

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
  }) async {
    if (pendingList != null) return pendingList!.future;
    return List<AdminPlaybackEndpoint>.of(endpoints);
  }

  @override
  Future<AdminPlaybackEndpoint> upsertPlaybackEndpoint(
    AdminPlaybackEndpoint endpoint,
  ) async {
    upsertCalls++;
    if (nextUpsertError != null) throw nextUpsertError!;
    final idx = endpoints.indexWhere((e) => e.id == endpoint.id);
    if (idx >= 0) {
      endpoints[idx] = endpoint;
    } else {
      endpoints.add(endpoint);
    }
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

  Future<void> openEndpointsSection(
    WidgetTester tester,
    _FakeAdminEndpointsRepository repo, {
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

    await tester.ensureVisible(find.text('Endpoints'));
    await tester.tap(find.text('Endpoints'));
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
    }
  }

  testWidgets('renders endpoint list, loading, error retry, and empty state', (
    tester,
  ) async {
    final repo = _FakeAdminEndpointsRepository();
    repo.pendingList = Completer<List<AdminPlaybackEndpoint>>();
    await openEndpointsSection(tester, repo, settle: false);

    expect(find.text('Loading endpoints...'), findsOneWidget);

    repo.pendingList!.completeError(
      const AdminFailure(AdminFailureCode.server, 'Endpoint load failed.'),
    );
    repo.pendingList = null;
    await tester.pumpAndSettle();
    expect(find.text('Endpoint load failed.'), findsOneWidget);

    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(find.text('vidsrc_movie_v1'), findsOneWidget);
    expect(find.text('Provider: vidsrc_pro'), findsOneWidget);
    expect(find.text('API Base: https://vidsrc.example/api'), findsOneWidget);
    expect(find.text('Enabled'), findsOneWidget);
    expect(find.text('Test Endpoint'), findsNothing);

    repo.endpoints.clear();
    await tester.tap(find.byTooltip('Refresh endpoints'));
    await tester.pumpAndSettle();
    expect(
      find.text('No authorized playback endpoints configured yet.'),
      findsOneWidget,
    );
  });

  testWidgets('validates HTTPS URLs and duplicate IDs, and creates endpoint', (
    tester,
  ) async {
    final repo = _FakeAdminEndpointsRepository();
    await openEndpointsSection(tester, repo);

    await tester.tap(find.text('Add Endpoint'));
    await tester.pumpAndSettle();

    // Duplicate ID + insecure URL validation
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Endpoint ID'),
      'vidsrc_movie_v1',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'API Base URL'),
      'http://127.0.0.1/api',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Embed URL Template'),
      'https://localhost/embed/{tmdb_id}',
    );
    await tester.tap(find.text('Create Endpoint'));
    await tester.pumpAndSettle();

    expect(
      find.text('An endpoint with this ID already exists.'),
      findsOneWidget,
    );
    expect(find.text('API Base URL must use https://.'), findsOneWidget);
    expect(
      find.text('Embed URL Template cannot target internal or private hosts.'),
      findsOneWidget,
    );
    expect(repo.upsertCalls, 0);

    // Valid endpoint creation associated with superembed
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Endpoint ID'),
      'superembed_tv_v1',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'API Base URL'),
      'https://superembed.example/api',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Embed URL Template'),
      'https://superembed.example/tv/{tmdb_id}/{season}/{episode}',
    );
    await tester.tap(find.text('Create Endpoint'));
    await tester.pumpAndSettle();

    expect(repo.upsertCalls, 1);
    expect(find.text('superembed_tv_v1'), findsOneWidget);
  });

  testWidgets('edits endpoint preserving feedEndpoints, toggles enabled with confirmation, and handles 403', (
    tester,
  ) async {
    final repo = _FakeAdminEndpointsRepository();
    await openEndpointsSection(tester, repo, size: const Size(420, 800));

    // Edit API base URL
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'API Base URL'),
      'https://vidsrc.example/v2/api',
    );
    await tester.tap(find.text('Save Changes'));
    await tester.pumpAndSettle();

    expect(find.text('API Base: https://vidsrc.example/v2/api'), findsOneWidget);
    expect(repo.endpoints.single.feedEndpoints['trending'], '/trending');

    // Disable with confirmation
    await tester.tap(find.text('Disable'));
    await tester.pumpAndSettle();
    expect(find.text('Disable Endpoint?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Disable'));
    await tester.pumpAndSettle();
    expect(find.text('Disabled'), findsOneWidget);

    // Permission denied on re-enable -> no false success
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
