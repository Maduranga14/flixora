import '../../../core/database/app_database.dart';
import '../../../core/errors/result.dart';
import '../../../core/logging/app_logger.dart';
import '../../sync/domain/cloud_sync_port.dart';
import '../domain/auth_repository.dart';
import '../domain/guest_merge_models.dart';

/// Coordinates safe sign-out: attempts pending outbox sync first, switches
/// immediately to guest mode, and retains local account data if sync is
/// unavailable or fails.
class SafeSignOutService {
  SafeSignOutService({
    required AppDatabase database,
    required AuthRepository authRepository,
    required CloudSyncPort cloudSyncPort,
    required this.logger,
  })  : _db = database,
        _authRepo = authRepository,
        _syncPort = cloudSyncPort;

  final AppDatabase _db;
  final AuthRepository _authRepo;
  final CloudSyncPort _syncPort;
  final AppLogger logger;

  Future<Result<SignOutOutcome>> signOutSafely() async {
    final account = _authRepo.currentAccount;
    if (account.isGuest) {
      final res = await _authRepo.signOut();
      return res.fold(
        onSuccess: (_) => const Success<SignOutOutcome>(
          SignOutOutcome(
            signedOut: true,
            syncAttempted: false,
            syncSucceeded: true,
            localDataCleared: false,
            retainedPendingCount: 0,
          ),
        ),
        onFailure: FailureResult<SignOutOutcome>.new,
      );
    }

    final accountId = account.id;
    final flushResult = await _syncPort.flushPendingOperations(accountId);

    final authResult = await _authRepo.signOut();
    if (authResult.isFailure) {
      return FailureResult<SignOutOutcome>(authResult.failureOrNull!);
    }

    final remainingOutbox = await (_db.select(_db.pendingSyncOutbox)
          ..where((t) => t.accountId.equals(accountId)))
        .get();

    final canClearLocalAccountData =
        flushResult.succeeded && remainingOutbox.isEmpty;

    if (canClearLocalAccountData) {
      await _db.transaction(() async {
        await (_db.delete(_db.watchlistEntries)
              ..where((t) => t.accountId.equals(accountId)))
            .go();
        await (_db.delete(_db.favouritesEntries)
              ..where((t) => t.accountId.equals(accountId)))
            .go();
        await (_db.delete(_db.watchHistoryEntries)
              ..where((t) => t.accountId.equals(accountId)))
            .go();
        await (_db.delete(_db.watchHistoryEvents)
              ..where((t) => t.accountId.equals(accountId)))
            .go();
        await (_db.delete(_db.accountPreferences)
              ..where((t) => t.accountId.equals(accountId)))
            .go();
        await (_db.delete(_db.pendingSyncOutbox)
              ..where((t) => t.accountId.equals(accountId)))
            .go();
      });

      logger.info(
        'SafeSignOut',
        'Signed out $accountId after sync; cleared synced local account data.',
      );

      return Success<SignOutOutcome>(
        SignOutOutcome(
          signedOut: true,
          syncAttempted: flushResult.attempted,
          syncSucceeded: true,
          localDataCleared: true,
          retainedPendingCount: 0,
        ),
      );
    }

    logger.warning(
      'SafeSignOut',
      'Signed out $accountId to guest mode while retaining local data '
          '(syncSucceeded=${flushResult.succeeded}, pending=${remainingOutbox.length}).',
    );

    return Success<SignOutOutcome>(
      SignOutOutcome(
        signedOut: true,
        syncAttempted: flushResult.attempted,
        syncSucceeded: flushResult.succeeded,
        localDataCleared: false,
        retainedPendingCount: remainingOutbox.length,
        warningMessage: remainingOutbox.isNotEmpty
            ? 'Signed out to guest mode. Unsynced account changes were retained locally.'
            : 'Signed out to guest mode. Local account data was retained until cloud sync is available.',
      ),
    );
  }
}
