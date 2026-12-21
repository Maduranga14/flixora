import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/database/app_database.dart';
import '../../../../core/logging/app_logger.dart';
import '../../../dashboard/domain/admin_dashboard_models.dart';
import '../../domain/dynamic_provider_spec.dart';
import '../../domain/dynamic_provider_spec_validator.dart';
import '../../domain/streaming_provider_registry.dart';
import 'dynamic_embed_source_provider.dart';
import 'dynamic_http_source_provider.dart';

/// Read-only gateway fetching enabled `provider_configs` and
/// `authorized_playback_endpoints`. Never queries `provider_secrets`.
abstract interface class RemoteProviderCatalogGateway {
  Future<List<AdminProviderConfig>> fetchEnabledConfigs();
  Future<List<AdminPlaybackEndpoint>> fetchEnabledEndpoints();
}

/// Supabase implementation of [RemoteProviderCatalogGateway] using existing
/// public/authenticated RLS policies.
class SupabaseRemoteProviderCatalogGateway
    implements RemoteProviderCatalogGateway {
  const SupabaseRemoteProviderCatalogGateway(this._client);

  final SupabaseClient _client;

  @override
  Future<List<AdminProviderConfig>> fetchEnabledConfigs() async {
    final rows = await _client
        .from('provider_configs')
        .select(
          'id,name,description,enabled,supported_types,supported_formats,'
          'public_settings,priority,last_health_status,last_health_checked_at,'
          'last_error,updated_at,updated_by',
        )
        .eq('enabled', true)
        .order('priority', ascending: true)
        .order('id', ascending: true);

    return (rows as List)
        .whereType<Map>()
        .map((e) => AdminProviderConfig.fromJson(Map<String, dynamic>.from(e)))
        .toList(growable: false);
  }

  @override
  Future<List<AdminPlaybackEndpoint>> fetchEnabledEndpoints() async {
    final rows = await _client
        .from('authorized_playback_endpoints')
        .select(
          'id,provider_id,content_type,api_base_url,embed_url_template,'
          'feed_endpoints,license_policy,enabled,updated_at',
        )
        .eq('enabled', true)
        .order('provider_id', ascending: true)
        .order('id', ascending: true);

    return (rows as List)
        .whereType<Map>()
        .map((e) => AdminPlaybackEndpoint.fromJson(Map<String, dynamic>.from(e)))
        .toList(growable: false);
  }
}

/// Local cache abstraction for offline provider catalog fallback.
abstract interface class ProviderCatalogCache {
  Future<String?> readRawCatalog();
  Future<void> writeRawCatalog(String jsonPayload);
}

/// Stores the last valid sanitized public provider catalog in Drift's
/// [SourcePreferences] table.
class DriftProviderCatalogCache implements ProviderCatalogCache {
  DriftProviderCatalogCache({
    required AppDatabase database,
    DateTime Function()? clock,
  })  : _db = database,
        _clock = clock ?? (() => DateTime.now().toUtc());

  final AppDatabase _db;
  final DateTime Function() _clock;

  static const String _cacheKey = 'dynamic.provider_catalog.v1';

  @override
  Future<String?> readRawCatalog() async {
    final row = await (_db.select(_db.sourcePreferences)
          ..where((t) => t.key.equals(_cacheKey)))
        .getSingleOrNull();
    return row?.value;
  }

  @override
  Future<void> writeRawCatalog(String jsonPayload) async {
    await _db.into(_db.sourcePreferences).insertOnConflictUpdate(
          SourcePreferencesCompanion.insert(
            key: _cacheKey,
            value: jsonPayload,
            updatedAt: _clock(),
          ),
        );
  }
}

/// Synchronizes validated, authorized dynamic providers from Supabase with
/// offline Drift cache fallback.
class RemoteProviderCatalogRepository {
  RemoteProviderCatalogRepository({
    required this.gateway,
    required this.cache,
    required this.logger,
  });

  final RemoteProviderCatalogGateway? gateway;
  final ProviderCatalogCache cache;
  final AppLogger logger;

  /// Loads, matches, and validates enabled providers and their enabled
  /// authorized endpoints. Falls back to the last valid cached catalog on
  /// network/remote errors or when offline.
  Future<List<DynamicProviderRegistration>> loadCatalog() async {
    if (gateway != null) {
      try {
        final configs = await gateway!.fetchEnabledConfigs();
        final endpoints = await gateway!.fetchEnabledEndpoints();
        final registrations = _buildRegistrations(configs, endpoints);
        await _persistCache(configs, endpoints);
        return registrations;
      } catch (e) {
        logger.warning(
          'ProviderCatalog',
          'Remote provider catalog fetch failed; using offline cache if available',
        );
      }
    }

    return _loadFromCache();
  }

  /// Registers validated `dynamic_http_json` (`auth_mode: none`) providers
  /// into [registry] and applies priority/enabled metadata to native providers.
  Future<List<DynamicProviderRegistration>> registerInto(
    StreamingProviderRegistry registry, {
    required Dio dio,
  }) async {
    final registrations = await loadCatalog();
    final activeDynamicIds = registrations
        .where((r) => r.spec.integrationType != ProviderIntegrationType.native)
        .map((r) => r.config.id)
        .toSet();

    for (final existing in registry.registeredAdapters.toList(growable: false)) {
      if (existing is DynamicHttpSourceProvider ||
          existing is DynamicEmbedSourceProvider) {
        final id = existing.providerConfig.providerId;
        if (!activeDynamicIds.contains(id)) {
          registry.unregister(id);
        }
      }
    }

    for (final reg in registrations) {
      if (reg.spec.integrationType == ProviderIntegrationType.native) {
        final existing = registry.getConfig(reg.config.id);
        if (existing != null) {
          registry.updateConfig(
            existing.copyWith(
              enabled: reg.config.enabled,
              priority: reg.config.priority,
            ),
          );
        }
        continue;
      }

      if (reg.spec.integrationType == ProviderIntegrationType.dynamicHttpJson &&
          reg.spec.authMode == ProviderAuthMode.none) {
        registry.register(
          DynamicHttpSourceProvider(
            registration: reg,
            dio: dio,
            logger: logger,
          ),
        );
      } else if (reg.spec.integrationType ==
              ProviderIntegrationType.dynamicEmbedTemplate &&
          reg.spec.authMode == ProviderAuthMode.none) {
        registry.register(
          DynamicEmbedSourceProvider(
            registration: reg,
            logger: logger,
          ),
        );
      }
    }
    return registrations;
  }

