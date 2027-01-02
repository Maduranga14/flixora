import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flixora/app/providers.dart';
import 'package:flixora/core/database/app_database.dart';
import 'package:flixora/core/errors/result.dart';
import 'package:flixora/core/logging/app_logger.dart';
import 'package:flixora/features/auth/domain/auth_models.dart';
import 'package:flixora/features/auth/domain/auth_repository.dart';
import 'package:flixora/features/auth/presentation/providers/auth_providers.dart';
import 'package:flixora/features/dashboard/data/supabase_admin_repository.dart';
import 'package:flixora/features/dashboard/domain/admin_dashboard_models.dart';
import 'package:flixora/features/dashboard/domain/admin_repository.dart';
import 'package:flixora/features/dashboard/domain/dynamic_provider_preview.dart';
import 'package:flixora/features/dashboard/presentation/providers/admin_dashboard_providers.dart';
import 'package:flixora/features/dashboard/presentation/widgets/admin_providers_section.dart';
import 'package:flixora/features/discovery/domain/media_item.dart';
import 'package:flixora/features/playback/domain/dynamic_provider_spec.dart';
import 'package:flixora/features/playback/domain/playable_source.dart';
import 'package:flixora/features/playback/domain/source_provider.dart';
import 'package:flixora/features/playback/domain/streaming_provider_adapter.dart';
import 'package:flixora/features/playback/domain/streaming_provider_registry.dart';
import 'package:flixora/features/playback/presentation/providers/playback_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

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
  }) async =>
      Success<AuthAccount>(_account);

  @override
  Future<Result<AuthAccount>> signUpWithEmail({
    required String email,
    required String password,
    String? displayName,
  }) async =>
      Success<AuthAccount>(_account);

  @override
  Future<Result<void>> sendPasswordResetEmail({required String email}) async =>
      const Success<void>(null);

  @override
  Future<void> dispose() async {}
}

class _FakeDynamicAdminRepository implements AdminRepository {
  final List<AdminProviderConfig> providers = <AdminProviderConfig>[];
  final List<AdminPlaybackEndpoint> endpoints = <AdminPlaybackEndpoint>[];
  Object? nextBundleError;
  int bundleCalls = 0;

  @override
  Future<AdminDashboardStats> fetchDashboardStats() async =>
      AdminDashboardStats(
        totalProviders: providers.length,
        totalEndpoints: endpoints.length,
      );

  @override
  Future<List<AdminUserSummary>> listUsers({
    int limit = 50,
    int offset = 0,
    String? search,
  }) async =>
      const <AdminUserSummary>[];

  @override
  Future<void> setUserRole({
    required String targetUserId,
    required String role,
  }) async {}

  @override
  Future<List<AdminProviderConfig>> listProviderConfigs() async =>
      List<AdminProviderConfig>.from(providers);

  @override
  Future<AdminProviderConfig> upsertProviderConfig(
    AdminProviderConfig config,
  ) async {
    providers.removeWhere((p) => p.id == config.id);
    providers.add(config);
    return config;
  }

  @override
  Future<AdminProviderBundleResult> upsertProviderBundle({
    required AdminProviderConfig config,
    required List<AdminPlaybackEndpoint> endpoints,
    bool disableObsoleteEndpoints = true,
  }) async {
    bundleCalls++;
    if (nextBundleError != null) {
      final err = nextBundleError!;
      nextBundleError = null;
      throw err;
    }
    providers.removeWhere((p) => p.id == config.id);
    providers.add(config);

    final submittedIds = endpoints.map((e) => e.id).toSet();
    final submittedTypes = endpoints.map((e) => e.contentType).toSet();

    for (final ep in endpoints) {
      this.endpoints.removeWhere((e) => e.id == ep.id);
      this.endpoints.add(ep);
    }

    if (disableObsoleteEndpoints) {
      for (var i = 0; i < this.endpoints.length; i++) {
        final existing = this.endpoints[i];
        if (existing.providerId == config.id &&
            existing.enabled &&
            (submittedIds.isEmpty ||
                (!submittedIds.contains(existing.id) &&
                    !submittedTypes.contains(existing.contentType)))) {
          this.endpoints[i] = AdminPlaybackEndpoint(
            id: existing.id,
            providerId: existing.providerId,
            contentType: existing.contentType,
            apiBaseUrl: existing.apiBaseUrl,
            embedUrlTemplate: existing.embedUrlTemplate,
            feedEndpoints: existing.feedEndpoints,
            licensePolicy: existing.licensePolicy,
            enabled: false,
            updatedAt: existing.updatedAt,
          );
        }
      }
    }

    return AdminProviderBundleResult(
      provider: config,
      endpoints: this.endpoints.where((e) => e.providerId == config.id).toList(),
    );
  }

  @override
  Future<void> deleteProviderConfig(String providerId) async {
    providers.removeWhere((p) => p.id == providerId);
  }

  @override
  Future<List<AdminPlaybackEndpoint>> listPlaybackEndpoints({
    String? providerId,
  }) async {
    if (providerId == null) return List<AdminPlaybackEndpoint>.from(endpoints);
    return endpoints.where((e) => e.providerId == providerId).toList();
  }

  @override
  Future<AdminPlaybackEndpoint> upsertPlaybackEndpoint(
    AdminPlaybackEndpoint endpoint,
  ) async {
    endpoints.removeWhere((e) => e.id == endpoint.id);
    endpoints.add(endpoint);
    return endpoint;
  }

