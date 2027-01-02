import 'dart:convert';

import 'package:flutter/material.dart';

import '../../../discovery/presentation/widgets/media_details_chrome.dart';
import '../../../embed_demo/domain/embed_provider.dart';
import '../../../playback/domain/dynamic_provider_spec.dart';
import '../../../playback/domain/dynamic_provider_spec_validator.dart';
import '../../domain/admin_dashboard_models.dart';
import '../../domain/dynamic_provider_preview.dart';

class ProviderFormResult {
  const ProviderFormResult({
    required this.config,
    this.endpoints = const <AdminPlaybackEndpoint>[],
  });

  final AdminProviderConfig config;
  final List<AdminPlaybackEndpoint> endpoints;
}

/// Structured configuration dialog for native, `dynamic_http_json`, and
/// `dynamic_embed_template` providers.
class DynamicProviderFormDialog extends StatefulWidget {
  const DynamicProviderFormDialog({
    super.key,
    this.initial,
    this.initialEndpoints = const <AdminPlaybackEndpoint>[],
    this.existingIds = const <String>{},
  });

  final AdminProviderConfig? initial;
  final List<AdminPlaybackEndpoint> initialEndpoints;
  final Set<String> existingIds;

  @override
  State<DynamicProviderFormDialog> createState() =>
      _DynamicProviderFormDialogState();
}

class _DynamicProviderFormDialogState extends State<DynamicProviderFormDialog> {
  static final RegExp _idRegex = RegExp(r'^[a-z0-9][a-z0-9_-]{0,63}$');
  static const List<String> _allTypes = <String>['movie', 'tv', 'anime'];
  static const List<String> _allFormats = <String>[
    'direct_http',
    'hls',
    'embedded_deferred',
    'embed',
    'mp4',
  ];
  static const List<String> _licensePolicies = <String>[
    'explicit',
    'explicit_verified',
    'authorized',
    'partner_authorized',
    'public_domain_verified',
    'cc_by_verified',
    'unverified',
    'pending',
    'restricted',
  ];

  final _formKey = GlobalKey<FormState>();

  // Identity & metadata
  late final TextEditingController _idController;
  late final TextEditingController _nameController;
  late final TextEditingController _descController;
  late final TextEditingController _priorityController;
  late bool _enabled;
  late Set<String> _selectedTypes;
  late Set<String> _selectedFormats;

  // Dynamic spec header
  late String _integrationMode; // 'legacy', 'native', 'dynamic_http_json', 'dynamic_embed_template'
  late ProviderAuthMode _authMode;
  late String _nativeAdapterKey;
  late final TextEditingController _apiBaseUrlController;
  late final TextEditingController _timeoutController;
  late final TextEditingController _maxBytesController;
  late final TextEditingController _maxResultsController;
  late String _licensePolicy;

  // HTTP request
  late DynamicHttpMethod _httpMethod;
  late final TextEditingController _pathTemplateController;
  late final TextEditingController _queryTemplateController;
  late final TextEditingController _bodyTemplateController;
  late final TextEditingController _headersController;
  late bool _paginationEnabled;
  late DynamicPaginationMode _paginationMode;
  late final TextEditingController _paginationParamController;
  late int _paginationStartPage;

  // Response mapping & preview
  late final TextEditingController _successPathController;
  late final TextEditingController _successEqualsController;
  late final TextEditingController _itemsPathController;
  late final TextEditingController _urlPathController;
  late final TextEditingController _sourceIdPathController;
  late final TextEditingController _titlePathController;
  late final TextEditingController _qualityPathController;
  late final TextEditingController _formatHintPathController;
  late final TextEditingController _subtitlesPathController;
  late final TextEditingController _subtitleUrlPathController;
  late final TextEditingController _subtitleLangPathController;
  late final TextEditingController _subtitleLabelPathController;
  late FormatDetectionStrategy _formatStrategy;
  late String _fixedFormat;
  late final TextEditingController _valueMapController;
  late final TextEditingController _sampleJsonController;
  DynamicMappingPreviewResult? _previewResult;

  // Embed templates & 5 feed endpoints
  late final TextEditingController _movieEmbedTplController;
  late final TextEditingController _tvEmbedTplController;
  late final TextEditingController _animeEmbedTplController;
  late final TextEditingController _allowedOriginsController;
  late final TextEditingController _allowedSubframeOriginsController;
  late final TextEditingController _adOverlaySelectorsController;
  late bool _embedAllowJavaScript;
  late bool _embedBlockPopups;
  late bool _embedBlockAdOverlays;
  late bool _embedAllowSubframeHttps;
  late EmbedMode _embedMode;
  late _FeedControllers _movieNewFeed;
  late _FeedControllers _movieAddFeed;
  late _FeedControllers _tvNewFeed;
  late _FeedControllers _tvAddFeed;
  late _FeedControllers _episodeLatestFeed;

  String? _validationError;

  bool get _isEditing => widget.initial != null;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    final settings = initial?.publicSettings ?? const <String, dynamic>{};
    DynamicProviderSpec? parsedSpec;
    if (settings.isNotEmpty && settings['spec_version'] == '1.0') {
      try {
        parsedSpec = DynamicProviderSpec.fromJson(settings);
      } catch (_) {}
    }

    _idController = TextEditingController(text: initial?.id ?? '');
    _nameController = TextEditingController(text: initial?.name ?? '');
    _descController = TextEditingController(text: initial?.description ?? '');
    _priorityController = TextEditingController(
      text: '${initial?.priority ?? 100}',
    );
    _enabled = initial?.enabled ?? true;
    _selectedTypes = Set<String>.from(
      initial?.supportedTypes ?? const <String>['movie', 'tv'],
    );
    _selectedFormats = Set<String>.from(
      initial?.supportedFormats ?? const <String>['embed'],
    );

    if (parsedSpec != null) {
      _integrationMode = parsedSpec.integrationType.wireValue;
    } else if (initial != null) {
      _integrationMode = 'legacy';
    } else {
      _integrationMode = 'legacy';
    }

    _authMode = parsedSpec?.authMode ?? ProviderAuthMode.none;
    _nativeAdapterKey = parsedSpec?.nativeAdapterKey ?? 'internet_archive';

