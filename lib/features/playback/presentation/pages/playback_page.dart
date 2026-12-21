import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../../../app/providers.dart';
import '../../../discovery/domain/media_item.dart';
import '../../data/dynamic/dynamic_embed_source_provider.dart';
import '../../data/media_kit/media_kit_video_backend.dart';
import '../../domain/authorized_embed_playback_config.dart';
import '../../domain/playable_source.dart';
import '../../domain/playback_coordinator.dart';
import '../../domain/video_player_backend.dart';
import '../playback_session_tracker.dart';
import '../providers/playback_providers.dart';
import 'authorized_embed_playback_page.dart';

class PlaybackPage extends ConsumerStatefulWidget {
  const PlaybackPage({
    super.key,
    required this.item,
    this.seasonNumber,
    this.episodeNumber,
    this.startPosition,
  });

  final MediaItem item;
  final int? seasonNumber;
  final int? episodeNumber;
  final Duration? startPosition;

  @override
  ConsumerState<PlaybackPage> createState() => _PlaybackPageState();
}

class _PlaybackPageState extends ConsumerState<PlaybackPage>
    with WidgetsBindingObserver {
  late final PlaybackCoordinator _coordinator;
  late final PlaybackSessionTracker _sessionTracker;
  StreamSubscription<PlaybackState>? _stateSub;

  PlaybackState _state = const PlaybackState(status: PlaybackStatus.loading);
  bool _resolving = true;
  bool _isFullscreen = false;
  double? _dragSeekSeconds;
  List<AuthorizedEmbedPlaybackConfig> _embedConfigs =
      const <AuthorizedEmbedPlaybackConfig>[];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Keep the autoDispose coordinator alive for the full lifetime of PlaybackPage.
    ref.listenManual(playbackCoordinatorProvider, (_, _) {});
    _coordinator = ref.read(playbackCoordinatorProvider);
    _sessionTracker = PlaybackSessionTracker(
      libraryRepository: ref.read(libraryRepositoryProvider),
      item: widget.item,
      seasonNumber: widget.seasonNumber,
      episodeNumber: widget.episodeNumber,
    );
    unawaited(_sessionTracker.initializeEpoch());
    _stateSub = _coordinator.playbackStateStream.listen((next) {
      if (!mounted) return;
      setState(() => _state = next);
      unawaited(_sessionTracker.onStateUpdate(next));
    });
    unawaited(_startLoad());
  }

  Future<void> _startLoad() async {
    setState(() => _resolving = true);
    await _coordinator.backend.initialize();
    final embedFuture = _resolveAuthorizedEmbedOptions();
    final res = await _coordinator.loadForMedia(
      widget.item,
      seasonNumber: widget.seasonNumber,
      episodeNumber: widget.episodeNumber,
      startPosition: widget.startPosition,
    );
    final embeds = await embedFuture;
    if (!mounted) return;
    setState(() {
      _resolving = false;
      _embedConfigs = embeds;
      _state = res.fold(
        onSuccess: (_) => _coordinator.currentPlaybackState,
        onFailure: (f) => _coordinator.currentPlaybackState.copyWith(
          status: PlaybackStatus.error,
          isBuffering: false,
          error: f,
        ),
      );
    });
  }

  Future<List<AuthorizedEmbedPlaybackConfig>>
      _resolveAuthorizedEmbedOptions() async {
    final registry = ref.read(streamingProviderRegistryProvider);
    final embedProviders = registry
        .activeAdaptersFor(widget.item)
        .whereType<DynamicEmbedSourceProvider>()
        .toList(growable: false);
    if (embedProviders.isEmpty) {
      return const <AuthorizedEmbedPlaybackConfig>[];
    }

    final resolved = <AuthorizedEmbedPlaybackConfig>[];
    for (final provider in embedProviders) {
      final res = await provider.resolveSources(
        item: widget.item,
        seasonNumber: widget.seasonNumber,
        episodeNumber: widget.episodeNumber,
      );
      res.fold(
        onSuccess: (sources) {
          for (final s in sources) {
            if (!s.isAuthorizedEmbed) continue;
            final cfg = provider.buildPlaybackConfig(
              source: s,
              item: widget.item,
              seasonNumber: widget.seasonNumber,
              episodeNumber: widget.episodeNumber,
            );
            if (cfg != null) resolved.add(cfg);
          }
        },
        onFailure: (_) {},
      );
    }
    return resolved;
  }

  Future<void> _openEmbedConfig(AuthorizedEmbedPlaybackConfig config) async {
    await _coordinator.backend.stop();
    if (!mounted) return;
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => AuthorizedEmbedPlaybackPage(
          config: config,
          availableEmbedConfigs: _embedConfigs,
          tvId: widget.item.mediaType == MediaType.tv
              ? widget.item.externalId
              : null,
        ),
      ),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      if (_state.status == PlaybackStatus.playing) {
        unawaited(_coordinator.backend.pause());
      }
    }
  }

  @override
  void dispose() {
    unawaited(_sessionTracker.flushOnExit(_state));
    WidgetsBinding.instance.removeObserver(this);
    if (_isFullscreen) {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
      if (Platform.isAndroid) {
        unawaited(SystemChrome.setPreferredOrientations(const []));
      }
    }
    unawaited(_stateSub?.cancel());
    super.dispose();
  }

  Future<void> _toggleFullscreen() async {
    final next = !_isFullscreen;
    setState(() => _isFullscreen = next);
    await SystemChrome.setEnabledSystemUIMode(
      next ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
    if (Platform.isAndroid) {
      await SystemChrome.setPreferredOrientations(
        next
            ? const [
                DeviceOrientation.landscapeLeft,
                DeviceOrientation.landscapeRight,
              ]
            : const [],
      );
    }
  }

  Future<void> _showSourcePicker() async {
    final sources = _coordinator.availableSources;
    if (sources.isEmpty && _embedConfigs.isEmpty) return;

    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) {
        final totalCount = sources.length + _embedConfigs.length;
        return SafeArea(
          child: ListView.separated(
            shrinkWrap: true,
            itemCount: totalCount,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (ctx, index) {
              if (index < sources.length) {
                final src = sources[index];
                final isSelected = src.id == _coordinator.activeSource?.id;
                return ListTile(
                  leading: Icon(
                    isSelected ? Icons.check_circle : Icons.play_circle_outline,
                  ),
                  title: Text(src.label ?? src.providerName),
                  subtitle: Text(
                    [
                      src.contentKind.displayLabel,
                      if (src.duration != null) '${src.duration!.inMinutes}m',
                      src.providerName,
                      src.type.name,
                      src.license.name,
                      if (src.license.attributionText != null)
                        src.license.attributionText!,
                    ].join(' • '),
                  ),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    unawaited(_coordinator.switchSource(src));
                  },
                );
              }
              final embedCfg = _embedConfigs[index - sources.length];
              return ListTile(
                leading: const Icon(Icons.open_in_browser_outlined),
                title: Text(
                  embedCfg.source.label ??
                      '${embedCfg.source.providerName} (Embed)',
                ),
                subtitle: Text(
                  '${embedCfg.source.providerName} • Authorized Embed WebView • '
                  '${embedCfg.source.license.name}',
                ),
                onTap: () {
                  Navigator.of(ctx).pop();
                  unawaited(_openEmbedConfig(embedCfg));
                },
              );
            },
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final coordinator = ref.watch(playbackCoordinatorProvider);
    final active = coordinator.activeSource;
    final hasError = _state.status == PlaybackStatus.error;
    final isLoading = _resolving ||
        _state.status == PlaybackStatus.loading ||
        _state.isBuffering;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: _isFullscreen
          ? null
          : AppBar(
              title: Text(
                widget.item.title,
                overflow: TextOverflow.ellipsis,
              ),
              actions: [
                if (_coordinator.availableSources.isNotEmpty ||
                    _embedConfigs.isNotEmpty)
                  TextButton.icon(
                    onPressed: _showSourcePicker,
                    icon: const Icon(Icons.tune),
                    label: Text(
                      active?.qualityHeight != null
                          ? '${active!.qualityHeight}p'
                          : 'Sources (${_coordinator.availableSources.length + _embedConfigs.length})',
                    ),
                  ),
              ],
            ),
      body: SafeArea(
        top: !_isFullscreen,
        bottom: !_isFullscreen,
        child: Column(
          children: [
            Expanded(
              child: Stack(
                alignment: Alignment.center,
                children: [
                  _buildVideoSurface(),
                  if (isLoading && !hasError)
                    const CircularProgressIndicator(),
                  if (hasError)
                    _ErrorOverlay(
                      message: _state.error?.message ??
                          'Playback failed for all available sources.',
                      onRetry: _startLoad,
                      embedConfigs: _embedConfigs,
                      onOpenEmbed: _openEmbedConfig,
                    ),
                ],
              ),
            ),
            if (active != null)
              Container(
                width: double.infinity,
                color: Colors.black87,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 6,
                ),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _ClassificationBadge(kind: active.contentKind),
                    if (active.duration != null)
                      Text(
                        '${active.duration!.inMinutes}m',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              color: Colors.white70,
                            ),
                      ),
                    Text(
                      '${active.providerName} • ${active.license.name}'
                      '${active.license.attributionRequired && active.license.attributionText != null ? ' • ${active.license.attributionText}' : ''}',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: Colors.white70,
                          ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            _PlaybackControlsBar(
              state: _state,
              isFullscreen: _isFullscreen,
              dragSeekSeconds: _dragSeekSeconds,
              onPlayPause: () {
                if (_state.status == PlaybackStatus.playing) {
                  unawaited(_coordinator.backend.pause());
                } else {
                  unawaited(_coordinator.backend.play());
                }
              },
              onSeekChanged: (v) => setState(() => _dragSeekSeconds = v),
              onSeekEnd: (v) {
                setState(() => _dragSeekSeconds = null);
                unawaited(
                  _coordinator.backend.seek(Duration(seconds: v.round())),
                );
              },
              onVolumeChanged: (v) =>
                  unawaited(_coordinator.backend.setVolume(v)),
              onToggleFullscreen: _toggleFullscreen,
              onOpenSources: _coordinator.availableSources.isNotEmpty
                  ? _showSourcePicker
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildVideoSurface() {
    final backend = _coordinator.backend;
    if (backend is MediaKitVideoBackend && backend.videoController != null) {
      return Center(
        child: Video(
          controller: backend.videoController!,
          controls: NoVideoControls,
        ),
      );
    }
    return const ColoredBox(
      color: Colors.black,
      child: Center(
        child: Icon(Icons.ondemand_video, size: 64, color: Colors.white24),
      ),
    );
  }
}

class _ErrorOverlay extends StatelessWidget {
  const _ErrorOverlay({
    required this.message,
    required this.onRetry,
    this.embedConfigs = const <AuthorizedEmbedPlaybackConfig>[],
    this.onOpenEmbed,
  });

  final String message;
  final VoidCallback onRetry;
  final List<AuthorizedEmbedPlaybackConfig> embedConfigs;
  final ValueChanged<AuthorizedEmbedPlaybackConfig>? onOpenEmbed;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.all(24),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.black87,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white24),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.error_outline, color: Colors.redAccent, size: 40),
          const SizedBox(height: 12),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh),
            label: const Text('Retry'),
          ),
          if (embedConfigs.isNotEmpty && onOpenEmbed != null) ...[
            const SizedBox(height: 16),
            const Divider(color: Colors.white24),
            const SizedBox(height: 8),
            const Text(
              'Authorized Embed Players (WebView)',
              style: TextStyle(
                color: Colors.white70,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: embedConfigs
                  .map(
                    (cfg) => OutlinedButton.icon(
                      onPressed: () => onOpenEmbed!(cfg),
                      icon: const Icon(Icons.open_in_browser_outlined, size: 16),
                      label: Text('Open ${cfg.source.providerName} (Embed)'),
                    ),
                  )
                  .toList(growable: false),
            ),
          ],
        ],
      ),
    );
  }
}

