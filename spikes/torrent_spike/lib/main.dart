import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'torrent_engine.dart';

const bool kAutoSmoke = bool.fromEnvironment('AUTO_SMOKE', defaultValue: false);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  runApp(const TorrentSpikeApp());
}

class TorrentSpikeApp extends StatelessWidget {
  const TorrentSpikeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      theme: ThemeData.dark(useMaterial3: true),
      home: const TorrentStreamPage(),
    );
  }
}

class TorrentStreamPage extends StatefulWidget {
  const TorrentStreamPage({super.key});

  @override
  State<TorrentStreamPage> createState() => _TorrentStreamPageState();
}

class _TorrentStreamPageState extends State<TorrentStreamPage> {
  final TorrentEngine _engine = DtorrentTaskEngine();
  late final Player _player;
  late final VideoController _controller;

  String _status = 'Idle';

  @override
  void initState() {
    super.initState();
    _player = Player();
    _controller = VideoController(_player);
    if (kAutoSmoke) {
      unawaited(_runSmoke());
    }
  }

  Future<int> _dirSizeBytes(Directory dir) async {
    if (!await dir.exists()) return 0;
    var total = 0;
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        total += await entity.length();
      }
    }
    return total;
  }

  Future<void> _runSmoke() async {
    final log = StringBuffer();
    final sw = Stopwatch()..start();
    try {
      final torrentFile = File('d:\\Flixora\\spikes\\torrent_spike\\test.torrent');
      final session = await _engine.startTorrentFile(torrentFile);
      log.writeln(
        'Started: file=${session.selectedFileName} len=${session.selectedFileLength} url=${session.streamUrl}',
      );

      // Probe HTTP HEAD + Range request
      final client = HttpClient();
      try {
        final headReq = await client.openUrl('HEAD', session.streamUrl);
        final headResp = await headReq.close();
        await headResp.drain<void>();
        log.writeln('HEAD status=${headResp.statusCode}');

        final rangeReq = await client.getUrl(session.streamUrl);
        rangeReq.headers.add('Range', 'bytes=0-65535');
        final rangeResp = await rangeReq.close().timeout(const Duration(seconds: 30));
        final bytes = await rangeResp.fold<int>(0, (a, b) => a + b.length);
        log.writeln(
          'RANGE status=${rangeResp.statusCode} acceptRanges=${rangeResp.headers.value('accept-ranges')} contentRange=${rangeResp.headers.value('content-range')} bytes=$bytes',
        );
      } finally {
        client.close(force: true);
      }

      // Open in media_kit
      String? lastErr;
      final sub = _player.stream.error.listen((e) => lastErr = e);
      await _player.open(Media(session.streamUrl.toString()));
      await _player.stream.duration
          .firstWhere((d) => d > Duration.zero)
          .timeout(const Duration(seconds: 45));
      final startupMs = sw.elapsedMilliseconds;

      await Future<void>.delayed(const Duration(seconds: 2));
      await _player.seek(const Duration(seconds: 10));
      await Future<void>.delayed(const Duration(seconds: 3));

      final stats = _engine.getStats();
      final diskBytes = await _dirSizeBytes(session.saveDir);
      final rssMb = (ProcessInfo.currentRss / (1024 * 1024)).toStringAsFixed(1);

      log.writeln(
        'MEDIA_KIT PASS | startupMs=$startupMs | pos=${_player.state.position.inSeconds}s | dur=${_player.state.duration.inSeconds}s | dim=${_player.state.width}x${_player.state.height} | err=$lastErr',
      );
      log.writeln(
        'STATS | progress=${((stats?.progress ?? 0) * 100).toStringAsFixed(2)}% | peers=${stats?.connectedPeers}/${stats?.seeders}/${stats?.allPeers} | downloaded=${stats?.downloadedBytes} | diskBytes=$diskBytes | rssMB=$rssMb',
      );
      await sub.cancel();

      await _player.dispose();
      await _engine.stopAndCleanup();
      log.writeln('Cleanup PASS | saveDirExists=${await session.saveDir.exists()}');

      await File('d:\\Flixora\\spikes\\torrent_spike\\torrent_smoke_result.txt')
          .writeAsString(log.toString());
      exit(0);
    } catch (e, st) {
      log.writeln('FAIL: $e\n$st');
      await _player.dispose();
      await _engine.stopAndCleanup();
      await File('d:\\Flixora\\spikes\\torrent_spike\\torrent_smoke_result.txt')
          .writeAsString(log.toString());
      exit(1);
    }
  }

  @override
  void dispose() {
    _player.dispose();
    unawaited(_engine.stopAndCleanup());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('dtorrent_task_v2 + media_kit Spike')),
      body: Column(
        children: [
          Expanded(child: Video(controller: _controller)),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(_status),
          ),
        ],
      ),
    );
  }
}
