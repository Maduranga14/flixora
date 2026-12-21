import 'package:drift/native.dart';
import 'package:flixora/app/providers.dart';
import 'package:flixora/core/database/app_database.dart';
import 'package:flixora/core/errors/result.dart';
import 'package:flixora/core/logging/app_logger.dart';
import 'package:flixora/features/auth/domain/auth_models.dart';
import 'package:flixora/features/auth/domain/auth_repository.dart';
import 'package:flixora/features/auth/presentation/providers/auth_providers.dart';
import 'package:flixora/features/dashboard/domain/admin_dashboard_models.dart';
import 'package:flixora/features/discovery/domain/media_item.dart';
import 'package:flixora/features/discovery/presentation/providers/discovery_providers.dart';
import 'package:flixora/features/discovery/presentation/widgets/movie_details_view.dart';
import 'package:flixora/features/discovery/presentation/widgets/tv_details_view.dart';
import 'package:flixora/features/embed_demo/presentation/pages/embed_demo_page.dart';
import 'package:flixora/features/embed_demo/presentation/pages/embed_playback_page.dart';
import 'package:flixora/features/playback/data/dynamic/remote_provider_catalog_repository.dart';
import 'package:flixora/features/playback/presentation/pages/authorized_embed_playback_page.dart';
import 'package:flixora/features/playback/presentation/pages/provider_management_page.dart';
import 'package:flixora/features/playback/presentation/providers/playback_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeAuthRepo implements AuthRepository {
  _FakeAuthRepo(this._account);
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

class _FakeCatalogGateway implements RemoteProviderCatalogGateway {
  _FakeCatalogGateway({
    required this.configs,
    required this.endpoints,
    this.shouldThrow = false,
  });

  final List<AdminProviderConfig> configs;
  final List<AdminPlaybackEndpoint> endpoints;
  final bool shouldThrow;

  @override
  Future<List<AdminProviderConfig>> fetchEnabledConfigs() async {
    if (shouldThrow) throw Exception('offline');
    return configs;
  }

  @override
  Future<List<AdminPlaybackEndpoint>> fetchEnabledEndpoints() async {
    if (shouldThrow) throw Exception('offline');
    return endpoints;
  }
}

