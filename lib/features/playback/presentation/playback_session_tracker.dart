import 'dart:async';

import '../../discovery/domain/media_item.dart';
import '../../library/domain/library_models.dart';
import '../../library/domain/library_repository.dart';
import '../../library/domain/playback_progress_policy.dart';
import '../domain/video_player_backend.dart';

/// Coordinates throttled playback-progress persistence and deduplicated
/// viewing-session history events for a single playback session.
class PlaybackSessionTracker {
  PlaybackSessionTracker({
    required this.libraryRepository,
    required this.item,
    this.seasonNumber,
    this.episodeNumber,
    this.throttleInterval = const Duration(seconds: 10),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now,
       _sessionStartedAt = (clock ?? DateTime.now)().toUtc();

  final LibraryRepository libraryRepository;
  final MediaItem item;
  final int? seasonNumber;
  final int? episodeNumber;
  final Duration throttleInterval;
  final DateTime Function() _clock;
  final DateTime _sessionStartedAt;

  int _progressEpoch = 0;
  bool _epochLoaded = false;
  bool _hasGenuinePlayback = false;
  bool _sessionEventRecorded = false;
  bool _isDisposed = false;

  DateTime? _lastSavedAt;
  int _lastSavedPositionSeconds = -1;
  bool _lastSavedCompleted = false;
  PlaybackStatus? _previousStatus;
  DateTime? _playingSegmentStartedAt;
  int _accumulatedWatchSeconds = 0;

  bool get hasGenuinePlayback => _hasGenuinePlayback;
  bool get sessionEventRecorded => _sessionEventRecorded;
  int get progressEpoch => _progressEpoch;

  String get _progressId => WatchHistoryItem.buildId(
    provider: item.provider,
    mediaType: item.mediaType,
    externalId: item.externalId,
    seasonNumber: seasonNumber,
    episodeNumber: episodeNumber,
  );

  /// Loads the existing `progressEpoch` for this title/episode so subsequent
  /// saves preserve or advance it without regressing.
  Future<void> initializeEpoch() async {
    if (_epochLoaded) return;
    _epochLoaded = true;
    try {
      final list = await libraryRepository.watchHistory().first;
      for (final entry in list) {
        if (entry.id == _progressId && entry.progressEpoch > _progressEpoch) {
          _progressEpoch = entry.progressEpoch;
          break;
        }
      }
    } catch (_) {
      // Non-fatal: default epoch 0 remains safe.
    }
  }

  /// Processes a [PlaybackState] update from the player backend.
  Future<void> onStateUpdate(PlaybackState state) async {
    if (_isDisposed) return;
    final now = _clock().toUtc();
    final posSec = state.position.inSeconds < 0 ? 0 : state.position.inSeconds;
    final durSec = state.duration.inSeconds < 0 ? 0 : state.duration.inSeconds;

    if (state.status == PlaybackStatus.playing) {
      _hasGenuinePlayback = true;
      _playingSegmentStartedAt ??= now;
    } else {
      _flushPlayingSegment(now);
    }

    if (posSec > 0 && state.status != PlaybackStatus.error) {
      _hasGenuinePlayback = true;
    }

    final completed = isPlaybackCompleted(
      positionSeconds: posSec,
      durationSeconds: durSec,
      explicitlyCompleted: state.status == PlaybackStatus.completed,
    );

    final transitionedToPause =
        _previousStatus == PlaybackStatus.playing &&
        state.status == PlaybackStatus.paused;
    final transitionedToCompleted =
        _previousStatus != PlaybackStatus.completed &&
        state.status == PlaybackStatus.completed;
    _previousStatus = state.status;

    if (transitionedToCompleted) {
      await _persistProgress(
        positionSeconds: posSec,
        durationSeconds: durSec,
        completed: true,
        now: now,
      );
      await recordSessionIfGenuine(
        durationWatchedSeconds: _effectiveWatchedSeconds(posSec),
      );
      return;
    }

    if (transitionedToPause) {
      await _persistProgress(
        positionSeconds: posSec,
        durationSeconds: durSec,
        completed: completed,
        now: now,
      );
      return;
    }

    if (state.status == PlaybackStatus.playing && posSec > 0) {
      final elapsedSinceSave = _lastSavedAt == null
          ? throttleInterval
          : now.difference(_lastSavedAt!);
      if (elapsedSinceSave >= throttleInterval &&
          (posSec - _lastSavedPositionSeconds).abs() >= 2) {
        await _persistProgress(
          positionSeconds: posSec,
          durationSeconds: durSec,
          completed: completed,
          now: now,
        );
      }
    }
  }

  /// Explicitly restarts playback from 0s, incrementing `progressEpoch` so
  /// completed progress is cleanly reset across devices.
  Future<void> restart({int durationSeconds = 0}) async {
    if (_isDisposed) return;
    await initializeEpoch();
    _progressEpoch += 1;
    _lastSavedPositionSeconds = -1;
    _lastSavedCompleted = false;
    await _persistProgress(
      positionSeconds: 0,
      durationSeconds: durationSeconds,
      completed: false,
      now: _clock().toUtc(),
      allowZeroPosition: true,
    );
  }

  /// Persists final progress (if meaningful) and records a single viewing
  /// session event on exit/dispose if genuine playback occurred.
  Future<void> flushOnExit(PlaybackState lastState) async {
    if (_isDisposed) return;
    _isDisposed = true;
    final now = _clock().toUtc();
    _flushPlayingSegment(now);

    final posSec =
        lastState.position.inSeconds < 0 ? 0 : lastState.position.inSeconds;
    final durSec =
        lastState.duration.inSeconds < 0 ? 0 : lastState.duration.inSeconds;
    final completed = isPlaybackCompleted(
      positionSeconds: posSec,
      durationSeconds: durSec,
      explicitlyCompleted: lastState.status == PlaybackStatus.completed,
    );

    if (_hasGenuinePlayback && (posSec > 0 || completed)) {
      await _persistProgress(
        positionSeconds: posSec,
        durationSeconds: durSec,
        completed: completed,
        now: now,
      );
      await recordSessionIfGenuine(
        durationWatchedSeconds: _effectiveWatchedSeconds(posSec),
      );
    }
  }

  /// Records a single `WatchHistoryEvent` for the current session when genuine
  /// playback has been established. Safe to call multiple times; only the first
  /// call per session persists an event.
  Future<void> recordSessionIfGenuine({
    bool? forceGenuine,
    int durationWatchedSeconds = 0,
  }) async {
    if (forceGenuine == true) {
      _hasGenuinePlayback = true;
    }
    if (!_hasGenuinePlayback || _sessionEventRecorded) return;
    _sessionEventRecorded = true;

    final now = _clock().toUtc();
    final eventId =
        'evt:$_progressId:${_sessionStartedAt.millisecondsSinceEpoch}';
    await libraryRepository.recordWatchHistoryEvent(
      WatchHistoryEvent(
        id: eventId,
        externalId: item.externalId,
        provider: item.provider,
        mediaType: item.mediaType,
        title: item.title,
        seasonNumber: seasonNumber,
        episodeNumber: episodeNumber,
        watchedAt: now,
        durationWatchedSeconds:
            durationWatchedSeconds < 0 ? 0 : durationWatchedSeconds,
      ),
    );
  }

  void _flushPlayingSegment(DateTime now) {
    final started = _playingSegmentStartedAt;
    if (started == null) return;
    final delta = now.difference(started).inSeconds;
    if (delta > 0) {
      _accumulatedWatchSeconds += delta;
    }
    _playingSegmentStartedAt = null;
  }

  int _effectiveWatchedSeconds(int fallbackPositionSeconds) {
    if (_accumulatedWatchSeconds > 0) return _accumulatedWatchSeconds;
    return fallbackPositionSeconds > 0 ? fallbackPositionSeconds : 0;
  }

  Future<void> _persistProgress({
    required int positionSeconds,
    required int durationSeconds,
    required bool completed,
    required DateTime now,
    bool allowZeroPosition = false,
  }) async {
    if (!allowZeroPosition && positionSeconds <= 0 && !completed) return;
    if (_lastSavedPositionSeconds == positionSeconds &&
        _lastSavedCompleted == completed) {
      return;
    }
    await initializeEpoch();
    _lastSavedAt = now;
    _lastSavedPositionSeconds = positionSeconds;
    _lastSavedCompleted = completed;

    await libraryRepository.upsertWatchHistory(
      WatchHistoryItem(
        id: _progressId,
        externalId: item.externalId,
        provider: item.provider,
        mediaType: item.mediaType,
        title: item.title,
        seasonNumber: seasonNumber,
        episodeNumber: episodeNumber,
        positionSeconds: positionSeconds,
        durationSeconds: durationSeconds,
        completed: completed,
        progressEpoch: _progressEpoch,
        updatedAt: now,
      ),
    );
  }
}
