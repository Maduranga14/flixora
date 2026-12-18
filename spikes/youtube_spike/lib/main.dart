import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:youtube_player_iframe/youtube_player_iframe.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const YoutubeSpikeApp());
}

class YoutubeSpikeApp extends StatelessWidget {
  const YoutubeSpikeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      theme: ThemeData.dark(useMaterial3: true),
      home: const YoutubeSpikePage(),
    );
  }
}

class YoutubeSpikePage extends StatefulWidget {
  const YoutubeSpikePage({super.key});

  @override
  State<YoutubeSpikePage> createState() => _YoutubeSpikePageState();
}

class _YoutubeSpikePageState extends State<YoutubeSpikePage> {
  YoutubePlayerController? _mobileController;

  @override
  void initState() {
    super.initState();
    if (Platform.isAndroid) {
      _mobileController = YoutubePlayerController.fromVideoId(
        videoId: 'aqz-KE-bpKQ', // Big Buck Bunny official Blender upload
        autoPlay: false,
        params: const YoutubePlayerParams(showFullscreenButton: true),
      );
    }
  }

  @override
  void dispose() {
    _mobileController?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('YouTube Embed Spike')),
      body: Center(
        child: Platform.isWindows
            ? InAppWebView(
                initialData: InAppWebViewInitialData(
                  data: '''
<!DOCTYPE html>
<html>
  <body style="margin:0;background:#000;">
    <iframe width="100%" height="100%"
      src="https://www.youtube.com/embed/aqz-KE-bpKQ?enablejsapi=1"
      frameborder="0" allow="autoplay; encrypted-media" allowfullscreen>
    </iframe>
  </body>
</html>
''',
                  baseUrl: WebUri('https://www.youtube.com'),
                ),
              )
            : YoutubePlayer(controller: _mobileController!),
      ),
    );
  }
}
