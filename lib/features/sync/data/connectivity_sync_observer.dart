import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart' hide WatchHistoryEvent;
import '../../../core/logging/app_logger.dart';
import '../../library/domain/library_models.dart';
import '../domain/cloud_sync_port.dart';
import 'supabase_cloud_sync_adapter.dart';

/// Watches for connectivity restoration while an authenticated account has
/// runnable pending outbox operations, and triggers debounced cloud sync.
///
/// Performs zero network probes in guest mode or when the outbox is empty.
class ConnectivitySyncObserver {
  ConnectivitySyncObserver({
    required AppDatabase database,
    required CloudSyncPort cloudSyncPort,
    required String Function() activeAccountIdReader,
    required this.logger,
    this.probeHost,
    this.probeConnectivity,
    this.connectivityStream,
    this.pollInterval = const Duration(seconds: 30),
  })  : _db = database,
        _syncPort = cloudSyncPort,
        _readActiveAccountId = activeAccountIdReader;

  final AppDatabase _db;
  final CloudSyncPort _syncPort;
  final String Function() _readActiveAccountId;
  final AppLogger logger;
  final String? probeHost;
  final Future<bool> Function()? probeConnectivity;
  final Stream<bool>? connectivityStream;
  final Duration pollInterval;

  Timer? _timer;
  StreamSubscription<bool>? _streamSub;
  bool _disposed = false;
  bool _lastConnected = true;

  void start() {
    if (_disposed || !_syncPort.isEnabled) return;

    _streamSub?.cancel();
    if (connectivityStream != null) {
      _streamSub = connectivityStream!.listen((isConnected) {
        final restored = isConnected && !_lastConnected;
        _lastConnected = isConnected;
        if (restored || isConnected) {
          unawaited(_triggerIfPending());
        }
      });
    }

    _timer?.cancel();
    _timer = Timer.periodic(pollInterval, (_) {
      unawaited(checkNow());
    });
  }

  /// Checks whether runnable pending outbox rows exist for the active
  /// authenticated account and schedules sync if connectivity is available.
  Future<void> checkNow() async {
    if (_disposed || !_syncPort.isEnabled) return;
    final accountId = _readActiveAccountId();
    if (accountId == kGuestAccountId || accountId.trim().isEmpty) return;

    final hasPending = await _hasRunnableOutbox(accountId);
    if (!hasPending) return;

    final online = await _isOnline();
    final restored = online && !_lastConnected;
    _lastConnected = online;

    if (online || restored) {
      logger.info(
        'ConnectivitySync',
        'Connectivity available with pending outbox; scheduling sync.',
      );
      _syncPort.scheduleDebouncedSync();
    }
  }

  Future<void> _triggerIfPending() async {
    if (_disposed || !_syncPort.isEnabled) return;
    final accountId = _readActiveAccountId();
    if (accountId == kGuestAccountId || accountId.trim().isEmpty) return;
    if (await _hasRunnableOutbox(accountId)) {
      _syncPort.scheduleDebouncedSync();
    }
  }

  Future<bool> _hasRunnableOutbox(String accountId) async {
    final rows = await (_db.select(_db.pendingSyncOutbox)
          ..where(
            (t) =>
                t.accountId.equals(accountId) &
                t.attemptCount.isSmallerThanValue(
                  SupabaseCloudSyncAdapter.permanentFailureSentinel,
                ),
          )
          ..limit(1))
        .get();
    return rows.isNotEmpty;
  }

  Future<bool> _isOnline() async {
    if (probeConnectivity != null) {
      try {
        return await probeConnectivity!();
      } catch (_) {
        return false;
      }
    }
    final host = probeHost?.trim();
    if (host == null || host.isEmpty) return false;
    try {
      final result = await InternetAddress.lookup(host)
          .timeout(const Duration(seconds: 3));
      return result.isNotEmpty && result.first.rawAddress.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _streamSub?.cancel();
  }
}
