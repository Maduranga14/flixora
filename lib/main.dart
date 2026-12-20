import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';

import 'app/app.dart';
import 'app/providers.dart';
import 'core/config/app_config.dart';
import 'core/config/supabase_bootstrap.dart';
import 'core/logging/app_logger.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  final config = AppConfig.fromEnvironment();
  final logger = StructuredAppLogger(verbose: config.enableVerboseLogging);
  final supabaseStatus = await initializeSupabaseGracefully(
    config: config,
    logger: logger,
  );

  runApp(
    ProviderScope(
      overrides: [
        appConfigProvider.overrideWithValue(config),
        appLoggerProvider.overrideWithValue(logger),
        supabaseBootstrapStatusProvider.overrideWithValue(supabaseStatus),
      ],
      child: const FlixoraApp(),
    ),
  );
}