  List<DynamicProviderRegistration> _buildRegistrations(
    List<AdminProviderConfig> configs,
    List<AdminPlaybackEndpoint> endpoints,
  ) {
    final endpointsByProvider = <String, List<AdminPlaybackEndpoint>>{};
    for (final ep in endpoints) {
      if (!ep.enabled) continue;
      if (!DynamicProviderSpecValidator.isAuthorizedLicensePolicy(
        ep.licensePolicy,
      )) {
        logger.warning(
          'ProviderCatalog',
          'Excluded unverified endpoint ${ep.id} for provider ${ep.providerId}',
        );
        continue;
      }
      if (!DynamicProviderSpecValidator.isSafeHttpsUrl(ep.apiBaseUrl) ||
          !DynamicProviderSpecValidator.isSafeHttpsUrl(
            ep.embedUrlTemplate,
            allowTemplatePlaceholders: true,
          )) {
        logger.warning(
          'ProviderCatalog',
          'Excluded unsafe endpoint ${ep.id} for provider ${ep.providerId}',
        );
        continue;
      }
      endpointsByProvider
          .putIfAbsent(ep.providerId, () => <AdminPlaybackEndpoint>[])
          .add(ep);
    }

    final registrations = <DynamicProviderRegistration>[];
    for (final cfg in configs) {
      if (!cfg.enabled) continue;
      if (cfg.publicSettings.isEmpty) continue;

      final specRes = DynamicProviderSpecValidator.validatePublicSettings(
        cfg.publicSettings,
      );
      if (specRes.isFailure) {
        logger.warning(
          'ProviderCatalog',
          'Excluded invalid provider ${cfg.id}: ${specRes.failureOrNull!.code}',
        );
        continue;
      }

      final spec = specRes.valueOrNull!;
      final matchingEndpoints =
          endpointsByProvider[cfg.id] ?? const <AdminPlaybackEndpoint>[];
      if (spec.integrationType != ProviderIntegrationType.native &&
          matchingEndpoints.isEmpty) {
        logger.warning(
          'ProviderCatalog',
          'Excluded provider ${cfg.id}: no enabled authorized endpoints',
        );
        continue;
      }

      registrations.add(
        DynamicProviderRegistration(
          config: cfg,
          spec: spec,
          endpoints: matchingEndpoints,
        ),
      );
    }

    registrations.sort((a, b) {
      final p = a.config.priority.compareTo(b.config.priority);
      return p != 0 ? p : a.config.id.compareTo(b.config.id);
    });
    return registrations;
  }

  Future<void> _persistCache(
    List<AdminProviderConfig> configs,
    List<AdminPlaybackEndpoint> endpoints,
  ) async {
    try {
      final payload = jsonEncode(<String, dynamic>{
        'configs': configs
            .map((c) => <String, dynamic>{
                  'id': c.id,
                  'name': c.name,
                  'description': c.description,
                  'enabled': c.enabled,
                  'supported_types': c.supportedTypes,
                  'supported_formats': c.supportedFormats,
                  'public_settings': c.publicSettings,
                  'priority': c.priority,
                })
            .toList(),
        'endpoints': endpoints
            .map((e) => <String, dynamic>{
                  'id': e.id,
                  'provider_id': e.providerId,
                  'content_type': e.contentType,
                  'api_base_url': e.apiBaseUrl,
                  'embed_url_template': e.embedUrlTemplate,
                  'feed_endpoints': e.feedEndpoints,
                  'license_policy': e.licensePolicy,
                  'enabled': e.enabled,
                })
            .toList(),
      });
      await cache.writeRawCatalog(payload);
    } catch (_) {
      logger.warning('ProviderCatalog', 'Failed writing offline provider cache');
    }
  }

  Future<List<DynamicProviderRegistration>> _loadFromCache() async {
    try {
      final raw = await cache.readRawCatalog();
      if (raw == null || raw.trim().isEmpty) {
        return const <DynamicProviderRegistration>[];
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const <DynamicProviderRegistration>[];

      final rawConfigs = decoded['configs'];
      final rawEndpoints = decoded['endpoints'];
      if (rawConfigs is! List || rawEndpoints is! List) {
        return const <DynamicProviderRegistration>[];
      }

      final configs = rawConfigs
          .whereType<Map>()
          .map((e) => AdminProviderConfig.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      final endpoints = rawEndpoints
          .whereType<Map>()
          .map(
            (e) => AdminPlaybackEndpoint.fromJson(Map<String, dynamic>.from(e)),
          )
          .toList();
      return _buildRegistrations(configs, endpoints);
    } catch (_) {
      logger.warning('ProviderCatalog', 'Ignoring corrupt offline provider cache');
      return const <DynamicProviderRegistration>[];
    }
  }
}
