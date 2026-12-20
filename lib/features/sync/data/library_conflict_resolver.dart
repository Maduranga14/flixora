/// Deterministic conflict-resolution rules for cloud-synced watchlist and
/// favourites records.
///
/// Rules:
/// 1. Newer `updated_at` always wins.
/// 2. On equal `updated_at`, a tombstone (`deleted_at != null`) beats an active
///    record so deletions are not resurrected by simultaneous upserts.
/// 3. If both `updated_at` and deletion status match, keep the existing/remote
///    record to ensure convergent, idempotent convergence across retries.
class LibraryConflictResolver {
  const LibraryConflictResolver._();

  static bool shouldIncomingWin({
    required DateTime incomingUpdatedAt,
    required DateTime existingUpdatedAt,
    required DateTime? incomingDeletedAt,
    required DateTime? existingDeletedAt,
  }) {
    final inUtc = incomingUpdatedAt.toUtc();
    final exUtc = existingUpdatedAt.toUtc();

    if (inUtc.isAfter(exUtc)) return true;
    if (inUtc.isBefore(exUtc)) return false;

    // Equal timestamps: tombstone wins over active record.
    final incomingIsDeleted = incomingDeletedAt != null;
    final existingIsDeleted = existingDeletedAt != null;
    if (incomingIsDeleted && !existingIsDeleted) return true;

    return false;
  }

  static DateTime parseUpdatedAt(
    Map<String, dynamic> row, {
    DateTime? fallback,
  }) {
    final parsed = DateTime.tryParse(row['updated_at']?.toString() ?? '');
    return (parsed ?? fallback ?? DateTime.now()).toUtc();
  }

  static DateTime? parseDeletedAt(Map<String, dynamic> row) {
    final raw = row['deleted_at']?.toString();
    if (raw == null || raw.isEmpty) return null;
    return DateTime.tryParse(raw)?.toUtc();
  }
}
