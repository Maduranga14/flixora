import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../features/auth/data/auth_fetch_diagnostics.dart';
import '../logging/app_logger.dart';
import 'app_config.dart';

/// Outcome of attempting to initialize Supabase at startup.
class SupabaseBootstrapStatus {
  const SupabaseBootstrapStatus({
    required this.initialized,
    required this.configured,
    this.errorMessage,
  });

  final bool initialized;
  final bool configured;
  final String? errorMessage;

  bool get isGuestFallback => !initialized;
}

typedef SupabaseInitializer = Future<void> Function({
  required String url,
  required String anonKey,
});

/// Initializes Supabase when valid client configuration is provided, falling
/// back gracefully to guest/offline mode if unconfigured or initialization fails.
Future<SupabaseBootstrapStatus> initializeSupabaseGracefully({
  required AppConfig config,
  required AppLogger logger,
  SupabaseInitializer? initializer,
}) async {
  final normalizedUrl = AppConfig.normalizeSupabaseUrl(config.supabaseUrl);
  if (normalizedUrl.isEmpty || config.supabaseAnonKey.trim().isEmpty) {
    logger.info(
      'Supabase',
      'Supabase not configured; running in local guest mode.',
    );
    return const SupabaseBootstrapStatus(
      initialized: false,
      configured: false,
    );
  }

  final initFn = initializer ?? _defaultInitialize;
  try {
    await initFn(
      url: normalizedUrl,
      anonKey: config.supabaseAnonKey.trim(),
    );
    final host = Uri.tryParse(normalizedUrl)?.host ?? 'unknown';
    final hasProxyEnv = Platform.environment.containsKey('HTTPS_PROXY') ||
        Platform.environment.containsKey('https_proxy') ||
        Platform.environment.containsKey('HTTP_PROXY') ||
        Platform.environment.containsKey('http_proxy');
    logger.info(
      'Supabase',
      'Supabase client initialized (authEndpoint=https://$host/auth/v1, proxyEnv=$hasProxyEnv).',
    );
    return const SupabaseBootstrapStatus(
      initialized: true,
      configured: true,
    );
  } catch (e, st) {
    logger.warning(
      'Supabase',
      'Supabase initialization failed; continuing in local guest mode.',
      e,
      st,
    );
    return SupabaseBootstrapStatus(
      initialized: false,
      configured: true,
      errorMessage: StructuredAppLogger.redact(e.toString()),
    );
  }
}

Future<void> _defaultInitialize({
  required String url,
  required String anonKey,
}) async {
  await Supabase.initialize(
    url: url,
    publishableKey: anonKey,
    httpClient: kDebugMode ? DiagnosticHttpClient() : null,
  );
}
