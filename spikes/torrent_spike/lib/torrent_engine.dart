import 'dart:async';
import 'dart:io';

import 'package:dtorrent_task_v2/dtorrent_task_v2.dart';

class TorrentStreamSession {
  TorrentStreamSession({
    required this.streamUrl,
    required this.selectedFileName,
    required this.selectedFileLength,
    required this.saveDir,
  });

  final Uri streamUrl;
  final String selectedFileName;
  final int selectedFileLength;
  final Directory saveDir;
}

class TorrentStats {
  const TorrentStats({
    required this.progress,
    required this.connectedPeers,
    required this.seeders,
    required this.allPeers,
    required this.downloadSpeedBps,
    required this.downloadedBytes,
  });

  final double progress;
  final int connectedPeers;
  final int seeders;
  final int allPeers;
  final double downloadSpeedBps;
  final int downloadedBytes;
}

abstract interface class TorrentEngine {
  Future<TorrentStreamSession> startTorrentFile(File torrentFile);
  TorrentStats? getStats();
  Future<void> stopAndCleanup();
}

class DtorrentTaskEngine implements TorrentEngine {
  TorrentTask? _task;
  Directory? _saveDir;

  @override
  Future<TorrentStreamSession> startTorrentFile(File torrentFile) async {
    final model = await TorrentModel.parse(torrentFile.path);
    final videoFile = model.files.firstWhere(
      (f) =>
          f.name.toLowerCase().endsWith('.mp4') ||
          f.name.toLowerCase().endsWith('.mkv') ||
          f.name.toLowerCase().endsWith('.webm'),
      orElse: () => model.files.first,
    );

    _saveDir = await Directory.systemTemp.createTemp('flixora_dtorrent_');
    final config = SequentialConfig.forVideoStreaming();
    final task = TorrentTask.newTask(
      model,
      _saveDir!.path,
      true,
      null,
      null,
      config,
    );
    _task = task;

    await task.start();
    await task.startStreaming();

    final encodedPath = videoFile.path
        .split('/')
        .map(Uri.encodeComponent)
        .join('/');
    return TorrentStreamSession(
      streamUrl: Uri.parse('http://127.0.0.1:9090/$encodedPath'),
      selectedFileName: videoFile.name,
      selectedFileLength: videoFile.length,
      saveDir: _saveDir!,
    );
  }

  @override
  TorrentStats? getStats() {
    final t = _task;
    if (t == null) return null;
    return TorrentStats(
      progress: t.progress,
      connectedPeers: t.connectedPeersNumber,
      seeders: t.seederNumber,
      allPeers: t.allPeersNumber,
      downloadSpeedBps: t.currentDownloadSpeed * 1000,
      downloadedBytes: t.downloaded ?? 0,
    );
  }

  @override
  Future<void> stopAndCleanup() async {
    final t = _task;
    _task = null;
    if (t != null) {
      await t.stop();
    }
    final dir = _saveDir;
    _saveDir = null;
    if (dir != null && await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }
}
