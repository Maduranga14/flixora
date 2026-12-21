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

class _FakeAdminSettingsRepository implements AdminRepository {
  final List<AppSettingEntry> settings = <AppSettingEntry>[
    AppSettingEntry(
      key: 'maintenance_mode',
      value: const <String, dynamic>{'enabled': false, 'message': 'OK'},
      isPublic: true,
      updatedAt: DateTime.utc(2026, 12, 21),
    ),
    AppSettingEntry(
      key: 'internal_webhook',
      value: const <String, dynamic>{
        'url': 'https://hooks.example',
        'webhook_secret': 'should-never-display',
      },
      isPublic: false,
      updatedAt: DateTime.utc(2026, 12, 21),
    ),
  ];

  int upsertCalls = 0;
  int deleteCalls = 0;
  Object? nextMutationError;
  Completer<List<AppSettingEntry>>? pendingList;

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
  Future<List<AppSettingEntry>> listAppSettings() async {
    if (pendingList != null) return pendingList!.future;
    return List<AppSettingEntry>.of(settings);
  }

  @override
  Future<AppSettingEntry> upsertAppSetting(AppSettingEntry setting) async {
    upsertCalls++;
    if (nextMutationError != null) throw nextMutationError!;
    final idx = settings.indexWhere((s) => s.key == setting.key);
    if (idx >= 0) {
      settings[idx] = setting;
    } else {
      settings.add(setting);
    }
    return setting;
  }

  @override
  Future<void> deleteAppSetting(String key) async {
    deleteCalls++;
    if (nextMutationError != null) throw nextMutationError!;
    settings.removeWhere((s) => s.key == key);
  }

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

  Future<void> openSettingsSection(
    WidgetTester tester,
    _FakeAdminSettingsRepository repo, {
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

    await tester.ensureVisible(find.text('Settings'));
    await tester.tap(find.text('Settings'));
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
    }
  }

  testWidgets('lists settings, redacts sensitive keys, searches, and handles loading/error/empty', (
    tester,
  ) async {
    final repo = _FakeAdminSettingsRepository();
    repo.pendingList = Completer<List<AppSettingEntry>>();
    await openSettingsSection(tester, repo, settle: false);

    expect(find.text('Loading application settings...'), findsOneWidget);

    repo.pendingList!.completeError(
      const AdminFailure(AdminFailureCode.server, 'Settings load failed.'),
    );
    repo.pendingList = null;
    await tester.pumpAndSettle();
    expect(find.text('Settings load failed.'), findsOneWidget);

    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(find.text('maintenance_mode'), findsOneWidget);
    expect(find.text('Public'), findsOneWidget);
    expect(find.text('internal_webhook'), findsOneWidget);
    expect(find.text('Admin-only'), findsOneWidget);
    // Sensitive key value redacted in preview
    expect(find.textContaining('should-never-display'), findsNothing);
    expect(find.textContaining('***'), findsOneWidget);

    // Search
    await tester.enterText(find.byType(TextField), 'maintenance');
    await tester.pumpAndSettle();
    expect(find.text('maintenance_mode'), findsOneWidget);
    expect(find.text('internal_webhook'), findsNothing);

    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    expect(find.text('internal_webhook'), findsOneWidget);

    // Empty state
    repo.settings.clear();
    await tester.tap(find.byTooltip('Refresh settings'));
    await tester.pumpAndSettle();
    expect(find.text('No application settings configured yet.'), findsOneWidget);
  });

  testWidgets('validates required key, duplicate key, and strict JSON object on create', (
    tester,
  ) async {
    final repo = _FakeAdminSettingsRepository();
    await openSettingsSection(tester, repo);

    await tester.tap(find.text('Add Setting'));
    await tester.pumpAndSettle();

    // Duplicate key + invalid JSON
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Setting Key'),
      'maintenance_mode',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Value (JSON Object)'),
      'not-json',
    );
    await tester.tap(find.text('Create Setting'));
    await tester.pumpAndSettle();

    expect(
      find.text('A setting with this key already exists.'),
      findsOneWidget,
    );
    expect(
      find.text('Value must be a valid JSON object (e.g. {"enabled": true}).'),
      findsOneWidget,
    );
    expect(repo.upsertCalls, 0);

    // Valid creation
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Setting Key'),
      'feature_flags',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Value (JSON Object)'),
      '{"continue_watching": true}',
    );
    await tester.tap(find.text('Create Setting'));
    await tester.pumpAndSettle();

    expect(repo.upsertCalls, 1);
    expect(find.text('feature_flags'), findsOneWidget);
  });

  testWidgets('edits setting, deletes with confirmation, and handles 403 on mobile layout', (
    tester,
  ) async {
    final repo = _FakeAdminSettingsRepository();
    await openSettingsSection(tester, repo, size: const Size(420, 800));

    // Edit first setting
    await tester.tap(find.text('Edit').first);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Value (JSON Object)'),
      '{"enabled": true, "message": "Scheduled"}',
    );
    await tester.tap(find.text('Save Changes'));
    await tester.pumpAndSettle();

    expect(find.text('Application setting saved.'), findsOneWidget);
    expect(repo.settings.first.value['enabled'], isTrue);
    expect(repo.settings.first.isPublic, isTrue);

    // Delete with confirmation
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();
    expect(find.text('Delete Setting?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(repo.deleteCalls, 1);
    expect(find.text('internal_webhook'), findsNothing);

    // Permission denied -> no false success
    repo.nextMutationError = const AdminFailure(
      AdminFailureCode.forbidden,
      'Administrator privileges are required for this action.',
    );
    await tester.tap(find.text('Delete').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();

    expect(
      find.text('Administrator privileges are required for this action.'),
      findsWidgets,
    );
    expect(find.text('maintenance_mode'), findsOneWidget);
  });
}
