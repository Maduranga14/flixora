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

class _FakeAdminSecretsRepository implements AdminRepository {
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

  final List<AuditLogEntry> audits = <AuditLogEntry>[
    AuditLogEntry(
      id: 'log-1',
      action: 'UPSERT_SECRET',
      targetTable: 'provider_secrets',
      targetId: 'vidsrc_pro',
      metadata: const <String, dynamic>{
        'keys': <String>['api_key'],
      },
      createdAt: DateTime.utc(2026, 12, 21),
    ),
  ];

  int upsertSecretCalls = 0;
  int deleteSecretCalls = 0;
  String? lastUpsertProviderId;
  Map<String, String>? lastUpsertCredentials;
  Object? nextSecretError;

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
  }) async {
    upsertSecretCalls++;
    lastUpsertProviderId = providerId;
    lastUpsertCredentials = Map<String, String>.of(credentials);
    if (nextSecretError != null) throw nextSecretError!;
    audits.insert(
      0,
      AuditLogEntry(
        id: 'log-${audits.length + 1}',
        action: 'UPSERT_SECRET',
        targetTable: 'provider_secrets',
        targetId: providerId,
        metadata: <String, dynamic>{'keys': credentials.keys.toList()},
        createdAt: DateTime.now().toUtc(),
      ),
    );
  }

  @override
  Future<void> deleteProviderSecret(String providerId) async {
    deleteSecretCalls++;
    if (nextSecretError != null) throw nextSecretError!;
    audits.insert(
      0,
      AuditLogEntry(
        id: 'log-${audits.length + 1}',
        action: 'DELETE_SECRET',
        targetTable: 'provider_secrets',
        targetId: providerId,
        metadata: const <String, dynamic>{},
        createdAt: DateTime.now().toUtc(),
      ),
    );
  }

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
  }) async => List<AuditLogEntry>.of(audits);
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

  Future<void> openSecretsSection(
    WidgetTester tester,
    _FakeAdminSecretsRepository repo, {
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

    await tester.ensureVisible(find.text('Secrets'));
    await tester.tap(find.text('Secrets'));
    await tester.pumpAndSettle();
  }

  testWidgets('selects provider, toggles secret visibility, saves and clears secret without exposing value', (
    tester,
  ) async {
    final repo = _FakeAdminSecretsRepository();
    await openSecretsSection(tester, repo);

    // vidsrc_pro has UPSERT_SECRET audit entry
    expect(find.text('Configured (write-only)'), findsOneWidget);
    expect(find.text('Configured keys: api_key'), findsOneWidget);

    // Switch provider to superembed (no audit entry)
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SuperEmbed (superembed)').last);
    await tester.pumpAndSettle();
    expect(find.text('Status unknown (write-only)'), findsOneWidget);

    // Secret field starts obscured; toggle show/hide
    final secretField = find.widgetWithText(TextFormField, 'Secret Value');
    expect(
      tester
          .widget<TextField>(
            find.descendant(
              of: secretField,
              matching: find.byType(TextField),
            ),
          )
          .obscureText,
      isTrue,
    );
    await tester.tap(find.byTooltip('Show secret'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(
            find.descendant(
              of: secretField,
              matching: find.byType(TextField),
            ),
          )
          .obscureText,
      isFalse,
    );

    // Enter secret and save
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Secret Key / Name'),
      'bearer_token',
    );
    await tester.enterText(secretField, 'ultra-secret-value-999');
    await tester.tap(find.text('Save Secret'));
    await tester.pumpAndSettle();

    expect(repo.upsertSecretCalls, 1);
    expect(repo.lastUpsertProviderId, 'superembed');
    expect(repo.lastUpsertCredentials, const <String, String>{
      'bearer_token': 'ultra-secret-value-999',
    });
    expect(find.text('Provider credentials updated.'), findsOneWidget);
    // Secret value cleared from input and never displayed anywhere in UI
    expect(find.text('ultra-secret-value-999'), findsNothing);
    expect(find.text('Configured (write-only)'), findsOneWidget);
    expect(find.text('Configured keys: bearer_token'), findsOneWidget);
  });

  testWidgets('deletes secret only after confirmation and handles permission denied without false success', (
    tester,
  ) async {
    final repo = _FakeAdminSecretsRepository();
    await openSecretsSection(tester, repo, size: const Size(420, 800));

    // Cancel delete
    await tester.drag(find.byType(ListView), const Offset(0, -150));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete Credentials'));
    await tester.pumpAndSettle();
    expect(find.text('Delete Provider Credentials?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(repo.deleteSecretCalls, 0);

    // Confirm delete
    await tester.tap(find.text('Delete Credentials'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(repo.deleteSecretCalls, 1);
    expect(find.text('Not configured'), findsOneWidget);

    // Permission denied on save -> no false success message
    repo.nextSecretError = const AdminFailure(
      AdminFailureCode.forbidden,
      'Administrator privileges are required for this action.',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Secret Value'),
      'secret-should-not-leak',
    );
    await tester.tap(find.text('Save Secret'));
    await tester.pumpAndSettle();

    expect(
      find.text('Administrator privileges are required for this action.'),
      findsWidgets,
    );
    expect(find.text('Provider credentials updated.'), findsNothing);
    expect(find.text('secret-should-not-leak'), findsNothing);
  });
}
