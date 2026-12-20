import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/config/app_config.dart';
import '../core/config/supabase_bootstrap.dart';
import '../core/database/app_database.dart';
import '../core/database/database_connection.dart';
import '../core/logging/app_logger.dart';
import '../core/network/dio_client.dart';
import '../core/platform/platform_info.dart';
import '../features/auth/presentation/providers/auth_providers.dart';
import '../features/library/data/local_library_repository.dart';
import '../features/library/domain/library_models.dart';
import '../features/library/domain/library_repository.dart';
import '../features/sync/data/cloud_sync_remote_gateway.dart';
import '../features/sync/data/connectivity_sync_observer.dart';
import '../features/sync/data/supabase_cloud_sync_adapter.dart';
import '../features/sync/data/supabase_cloud_sync_gateway.dart';
import '../features/sync/domain/cloud_sync_port.dart';

final appConfigProvider = Provider<AppConfig>((ref) {
  return AppConfig.fromEnvironment();
});

final supabaseBootstrapStatusProvider = Provider<SupabaseBootstrapStatus>((ref) {
  final config = ref.watch(appConfigProvider);
  return SupabaseBootstrapStatus(
    initialized: false,
    configured: config.hasSupabaseConfig,
  );
});

final appLoggerProvider = Provider<AppLogger>((ref) {
  final config = ref.watch(appConfigProvider);
  return StructuredAppLogger(verbose: config.enableVerboseLogging);
});

final platformInfoProvider = Provider<PlatformInfo>((ref) {
  return PlatformInfo.detect();
});

final dioProvider = Provider<Dio>((ref) {
  final config = ref.watch(appConfigProvider);
  final logger = ref.watch(appLoggerProvider);
  final dio = DioClientFactory(config: config, logger: logger).create();
  ref.onDispose(dio.close);
  return dio;
});

final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase(openAppDatabaseConnection());
  ref.onDispose(db.close);
  return db;
});

/// Active account identifier for scoping user-owned local data.
///
/// Reflects the authenticated Supabase user ID or [kGuestAccountId] (`'guest'`).
final activeAccountIdProvider = Provider<String>((ref) {
  final account = ref.watch(currentAuthAccountProvider);
  return account.isGuest ? kGuestAccountId : account.id;
});

final libraryRepositoryProvider = Provider<LibraryRepository>((ref) {
  final accountId = ref.watch(activeAccountIdProvider);
  return LocalLibraryRepository(
    database: ref.watch(appDatabaseProvider),
    logger: ref.watch(appLoggerProvider),
    activeAccountId: accountId,
    onAuthenticatedMutation: accountId == kGuestAccountId
        ? null
        : () => ref.read(cloudSyncPortProvider).scheduleDebouncedSync(),
  );
});

final cloudSyncRemoteGatewayProvider = Provider<CloudSyncRemoteGateway?>((ref) {
  final bootstrap = ref.watch(supabaseBootstrapStatusProvider);
  if (!bootstrap.initialized) return null;
  return SupabaseCloudSyncGateway(client: Supabase.instance.client);
});

final cloudSyncPortProvider = Provider<CloudSyncPort>((ref) {
  final gateway = ref.watch(cloudSyncRemoteGatewayProvider);
  if (gateway == null) {
    return const NoOpCloudSyncPort();
  }

  final adapter = SupabaseCloudSyncAdapter(
    database: ref.watch(appDatabaseProvider),
    gateway: gateway,
    logger: ref.watch(appLoggerProvider),
    activeAccountIdReader: () => ref.read(activeAccountIdProvider),
  );
  ref.onDispose(adapter.dispose);
  return adapter;
});

final connectivitySyncObserverProvider =
    Provider<ConnectivitySyncObserver>((ref) {
  final config = ref.watch(appConfigProvider);
  final host = Uri.tryParse(config.supabaseUrl)?.host;
  final observer = ConnectivitySyncObserver(
    database: ref.watch(appDatabaseProvider),
    cloudSyncPort: ref.watch(cloudSyncPortProvider),
    activeAccountIdReader: () => ref.read(activeAccountIdProvider),
    logger: ref.watch(appLoggerProvider),
    probeHost: host,
  );
  observer.start();
  ref.onDispose(observer.dispose);
  return observer;
});
