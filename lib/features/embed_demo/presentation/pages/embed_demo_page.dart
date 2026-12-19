import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/errors/app_failure.dart';
import '../../data/embed_feed_client.dart';
import '../../data/embed_feed_parser.dart';
import '../../domain/embed_provider.dart';
import '../../domain/embed_url_builder.dart';
import '../providers/embed_demo_providers.dart';
import 'embed_playback_page.dart';

/// Manual Embed Provider management, API feed tester, and URL construction tester.
class EmbedDemoPage extends ConsumerStatefulWidget {
  const EmbedDemoPage({super.key});

  @override
  ConsumerState<EmbedDemoPage> createState() => _EmbedDemoPageState();
}

class _EmbedDemoPageState extends ConsumerState<EmbedDemoPage> {
  final _tmdbIdController = TextEditingController(text: '550');
  final _seasonController = TextEditingController(text: '1');
  final _episodeController = TextEditingController(text: '2');
  final _pageController = TextEditingController(text: '1');

  EmbedContentType _contentType = EmbedContentType.movie;
  EmbedFeedKind _feedKind = EmbedFeedKind.movieNew;
  String? _selectedProviderId;
  String? _constructedUrlPreview;
  String? _validationError;

  bool _feedLoading = false;
  String? _feedRequestUrl;
  String? _feedErrorLabel;
  List<EmbedFeedEntry> _feedEntries = const <EmbedFeedEntry>[];

  @override
  void dispose() {
    _tmdbIdController.dispose();
    _seasonController.dispose();
    _episodeController.dispose();
    _pageController.dispose();
    super.dispose();
  }

  EmbedUrlRequest _buildRequest() {
    return EmbedUrlRequest(
      tmdbId: _tmdbIdController.text,
      contentType: _contentType,
      season: int.tryParse(_seasonController.text.trim()),
      episode: int.tryParse(_episodeController.text.trim()),
    );
  }

  void _testUrl(EmbedProvider? provider) {
    if (provider == null) {
      setState(() {
        _constructedUrlPreview = null;
        _validationError = 'Select an enabled embed provider.';
      });
      return;
    }

    final builder = ref.read(embedUrlBuilderProvider);
    final result = builder.build(provider: provider, request: _buildRequest());
    result.fold(
      onSuccess: (uri) {
        setState(() {
          _constructedUrlPreview = uri.toString();
          _validationError = null;
        });
      },
      onFailure: (failure) {
        setState(() {
          _constructedUrlPreview = null;
          _validationError = 'URL Construction Failure: ${failure.message}';
        });
      },
    );
  }

  Future<void> _testApiFeed(EmbedProvider? provider) async {
    if (provider == null) {
      setState(() {
        _feedErrorLabel =
            'URL Construction Failure: Select an enabled provider.';
        _feedEntries = const [];
      });
      return;
    }

    final page = int.tryParse(_pageController.text.trim()) ?? 1;
    final client = ref.read(embedFeedClientProvider);
    final uriRes = client.buildFeedUri(
      provider: provider,
      kind: _feedKind,
      page: page,
    );

    if (uriRes.isFailure) {
      setState(() {
        _feedRequestUrl = null;
        _feedErrorLabel =
            'URL Construction Failure: ${uriRes.failureOrNull!.message}';
        _feedEntries = const [];
      });
      return;
    }

    setState(() {
      _feedLoading = true;
      _feedRequestUrl = uriRes.valueOrNull.toString();
      _feedErrorLabel = null;
      _feedEntries = const [];
    });

    final res = await client.fetchFeed(
      provider: provider,
      kind: _feedKind,
      page: page,
    );
    if (!mounted) return;

    res.fold(
      onSuccess: (parsed) {
        setState(() {
          _feedLoading = false;
          _feedEntries = parsed.entries;
          _feedErrorLabel = null;
        });
      },
      onFailure: (failure) {
        final category = failure is NetworkFailure
            ? 'API Connection Failure'
            : (failure.code == 'invalid_api_response'
                  ? 'Invalid API Response'
                  : 'URL Construction Failure');
        setState(() {
          _feedLoading = false;
          _feedEntries = const [];
          _feedErrorLabel = '$category: ${failure.message}';
        });
      },
    );
  }