    final endpoints = widget.initialEndpoints;
    final firstEndpoint = endpoints.isNotEmpty ? endpoints.first : null;
    _apiBaseUrlController = TextEditingController(
      text: parsedSpec?.apiBaseUrl ?? firstEndpoint?.apiBaseUrl ?? '',
    );
    _timeoutController = TextEditingController(
      text: '${parsedSpec?.limits.timeoutMs ?? 8000}',
    );
    _maxBytesController = TextEditingController(
      text: '${parsedSpec?.limits.maxResponseBytes ?? 524288}',
    );
    _maxResultsController = TextEditingController(
      text: '${parsedSpec?.limits.maxResults ?? 20}',
    );
    _licensePolicy = firstEndpoint?.licensePolicy ?? 'explicit';

    // HTTP request
    final req = parsedSpec?.request;
    _httpMethod = req?.method ?? DynamicHttpMethod.get;
    _pathTemplateController = TextEditingController(
      text: req?.pathTemplate ?? '/v2/sources/{media_type}/{tmdb_id}',
    );
    _queryTemplateController = TextEditingController(
      text: _formatKeyValueLines(req?.queryTemplate ?? const <String, String>{}),
    );
    _bodyTemplateController = TextEditingController(
      text: req?.bodyTemplate != null ? jsonEncode(req!.bodyTemplate) : '',
    );
    _headersController = TextEditingController(
      text: _formatKeyValueLines(req?.headers ?? const <String, String>{}),
    );
    _paginationEnabled = req?.pagination.enabled ?? false;
    _paginationMode = req?.pagination.mode ?? DynamicPaginationMode.query;
    _paginationParamController = TextEditingController(
      text: req?.pagination.paramName ?? 'page',
    );
    _paginationStartPage = req?.pagination.startPage ?? 1;

    // Response mapping
    final map = parsedSpec?.responseMapping;
    _successPathController = TextEditingController(
      text: map?.successCheck?.path ?? '',
    );
    _successEqualsController = TextEditingController(
      text: map?.successCheck?.equals.toString() ?? '',
    );
    _itemsPathController = TextEditingController(
      text: map?.itemsPath ?? 'data.streams',
    );
    _urlPathController = TextEditingController(
      text: map?.fields.url ?? 'playback.url',
    );
    _sourceIdPathController = TextEditingController(
      text: map?.fields.sourceId ?? '',
    );
    _titlePathController = TextEditingController(
      text: map?.fields.title ?? '',
    );
    _qualityPathController = TextEditingController(
      text: map?.fields.quality ?? '',
    );
    _formatHintPathController = TextEditingController(
      text: map?.fields.formatHint ?? '',
    );
    _subtitlesPathController = TextEditingController(
      text: map?.fields.subtitlesPath ?? '',
    );
    _subtitleUrlPathController = TextEditingController(
      text: map?.fields.subtitleUrl ?? '',
    );
    _subtitleLangPathController = TextEditingController(
      text: map?.fields.subtitleLang ?? '',
    );
    _subtitleLabelPathController = TextEditingController(
      text: map?.fields.subtitleLabel ?? '',
    );
    _formatStrategy =
        map?.formatDetection.strategy ?? FormatDetectionStrategy.auto;
    _fixedFormat = map?.formatDetection.fixedFormat != null
        ? sourceTypeToSpecWire(map!.formatDetection.fixedFormat!)
        : 'hls';
    _valueMapController = TextEditingController(
      text: _formatKeyValueLines(
        map?.formatDetection.valueMap.map(
              (k, v) => MapEntry<String, String>(k, sourceTypeToSpecWire(v)),
            ) ??
            const <String, String>{},
      ),
    );
    _sampleJsonController = TextEditingController();

    // Embed templates & feeds
    AdminPlaybackEndpoint? epFor(String type) {
      for (final e in endpoints) {
        if (e.contentType == type) return e;
      }
      return null;
    }

    _movieEmbedTplController = TextEditingController(
      text: epFor('movie')?.embedUrlTemplate ?? '',
    );
    _tvEmbedTplController = TextEditingController(
      text: epFor('tv')?.embedUrlTemplate ?? '',
    );
    _animeEmbedTplController = TextEditingController(
      text: epFor('anime')?.embedUrlTemplate ?? '',
    );
    _allowedOriginsController = TextEditingController(
      text: (parsedSpec?.embedTemplate?.allowedOrigins ?? const <String>[])
          .join(', '),
    );
    _allowedSubframeOriginsController = TextEditingController(
      text:
          (parsedSpec?.embedTemplate?.allowedSubframeOrigins ?? const <String>[])
              .join(', '),
    );
    _adOverlaySelectorsController = TextEditingController(
      text:
          (parsedSpec?.embedTemplate?.adOverlaySelectors ?? const <String>[])
              .join('\n'),
    );
    _embedAllowJavaScript = parsedSpec?.embedTemplate?.allowJavaScript ?? false;
    _embedBlockPopups = parsedSpec?.embedTemplate?.blockPopups ?? false;
    _embedBlockAdOverlays =
        parsedSpec?.embedTemplate?.blockAdOverlays ?? false;
    _embedAllowSubframeHttps =
        parsedSpec?.embedTemplate?.allowSubframeHttps ?? false;
    _embedMode =
        parsedSpec?.embedTemplate?.embedMode ?? EmbedMode.directNavigation;

