import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

const bool kAutoSmoke = bool.fromEnvironment('AUTO_SMOKE', defaultValue: false);

const String kHlsTestUrl = 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8';
const String kHttpMp4Url =
    'https://archive.org/download/popeye_taxi-turvey/popeye_taxi-turvey_512kb.mp4';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  runApp(const MediaKitSpikeApp());
}

class MediaKitSpikeApp extends StatelessWidget {
  const MediaKitSpikeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Flixora media_kit Spike',
      theme: ThemeData.dark(useMaterial3: true),
      home: const PlaybackSpikePage(),
    );
  }
}

class PlaybackSpikePage extends StatefulWidget {
  const PlaybackSpikePage({super.key});

  @override
  State<PlaybackSpikePage> createState() => _PlaybackSpikePageState();
}

class _PlaybackSpikePageState extends State<PlaybackSpikePage> {
  late final Player _player;
  late final VideoController _controller;

  final List<StreamSubscription<dynamic>> _subs = [];
  String _activeLabel = 'None';
  String _lastError = 'None';
  bool _isBuffering = false;
  bool _isPlaying = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  int? _width;
  int? _height;

  @override
  void initState() {
    super.initState();
    _player = Player();
    _controller = VideoController(
      _player,
      configuration: const VideoControllerConfiguration(
        enableHardwareAcceleration: true,
      ),
    );

    _subs.addAll([
      _player.stream.playing.listen((v) => setState(() => _isPlaying = v)),
      _player.stream.buffering.listen((v) => setState(() => _isBuffering = v)),
      _player.stream.position.listen((v) => setState(() => _position = v)),
      _player.stream.duration.listen((v) => setState(() => _duration = v)),
      _player.stream.width.listen((v) => setState(() => _width = v)),
      _player.stream.height.listen((v) => setState(() => _height = v)),
      _player.stream.error.listen((e) {
        setState(() => _lastError = e);
        debugPrint('[media_kit error] $e');
      }),
    ]);

    if (kAutoSmoke) {
      unawaited(_runAutoSmoke());
    }
  }

  Future<void> _openMedia(String label, String url) async {
    setState(() {
      _activeLabel = label;
      _lastError = 'None';
    });
    await _player.open(Media(url));
  }

  Future<void> _runAutoSmoke() async {
    try {
      await _openMedia('HLS', kHlsTestUrl);
      await _player.stream.duration
          .firstWhere((d) => d > Duration.zero)
          .timeout(const Duration(seconds: 20));
      await Future<void>.delayed(const Duration(seconds: 2));
      await _player.seek(const Duration(seconds: 30));
      await Future<void>.delayed(const Duration(seconds: 2));
      final hlsPos = _player.state.position;
      final hlsDims = '${_player.state.width}x${_player.state.height}';

      await _openMedia('HTTP_MP4', kHttpMp4Url);
      await _player.stream.duration
          .firstWhere((d) => d > Duration.zero)
          .timeout(const Duration(seconds: 20));
      await Future<void>.delayed(const Duration(seconds: 2));
      await _player.seek(const Duration(seconds: 15));
      await Future<void>.delayed(const Duration(seconds: 2));
      final mp4Pos = _player.state.position;
      final mp4Dims = '${_player.state.width}x${_player.state.height}';

      final result =
          '[SMOKE_RESULT] PASS | HLS: pos=${hlsPos.inSeconds}s dim=$hlsDims | MP4: pos=${mp4Pos.inSeconds}s dim=$mp4Dims | err=$_lastError';
      debugPrint(result);
      await File('d:\\Flixora\\spikes\\media_kit_spike\\smoke_result.txt')
          .writeAsString('$result\n');
      exit(0);
    } catch (e) {
      final result = '[SMOKE_RESULT] FAIL | $e | lastError=$_lastError';
      debugPrint(result);
      await File('d:\\Flixora\\spikes\\media_kit_spike\\smoke_result.txt')
          .writeAsString('$result\n');
      exit(1);
    }
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Flixora Phase 0 - media_kit Spike')),
      body: Column(
        children: [
          Expanded(
            child: Center(
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: Video(controller: _controller),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ElevatedButton(
                  onPressed: () => _openMedia('HLS', kHlsTestUrl),
                  child: const Text('Play HLS (.m3u8)'),
                ),
                ElevatedButton(
                  onPressed: () => _openMedia('HTTP MP4', kHttpMp4Url),
                  child: const Text('Play HTTP MP4'),
                ),
                ElevatedButton(
                  onPressed: () => _player.playOrPause(),
                  child: Text(_isPlaying ? 'Pause' : 'Play'),
                ),
                ElevatedButton(
                  onPressed: () => _player.seek(
                    _position + const Duration(seconds: 15),
                  ),
                  child: const Text('Seek +15s'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 12, left: 12, right: 12),
            child: Text(
              'Source: $_activeLabel | Playing: $_isPlaying | Buffering: $_isBuffering | '
              'Pos: ${_position.inSeconds}s / ${_duration.inSeconds}s | '
              'Res: ${_width ?? 0}x${_height ?? 0} | Error: $_lastError',
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }
}