class _PlaybackControlsBar extends StatelessWidget {
  const _PlaybackControlsBar({
    required this.state,
    required this.isFullscreen,
    required this.dragSeekSeconds,
    required this.onPlayPause,
    required this.onSeekChanged,
    required this.onSeekEnd,
    required this.onVolumeChanged,
    required this.onToggleFullscreen,
    this.onOpenSources,
  });

  final PlaybackState state;
  final bool isFullscreen;
  final double? dragSeekSeconds;
  final VoidCallback onPlayPause;
  final ValueChanged<double> onSeekChanged;
  final ValueChanged<double> onSeekEnd;
  final ValueChanged<double> onVolumeChanged;
  final VoidCallback onToggleFullscreen;
  final VoidCallback? onOpenSources;

  String _formatDuration(Duration d) {
    final totalSec = d.inSeconds;
    final hours = totalSec ~/ 3600;
    final minutes = (totalSec % 3600) ~/ 60;
    final seconds = totalSec % 60;
    final mm = minutes.toString().padLeft(2, '0');
    final ss = seconds.toString().padLeft(2, '0');
    if (hours > 0) {
      return '$hours:$mm:$ss';
    }
    return '$mm:$ss';
  }

  @override
  Widget build(BuildContext context) {
    final maxSec = state.duration.inSeconds > 0
        ? state.duration.inSeconds.toDouble()
        : 1.0;
    final currentSec =
        (dragSeekSeconds ?? state.position.inSeconds.toDouble()).clamp(
      0.0,
      maxSec,
    );
    final isWide = MediaQuery.sizeOf(context).width >= 600;

    return Container(
      color: Colors.black87,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(
                _formatDuration(Duration(seconds: currentSec.round())),
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
              Expanded(
                child: Slider(
                  value: currentSec,
                  min: 0,
                  max: maxSec,
                  onChanged: state.duration > Duration.zero ? onSeekChanged : null,
                  onChangeEnd: state.duration > Duration.zero ? onSeekEnd : null,
                ),
              ),
              Text(
                _formatDuration(state.duration),
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ],
          ),
          Row(
            children: [
              IconButton(
                tooltip:
                    state.status == PlaybackStatus.playing ? 'Pause' : 'Play',
                color: Colors.white,
                onPressed: onPlayPause,
                icon: Icon(
                  state.status == PlaybackStatus.playing
                      ? Icons.pause
                      : Icons.play_arrow,
                ),
              ),
              if (isWide) ...[
                IconButton(
                  tooltip: state.volume == 0 ? 'Unmute' : 'Mute',
                  color: Colors.white70,
                  onPressed: () =>
                      onVolumeChanged(state.volume == 0 ? 1.0 : 0.0),
                  icon: Icon(
                    state.volume == 0 ? Icons.volume_off : Icons.volume_up,
                  ),
                ),
                SizedBox(
                  width: 110,
                  child: Slider(
                    value: state.volume.clamp(0.0, 1.0),
                    onChanged: onVolumeChanged,
                  ),
                ),
              ],
              const Spacer(),
              if (onOpenSources != null)
                IconButton(
                  tooltip: 'Switch Source',
                  color: Colors.white70,
                  onPressed: onOpenSources,
                  icon: const Icon(Icons.subtitles_outlined),
                ),
              IconButton(
                tooltip: isFullscreen ? 'Exit Fullscreen' : 'Fullscreen',
                color: Colors.white,
                onPressed: onToggleFullscreen,
                icon: Icon(
                  isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ClassificationBadge extends StatelessWidget {
  const _ClassificationBadge({required this.kind});

  final SourceContentKind kind;

  @override
  Widget build(BuildContext context) {
    final Color bg = switch (kind) {
      SourceContentKind.fullMovie => Colors.green.shade800,
      SourceContentKind.unknown => Colors.blueGrey.shade700,
      SourceContentKind.trailer ||
      SourceContentKind.teaser ||
      SourceContentKind.clip ||
      SourceContentKind.promotional =>
        Colors.amber.shade900,
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        kind.displayLabel,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