    final feeds = firstEndpoint?.feedEndpoints ?? const <String, dynamic>{};
    _movieNewFeed = _FeedControllers.fromJson(
      feeds['movie_new'],
      defaultPath: '/vapi/movie/new/{page}',
      defaultPagination: true,
    );
    _movieAddFeed = _FeedControllers.fromJson(
      feeds['movie_add'],
      defaultPath: '/vapi/movie/add',
      defaultPagination: false,
    );
    _tvNewFeed = _FeedControllers.fromJson(
      feeds['tv_new'],
      defaultPath: '/vapi/tv/new',
      defaultPagination: false,
    );
    _tvAddFeed = _FeedControllers.fromJson(
      feeds['tv_add'],
      defaultPath: '/vapi/tv/add/{page}',
      defaultPagination: true,
    );
    _episodeLatestFeed = _FeedControllers.fromJson(
      feeds['episode_latest'],
      defaultPath: '/vapi/episode/latest',
      defaultPagination: false,
    );
  }

  @override
  void dispose() {
    _idController.dispose();
    _nameController.dispose();
    _descController.dispose();
    _priorityController.dispose();
    _apiBaseUrlController.dispose();
    _timeoutController.dispose();
    _maxBytesController.dispose();
    _maxResultsController.dispose();
    _pathTemplateController.dispose();
    _queryTemplateController.dispose();
    _bodyTemplateController.dispose();
    _headersController.dispose();
    _paginationParamController.dispose();
    _successPathController.dispose();
    _successEqualsController.dispose();
    _itemsPathController.dispose();
    _urlPathController.dispose();
    _sourceIdPathController.dispose();
    _titlePathController.dispose();
    _qualityPathController.dispose();
    _formatHintPathController.dispose();
    _subtitlesPathController.dispose();
    _subtitleUrlPathController.dispose();
    _subtitleLangPathController.dispose();
    _subtitleLabelPathController.dispose();
    _valueMapController.dispose();
    _sampleJsonController.dispose();
    _movieEmbedTplController.dispose();
    _tvEmbedTplController.dispose();
    _animeEmbedTplController.dispose();
    _allowedOriginsController.dispose();
    _allowedSubframeOriginsController.dispose();
    _adOverlaySelectorsController.dispose();
    _movieNewFeed.dispose();
    _movieAddFeed.dispose();
    _tvNewFeed.dispose();
    _tvAddFeed.dispose();
    _episodeLatestFeed.dispose();
    super.dispose();
  }

  DynamicResponseMapping? _buildResponseMapping() {
    final itemsPath = _itemsPathController.text.trim();
    final urlPath = _urlPathController.text.trim();
    if (itemsPath.isEmpty || urlPath.isEmpty) return null;

    DynamicSuccessCheck? successCheck;
    final sPath = _successPathController.text.trim();
    final sEq = _successEqualsController.text.trim();
    if (sPath.isNotEmpty && sEq.isNotEmpty) {
      final Object eqVal = int.tryParse(sEq) ??
          (sEq == 'true'
              ? true
              : sEq == 'false'
                  ? false
                  : sEq);
      successCheck = DynamicSuccessCheck(path: sPath, equals: eqVal);
    }

    final valueMap = <String, dynamic>{};
    for (final entry in _parseKeyValueLines(_valueMapController.text).entries) {
      valueMap[entry.key] = entry.value;
    }

    final formatDetection = DynamicFormatDetection.tryFromJson(<String, dynamic>{
      'strategy': _formatStrategy.wireValue,
      if (_formatStrategy == FormatDetectionStrategy.fixed)
        'fixed_format': _fixedFormat,
      if (_formatStrategy == FormatDetectionStrategy.fieldMap)
        'value_map': valueMap,
    });
    if (formatDetection == null) return null;

    return DynamicResponseMapping(
      itemsPath: itemsPath,
      successCheck: successCheck,
      fields: DynamicResponseFieldMappings(
        url: urlPath,
        sourceId: _opt(_sourceIdPathController.text),
        title: _opt(_titlePathController.text),
        quality: _opt(_qualityPathController.text),
        formatHint: _opt(_formatHintPathController.text),
        subtitlesPath: _opt(_subtitlesPathController.text),
        subtitleUrl: _opt(_subtitleUrlPathController.text),
        subtitleLang: _opt(_subtitleLangPathController.text),
        subtitleLabel: _opt(_subtitleLabelPathController.text),
      ),
      formatDetection: formatDetection,
    );
  }

  void _runSamplePreview() {
    final mapping = _buildResponseMapping();
    if (mapping == null) {
      setState(() {
        _previewResult = const DynamicMappingPreviewResult(
          errorMessage: 'Provide valid items_path, url path, and format detection.',
        );
      });
      return;
    }
    final maxResults = int.tryParse(_maxResultsController.text.trim()) ?? 20;
    setState(() {
      _previewResult = DynamicProviderPreviewEvaluator.evaluate(
        sampleJsonText: _sampleJsonController.text,
        mapping: mapping,
        maxResults: maxResults.clamp(1, 50),
      );
    });
  }

  void _submit() {
    setState(() => _validationError = null);
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final priority = int.parse(_priorityController.text.trim());
    final initial = widget.initial;
    final id = _idController.text.trim();

    if (_integrationMode == 'legacy') {
      final config = AdminProviderConfig(
        id: id,
        name: _nameController.text.trim(),
        description: _descController.text.trim(),
        enabled: _enabled,
        supportedTypes: _selectedTypes.toList(growable: false),
        supportedFormats: _selectedFormats.toList(growable: false),
        publicSettings: initial?.publicSettings ?? const <String, dynamic>{},
        priority: priority,
        lastHealthStatus: initial?.lastHealthStatus ?? 'unknown',
        lastHealthCheckedAt: initial?.lastHealthCheckedAt,
        lastError: initial?.lastError,
      );
      Navigator.of(context).pop(ProviderFormResult(config: config));
      return;
    }

    final timeoutMs = int.tryParse(_timeoutController.text.trim()) ?? 8000;
    final maxBytes = int.tryParse(_maxBytesController.text.trim()) ?? 524288;
    final maxResults = int.tryParse(_maxResultsController.text.trim()) ?? 20;
    final apiBaseUrl = _opt(_apiBaseUrlController.text);

    final settingsMap = <String, dynamic>{
      'spec_version': '1.0',
      'integration_type': _integrationMode,
      'auth_mode': _authMode.wireValue,
      'api_base_url': ?apiBaseUrl,
      'limits': <String, dynamic>{
        'timeout_ms': timeoutMs,
        'max_response_bytes': maxBytes,
        'max_results': maxResults,
        'max_redirects': 0,
      },
    };

    if (_integrationMode == 'native') {
      settingsMap['native_adapter_key'] = _nativeAdapterKey;
    } else if (_integrationMode == 'dynamic_http_json') {
      Map<String, dynamic>? bodyMap;
      final rawBody = _bodyTemplateController.text.trim();
      if (_httpMethod == DynamicHttpMethod.post && rawBody.isNotEmpty) {
        try {
          final parsed = jsonDecode(rawBody);
          if (parsed is! Map) {
            setState(() {
              _validationError = 'POST body template must be a JSON object.';
            });
            return;
          }
          bodyMap = Map<String, dynamic>.from(parsed);
        } catch (_) {
          setState(() {
            _validationError = 'POST body template is not valid JSON.';
          });
          return;
        }
      } else if (_httpMethod == DynamicHttpMethod.get && rawBody.isNotEmpty) {
        setState(() {
          _validationError = 'GET requests cannot include a POST body template.';
        });
        return;
      }

      final mapping = _buildResponseMapping();
      if (mapping == null) {
        setState(() {
          _validationError =
              'Provide valid response_mapping fields (items_path, url, format_detection).';
        });
        return;
      }

      settingsMap['request'] = <String, dynamic>{
        'method': _httpMethod.wireValue,
        'path_template': _pathTemplateController.text.trim(),
        if (_queryTemplateController.text.trim().isNotEmpty)
          'query_template': _parseKeyValueLines(_queryTemplateController.text),
        'body_template': ?bodyMap,
        if (_headersController.text.trim().isNotEmpty)
          'headers': _parseKeyValueLines(_headersController.text),
        'pagination': <String, dynamic>{
          'enabled': _paginationEnabled,
          'mode': _paginationMode.wireValue,
          'param_name': _paginationParamController.text.trim().isEmpty
              ? 'page'
              : _paginationParamController.text.trim(),
          'start_page': _paginationStartPage,
        },
      };
      settingsMap['response_mapping'] = mapping.toJson();
    } else if (_integrationMode == 'dynamic_embed_template') {
      final origins = _allowedOriginsController.text
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      final subframeOrigins = _embedAllowSubframeHttps
          ? _allowedSubframeOriginsController.text
              .split(',')
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList()
          : const <String>[];
      if (_embedAllowSubframeHttps && subframeOrigins.isEmpty) {
        setState(() {
          _validationError =
              'Enter at least one exact HTTPS subframe origin when subframes are enabled.';
        });
        return;
      }
      final adSelectors = _adOverlaySelectorsController.text
          .split('\n')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      settingsMap['embed_template'] = <String, dynamic>{
        'require_authorized_endpoint': true,
        'default_source_type': 'embedded_deferred',
        if (origins.isNotEmpty) 'allowed_origins': origins,
        if (_embedAllowJavaScript) 'allow_javascript': true,
        if (_embedBlockPopups) 'block_popups': true,
        if (_embedBlockAdOverlays) 'block_ad_overlays': true,
        if (_embedBlockAdOverlays && adSelectors.isNotEmpty)
          'ad_overlay_selectors': adSelectors,
        if (_embedAllowSubframeHttps) 'allow_subframe_https': true,
        if (subframeOrigins.isNotEmpty)
          'allowed_subframe_origins': subframeOrigins,
        if (_embedMode != EmbedMode.directNavigation)
          'embed_mode': _embedMode.wireValue,
      };
    }

    final specResult =
        DynamicProviderSpecValidator.validatePublicSettings(settingsMap);
    if (specResult.isFailure) {
      setState(() {
        _validationError = specResult.failureOrNull!.message;
      });
      return;
    }

    final endpoints = <AdminPlaybackEndpoint>[];
    if (_integrationMode == 'dynamic_http_json' ||
        _integrationMode == 'dynamic_embed_template') {
      if (_selectedTypes.isEmpty) {
        setState(() {
          _validationError = 'Select at least one supported content type.';
        });
        return;
      }

      if (apiBaseUrl == null ||
          !DynamicProviderSpecValidator.isSafeHttpsUrl(apiBaseUrl)) {
        setState(() {
          _validationError =
              'A safe HTTPS API Base URL is required for dynamic providers.';
        });
        return;
      }

      final feedsJson = <String, dynamic>{
        'movie_new': _movieNewFeed.toConfig().toJson(),
        'movie_add': _movieAddFeed.toConfig().toJson(),
        'tv_new': _tvNewFeed.toConfig().toJson(),
        'tv_add': _tvAddFeed.toConfig().toJson(),
        'episode_latest': _episodeLatestFeed.toConfig().toJson(),
      };

      final templateControllers = <String, TextEditingController>{
        'movie': _movieEmbedTplController,
        'tv': _tvEmbedTplController,
        'anime': _animeEmbedTplController,
      };

      for (final type in _selectedTypes) {
        final tpl = templateControllers[type]?.text.trim() ?? '';
        if (_integrationMode == 'dynamic_embed_template' && tpl.isEmpty) {
          setState(() {
            _validationError =
                'Embed URL template is required for content type "$type".';
          });
          return;
        }
        final reqPath = _pathTemplateController.text.trim();
        final effectiveTpl = tpl.isNotEmpty
            ? tpl
            : (apiBaseUrl.endsWith('/')
                ? '${apiBaseUrl.substring(0, apiBaseUrl.length - 1)}$reqPath'
                : '$apiBaseUrl$reqPath');
        if (!DynamicProviderSpecValidator.isSafeHttpsUrl(
          effectiveTpl,
          allowTemplatePlaceholders: true,
        )) {
          setState(() {
            _validationError =
                'Invalid HTTPS template URL for content type "$type".';
          });
          return;
        }
        endpoints.add(
          AdminPlaybackEndpoint(
            id: '${id}_$type',
            providerId: id,
            contentType: type,
            apiBaseUrl: apiBaseUrl,
            embedUrlTemplate: effectiveTpl,
            feedEndpoints: feedsJson,
            licensePolicy: _licensePolicy,
            enabled: _enabled,
          ),
        );
      }
    }

    final config = AdminProviderConfig(
      id: id,
      name: _nameController.text.trim(),
      description: _descController.text.trim(),
      enabled: _enabled,
      supportedTypes: _selectedTypes.toList(growable: false),
      supportedFormats: _selectedFormats.toList(growable: false),
      publicSettings: settingsMap,
      priority: priority,
      lastHealthStatus: initial?.lastHealthStatus ?? 'unknown',
      lastHealthCheckedAt: initial?.lastHealthCheckedAt,
      lastError: initial?.lastError,
    );

    Navigator.of(context).pop(
      ProviderFormResult(config: config, endpoints: endpoints),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDynamic = _integrationMode == 'dynamic_http_json' ||
        _integrationMode == 'dynamic_embed_template';

    return AlertDialog(
      backgroundColor: DetailsColors.surface,
      title: Text(
        _isEditing ? 'Edit Provider' : 'Add Provider',
        style: const TextStyle(color: DetailsColors.primaryText),
      ),
      content: SizedBox(
        width: 580,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_validationError != null) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: Colors.red.shade900.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.red.shade400),
                    ),
                    child: Text(
                      _validationError!,
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                    ),
                  ),
                ],
                TextFormField(
                  controller: _idController,
                  enabled: !_isEditing,
                  style: const TextStyle(color: DetailsColors.primaryText),
                  decoration: const InputDecoration(
                    labelText: 'Provider ID',
                    hintText: 'e.g. vidsrc_pro',
                  ),
                  validator: (value) {
                    final v = value?.trim() ?? '';
                    if (v.isEmpty) return 'Provider ID is required.';
                    if (!_idRegex.hasMatch(v)) {
                      return 'Use 1–64 lowercase letters, digits, "_" or "-".';
                    }
                    if (!_isEditing &&
                        widget.existingIds.contains(v.toLowerCase())) {
                      return 'A provider with this ID already exists.';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _nameController,
                  style: const TextStyle(color: DetailsColors.primaryText),
                  decoration: const InputDecoration(
                    labelText: 'Provider Name',
                    hintText: 'e.g. OpenVOD Catalog',
                  ),
                  validator: (value) => (value?.trim() ?? '').isEmpty
                      ? 'Provider name is required.'
                      : null,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _descController,
                  maxLines: 2,
                  style: const TextStyle(color: DetailsColors.primaryText),
                  decoration: const InputDecoration(
                    labelText: 'Description (optional)',
                  ),
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _priorityController,
                  keyboardType: TextInputType.number,
                  style: const TextStyle(color: DetailsColors.primaryText),
                  decoration: const InputDecoration(
                    labelText: 'Priority',
                    helperText: '0–9999 (lower number = higher preference)',
                  ),
                  validator: (value) {
                    final parsed = int.tryParse(value?.trim() ?? '');
                    if (parsed == null || parsed < 0 || parsed > 9999) {
                      return 'Priority must be an integer between 0 and 9999.';
                    }
                    return null;
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Enabled',
                    style: TextStyle(color: DetailsColors.primaryText),
                  ),
                  value: _enabled,
                  onChanged: (v) => setState(() => _enabled = v),
                ),
                const SizedBox(height: 6),
                DropdownButtonFormField<String>(
                  key: const Key('integration_type_dropdown'),
                  isExpanded: true,
                  initialValue: _integrationMode,
                  dropdownColor: DetailsColors.surface,
                  style: const TextStyle(color: DetailsColors.primaryText),
                  decoration: const InputDecoration(
                    labelText: 'Integration Type',
                  ),
                  items: const <DropdownMenuItem<String>>[
                    DropdownMenuItem(value: 'legacy', child: Text('Standard / Legacy')),
                    DropdownMenuItem(value: 'native', child: Text('native (Built-in Adapter)')),
                    DropdownMenuItem(
                      value: 'dynamic_http_json',
                      child: Text('dynamic_http_json (REST/JSON)'),
                    ),
                    DropdownMenuItem(
                      value: 'dynamic_embed_template',
                      child: Text('dynamic_embed_template (Embed/Feeds)'),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _integrationMode = v);
                  },
                ),
                if (_integrationMode == 'native') ...[
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: _nativeAdapterKey,
                    dropdownColor: DetailsColors.surface,
                    style: const TextStyle(color: DetailsColors.primaryText),
                    decoration: const InputDecoration(
                      labelText: 'Native Adapter Key',
                    ),
                    items: const <DropdownMenuItem<String>>[
                      DropdownMenuItem(
                        value: 'internet_archive',
                        child: Text('internet_archive'),
                      ),
                      DropdownMenuItem(
                        value: 'peertube',
                        child: Text('peertube'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _nativeAdapterKey = v);
                    },
                  ),
                ],
                const SizedBox(height: 10),
                const Text(
                  'Supported Content Types',
                  style: TextStyle(color: DetailsColors.secondaryText, fontSize: 12),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: _allTypes.map((type) {
                    return FilterChip(
                      label: Text(type),
                      selected: _selectedTypes.contains(type),
                      onSelected: (on) {
                        setState(() {
                          if (on) {
                            _selectedTypes.add(type);
                          } else {
                            _selectedTypes.remove(type);
                          }
                        });
                      },
                    );
                  }).toList(),
                ),
                const SizedBox(height: 10),
                const Text(
                  'Supported Formats',
                  style: TextStyle(color: DetailsColors.secondaryText, fontSize: 12),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: _allFormats.map((fmt) {
                    return FilterChip(
                      label: Text(fmt),
                      selected: _selectedFormats.contains(fmt),
                      onSelected: (on) {
                        setState(() {
                          if (on) {
                            _selectedFormats.add(fmt);
                          } else {
                            _selectedFormats.remove(fmt);
                          }
                        });
                      },
                    );
                  }).toList(),
                ),
                if (isDynamic) ...[
                  const Divider(height: 24, color: DetailsColors.border),
                  _buildSectionTitle('Endpoint, Limits & Authorization'),
                  TextFormField(
                    controller: _apiBaseUrlController,
                    style: const TextStyle(color: DetailsColors.primaryText),
                    decoration: const InputDecoration(
                      labelText: 'API Base URL (HTTPS)',
                      hintText: 'https://api.example-vod.org',
                    ),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<ProviderAuthMode>(
                    isExpanded: true,
                    initialValue: _authMode,
                    dropdownColor: DetailsColors.surface,
                    style: const TextStyle(color: DetailsColors.primaryText),
                    decoration: const InputDecoration(
                      labelText: 'Authentication Mode',
                      helperText:
                          'Manage API secrets separately in the Secrets section.',
                    ),
                    items: const <DropdownMenuItem<ProviderAuthMode>>[
                      DropdownMenuItem(
                        value: ProviderAuthMode.none,
                        child: Text('none (Public HTTPS)'),
                      ),
                      DropdownMenuItem(
                        value: ProviderAuthMode.serverProxy,
                        child: Text('server_proxy (Secrets stored server-side)'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _authMode = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    key: const Key('license_policy_dropdown'),
                    isExpanded: true,
                    initialValue: _licensePolicies.contains(_licensePolicy)
                        ? _licensePolicy
                        : 'unverified',
                    dropdownColor: DetailsColors.surface,
                    style: const TextStyle(color: DetailsColors.primaryText),
                    decoration: const InputDecoration(
                      labelText: 'Authorization / License Policy',
                      helperText:
                          'Unverified/pending/restricted policies never authorize playback.',
                    ),
                    items: _licensePolicies
                        .map(
                          (p) => DropdownMenuItem<String>(
                            value: p,
                            child: Text(p),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _licensePolicy = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _timeoutController,
                          keyboardType: TextInputType.number,
                          style: const TextStyle(color: DetailsColors.primaryText),
                          decoration: const InputDecoration(
                            labelText: 'Timeout (ms)',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          controller: _maxBytesController,
                          keyboardType: TextInputType.number,
                          style: const TextStyle(color: DetailsColors.primaryText),
                          decoration: const InputDecoration(
                            labelText: 'Max Bytes',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          controller: _maxResultsController,
                          keyboardType: TextInputType.number,
                          style: const TextStyle(color: DetailsColors.primaryText),
                          decoration: const InputDecoration(
                            labelText: 'Max Results',
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                if (_integrationMode == 'dynamic_http_json') ...[
                  const Divider(height: 24, color: DetailsColors.border),
                  _buildSectionTitle('HTTP Request Configuration'),
                  DropdownButtonFormField<DynamicHttpMethod>(
                    initialValue: _httpMethod,
                    dropdownColor: DetailsColors.surface,
                    style: const TextStyle(color: DetailsColors.primaryText),
                    decoration: const InputDecoration(labelText: 'HTTP Method'),
                    items: const <DropdownMenuItem<DynamicHttpMethod>>[
                      DropdownMenuItem(
                        value: DynamicHttpMethod.get,
                        child: Text('GET'),
                      ),
                      DropdownMenuItem(
                        value: DynamicHttpMethod.post,
                        child: Text('POST'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _httpMethod = v);
                    },
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _pathTemplateController,
                    style: const TextStyle(color: DetailsColors.primaryText),
                    decoration: const InputDecoration(
                      labelText: 'Path Template',
                      hintText: '/v2/sources/{media_type}/{tmdb_id}',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _queryTemplateController,
                    maxLines: 2,
                    style: const TextStyle(color: DetailsColors.primaryText),
                    decoration: const InputDecoration(
                      labelText: 'Query Parameters (key=value per line)',
                      hintText: 'season={season}\nepisode={episode}',
                    ),
                  ),
                  if (_httpMethod == DynamicHttpMethod.post) ...[
                    const SizedBox(height: 8),
                    TextFormField(
                      controller: _bodyTemplateController,
                      maxLines: 3,
                      style: const TextStyle(color: DetailsColors.primaryText),
                      decoration: const InputDecoration(
                        labelText: 'POST Body Template (JSON)',
                        hintText: '{"tmdb_id": "{tmdb_id}"}',
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _headersController,
                    maxLines: 2,
                    style: const TextStyle(color: DetailsColors.primaryText),
                    decoration: const InputDecoration(
                      labelText: 'Static Safe Headers (key=value per line)',
                      hintText: 'Accept=application/json',
                    ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Enable Pagination',
                      style: TextStyle(color: DetailsColors.primaryText),
                    ),
                    value: _paginationEnabled,
                    onChanged: (v) => setState(() => _paginationEnabled = v),
                  ),
                  if (_paginationEnabled)
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<DynamicPaginationMode>(
                            isExpanded: true,
                            initialValue: _paginationMode,
                            dropdownColor: DetailsColors.surface,
                            style: const TextStyle(
                              color: DetailsColors.primaryText,
                            ),
                            decoration: const InputDecoration(labelText: 'Mode'),
                            items: const <DropdownMenuItem<DynamicPaginationMode>>[
                              DropdownMenuItem(
                                value: DynamicPaginationMode.query,
                                child: Text('query'),
                              ),
                              DropdownMenuItem(
                                value: DynamicPaginationMode.path,
                                child: Text('path'),
                              ),
                              DropdownMenuItem(
                                value: DynamicPaginationMode.body,
                                child: Text('body'),
                              ),
                            ],
                            onChanged: (v) {
                              if (v != null) {
                                setState(() => _paginationMode = v);
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextFormField(
                            controller: _paginationParamController,
                            style: const TextStyle(
                              color: DetailsColors.primaryText,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Param Name',
                            ),
                          ),
                        ),
                      ],
                    ),
                  const Divider(height: 24, color: DetailsColors.border),
                  _buildSectionTitle('Response Mapping & Sample Preview'),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _successPathController,
                          style: const TextStyle(color: DetailsColors.primaryText),
                          decoration: const InputDecoration(
                            labelText: 'Success Path (opt)',
                            hintText: 'status',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          controller: _successEqualsController,
                          style: const TextStyle(color: DetailsColors.primaryText),
                          decoration: const InputDecoration(
                            labelText: 'Expected Value',
                            hintText: '200',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _itemsPathController,
                    style: const TextStyle(color: DetailsColors.primaryText),
                    decoration: const InputDecoration(
                      labelText: 'Items Array JSON Path',
                      hintText: 'data.streams',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _urlPathController,
                    style: const TextStyle(color: DetailsColors.primaryText),
                    decoration: const InputDecoration(
                      labelText: 'Playback URL JSON Path',
                      hintText: 'playback.url',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _titlePathController,
                          style: const TextStyle(color: DetailsColors.primaryText),
                          decoration: const InputDecoration(
                            labelText: 'Title Path (opt)',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          controller: _qualityPathController,
                          style: const TextStyle(color: DetailsColors.primaryText),
                          decoration: const InputDecoration(
                            labelText: 'Quality Path (opt)',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _formatHintPathController,
                          style: const TextStyle(color: DetailsColors.primaryText),
                          decoration: const InputDecoration(
                            labelText: 'Format Hint Path (opt)',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          controller: _subtitlesPathController,
                          style: const TextStyle(color: DetailsColors.primaryText),
                          decoration: const InputDecoration(
                            labelText: 'Subtitles Path (opt)',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<FormatDetectionStrategy>(
                    initialValue: _formatStrategy,
                    dropdownColor: DetailsColors.surface,
                    style: const TextStyle(color: DetailsColors.primaryText),
                    decoration: const InputDecoration(
                      labelText: 'Format Detection Strategy',
                    ),
                    items: const <DropdownMenuItem<FormatDetectionStrategy>>[
                      DropdownMenuItem(
                        value: FormatDetectionStrategy.auto,
                        child: Text('auto'),
                      ),
                      DropdownMenuItem(
                        value: FormatDetectionStrategy.fixed,
                        child: Text('fixed'),
                      ),
                      DropdownMenuItem(
                        value: FormatDetectionStrategy.fieldMap,
                        child: Text('field_map'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _formatStrategy = v);
                    },
                  ),
                  if (_formatStrategy == FormatDetectionStrategy.fixed) ...[
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      initialValue: _fixedFormat,
                      dropdownColor: DetailsColors.surface,
                      style: const TextStyle(color: DetailsColors.primaryText),
                      decoration: const InputDecoration(labelText: 'Fixed Format'),
                      items: const <DropdownMenuItem<String>>[
                        DropdownMenuItem(value: 'hls', child: Text('hls')),
                        DropdownMenuItem(
                          value: 'direct_http',
                          child: Text('direct_http'),
                        ),
                        DropdownMenuItem(
                          value: 'embedded_deferred',
                          child: Text('embedded_deferred'),
                        ),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _fixedFormat = v);
                      },
                    ),
                  ],
                  if (_formatStrategy == FormatDetectionStrategy.fieldMap) ...[
                    const SizedBox(height: 8),
                    TextFormField(
                      controller: _valueMapController,
                      maxLines: 2,
                      style: const TextStyle(color: DetailsColors.primaryText),
                      decoration: const InputDecoration(
                        labelText: 'Format Value Map (hint=format per line)',
                        hintText: 'hls=hls\nmp4=direct_http',
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  TextFormField(
                    key: const Key('sample_json_input'),
                    controller: _sampleJsonController,
                    maxLines: 3,
                    style: const TextStyle(color: DetailsColors.primaryText),
                    decoration: const InputDecoration(
                      labelText: 'Sample JSON Response (Local Preview)',
                      hintText: '{"status":200,"data":{"streams":[...]}}',
                    ),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: _runSamplePreview,
                    icon: const Icon(Icons.preview_rounded, size: 16),
                    label: const Text('Test Mapping'),
                  ),
                  if (_previewResult != null) ...[
                    const SizedBox(height: 8),
                    _buildPreviewBox(_previewResult!),
                  ],
                ],
                if (isDynamic) ...[
                  const Divider(height: 24, color: DetailsColors.border),
                  _buildSectionTitle('Embed URL Templates & 5 Feed Endpoints'),
                  TextFormField(
                    controller: _movieEmbedTplController,
                    style: const TextStyle(color: DetailsColors.primaryText),
                    decoration: const InputDecoration(
                      labelText: 'Movie Embed URL Template',
                      hintText: 'https://player.example.org/embed/movie/{tmdb_id}',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _tvEmbedTplController,
                    style: const TextStyle(color: DetailsColors.primaryText),
                    decoration: const InputDecoration(
                      labelText: 'TV Embed URL Template',
                      hintText:
                          'https://player.example.org/embed/tv/{tmdb_id}/{season}/{episode}',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _animeEmbedTplController,
                    style: const TextStyle(color: DetailsColors.primaryText),
                    decoration: const InputDecoration(
                      labelText: 'Anime Embed URL Template',
                      hintText: 'https://player.example.org/embed/anime/{tmdb_id}',
                    ),
                  ),
                  if (_integrationMode == 'dynamic_embed_template') ...[
                    const SizedBox(height: 8),
                    DropdownButtonFormField<EmbedMode>(
                      key: const Key('embed_mode_dropdown'),
                      initialValue: _embedMode,
                      dropdownColor: DetailsColors.surface,
                      style: const TextStyle(color: DetailsColors.primaryText),
                      decoration: const InputDecoration(
                        labelText: 'Embed Mode',
                      ),
                      items: const [
                        DropdownMenuItem<EmbedMode>(
                          value: EmbedMode.directNavigation,
                          child: Text('Direct Navigation'),
                        ),
                        DropdownMenuItem<EmbedMode>(
                          value: EmbedMode.iframeWrapper,
                          child: Text('Iframe Wrapper'),
                        ),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          setState(() => _embedMode = value);
                        }
                      },
                    ),
                    const SizedBox(height: 8),
                    TextFormField(
                      controller: _allowedOriginsController,
                      style: const TextStyle(color: DetailsColors.primaryText),
                      decoration: const InputDecoration(
                        labelText: 'Allowed Embed Origins (comma-separated)',
                        hintText: 'https://player.example.org',
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Enable JavaScript in Embed WebView (no Flutter bridge)',
                        style: TextStyle(
                          color: DetailsColors.primaryText,
                          fontSize: 13,
                        ),
                      ),
                      value: _embedAllowJavaScript,
                      onChanged: (v) =>
                          setState(() => _embedAllowJavaScript = v),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Block Popups',
                        style: TextStyle(
                          color: DetailsColors.primaryText,
                          fontSize: 13,
                        ),
                      ),
                      subtitle: const Text(
                        'Prevent embedded pages from opening unwanted popup windows. JavaScript remains enabled.',
                        style: TextStyle(
                          color: DetailsColors.secondaryText,
                          fontSize: 12,
                        ),
                      ),
                      value: _embedBlockPopups,
                      onChanged: (v) =>
                          setState(() => _embedBlockPopups = v),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Block Advertisement Overlays',
                        style: TextStyle(
                          color: DetailsColors.primaryText,
                          fontSize: 13,
                        ),
                      ),
                      subtitle: const Text(
                        'Attempt to hide unwanted promotional overlays inside the embedded player while protecting video controls.',
                        style: TextStyle(
                          color: DetailsColors.secondaryText,
                          fontSize: 12,
                        ),
                      ),
                      value: _embedBlockAdOverlays,
                      onChanged: (v) =>
                          setState(() => _embedBlockAdOverlays = v),
                    ),
                    if (_embedBlockAdOverlays)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: TextFormField(
                          controller: _adOverlaySelectorsController,
                          minLines: 2,
                          maxLines: 4,
                          style: const TextStyle(
                            color: DetailsColors.primaryText,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Additional Advertisement Selectors',
                            helperText:
                                'One CSS selector per line. Target advertisement containers, not the video player or its controls.',
                            helperMaxLines: 2,
                            hintText: '.ad-overlay\n#vpn-banner',
                          ),
                        ),
                      ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Allow Explicit HTTPS Subframes',
                        style: TextStyle(
                          color: DetailsColors.primaryText,
                          fontSize: 13,
                        ),
                      ),
                      value: _embedAllowSubframeHttps,
                      onChanged: (v) =>
                          setState(() => _embedAllowSubframeHttps = v),
                    ),
                    if (_embedAllowSubframeHttps)
                      TextFormField(
                        controller: _allowedSubframeOriginsController,
                        style: const TextStyle(color: DetailsColors.primaryText),
                        decoration: const InputDecoration(
                          labelText:
                              'Allowed Subframe Origins (comma-separated)',
                          hintText: 'https://cdn-frame.example.org',
                        ),
                      ),
                  ],
                  const SizedBox(height: 10),
                  _FeedRow(label: 'Movie New Feed', ctrl: _movieNewFeed),
                  _FeedRow(label: 'Movie Add Feed', ctrl: _movieAddFeed),
                  _FeedRow(label: 'TV New Feed', ctrl: _tvNewFeed),
                  _FeedRow(label: 'TV Add Feed', ctrl: _tvAddFeed),
                  _FeedRow(
                    label: 'Episode Latest Feed',
                    ctrl: _episodeLatestFeed,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: DetailsColors.accent),
          onPressed: _submit,
          child: Text(_isEditing ? 'Save Changes' : 'Create Provider'),
        ),
      ],
    );
  }

  Widget _buildSectionTitle(String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        title,
        style: const TextStyle(
          color: DetailsColors.primaryText,
          fontWeight: FontWeight.w600,
          fontSize: 13,
        ),
      ),
    );
  }

  Widget _buildPreviewBox(DynamicMappingPreviewResult res) {
    if (res.hasError) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.red.shade900.withValues(alpha: 0.25),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          res.errorMessage!,
          style: const TextStyle(color: Colors.white, fontSize: 12),
        ),
      );
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.green.shade900.withValues(alpha: 0.2),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.green.shade700),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Extracted ${res.items.length} item(s)'
            '${res.skippedUnsafeCount > 0 ? ' (${res.skippedUnsafeCount} unsafe URL warning)' : ''}',
            style: const TextStyle(
              color: DetailsColors.primaryText,
              fontWeight: FontWeight.w600,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 4),
          ...res.items.take(3).map(
                (item) => Text(
                  '• [${item.formatLabel}] ${item.url} '
                  '${item.isSafeUrl ? '(HTTPS OK)' : '(UNSAFE URL)'}',
                  style: const TextStyle(
                    color: DetailsColors.secondaryText,
                    fontSize: 11,
                  ),
                ),
              ),
        ],
      ),
    );
  }

  static String? _opt(String s) {
    final t = s.trim();
    return t.isEmpty ? null : t;
  }

  static String _formatKeyValueLines(Map<String, String> map) =>
      map.entries.map((e) => '${e.key}=${e.value}').join('\n');

  static Map<String, String> _parseKeyValueLines(String raw) {
    final out = <String, String>{};
    for (final line in raw.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final idx = trimmed.indexOf('=');
      if (idx <= 0) continue;
      out[trimmed.substring(0, idx).trim()] = trimmed.substring(idx + 1).trim();
    }
    return out;
  }
}

class _FeedControllers {
  _FeedControllers({
    required this.path,
    required this.method,
    required this.supportsPagination,
  });

  factory _FeedControllers.fromJson(
    Object? raw, {
    required String defaultPath,
    required bool defaultPagination,
  }) {
    final cfg = EmbedFeedEndpointConfig.fromJson(raw);
    return _FeedControllers(
      path: TextEditingController(text: cfg?.path ?? defaultPath),
      method: cfg?.method ?? 'GET',
      supportsPagination: cfg?.supportsPagination ?? defaultPagination,
    );
  }

  final TextEditingController path;
  String method;
  bool supportsPagination;

  EmbedFeedEndpointConfig toConfig() => EmbedFeedEndpointConfig(
        path: path.text.trim(),
        method: method,
        supportsPagination: supportsPagination,
      );

  void dispose() => path.dispose();
}

class _FeedRow extends StatefulWidget {
  const _FeedRow({required this.label, required this.ctrl});

  final String label;
  final _FeedControllers ctrl;

  @override
  State<_FeedRow> createState() => _FeedRowState();
}

class _FeedRowState extends State<_FeedRow> {
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: TextFormField(
              controller: widget.ctrl.path,
              style: const TextStyle(color: DetailsColors.primaryText, fontSize: 12),
              decoration: InputDecoration(labelText: widget.label),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 84,
            child: DropdownButtonFormField<String>(
              initialValue: widget.ctrl.method,
              dropdownColor: DetailsColors.surface,
              style: const TextStyle(color: DetailsColors.primaryText, fontSize: 12),
              items: const <DropdownMenuItem<String>>[
                DropdownMenuItem(value: 'GET', child: Text('GET')),
                DropdownMenuItem(value: 'POST', child: Text('POST')),
              ],
              onChanged: (v) {
                if (v != null) setState(() => widget.ctrl.method = v);
              },
            ),
          ),
          const SizedBox(width: 6),
          FilterChip(
            label: const Text('Page', style: TextStyle(fontSize: 11)),
            selected: widget.ctrl.supportsPagination,
            onSelected: (v) => setState(() => widget.ctrl.supportsPagination = v),
          ),
        ],
      ),
    );
  }
}
