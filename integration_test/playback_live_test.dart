import 'package:flixora/core/logging/app_logger.dart';
import 'package:flixora/features/playback/data/default_playback_coordinator.dart';
import 'package:flixora/features/playback/data/media_kit/media_kit_video_backend.dart';
import 'package:flixora/features/playback/domain/playable_source.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  testWidgets(
    'MediaKitVideoBackend + DefaultPlaybackCoordinator plays HLS and Internet Archive MP4 on Windows',
    (tester) async {
      final logger = StructuredAppLogger(verbose: false);
      final backend = MediaKitVideoBackend(logger: logger);
      final coordinator = DefaultPlaybackCoordinator(
        providers: const [],
        backend: backend,
        logger: logger,
      );

      await backend.initialize();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: Video(controller: backend.videoController!),
            ),
          ),
        ),
      );

      final hlsSource = PlayableSource(
        id: 'hls_mux',
        providerName: 'MuxTest',
        type: SourceType.hls,
        uri: Uri.parse('https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8'),
        license: const SourceLicenseInfo(name: 'Test Stream', isAuthorized: true),
        qualityHeight: 1080,
      );

      final iaMp4Source = PlayableSource(
        id: 'ia_popeye',
        providerName: 'Internet Archive',
        type: SourceType.directHttp,
        uri: Uri.parse(
          'https://archive.org/download/popeye_taxi-turvey/popeye_taxi-turvey_512kb.mp4',
        ),
        license: const SourceLicenseInfo(
          name: 'Public Domain',
          isAuthorized: true,
        ),
        qualityHeight: 360,
      );

      final loadRes = await coordinator.loadAndPlay([iaMp4Source, hlsSource]);
      expect(loadRes.isSuccess, isTrue);
      expect(coordinator.activeSource?.id, 'hls_mux');

      await backend.stateStream
          .firstWhere((s) => s.duration > Duration.zero)
          .timeout(const Duration(seconds: 25));

      await backend.seek(const Duration(seconds: 20));
      await backend.pause();
      await backend.setVolume(0.5);

      final switchRes = await coordinator.switchSource(iaMp4Source);
      expect(switchRes.isSuccess, isTrue);
      expect(coordinator.activeSource?.id, 'ia_popeye');

      await backend.stateStream
          .firstWhere((s) => s.duration > Duration.zero)
          .timeout(const Duration(seconds: 25));

      expect(backend.currentState.error, isNull);
      await coordinator.dispose();
    },
  );
}
