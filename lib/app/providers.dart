import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/config/app_config.dart';
import '../core/database/app_database.dart';
import '../core/database/database_connection.dart';
import '../core/logging/app_logger.dart';
import '../core/network/dio_client.dart';
import '../core/platform/platform_info.dart';
import '../features/library/data/local_library_repository.dart';
import '../features/library/domain/library_repository.dart';
import '../features/sync/domain/cloud_sync_port.dart';

final appConfigProvider = Provider<AppConfig>((ref) {
  return AppConfig.fromEnvironment();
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

final libraryRepositoryProvider = Provider<LibraryRepository>((ref) {
  return LocalLibraryRepository(
    database: ref.watch(appDatabaseProvider),
    logger: ref.watch(appLoggerProvider),
  );
});

final cloudSyncPortProvider = Provider<CloudSyncPort>((ref) {
  return const NoOpCloudSyncPort();
});
