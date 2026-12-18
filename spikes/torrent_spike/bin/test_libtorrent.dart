import 'dart:io';
import 'package:libtorrent_dart/libtorrent_dart.dart';

Future<void> main() async {
  final tempDir = await Directory.systemTemp.createTemp('lt_bbb_');
  final session = createSession();
  try {
    final handle = session.addMagnet(
      magnetUri:
          'magnet:?xt=urn:btih:dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c'
          '&dn=Big+Buck+Bunny'
          '&tr=udp%3A%2F%2Ftracker.opentrackr.org%3A1337%2Fannounce'
          '&tr=udp%3A%2F%2Fopen.stealth.si%3A80%2Fannounce'
          '&tr=udp%3A%2F%2Ftracker.torrent.eu.org%3A451%2Fannounce',
      savePath: tempDir.path,
    );
    for (var i = 0; i < 8; i++) {
      await Future<void>.delayed(const Duration(seconds: 2));
      final st = handle.getStatus();
      stdout.writeln(
        't=${(i + 1) * 2}s state=${st.state} progress=${(st.progress * 100).toStringAsFixed(2)}% '
        'peers=${st.numPeers} seeds=${st.numSeeds} down=${(st.downloadRate / 1024).toStringAsFixed(1)}KB/s',
      );
    }
  } finally {
    session.close();
    await tempDir.delete(recursive: true);
  }
}
