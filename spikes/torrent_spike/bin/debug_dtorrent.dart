import 'dart:async';
import 'dart:io';
import 'package:dtorrent_task_v2/dtorrent_task_v2.dart';

Future<void> main() async {
  final model = await TorrentModel.parse('d:\\Flixora\\spikes\\torrent_spike\\bbb.torrent');
  model.announces.addAll([
    Uri.parse('udp://tracker.opentrackr.org:1337/announce'),
    Uri.parse('udp://open.stealth.si:80/announce'),
    Uri.parse('udp://tracker.torrent.eu.org:451/announce'),
  ]);
  stdout.writeln('Name=${model.name} Announces=${model.announces.length}');
  final dir = await Directory.systemTemp.createTemp('dtorrent_bbb_');
  final task = TorrentTask.newTask(
    model,
    dir.path,
    true,
    null,
    null,
    SequentialConfig.forVideoStreaming(),
  );
  await task.start();
  await task.startStreaming();
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(const Duration(seconds: 2));
    stdout.writeln(
      't=${(i + 1) * 2}s progress=${(task.progress * 100).toStringAsFixed(2)}% '
      'downloaded=${task.downloaded} peers=${task.connectedPeersNumber}/${task.seederNumber}/${task.allPeersNumber} '
      'speed=${(task.currentDownloadSpeed * 1000 / 1024).toStringAsFixed(1)}KB/s',
    );
    if ((task.downloaded ?? 0) > 256 * 1024) {
      // Probe Range request once we have data
      final client = HttpClient();
      try {
        final req = await client.getUrl(
          Uri.parse('http://127.0.0.1:9090/Big%20Buck%20Bunny/Big%20Buck%20Bunny.mp4'),
        );
        req.headers.add('Range', 'bytes=0-65535');
        final resp = await req.close().timeout(const Duration(seconds: 10));
        final bytes = await resp.fold<int>(0, (a, b) => a + b.length);
        stdout.writeln(
          'RANGE status=${resp.statusCode} acceptRanges=${resp.headers.value('accept-ranges')} contentRange=${resp.headers.value('content-range')} bytes=$bytes',
        );
      } finally {
        client.close(force: true);
      }
      break;
    }
  }
  await task.stop();
  await dir.delete(recursive: true);
}