  Future<void> _showProviderDialog({EmbedProvider? existing}) async {
    final idCtrl = TextEditingController(
      text: existing?.id ?? 'custom_${DateTime.now().millisecondsSinceEpoch}',
    );
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final descCtrl = TextEditingController(text: existing?.description ?? '');
    final apiBaseCtrl = TextEditingController(
      text: existing?.apiBaseUrl ?? 'https://example.com',
    );
    final movieNewCtrl = TextEditingController(
      text: existing?.movieNewEndpoint.path ?? '/vapi/movie/new/{page}',
    );
    final movieAddCtrl = TextEditingController(
      text: existing?.movieAddEndpoint.path ?? '/vapi/movie/add',
    );
    final tvNewCtrl = TextEditingController(
      text: existing?.tvNewEndpoint.path ?? '/vapi/tv/new',
    );
    final tvAddCtrl = TextEditingController(
      text: existing?.tvAddEndpoint.path ?? '/vapi/tv/add/{page}',
    );
    final episodeLatestCtrl = TextEditingController(
      text: existing?.episodeLatestEndpoint.path ?? '/vapi/episode/latest',
    );
    final movieCtrl = TextEditingController(
      text:
          existing?.movieUrlTemplate ??
          'https://example.com/embed/movie/{tmdb_id}',
    );
    final tvCtrl = TextEditingController(
      text:
          existing?.tvUrlTemplate ??
          'https://example.com/embed/tv/{tmdb_id}/{season}/{episode}',
    );
    var httpMethod = existing?.movieNewEndpoint.method ?? 'GET';
    var supportsMovie =
        existing?.supportedContentTypes.contains(EmbedContentType.movie) ??
        true;
    var supportsTv =
        existing?.supportedContentTypes.contains(EmbedContentType.tv) ?? true;
    String? formError;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          return AlertDialog(
            title: Text(
              existing == null ? 'Add Embed Provider' : 'Edit Embed Provider',
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: idCtrl,
                    enabled: existing == null,
                    decoration: const InputDecoration(labelText: 'Provider ID'),
                  ),
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Provider Name',
                    ),
                  ),
                  TextField(
                    controller: descCtrl,
                    decoration: const InputDecoration(labelText: 'Description'),
                  ),
                  TextField(
                    controller: apiBaseCtrl,
                    decoration: const InputDecoration(
                      labelText: 'API Base URL (HTTPS)',
                      hintText: 'https://example.com',
                    ),
                  ),
                  TextField(
                    controller: movieNewCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Movie Latest Endpoint',
                    ),
                  ),
                  TextField(
                    controller: movieAddCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Movie Added Endpoint',
                    ),
                  ),
                  TextField(
                    controller: tvNewCtrl,
                    decoration: const InputDecoration(
                      labelText: 'TV Latest Endpoint',
                    ),
                  ),
                  TextField(
                    controller: tvAddCtrl,
                    decoration: const InputDecoration(
                      labelText: 'TV Added Endpoint',
                    ),
                  ),
                  TextField(
                    controller: episodeLatestCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Episode Latest Endpoint',
                    ),
                  ),
                  DropdownButtonFormField<String>(
                    initialValue: httpMethod,
                    decoration: const InputDecoration(labelText: 'HTTP Method'),
                    items: const [
                      DropdownMenuItem(value: 'GET', child: Text('GET')),
                      DropdownMenuItem(value: 'POST', child: Text('POST')),
                    ],
                    onChanged: (v) {
                      if (v != null) setDialogState(() => httpMethod = v);
                    },
                  ),
                  TextField(
                    controller: movieCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Movie Embed Template',
                      hintText: 'https://example.com/embed/movie/{tmdb_id}',
                    ),
                  ),
                  TextField(
                    controller: tvCtrl,
                    decoration: const InputDecoration(
                      labelText: 'TV Embed Template',
                      hintText: 'https://example.com/embed/tv/{tmdb_id}/{season}/{episode}',
                    ),
                  ),
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    value: supportsMovie,
                    title: const Text('Supports Movies'),
                    onChanged: (v) =>
                        setDialogState(() => supportsMovie = v ?? false),
                  ),
                  CheckboxListTile(
                    value: supportsTv,
                    title: const Text('Supports TV Episodes'),
                    onChanged: (v) =>
                        setDialogState(() => supportsTv = v ?? false),
                  ),
                  if (formError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        formError!,
                        style: TextStyle(
                          color: Theme.of(ctx).colorScheme.error,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  final builder = ref.read(embedUrlBuilderProvider);
                  final id = idCtrl.text.trim();
                  final name = nameCtrl.text.trim();
                  if (id.isEmpty || name.isEmpty) {
                    setDialogState(
                      () => formError = 'Provider ID and name are required.',
                    );
                    return;
                  }
                  final apiBase = apiBaseCtrl.text.trim();
                  if (apiBase.isNotEmpty) {
                    final parsedBase = Uri.tryParse(apiBase);
                    if (parsedBase == null ||
                        parsedBase.scheme.toLowerCase() != 'https' ||
                        parsedBase.host.isEmpty ||
                        parsedBase.userInfo.isNotEmpty) {
                      setDialogState(
                        () => formError = 'API Base URL must be a valid HTTPS URL with no credentials.',
                      );
                      return;
                    }
                  }
                  if (!supportsMovie && !supportsTv) {
                    setDialogState(
                      () => formError = 'Select at least one content type.',
                    );
                    return;
                  }
                  if (supportsMovie) {
                    final movieCheck = builder.validateTemplate(
                      template: movieCtrl.text,
                      contentType: EmbedContentType.movie,
                    );
                    if (movieCheck.isFailure) {
                      setDialogState(
                        () => formError = movieCheck.failureOrNull!.message,
                      );
                      return;
                    }
                  }
                  if (supportsTv) {
                    final tvCheck = builder.validateTemplate(
                      template: tvCtrl.text,
                      contentType: EmbedContentType.tv,
                    );
                    if (tvCheck.isFailure) {
                      setDialogState(
                        () => formError = tvCheck.failureOrNull!.message,
                      );
                      return;
                    }
                  }

                  final types = <EmbedContentType>{
                    if (supportsMovie) EmbedContentType.movie,
                    if (supportsTv) EmbedContentType.tv,
                  };

                  final updated = EmbedProvider(
                    id: id,
                    name: name,
                    description: descCtrl.text.trim(),
                    apiBaseUrl: apiBase,
                    movieNewEndpoint: EmbedFeedEndpointConfig(
                      path: movieNewCtrl.text.trim(),
                      method: httpMethod,
                      supportsPagination: movieNewCtrl.text.contains('{page}'),
                    ),
                    movieAddEndpoint: EmbedFeedEndpointConfig(
                      path: movieAddCtrl.text.trim(),
                      method: httpMethod,
                      supportsPagination: movieAddCtrl.text.contains('{page}'),
                    ),
                    tvNewEndpoint: EmbedFeedEndpointConfig(
                      path: tvNewCtrl.text.trim(),
                      method: httpMethod,
                      supportsPagination: tvNewCtrl.text.contains('{page}'),
                    ),
                    tvAddEndpoint: EmbedFeedEndpointConfig(
                      path: tvAddCtrl.text.trim(),
                      method: httpMethod,
                      supportsPagination: tvAddCtrl.text.contains('{page}'),
                    ),
                    episodeLatestEndpoint: EmbedFeedEndpointConfig(
                      path: episodeLatestCtrl.text.trim(),
                      method: httpMethod,
                      supportsPagination: episodeLatestCtrl.text.contains(
                        '{page}',
                      ),
                    ),
                    movieUrlTemplate: movieCtrl.text.trim(),
                    tvUrlTemplate: tvCtrl.text.trim(),
                    enabled: existing?.enabled ?? true,
                    supportedContentTypes: types,
                  );

                  unawaited(
                    ref
                        .read(embedProvidersProvider.notifier)
                        .addOrUpdate(updated),
                  );
                  Navigator.of(ctx).pop();
                },
                child: const Text('Save'),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final providers = ref.watch(embedProvidersProvider);
    final activeForType = providers
        .where(
          (p) => p.enabled && p.supportedContentTypes.contains(_contentType),
        )
        .toList();

    EmbedProvider? selectedProvider;
    if (activeForType.isNotEmpty) {
      selectedProvider = activeForType.firstWhere(
        (p) => p.id == _selectedProviderId,
        orElse: () => activeForType.first,
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Embed & Feed Provider Demo'),
        actions: [
          FilledButton.icon(
            onPressed: () => _showProviderDialog(),
            icon: const Icon(Icons.add),
            label: const Text('Add Provider'),
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Demo URL Builder & Playback Tester',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        children: [
                          ChoiceChip(
                            label: const Text('Movie'),
                            selected: _contentType == EmbedContentType.movie,
                            onSelected: (_) => setState(() {
                              _contentType = EmbedContentType.movie;
                              _constructedUrlPreview = null;
                              _validationError = null;
                            }),
                          ),
                          ChoiceChip(
                            label: const Text('TV Episode'),
                            selected: _contentType == EmbedContentType.tv,
                            onSelected: (_) => setState(() {
                              _contentType = EmbedContentType.tv;
                              _constructedUrlPreview = null;
                              _validationError = null;
                            }),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _tmdbIdController,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'TMDB ID',
                          hintText: 'e.g. 550 or 1399',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      if (_contentType == EmbedContentType.tv) ...[
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _seasonController,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  labelText: 'Season',
                                  border: OutlineInputBorder(),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextField(
                                controller: _episodeController,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  labelText: 'Episode',
                                  border: OutlineInputBorder(),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        initialValue: selectedProvider?.id,
                        decoration: const InputDecoration(
                          labelText: 'Provider',
                          border: OutlineInputBorder(),
                        ),
                        items: activeForType
                            .map(
                              (p) => DropdownMenuItem<String>(
                                value: p.id,
                                child: Text(p.name),
                              ),
                            )
                            .toList(),
                        onChanged: (v) => setState(() {
                          _selectedProviderId = v;
                          _constructedUrlPreview = null;
                          _validationError = null;
                        }),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () => _testUrl(selectedProvider),
                            icon: const Icon(Icons.link),
                            label: const Text('Build & Preview URL'),
                          ),
                          FilledButton.icon(
                            onPressed: selectedProvider == null
                                ? null
                                : () {
                                    _testUrl(selectedProvider);
                                    if (_validationError != null) return;
                                    Navigator.of(context).push(
                                      MaterialPageRoute<void>(
                                        builder: (_) => EmbedPlaybackPage(
                                          initialProvider: selectedProvider!,
                                          request: _buildRequest(),
                                          availableProviders: providers,
                                        ),
                                      ),
                                    );
                                  },
                            icon: const Icon(Icons.play_arrow),
                            label: const Text('Open in Embed Player'),
                          ),
                        ],
                      ),
                      if (_constructedUrlPreview != null) ...[
                        const SizedBox(height: 12),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Theme.of(context)
                                .colorScheme
                                .secondaryContainer,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'URL constructed (valid HTTPS — placeholder endpoints are not verified streams):',
                                style: TextStyle(fontWeight: FontWeight.w600),
                              ),
                              const SizedBox(height: 4),
                              SelectableText(_constructedUrlPreview!),
                            ],
                          ),
                        ),
                      ],
                      if (_validationError != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          _validationError!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Provider API Feed Tester',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            flex: 3,
                            child: DropdownButtonFormField<EmbedFeedKind>(
                              initialValue: _feedKind,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Feed Endpoint',
                                border: OutlineInputBorder(),
                              ),
                              items: const [
                                DropdownMenuItem(
                                  value: EmbedFeedKind.movieNew,
                                  child: Text(
                                    'Latest Movies (/vapi/movie/new/{page})',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: EmbedFeedKind.movieAdd,
                                  child: Text(
                                    'Added Movies (/vapi/movie/add)',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: EmbedFeedKind.tvNew,
                                  child: Text(
                                    'Latest TV (/vapi/tv/new)',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: EmbedFeedKind.tvAdd,
                                  child: Text(
                                    'Added TV (/vapi/tv/add/{page})',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: EmbedFeedKind.episodeLatest,
                                  child: Text(
                                    'Latest Episodes (/vapi/episode/latest)',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                              onChanged: (v) {
                                if (v != null) setState(() => _feedKind = v);
                              },
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _pageController,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Page',
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: _feedLoading
                            ? null
                            : () => _testApiFeed(selectedProvider),
                        icon: const Icon(Icons.cloud_download_outlined),
                        label: const Text('Test API Feed'),
                      ),
                      if (_feedLoading)
                        const Padding(
                          padding: EdgeInsets.only(top: 12),
                          child: LinearProgressIndicator(),
                        ),
                      if (_feedRequestUrl != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Request URL: $_feedRequestUrl',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                      if (_feedErrorLabel != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          _feedErrorLabel!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ],
                      if (_feedEntries.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: _feedEntries
                              .map(
                                (e) => ActionChip(
                                  label: Text(
                                    'TMDB ${e.tmdbId}'
                                    '${e.quality != null ? ' • ${e.quality}' : ''}',
                                  ),
                                  onPressed: () {
                                    setState(() {
                                      _tmdbIdController.text = e.tmdbId;
                                      _contentType = e.contentType;
                                      if (e.season != null) {
                                        _seasonController.text = '${e.season}';
                                      }
                                      if (e.episode != null) {
                                        _episodeController.text =
                                            '${e.episode}';
                                      }
                                    });
                                    _testUrl(selectedProvider);
                                  },
                                ),
                              )
                              .toList(),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Configured Embed Providers',
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              ...providers.map(
                (p) => Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    title: Text(p.name),
                    subtitle: Text(
                      [
                        if (p.description.isNotEmpty) p.description,
                        if (p.apiBaseUrl.isNotEmpty) 'API: ${p.apiBaseUrl}',
                        'Movie: ${p.movieUrlTemplate}',
                        'TV: ${p.tvUrlTemplate}',
                      ].join('\n'),
                    ),
                    isThreeLine: true,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Switch(
                          value: p.enabled,
                          onChanged: (v) => unawaited(
                            ref
                                .read(embedProvidersProvider.notifier)
                                .setEnabled(p.id, v),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Edit',
                          icon: const Icon(Icons.edit_outlined),
                          onPressed: () => _showProviderDialog(existing: p),
                        ),
                        IconButton(
                          tooltip: 'Remove',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => unawaited(
                            ref
                                .read(embedProvidersProvider.notifier)
                                .remove(p.id),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