void main() {
  const movie = MediaItem(
    externalId: '550',
    provider: MetadataProviderId.tmdb,
    mediaType: MediaType.movie,
    title: 'Fight Club',
  );
  const tvShow = MediaItem(
    externalId: '1399',
    provider: MetadataProviderId.tmdb,
    mediaType: MediaType.tv,
    title: 'Game of Thrones',
    seasonCount: 1,
    seasons: <SeasonSummary>[
      SeasonSummary(seasonNumber: 1, name: 'Season 1', episodeCount: 1),
    ],
  );

  final sampleConfigs = <AdminProviderConfig>[
    const AdminProviderConfig(
      id: 'supabase_embed',
      name: 'Supabase Embed',
      enabled: true,
      supportedTypes: <String>['movie', 'tv'],
      supportedFormats: <String>['embedded_deferred'],
      priority: 10,
      publicSettings: <String, dynamic>{
        'spec_version': '1.0',
        'integration_type': 'dynamic_embed_template',
        'auth_mode': 'none',
        'api_base_url': 'https://player.authorized.example.org',
        'embed_template': <String, dynamic>{
          'require_authorized_endpoint': true,
          'default_source_type': 'embedded_deferred',
        },
      },
    ),
  ];

  final sampleEndpoints = <AdminPlaybackEndpoint>[
    const AdminPlaybackEndpoint(
      id: 'supabase_embed_movie',
      providerId: 'supabase_embed',
      contentType: 'movie',
      apiBaseUrl: 'https://player.authorized.example.org',
      embedUrlTemplate:
          'https://player.authorized.example.org/embed/movie/{tmdb_id}',
      licensePolicy: 'explicit',
      enabled: true,
    ),
    const AdminPlaybackEndpoint(
      id: 'supabase_embed_tv',
      providerId: 'supabase_embed',
      contentType: 'tv',
      apiBaseUrl: 'https://player.authorized.example.org',
      embedUrlTemplate:
          'https://player.authorized.example.org/embed/tv/{tmdb_id}/{season}/{episode}',
      licensePolicy: 'explicit',
      enabled: true,
    ),
  ];

  testWidgets('MovieDetailsView hides embed when catalog is empty (no placeholder example.com) and opens AuthorizedEmbedPlaybackPage when synced', (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    // 1. Empty catalog -> no Embed button, no example.com placeholder
    final emptyRepo = RemoteProviderCatalogRepository(
      gateway: _FakeCatalogGateway(
        configs: const <AdminProviderConfig>[],
        endpoints: const <AdminPlaybackEndpoint>[],
      ),
      cache: DriftProviderCatalogCache(database: db),
      logger: StructuredAppLogger(verbose: false),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          appLoggerProvider.overrideWithValue(StructuredAppLogger(verbose: false)),
          remoteProviderCatalogRepositoryProvider.overrideWithValue(emptyRepo),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: MovieDetailsView(
              item: movie,
              isLoadingDetails: false,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Embed Player'), findsNothing);
    expect(find.textContaining('example.com'), findsNothing);

    // 2. Synced catalog -> Embed button appears and opens AuthorizedEmbedPlaybackPage
    final syncedRepo = RemoteProviderCatalogRepository(
      gateway: _FakeCatalogGateway(
        configs: sampleConfigs,
        endpoints: sampleEndpoints,
      ),
      cache: DriftProviderCatalogCache(database: db),
      logger: StructuredAppLogger(verbose: false),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          appLoggerProvider.overrideWithValue(StructuredAppLogger(verbose: false)),
          remoteProviderCatalogRepositoryProvider.overrideWithValue(syncedRepo),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: MovieDetailsView(
              item: movie,
              isLoadingDetails: false,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Embed Player'), findsOneWidget);
    await tester.tap(find.text('Embed Player'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(AuthorizedEmbedPlaybackPage), findsOneWidget);
    expect(find.byType(EmbedPlaybackPage), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  });

  testWidgets('TvDetailsView uses cached offline dynamic providers and opens AuthorizedEmbedPlaybackPage', (tester) async {
    tester.view.physicalSize = const Size(1280, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    // Populate Drift cache online first
    final onlineRepo = RemoteProviderCatalogRepository(
      gateway: _FakeCatalogGateway(
        configs: sampleConfigs,
        endpoints: sampleEndpoints,
      ),
      cache: DriftProviderCatalogCache(database: db),
      logger: StructuredAppLogger(verbose: false),
    );
    await onlineRepo.loadCatalog();

    // Now use an offline gateway that throws -> falls back to DriftProviderCatalogCache
    final offlineRepo = RemoteProviderCatalogRepository(
      gateway: _FakeCatalogGateway(
        configs: const <AdminProviderConfig>[],
        endpoints: const <AdminPlaybackEndpoint>[],
        shouldThrow: true,
      ),
      cache: DriftProviderCatalogCache(database: db),
      logger: StructuredAppLogger(verbose: false),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          appLoggerProvider.overrideWithValue(StructuredAppLogger(verbose: false)),
          remoteProviderCatalogRepositoryProvider.overrideWithValue(offlineRepo),
          tvSeasonEpisodesProvider.overrideWith(
            (ref, _) async => const Success<List<EpisodeSummary>>(
              <EpisodeSummary>[
                EpisodeSummary(
                  episodeNumber: 1,
                  seasonNumber: 1,
                  name: 'Pilot',
                ),
              ],
            ),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: TvDetailsView(
              item: tvShow,
              isLoadingDetails: false,
              selectedSeason: 1,
              onSelectSeason: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Pilot'), findsOneWidget);
    expect(find.byIcon(Icons.play_arrow_rounded), findsNWidgets(2));

    await tester.ensureVisible(find.byIcon(Icons.play_arrow_rounded).last);
    await tester.tap(find.byIcon(Icons.play_arrow_rounded).last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(AuthorizedEmbedPlaybackPage), findsOneWidget);
    expect(find.byType(EmbedPlaybackPage), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  });

  testWidgets('ProviderManagementPage directs admins to dynamic provider management instead of legacy EmbedDemoPage', (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    const admin = AuthAccount(
      id: 'admin-1',
      email: 'admin@flixora.app',
      displayName: 'Admin',
      role: 'admin',
      isGuest: false,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          appLoggerProvider.overrideWithValue(StructuredAppLogger(verbose: false)),
          authRepositoryProvider.overrideWithValue(_FakeAuthRepo(admin)),
        ],
        child: const MaterialApp(
          home: Scaffold(body: ProviderManagementPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Embed Demo'), findsNothing);
    expect(find.text('Manage Dynamic Providers'), findsOneWidget);
    expect(find.byType(EmbedDemoPage), findsNothing);
  });

  test('cross-device sync propagates multiple providers in priority order, updates, disables, and supports provider switching', () async {
    final sharedConfigs = <AdminProviderConfig>[
      const AdminProviderConfig(
        id: 'embed_secondary',
        name: 'Secondary Embed',
        enabled: true,
        supportedTypes: <String>['movie', 'tv'],
        supportedFormats: <String>['embedded_deferred'],
        priority: 50,
        publicSettings: <String, dynamic>{
          'spec_version': '1.0',
          'integration_type': 'dynamic_embed_template',
          'auth_mode': 'none',
          'api_base_url': 'https://secondary.example.org',
          'embed_template': <String, dynamic>{
            'require_authorized_endpoint': true,
            'default_source_type': 'embedded_deferred',
          },
        },
      ),
      const AdminProviderConfig(
        id: 'embed_primary',
        name: 'Primary Embed',
        enabled: true,
        supportedTypes: <String>['movie', 'tv'],
        supportedFormats: <String>['embedded_deferred'],
        priority: 10,
        publicSettings: <String, dynamic>{
          'spec_version': '1.0',
          'integration_type': 'dynamic_embed_template',
          'auth_mode': 'none',
          'api_base_url': 'https://primary.example.org',
          'embed_template': <String, dynamic>{
            'require_authorized_endpoint': true,
            'default_source_type': 'embedded_deferred',
          },
        },
      ),
    ];

    final sharedEndpoints = <AdminPlaybackEndpoint>[
      const AdminPlaybackEndpoint(
        id: 'embed_secondary_movie',
        providerId: 'embed_secondary',
        contentType: 'movie',
        apiBaseUrl: 'https://secondary.example.org',
        embedUrlTemplate:
            'https://secondary.example.org/embed/movie/{tmdb_id}',
        licensePolicy: 'explicit',
        enabled: true,
      ),
      const AdminPlaybackEndpoint(
        id: 'embed_primary_movie',
        providerId: 'embed_primary',
        contentType: 'movie',
        apiBaseUrl: 'https://primary.example.org',
        embedUrlTemplate: 'https://primary.example.org/embed/movie/{tmdb_id}',
        licensePolicy: 'explicit',
        enabled: true,
      ),
    ];

    final deviceBDb = AppDatabase(NativeDatabase.memory());
    addTearDown(deviceBDb.close);

    final deviceBRepo = RemoteProviderCatalogRepository(
      gateway: _FakeCatalogGateway(
        configs: sharedConfigs,
        endpoints: sharedEndpoints,
      ),
      cache: DriftProviderCatalogCache(database: deviceBDb),
      logger: StructuredAppLogger(verbose: false),
    );

    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(deviceBDb),
        appLoggerProvider.overrideWithValue(StructuredAppLogger(verbose: false)),
        remoteProviderCatalogRepositoryProvider.overrideWithValue(deviceBRepo),
      ],
    );
    addTearDown(container.dispose);

    await container.read(providerCatalogSyncProvider)();

    // Priority 10 (embed_primary) comes before priority 50 (embed_secondary)
    var configs = await container.read(
      authorizedEmbedConfigsProvider(
        (
          externalId: movie.externalId,
          provider: movie.provider,
          mediaType: movie.mediaType,
          title: movie.title,
          seasonNumber: null,
          episodeNumber: null,
        ),
      ).future,
    );
    expect(configs.map((c) => c.source.providerName).toList(), <String>[
      'Primary Embed',
      'Secondary Embed',
    ]);

    // Admin updates embed_primary URL and disables embed_secondary on Device A
    sharedEndpoints[1] = const AdminPlaybackEndpoint(
      id: 'embed_primary_movie',
      providerId: 'embed_primary',
      contentType: 'movie',
      apiBaseUrl: 'https://primary.example.org',
      embedUrlTemplate: 'https://primary.example.org/v2/movie/{tmdb_id}',
      licensePolicy: 'explicit',
      enabled: true,
    );
    sharedConfigs.removeWhere((c) => c.id == 'embed_secondary');

    // Device B re-syncs -> disabled provider removed, updated URL received
    await container.read(providerCatalogSyncProvider)();
    configs = await container.read(
      authorizedEmbedConfigsProvider(
        (
          externalId: movie.externalId,
          provider: movie.provider,
          mediaType: movie.mediaType,
          title: movie.title,
          seasonNumber: null,
          episodeNumber: null,
        ),
      ).future,
    );
    expect(configs.length, 1);
    expect(configs.single.source.providerName, 'Primary Embed');
    expect(
      configs.single.source.uri.toString(),
      'https://primary.example.org/v2/movie/550',
    );
  });
}
