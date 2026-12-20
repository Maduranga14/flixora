import 'library_models.dart';

/// Ratio of media duration at or above which playback is considered completed.
const double kPlaybackCompletionRatio = 0.90;

/// Remaining seconds threshold for longer media (>= 2 minutes) to count as
/// completed (e.g., end credits).
const int kPlaybackCompletionRemainingSeconds = 30;
const int kMinDurationForRemainingThresholdSeconds = 120;

/// Returns `true` when [positionSeconds] and [durationSeconds] satisfy the
/// playback completion threshold, or [explicitlyCompleted] is `true`.
bool isPlaybackCompleted({
  required int positionSeconds,
  required int durationSeconds,
  bool explicitlyCompleted = false,
}) {
  if (explicitlyCompleted) return true;
  if (durationSeconds <= 0 || positionSeconds <= 0) return false;
  if (positionSeconds >= durationSeconds) return true;
  if (positionSeconds / durationSeconds >= kPlaybackCompletionRatio) {
    return true;
  }
  if (durationSeconds >= kMinDurationForRemainingThresholdSeconds &&
      (durationSeconds - positionSeconds) <=
          kPlaybackCompletionRemainingSeconds) {
    return true;
  }
  return false;
}

/// Whether [item] should appear in the Continue Watching rail.
///
/// Excludes deleted items, items with zero progress, and items that are
/// explicitly completed or past the completion threshold.
bool shouldShowInContinueWatching(WatchHistoryItem item) {
  if (item.deletedAt != null) return false;
  if (item.completed) return false;
  if (item.positionSeconds <= 0) return false;
  return !isPlaybackCompleted(
    positionSeconds: item.positionSeconds,
    durationSeconds: item.durationSeconds,
  );
}
