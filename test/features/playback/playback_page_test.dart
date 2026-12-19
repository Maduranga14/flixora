import 'dart:async';

import 'package:flixora/core/errors/app_failure.dart';
import 'package:flixora/core/errors/result.dart';
import 'package:flixora/features/discovery/domain/media_item.dart';
import 'package:flixora/features/playback/domain/playable_source.dart';
import 'package:flixora/features/playback/domain/playback_coordinator.dart';
import 'package:flixora/features/playback/domain/video_player_backend.dart';
import 'package:flixora/features/playback/presentation/pages/playback_page.dart';
import 'package:flixora/features/playback/presentation/providers/playback_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _StubBackend implements VideoPlayerBackend {
  @override
  PlaybackState get currentState => const PlaybackState();

  @override
  Future<void> dispose() async {}

  @override
  Future<void> initialize({bool enableHardwareAcceleration = true}) async {}

  @override
  Future<void> open(PlayableSource source, {Duration? startPosition}) async {}

  @override
  Future<void> pause() async {}

  @override
  Future<void> play() async {}

  @override
  Future<void> seek(Duration position) async {}

  @override
  Future<void> setVolume(double volume) async {}

  @override
  Stream<PlaybackState> get stateStream => const Stream.empty();

  @override
  Future<void> stop() async {}
}

class _StubCoordinator implements PlaybackCoordinator {
  _StubCoordinator({required this.emitError});

  final bool emitError;
  final _controller = StreamController<PlaybackState>.broadcast();
  final _backend = _StubBackend();

  final _source = PlayableSource(
    id: 'ia:popeye:mp4',
    providerName: 'Internet Archive',
    type: SourceType.directHttp,
    uri: Uri.parse('https://archive.org/download/popeye/popeye.mp4'),
    license: const SourceLicenseInfo(
      name: 'Creative Commons',
      isAuthorized: true,
      attributionRequired: true,
      attributionText: 'Creator: Fleischer',
    ),
    contentKind: SourceContentKind.trailer,
    duration: const Duration(minutes: 2),
    qualityHeight: 720,
  );

  PlaybackState _state = const PlaybackState(status: PlaybackStatus.loading);

  @override
  PlayableSource? get activeSource => emitError ? null : _source;

  @override
  List<PlayableSource> get availableSources => emitError ? const [] : [_source];

  @override
  VideoPlayerBackend get backend => _backend;

  @override
  PlaybackState get currentPlaybackState => _state;

  @override
  Stream<PlaybackState> get playbackStateStream => _controller.stream;

  @override
  Future<Result<void>> loadForMedia(
    MediaItem item, {
    int? seasonNumber,
    int? episodeNumber,
    Duration? startPosition,
  }) async {
    if (emitError) {
      _state = const PlaybackState(
        status: PlaybackStatus.error,
        error: PlaybackFailure(message: 'No authorized sources available.'),
      );
      _controller.add(_state);
      return FailureResult<void>(_state.error!);
    }
    _state = const PlaybackState(
      status: PlaybackStatus.playing,
      position: Duration(seconds: 10),
      duration: Duration(minutes: 5),
    );
    _controller.add(_state);
    return const Success<void>(null);
  }

  @override
  Future<Result<void>> loadAndPlay(
    List<PlayableSource> candidates, {
    Duration? startPosition,
  }) async =>
      const Success<void>(null);

  @override
  Future<void> retryActiveOrNext() async {}

  @override
  Future<Result<void>> switchSource(PlayableSource source) async =>
      const Success<void>(null);

  @override
  Future<void> dispose() async {
    await _controller.close();
  }
}

void main() {
  const sampleMovie = MediaItem(
    externalId: '1',
    provider: MetadataProviderId.tmdb,
    mediaType: MediaType.movie,
    title: 'Popeye',
  );

  testWidgets('PlaybackPage shows controls, source quality, and attribution', (
    tester,
  ) async {
    final coordinator = _StubCoordinator(emitError: false);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          playbackCoordinatorProvider.overrideWithValue(coordinator),
        ],
        child: const MaterialApp(
          home: PlaybackPage(item: sampleMovie),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Popeye'), findsOneWidget);
    expect(find.text('720p'), findsOneWidget);
    expect(find.text('Trailer'), findsOneWidget);
    expect(find.text('2m'), findsOneWidget);
    expect(find.textContaining('Creative Commons'), findsOneWidget);
    expect(find.byIcon(Icons.pause), findsOneWidget);
    expect(find.byIcon(Icons.fullscreen), findsOneWidget);
  });

  testWidgets('PlaybackPage shows error overlay and Retry button on failure', (
    tester,
  ) async {
    final coordinator = _StubCoordinator(emitError: true);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          playbackCoordinatorProvider.overrideWithValue(coordinator),
        ],
        child: const MaterialApp(
          home: PlaybackPage(item: sampleMovie),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No authorized sources available.'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });
}
