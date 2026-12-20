class GuestDataSummary {
  const GuestDataSummary({
    this.watchlistCount = 0,
    this.favouritesCount = 0,
    this.progressCount = 0,
    this.historyEventsCount = 0,
    this.preferencesCount = 0,
    this.outboxCount = 0,
  });

  final int watchlistCount;
  final int favouritesCount;
  final int progressCount;
  final int historyEventsCount;
  final int preferencesCount;
  final int outboxCount;

  bool get hasData =>
      watchlistCount > 0 ||
      favouritesCount > 0 ||
      progressCount > 0 ||
      historyEventsCount > 0 ||
      preferencesCount > 0;
}

class GuestMergeResult {
  const GuestMergeResult({
    required this.targetAccountId,
    required this.mergedWatchlistCount,
    required this.mergedFavouritesCount,
    required this.mergedProgressCount,
    required this.mergedHistoryEventsCount,
    this.mergedPreferencesCount = 0,
    required this.rewrittenOutboxCount,
  });

  final String targetAccountId;
  final int mergedWatchlistCount;
  final int mergedFavouritesCount;
  final int mergedProgressCount;
  final int mergedHistoryEventsCount;
  final int mergedPreferencesCount;
  final int rewrittenOutboxCount;
}

class SignOutOutcome {
  const SignOutOutcome({
    required this.signedOut,
    required this.syncAttempted,
    required this.syncSucceeded,
    required this.localDataCleared,
    required this.retainedPendingCount,
    this.warningMessage,
  });

  final bool signedOut;
  final bool syncAttempted;
  final bool syncSucceeded;
  final bool localDataCleared;
  final int retainedPendingCount;
  final String? warningMessage;
}