  @override
  Future<void> deletePlaybackEndpoint(String endpointId) async {
    endpoints.removeWhere((e) => e.id == endpointId);
  }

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
    int limit = 50,
    int offset = 0,
  }) async =>
      const <AuditLogEntry>[];
}

Widget _buildAdminTestApp({
  required AppDatabase db,
  required _FakeDynamicAdminRepository repo,
}) {
  const adminAccount = AuthAccount(
    id: 'admin-1',
    email: 'admin@flixora.app',
    displayName: 'Admin',
    role: 'admin',
    isGuest: false,
  );
  return ProviderScope(
    overrides: [
      appDatabaseProvider.overrideWithValue(db),
      appLoggerProvider.overrideWithValue(StructuredAppLogger(verbose: false)),
      authRepositoryProvider.overrideWithValue(_FakeAuthRepository(adminAccount)),
      adminRepositoryProvider.overrideWithValue(repo),
    ],
    child: const MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          padding: EdgeInsets.all(16),
          child: AdminProvidersSection(),
        ),
      ),
    ),
  );
}

void main() {
  test('DynamicProviderPreviewEvaluator extracts valid and flags unsafe URLs', () {
    const mapping = DynamicResponseMapping(
      successCheck: DynamicSuccessCheck(path: 'status', equals: 200),
      itemsPath: 'data.streams',
      fields: DynamicResponseFieldMappings(
        url: 'playback.url',
        title: 'label',
        quality: 'quality',
        formatHint: 'protocol',
      ),
      formatDetection: DynamicFormatDetection(
        strategy: FormatDetectionStrategy.fieldMap,
        valueMap: <String, SourceType>{'hls': SourceType.hls},
      ),
    );

    final res = DynamicProviderPreviewEvaluator.evaluate(
      sampleJsonText: '''
      {
        "status": 200,
        "data": {
          "streams": [
            {"label": "1080p", "quality": "1080p", "protocol": "hls", "playback": {"url": "https://cdn.example.org/master.m3u8"}},
            {"label": "Local", "protocol": "hls", "playback": {"url": "http://127.0.0.1/bad.m3u8"}}
          ]
        }
      }
      ''',
      mapping: mapping,
    );

    expect(res.hasError, isFalse);
    expect(res.items.length, 2);
    expect(res.items.first.isSafeUrl, isTrue);
    expect(res.items.first.formatLabel, 'hls');
    expect(res.skippedUnsafeCount, 1);
  });

  testWidgets('creates dynamic_http_json provider with validation, sample preview, movie/tv/anime endpoints, and license policy', (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    final repo = _FakeDynamicAdminRepository();
    addTearDown(db.close);

    await tester.pumpWidget(_buildAdminTestApp(db: db, repo: repo));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add Provider'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Provider ID'),
      'open_vod_ui',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Provider Name'),
      'OpenVOD UI',
    );

    // Switch integration type to dynamic_http_json
    await tester.ensureVisible(find.byKey(const Key('integration_type_dropdown')));
    await tester.tap(find.byKey(const Key('integration_type_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('dynamic_http_json (REST/JSON)').last);
    await tester.pumpAndSettle();

    // Select anime as well so movie, tv, anime are all covered
    await tester.ensureVisible(find.widgetWithText(FilterChip, 'anime'));
    await tester.tap(find.widgetWithText(FilterChip, 'anime'));
    await tester.pumpAndSettle();

    // Enter invalid HTTP API Base URL first -> expect validation failure before saving
    await tester.enterText(
      find.widgetWithText(TextFormField, 'API Base URL (HTTPS)'),
      'http://127.0.0.1:8080',
    );
    await tester.tap(find.text('Create Provider'));
    await tester.pumpAndSettle();
    expect(repo.providers, isEmpty);
    expect(
      find.text('api_base_url must be a safe public HTTPS URL.'),
      findsOneWidget,
    );

    // Fix API Base URL and set unverified license policy
    await tester.enterText(
      find.widgetWithText(TextFormField, 'API Base URL (HTTPS)'),
      'https://api.example-vod.org',
    );
    await tester.ensureVisible(find.byKey(const Key('license_policy_dropdown')));
    await tester.tap(find.byKey(const Key('license_policy_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('unverified').last);
    await tester.pumpAndSettle();

    // Test Sample JSON Preview
    await tester.ensureVisible(find.byKey(const Key('sample_json_input')));
    await tester.enterText(
      find.byKey(const Key('sample_json_input')),
      '{"data":{"streams":[{"playback":{"url":"https://cdn.example.org/stream.m3u8"}}]}}',
    );
    await tester.ensureVisible(find.text('Test Mapping'));
    await tester.tap(find.text('Test Mapping'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Extracted 1 item(s)'), findsOneWidget);

    // Save provider
    await tester.tap(find.text('Create Provider'));
    await tester.pumpAndSettle();

    expect(repo.providers.length, 1);
    final saved = repo.providers.first;
    expect(saved.id, 'open_vod_ui');
    expect(saved.publicSettings['integration_type'], 'dynamic_http_json');
    expect(saved.supportedTypes, containsAll(<String>['movie', 'tv', 'anime']));

    // Saved endpoints for movie, tv, anime with unverified license_policy preserved
    expect(repo.endpoints.length, 3);
    expect(
      repo.endpoints.every((e) => e.licensePolicy == 'unverified'),
      isTrue,
    );
    expect(
      repo.endpoints.first.feedEndpoints.keys,
      containsAll(<String>[
        'movie_new',
        'movie_add',
        'tv_new',
        'tv_add',
        'episode_latest',
      ]),
    );
  });

  testWidgets('preserves disabled dynamic_embed_template provider and feed endpoints on edit', (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    final repo = _FakeDynamicAdminRepository();
    repo.providers.add(
      const AdminProviderConfig(
        id: 'embed_disabled',
        name: 'Disabled Embed',
        enabled: false,
        supportedTypes: <String>['movie', 'tv'],
        supportedFormats: <String>['embedded_deferred'],
        publicSettings: <String, dynamic>{
          'spec_version': '1.0',
          'integration_type': 'dynamic_embed_template',
          'auth_mode': 'none',
          'api_base_url': 'https://player.example.org',
          'embed_template': <String, dynamic>{
            'require_authorized_endpoint': true,
            'default_source_type': 'embedded_deferred',
          },
        },
        priority: 40,
      ),
    );
    repo.endpoints.addAll(const <AdminPlaybackEndpoint>[
      AdminPlaybackEndpoint(
        id: 'embed_disabled_movie',
        providerId: 'embed_disabled',
        contentType: 'movie',
        apiBaseUrl: 'https://player.example.org',
        embedUrlTemplate: 'https://player.example.org/embed/movie/{tmdb_id}',
        feedEndpoints: <String, dynamic>{
          'movie_new': <String, dynamic>{
            'path': '/custom/movie/new/{page}',
            'method': 'POST',
            'supportsPagination': true,
          },
        },
        licensePolicy: 'explicit',
        enabled: false,
      ),
      AdminPlaybackEndpoint(
        id: 'embed_disabled_tv',
        providerId: 'embed_disabled',
        contentType: 'tv',
        apiBaseUrl: 'https://player.example.org',
        embedUrlTemplate:
            'https://player.example.org/embed/tv/{tmdb_id}/{season}/{episode}',
        licensePolicy: 'explicit',
        enabled: false,
      ),
    ]);
    addTearDown(db.close);

    await tester.pumpWidget(_buildAdminTestApp(db: db, repo: repo));
    await tester.pumpAndSettle();

    expect(find.text('Disabled'), findsOneWidget);
    expect(find.text('dynamic_embed_template'), findsOneWidget);

    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Provider Name'),
      'Disabled Embed Edited',
    );
    await tester.tap(find.text('Save Changes'));
    await tester.pumpAndSettle();

    expect(repo.providers.first.name, 'Disabled Embed Edited');
    expect(repo.providers.first.enabled, isFalse);
    expect(
      repo.endpoints.first.feedEndpoints['movie_new']['path'],
      '/custom/movie/new/{page}',
    );
    expect(
      repo.endpoints.first.feedEndpoints['movie_new']['method'],
      'POST',
    );
  });

  testWidgets('validates empty content types, missing embed templates, and rolls back cleanly on bundle failure', (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    final repo = _FakeDynamicAdminRepository();
    addTearDown(db.close);

    await tester.pumpWidget(_buildAdminTestApp(db: db, repo: repo));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add Provider'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Provider ID'),
      'embed_strict',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Provider Name'),
      'Strict Embed',
    );

    await tester.ensureVisible(find.byKey(const Key('integration_type_dropdown')));
    await tester.tap(find.byKey(const Key('integration_type_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('dynamic_embed_template (Embed/Feeds)').last);
    await tester.pumpAndSettle();

    // Uncheck both default content types (movie, tv) -> empty types error
    await tester.ensureVisible(find.widgetWithText(FilterChip, 'movie'));
    await tester.tap(find.widgetWithText(FilterChip, 'movie'));
    await tester.tap(find.widgetWithText(FilterChip, 'tv'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Create Provider'));
    await tester.pumpAndSettle();
    expect(find.text('Select at least one supported content type.'), findsOneWidget);
    expect(repo.providers, isEmpty);

    // Re-select movie, set API Base URL, leave Movie Embed URL Template blank -> error
    await tester.ensureVisible(find.widgetWithText(FilterChip, 'movie'));
    await tester.tap(find.widgetWithText(FilterChip, 'movie'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.widgetWithText(TextFormField, 'API Base URL (HTTPS)'),
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'API Base URL (HTTPS)'),
      'https://player.example.org',
    );

    await tester.tap(find.text('Create Provider'));
    await tester.pumpAndSettle();
    expect(
      find.text('Embed URL template is required for content type "movie".'),
      findsOneWidget,
    );

    // Provide explicit Movie Embed URL Template, but simulate RPC failure
    await tester.ensureVisible(
      find.widgetWithText(TextFormField, 'Movie Embed URL Template'),
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Movie Embed URL Template'),
      'https://player.example.org/embed/movie/{tmdb_id}',
    );
    repo.nextBundleError = const AdminFailure(
      AdminFailureCode.server,
      'Transaction rolled back.',
    );

    await tester.tap(find.text('Create Provider'));
    await tester.pumpAndSettle();

    expect(repo.bundleCalls, 1);
    expect(repo.providers, isEmpty);
    expect(repo.endpoints, isEmpty);
    expect(find.text('Transaction rolled back.'), findsWidgets);
    expect(
      find.text('Provider configuration and endpoints saved.'),
      findsNothing,
    );
  });

  testWidgets('disables obsolete endpoints on deselect and preserves endpoint enabled states on provider toggle', (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    final repo = _FakeDynamicAdminRepository();
    repo.providers.add(
      const AdminProviderConfig(
        id: 'multi_vod',
        name: 'MultiVOD',
        enabled: true,
        supportedTypes: <String>['movie', 'tv'],
        supportedFormats: <String>['hls'],
        publicSettings: <String, dynamic>{
          'spec_version': '1.0',
          'integration_type': 'dynamic_http_json',
          'auth_mode': 'none',
          'api_base_url': 'https://api.example.org',
          'request': <String, dynamic>{
            'method': 'GET',
            'path_template': '/v2/{media_type}/{tmdb_id}',
          },
          'response_mapping': <String, dynamic>{
            'items_path': 'data',
            'fields': <String, dynamic>{'url': 'url'},
          },
        },
        priority: 20,
      ),
    );
    repo.endpoints.addAll(const <AdminPlaybackEndpoint>[
      AdminPlaybackEndpoint(
        id: 'multi_vod_movie',
        providerId: 'multi_vod',
        contentType: 'movie',
        apiBaseUrl: 'https://api.example.org',
        embedUrlTemplate: 'https://api.example.org/v2/movie/{tmdb_id}',
        licensePolicy: 'explicit',
        enabled: true,
      ),
      AdminPlaybackEndpoint(
        id: 'multi_vod_tv',
        providerId: 'multi_vod',
        contentType: 'tv',
        apiBaseUrl: 'https://api.example.org',
        embedUrlTemplate: 'https://api.example.org/v2/tv/{tmdb_id}',
        licensePolicy: 'explicit',
        enabled: true,
      ),
    ]);
    addTearDown(db.close);

    final registry = StreamingProviderRegistry();
    addTearDown(registry.dispose);
    registry.register(
      ConfiguredSourceProviderAdapter(
        delegate: _NoOpSourceProvider('MultiVOD'),
        providerConfig: const StreamingProviderConfig(
          providerId: 'multi_vod',
          providerName: 'MultiVOD',
          enabled: true,
        ),
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          appLoggerProvider.overrideWithValue(StructuredAppLogger(verbose: false)),
          authRepositoryProvider.overrideWithValue(
            _FakeAuthRepository(
              const AuthAccount(
                id: 'admin-1',
                email: 'admin@flixora.app',
                displayName: 'Admin',
                role: 'admin',
                isGuest: false,
              ),
            ),
          ),
          adminRepositoryProvider.overrideWithValue(repo),
          streamingProviderRegistryProvider.overrideWithValue(registry),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              padding: EdgeInsets.all(16),
              child: AdminProvidersSection(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Edit and deselect 'tv' -> multi_vod_tv should be disabled while movie remains enabled
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(FilterChip, 'tv'));
    await tester.tap(find.widgetWithText(FilterChip, 'tv'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save Changes'));
    await tester.pumpAndSettle();

    final movieEp =
        repo.endpoints.firstWhere((e) => e.id == 'multi_vod_movie');
    final tvEp = repo.endpoints.firstWhere((e) => e.id == 'multi_vod_tv');
    expect(movieEp.enabled, isTrue);
    expect(tvEp.enabled, isFalse);

    // Toggle provider Disable -> updates registry immediately without altering endpoint enabled flags
    await tester.tap(find.text('Disable'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Disable'));
    await tester.pumpAndSettle();

    expect(registry.getConfig('multi_vod')?.enabled, isFalse);
    expect(
      repo.endpoints.firstWhere((e) => e.id == 'multi_vod_movie').enabled,
      isTrue,
    );
    expect(
      repo.endpoints.firstWhere((e) => e.id == 'multi_vod_tv').enabled,
      isFalse,
    );

    // Re-enable provider -> registry enabled again, endpoint states preserved
    await tester.tap(find.text('Enable'));
    await tester.pumpAndSettle();
    expect(registry.getConfig('multi_vod')?.enabled, isTrue);
    expect(
      repo.endpoints.firstWhere((e) => e.id == 'multi_vod_tv').enabled,
      isFalse,
    );
  });

  test('SupabaseAdminRepository.upsertProviderBundle calls atomic RPC and maps unauthorized/validation errors', () async {
    final gateway = _RecordingRpcGateway();
    final repo = SupabaseAdminRepository(
      gateway: gateway,
      logger: StructuredAppLogger(verbose: false),
    );

    const cfg = AdminProviderConfig(
      id: 'vod_1',
      name: 'VOD 1',
      supportedTypes: <String>['movie'],
      supportedFormats: <String>['hls'],
    );
    const ep = AdminPlaybackEndpoint(
      id: 'vod_1_movie',
      providerId: 'vod_1',
      contentType: 'movie',
      apiBaseUrl: 'https://api.example.org',
      embedUrlTemplate: 'https://api.example.org/v2/{tmdb_id}',
      licensePolicy: 'explicit',
    );

    final res = await repo.upsertProviderBundle(
      config: cfg,
      endpoints: const <AdminPlaybackEndpoint>[ep],
    );
    expect(gateway.lastRpcFn, 'admin_upsert_provider_bundle');
    expect(res.provider.id, 'vod_1');
    expect(res.endpoints.length, 1);

    // Invalid endpoint providerId throws validation failure before RPC
    expect(
      () => repo.upsertProviderBundle(
        config: cfg,
        endpoints: <AdminPlaybackEndpoint>[
          const AdminPlaybackEndpoint(
            id: 'other_ep',
            providerId: 'different_provider',
            contentType: 'movie',
            apiBaseUrl: 'https://api.example.org',
            embedUrlTemplate: 'https://api.example.org/v2/{tmdb_id}',
          ),
        ],
      ),
      throwsA(isA<AdminFailure>()),
    );

    // Unauthorized RPC rejection maps to AdminFailure(forbidden)
    gateway.nextError = const PostgrestException(
      message: 'Admin privileges required',
      code: '42501',
    );
    expect(
      () => repo.upsertProviderBundle(
        config: cfg,
        endpoints: const <AdminPlaybackEndpoint>[ep],
      ),
      throwsA(
        isA<AdminFailure>().having(
          (f) => f.code,
          'code',
          AdminFailureCode.forbidden,
        ),
      ),
    );
  });

  testWidgets(
      'shows Block Popups toggle only for dynamic_embed_template, defaults to false, and saves block_popups',
      (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    final repo = _FakeDynamicAdminRepository();
    addTearDown(db.close);

    await tester.pumpWidget(_buildAdminTestApp(db: db, repo: repo));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add Provider'));
    await tester.pumpAndSettle();

    // Hidden for native mode
    expect(find.text('Block Popups'), findsNothing);

    // Hidden for dynamic_http_json mode
    await tester.ensureVisible(find.byKey(const Key('integration_type_dropdown')));
    await tester.tap(find.byKey(const Key('integration_type_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('dynamic_http_json (REST/JSON)').last);
    await tester.pumpAndSettle();
    expect(find.text('Block Popups'), findsNothing);

    // Visible for dynamic_embed_template mode and defaults to false
    await tester.ensureVisible(find.byKey(const Key('integration_type_dropdown')));
    await tester.tap(find.byKey(const Key('integration_type_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('dynamic_embed_template (Embed/Feeds)').last);
    await tester.pumpAndSettle();

    final blockPopupsFinder = find.widgetWithText(SwitchListTile, 'Block Popups');
    await tester.ensureVisible(blockPopupsFinder);
    expect(blockPopupsFinder, findsOneWidget);
    expect(
      find.text(
        'Prevent embedded pages from opening unwanted popup windows. JavaScript remains enabled.',
      ),
      findsOneWidget,
    );
    expect(
      tester.widget<SwitchListTile>(blockPopupsFinder).value,
      isFalse,
    );

    // Fill required fields and enable Block Popups
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Provider ID'),
      'embed_popup_blocked',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Provider Name'),
      'Popup Blocked Embed',
    );
    await tester.ensureVisible(find.widgetWithText(FilterChip, 'tv'));
    await tester.tap(find.widgetWithText(FilterChip, 'tv'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(
      find.widgetWithText(TextFormField, 'API Base URL (HTTPS)'),
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'API Base URL (HTTPS)'),
      'https://player.example.org',
    );
    await tester.ensureVisible(
      find.widgetWithText(TextFormField, 'Movie Embed URL Template'),
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Movie Embed URL Template'),
      'https://player.example.org/embed/movie/{tmdb_id}',
    );

    await tester.ensureVisible(blockPopupsFinder);
    await tester.tap(blockPopupsFinder);
    await tester.pumpAndSettle();
    expect(
      tester.widget<SwitchListTile>(blockPopupsFinder).value,
      isTrue,
    );

    await tester.tap(find.text('Create Provider'));
    await tester.pumpAndSettle();

    expect(repo.providers.length, 1);
    final embedTemplate =
        repo.providers.first.publicSettings['embed_template']
            as Map<String, dynamic>;
    expect(embedTemplate['block_popups'], isTrue);
    expect(embedTemplate['require_authorized_endpoint'], isTrue);
    expect(embedTemplate['default_source_type'], 'embedded_deferred');
  });

  testWidgets(
      'editing dynamic_embed_template loads saved block_popups and preserves other fields when disabled',
      (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    final repo = _FakeDynamicAdminRepository();
    repo.providers.add(
      const AdminProviderConfig(
        id: 'embed_popup_edit',
        name: 'Popup Edit Embed',
        enabled: true,
        supportedTypes: <String>['movie'],
        supportedFormats: <String>['embedded_deferred'],
        publicSettings: <String, dynamic>{
          'spec_version': '1.0',
          'integration_type': 'dynamic_embed_template',
          'auth_mode': 'none',
          'api_base_url': 'https://player.example.org',
          'embed_template': <String, dynamic>{
            'require_authorized_endpoint': true,
            'default_source_type': 'embedded_deferred',
            'allow_javascript': true,
            'block_popups': true,
          },
        },
        priority: 40,
      ),
    );
    repo.endpoints.add(
      const AdminPlaybackEndpoint(
        id: 'embed_popup_edit_movie',
        providerId: 'embed_popup_edit',
        contentType: 'movie',
        apiBaseUrl: 'https://player.example.org',
        embedUrlTemplate: 'https://player.example.org/embed/movie/{tmdb_id}',
        licensePolicy: 'explicit',
      ),
    );
    addTearDown(db.close);

    await tester.pumpWidget(_buildAdminTestApp(db: db, repo: repo));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();

    final blockPopupsFinder = find.widgetWithText(SwitchListTile, 'Block Popups');
    await tester.ensureVisible(blockPopupsFinder);
    expect(
      tester.widget<SwitchListTile>(blockPopupsFinder).value,
      isTrue,
    );

    // Disable Block Popups and save
    await tester.tap(blockPopupsFinder);
    await tester.pumpAndSettle();
    expect(
      tester.widget<SwitchListTile>(blockPopupsFinder).value,
      isFalse,
    );

    await tester.tap(find.text('Save Changes'));
    await tester.pumpAndSettle();

    expect(repo.providers.length, 1);
    final embedTemplate =
        repo.providers.first.publicSettings['embed_template']
            as Map<String, dynamic>;
    expect(embedTemplate.containsKey('block_popups'), isFalse);
    expect(embedTemplate['allow_javascript'], isTrue);
    expect(embedTemplate['require_authorized_endpoint'], isTrue);
    expect(embedTemplate['default_source_type'], 'embedded_deferred');
  });

  test('SupabaseAdminRepository.upsertProviderBundle preserves embed_template block_popups in RPC payload', () async {
    final gateway = _RecordingRpcGateway();
    final repo = SupabaseAdminRepository(
      gateway: gateway,
      logger: StructuredAppLogger(verbose: false),
    );

    const cfg = AdminProviderConfig(
      id: 'embed_popup_rpc',
      name: 'Popup RPC Embed',
      supportedTypes: <String>['movie'],
      supportedFormats: <String>['embedded_deferred'],
      publicSettings: <String, dynamic>{
        'spec_version': '1.0',
        'integration_type': 'dynamic_embed_template',
        'auth_mode': 'none',
        'api_base_url': 'https://player.example.org',
        'embed_template': <String, dynamic>{
          'require_authorized_endpoint': true,
          'default_source_type': 'embedded_deferred',
          'allow_javascript': true,
          'block_popups': true,
        },
      },
    );
    const ep = AdminPlaybackEndpoint(
      id: 'embed_popup_rpc_movie',
      providerId: 'embed_popup_rpc',
      contentType: 'movie',
      apiBaseUrl: 'https://player.example.org',
      embedUrlTemplate: 'https://player.example.org/embed/movie/{tmdb_id}',
      licensePolicy: 'explicit',
    );

    final res = await repo.upsertProviderBundle(
      config: cfg,
      endpoints: const <AdminPlaybackEndpoint>[ep],
    );
    expect(gateway.lastRpcFn, 'admin_upsert_provider_bundle');
    final rpcProvider = gateway.lastParams!['p_provider'] as Map<String, dynamic>;
    final rpcPublicSettings =
        rpcProvider['public_settings'] as Map<String, dynamic>;
    final rpcEmbedTemplate =
        rpcPublicSettings['embed_template'] as Map<String, dynamic>;
    expect(rpcEmbedTemplate['block_popups'], isTrue);
    expect(
      (res.provider.publicSettings['embed_template']
          as Map<String, dynamic>)['block_popups'],
      isTrue,
    );
  });

  testWidgets(
      'shows Block Advertisement Overlays only for dynamic_embed_template, validates selectors, and saves multiple selectors',
      (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    final repo = _FakeDynamicAdminRepository();
    addTearDown(db.close);

    await tester.pumpWidget(_buildAdminTestApp(db: db, repo: repo));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add Provider'));
    await tester.pumpAndSettle();

    // Hidden for native mode
    expect(find.text('Block Advertisement Overlays'), findsNothing);
    expect(find.text('Additional Advertisement Selectors'), findsNothing);

    // Hidden for dynamic_http_json mode
    await tester.ensureVisible(find.byKey(const Key('integration_type_dropdown')));
    await tester.tap(find.byKey(const Key('integration_type_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('dynamic_http_json (REST/JSON)').last);
    await tester.pumpAndSettle();
    expect(find.text('Block Advertisement Overlays'), findsNothing);

    // Visible for dynamic_embed_template mode and defaults to false
    await tester.ensureVisible(find.byKey(const Key('integration_type_dropdown')));
    await tester.tap(find.byKey(const Key('integration_type_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('dynamic_embed_template (Embed/Feeds)').last);
    await tester.pumpAndSettle();

    final adOverlaySwitch = find.widgetWithText(
      SwitchListTile,
      'Block Advertisement Overlays',
    );
    await tester.ensureVisible(adOverlaySwitch);
    expect(adOverlaySwitch, findsOneWidget);
    expect(
      find.text(
        'Attempt to hide unwanted promotional overlays inside the embedded player while protecting video controls.',
      ),
      findsOneWidget,
    );
    expect(tester.widget<SwitchListTile>(adOverlaySwitch).value, isFalse);
    expect(find.text('Additional Advertisement Selectors'), findsNothing);

    // Fill required provider fields
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Provider ID'),
      'embed_ad_ui',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Provider Name'),
      'Ad Filtered Embed',
    );
    await tester.ensureVisible(find.widgetWithText(FilterChip, 'tv'));
    await tester.tap(find.widgetWithText(FilterChip, 'tv'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.widgetWithText(TextFormField, 'API Base URL (HTTPS)'),
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'API Base URL (HTTPS)'),
      'https://player.example.org',
    );
    await tester.ensureVisible(
      find.widgetWithText(TextFormField, 'Movie Embed URL Template'),
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Movie Embed URL Template'),
      'https://player.example.org/embed/movie/{tmdb_id}',
    );

    // Enable Block Advertisement Overlays
    await tester.ensureVisible(adOverlaySwitch);
    await tester.tap(adOverlaySwitch);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(adOverlaySwitch).value, isTrue);

    final selectorsField = find.widgetWithText(
      TextFormField,
      'Additional Advertisement Selectors',
    );
    await tester.ensureVisible(selectorsField);
    expect(selectorsField, findsOneWidget);

    // Invalid selector is rejected by DynamicProviderSpecValidator with UI error
    await tester.enterText(selectorsField, 'video\n*');
    await tester.tap(find.text('Create Provider'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'ad_overlay_selectors contains an invalid, unsafe, or overly broad selector.',
      ),
      findsOneWidget,
    );
    expect(repo.providers, isEmpty);

    // Valid multiple selectors save cleanly
    await tester.ensureVisible(selectorsField);
    await tester.enterText(
      selectorsField,
      '.ad-overlay\n#vpn-banner\ndiv.download-card > a[href*="vpn"]',
    );
    await tester.tap(find.text('Create Provider'));
    await tester.pumpAndSettle();

    expect(repo.providers.length, 1);
    final embedTemplate =
        repo.providers.first.publicSettings['embed_template']
            as Map<String, dynamic>;
    expect(embedTemplate['block_ad_overlays'], isTrue);
    expect(
      embedTemplate['ad_overlay_selectors'],
      const <String>[
        '.ad-overlay',
        '#vpn-banner',
        'div.download-card > a[href*="vpn"]',
      ],
    );
  });

  testWidgets(
      'editing dynamic_embed_template restores ad-overlay settings and disabling omits them while preserving popup blocking',
      (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    final repo = _FakeDynamicAdminRepository();
    repo.providers.add(
      const AdminProviderConfig(
        id: 'embed_ad_edit',
        name: 'Ad Edit Embed',
        enabled: true,
        supportedTypes: <String>['movie'],
        supportedFormats: <String>['embedded_deferred'],
        publicSettings: <String, dynamic>{
          'spec_version': '1.0',
          'integration_type': 'dynamic_embed_template',
          'auth_mode': 'none',
          'api_base_url': 'https://player.example.org',
          'embed_template': <String, dynamic>{
            'require_authorized_endpoint': true,
            'default_source_type': 'embedded_deferred',
            'allow_javascript': true,
            'block_popups': true,
            'block_ad_overlays': true,
            'ad_overlay_selectors': <String>['.ad-overlay', '#vpn-banner'],
          },
        },
        priority: 40,
      ),
    );
    repo.endpoints.add(
      const AdminPlaybackEndpoint(
        id: 'embed_ad_edit_movie',
        providerId: 'embed_ad_edit',
        contentType: 'movie',
        apiBaseUrl: 'https://player.example.org',
        embedUrlTemplate: 'https://player.example.org/embed/movie/{tmdb_id}',
        licensePolicy: 'explicit',
      ),
    );
    addTearDown(db.close);

    await tester.pumpWidget(_buildAdminTestApp(db: db, repo: repo));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();

    final adOverlaySwitch = find.widgetWithText(
      SwitchListTile,
      'Block Advertisement Overlays',
    );
    await tester.ensureVisible(adOverlaySwitch);
    expect(tester.widget<SwitchListTile>(adOverlaySwitch).value, isTrue);

    final selectorsField = find.widgetWithText(
      TextFormField,
      'Additional Advertisement Selectors',
    );
    await tester.ensureVisible(selectorsField);
    expect(
      tester.widget<TextFormField>(selectorsField).controller!.text,
      '.ad-overlay\n#vpn-banner',
    );

    // Disable Block Advertisement Overlays and save
    await tester.ensureVisible(adOverlaySwitch);
    await tester.tap(adOverlaySwitch);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(adOverlaySwitch).value, isFalse);

    await tester.tap(find.text('Save Changes'));
    await tester.pumpAndSettle();

    expect(repo.providers.length, 1);
    final embedTemplate =
        repo.providers.first.publicSettings['embed_template']
            as Map<String, dynamic>;
    expect(embedTemplate.containsKey('block_ad_overlays'), isFalse);
    expect(embedTemplate.containsKey('ad_overlay_selectors'), isFalse);
    expect(embedTemplate['block_popups'], isTrue);
    expect(embedTemplate['allow_javascript'], isTrue);
    expect(embedTemplate['require_authorized_endpoint'], isTrue);
    expect(embedTemplate['default_source_type'], 'embedded_deferred');
  });

  test('SupabaseAdminRepository.upsertProviderBundle preserves block_ad_overlays and ad_overlay_selectors in RPC payload', () async {
    final gateway = _RecordingRpcGateway();
    final repo = SupabaseAdminRepository(
      gateway: gateway,
      logger: StructuredAppLogger(verbose: false),
    );

    const cfg = AdminProviderConfig(
      id: 'embed_ad_rpc',
      name: 'Ad RPC Embed',
      supportedTypes: <String>['movie'],
      supportedFormats: <String>['embedded_deferred'],
      publicSettings: <String, dynamic>{
        'spec_version': '1.0',
        'integration_type': 'dynamic_embed_template',
        'auth_mode': 'none',
        'api_base_url': 'https://player.example.org',
        'embed_template': <String, dynamic>{
          'require_authorized_endpoint': true,
          'default_source_type': 'embedded_deferred',
          'allow_javascript': true,
          'block_popups': true,
          'block_ad_overlays': true,
          'ad_overlay_selectors': <String>['.ad-overlay', '#vpn-banner'],
        },
      },
    );
    const ep = AdminPlaybackEndpoint(
      id: 'embed_ad_rpc_movie',
      providerId: 'embed_ad_rpc',
      contentType: 'movie',
      apiBaseUrl: 'https://player.example.org',
      embedUrlTemplate: 'https://player.example.org/embed/movie/{tmdb_id}',
      licensePolicy: 'explicit',
    );

    final res = await repo.upsertProviderBundle(
      config: cfg,
      endpoints: const <AdminPlaybackEndpoint>[ep],
    );
    expect(gateway.lastRpcFn, 'admin_upsert_provider_bundle');
    final rpcProvider =
        gateway.lastParams!['p_provider'] as Map<String, dynamic>;
    final rpcPublicSettings =
        rpcProvider['public_settings'] as Map<String, dynamic>;
    final rpcEmbedTemplate =
        rpcPublicSettings['embed_template'] as Map<String, dynamic>;
    expect(rpcEmbedTemplate['block_ad_overlays'], isTrue);
    expect(
      rpcEmbedTemplate['ad_overlay_selectors'],
      const <String>['.ad-overlay', '#vpn-banner'],
    );
    final resEmbed = (res.provider.publicSettings['embed_template']
        as Map<String, dynamic>);
    expect(resEmbed['block_ad_overlays'], isTrue);
    expect(
      resEmbed['ad_overlay_selectors'],
      const <String>['.ad-overlay', '#vpn-banner'],
    );
  });

  testWidgets('Embed Mode dropdown appears for dynamic_embed_template, defaults to Direct Navigation, and persists Iframe Wrapper', (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    final repo = _FakeDynamicAdminRepository();
    addTearDown(db.close);

    await tester.pumpWidget(_buildAdminTestApp(db: db, repo: repo));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add Provider'));
    await tester.pumpAndSettle();

    // Hidden for native mode
    expect(find.byKey(const Key('embed_mode_dropdown')), findsNothing);

    // Switch to dynamic_embed_template
    await tester.ensureVisible(find.byKey(const Key('integration_type_dropdown')));
    await tester.tap(find.byKey(const Key('integration_type_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('dynamic_embed_template (Embed/Feeds)').last);
    await tester.pumpAndSettle();

    final embedModeDropdown = find.byKey(const Key('embed_mode_dropdown'));
    await tester.ensureVisible(embedModeDropdown);
    expect(embedModeDropdown, findsOneWidget);
    expect(find.text('Direct Navigation'), findsOneWidget);

    // Select Iframe Wrapper
    await tester.tap(embedModeDropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Iframe Wrapper').last);
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Provider ID'),
      'keepfast_test',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Provider Name'),
      'KeepFast Test',
    );
    await tester.ensureVisible(find.widgetWithText(FilterChip, 'tv'));
    await tester.tap(find.widgetWithText(FilterChip, 'tv'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.widgetWithText(TextFormField, 'API Base URL (HTTPS)'),
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'API Base URL (HTTPS)'),
      'https://keepfast.st',
    );
    await tester.ensureVisible(
      find.widgetWithText(TextFormField, 'Movie Embed URL Template'),
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Movie Embed URL Template'),
      'https://keepfast.st/embed/movie/{tmdb_id}',
    );

    await tester.tap(find.text('Create Provider'));
    await tester.pumpAndSettle();

    expect(repo.providers.length, 1);
    final savedEmbed =
        repo.providers.first.publicSettings['embed_template']
            as Map<String, dynamic>;
    expect(savedEmbed['embed_mode'], 'iframe_wrapper');

    // Edit restores Iframe Wrapper and switching back to Direct Navigation omits embed_mode
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(embedModeDropdown);
    expect(find.text('Iframe Wrapper'), findsOneWidget);

    await tester.tap(embedModeDropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Direct Navigation').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save Changes'));
    await tester.pumpAndSettle();

    final updatedEmbed =
        repo.providers.first.publicSettings['embed_template']
            as Map<String, dynamic>;
    expect(updatedEmbed.containsKey('embed_mode'), isFalse);
  });
}

class _NoOpSourceProvider implements SourceProvider {
  _NoOpSourceProvider(this.providerName);

  @override
  final String providerName;

  @override
  Future<Result<List<PlayableSource>>> resolveSources({
    required MediaItem item,
    int? seasonNumber,
    int? episodeNumber,
    CancelToken? cancelToken,
  }) async =>
      const Success<List<PlayableSource>>(<PlayableSource>[]);
}

class _RecordingRpcGateway implements AdminRemoteGateway {
  @override
  String? get currentUserId => 'admin-1';

  String? lastRpcFn;
  Map<String, dynamic>? lastParams;
  Object? nextError;

  @override
  Future<dynamic> rpc(String fn, {Map<String, dynamic>? params}) async {
    if (nextError != null) {
      final err = nextError!;
      nextError = null;
      throw err;
    }
    lastRpcFn = fn;
    lastParams = params;
    return <String, dynamic>{
      'provider': params!['p_provider'],
      'endpoints': params['p_endpoints'],
    };
  }

  @override
  Future<List<Map<String, dynamic>>> selectTable(
    String table, {
    String? orderBy,
    bool ascending = true,
    Map<String, dynamic>? equals,
    int? limit,
    int? offset,
  }) async =>
      const <Map<String, dynamic>>[];

  @override
  Future<Map<String, dynamic>> upsertRow(
    String table,
    Map<String, dynamic> values, {
    String? onConflict,
  }) async =>
      values;

  @override
  Future<void> deleteWhere(String table, Map<String, dynamic> equals) async {}

  @override
  Future<void> invokeFunction(
    String functionName, {
    required Map<String, dynamic> body,
  }) async {}
}
