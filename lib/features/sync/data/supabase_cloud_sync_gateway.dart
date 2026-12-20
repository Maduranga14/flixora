import 'dart:async';
import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'cloud_sync_remote_gateway.dart';
import 'library_conflict_resolver.dart';

/// Supabase PostgREST + RPC implementation of [CloudSyncRemoteGateway].
///
/// Uses only the authenticated user's Supabase client session (anon/publishable
/// key + JWT); PostgreSQL RLS enforces per-user row isolation.
class SupabaseCloudSyncGateway implements CloudSyncRemoteGateway {
  SupabaseCloudSyncGateway({required this.client});

  final SupabaseClient client;

  @override
  Future<Map<String, dynamic>> upsertWatchlistRow(Map<String, dynamic> row) {
    return _guard(() => _upsertTimestampedRow('watchlist', row));
  }

  @override
  Future<List<Map<String, dynamic>>> fetchWatchlistRows(String userId) {
    return _guard(() async {
      final rows = await client
          .from('watchlist')
          .select()
          .eq('user_id', userId);
      return List<Map<String, dynamic>>.from(rows);
    });
  }

  @override
  Future<Map<String, dynamic>> upsertFavouriteRow(Map<String, dynamic> row) {
    return _guard(() => _upsertTimestampedRow('favourites', row));
  }

  @override
  Future<List<Map<String, dynamic>>> fetchFavouriteRows(String userId) {
    return _guard(() async {
      final rows = await client
          .from('favourites')
          .select()
          .eq('user_id', userId);
      return List<Map<String, dynamic>>.from(rows);
    });
  }

  @override
  Future<Map<String, dynamic>> upsertWatchProgressRpc(
    Map<String, dynamic> params,
  ) {
    return _guard(() async {
      final result = await client.rpc(
        'upsert_watch_progress',
        params: params,
      );
      if (result is Map<String, dynamic>) {
        return result;
      }
      if (result is List && result.isNotEmpty && result.first is Map) {
        return Map<String, dynamic>.from(result.first as Map);
      }
      return <String, dynamic>{};
    });
  }

  @override
  Future<List<Map<String, dynamic>>> fetchWatchProgressRows(String userId) {
    return _guard(() async {
      final rows = await client
          .from('watch_progress')
          .select()
          .eq('user_id', userId);
      return List<Map<String, dynamic>>.from(rows);
    });
  }

  @override
  Future<void> upsertWatchHistoryEventRow(Map<String, dynamic> row) async {
    await _guard(() async {
      await client.from('watch_history').upsert(row, onConflict: 'id');
    });
  }

  @override
  Future<List<Map<String, dynamic>>> fetchWatchHistoryEventRows(String userId) {
    return _guard(() async {
      final rows = await client
          .from('watch_history')
          .select()
          .eq('user_id', userId);
      return List<Map<String, dynamic>>.from(rows);
    });
  }

  @override
  Future<void> upsertUserPreferencesRow(Map<String, dynamic> row) async {
    await _guard(() async {
      await client
          .from('user_preferences')
          .upsert(row, onConflict: 'user_id');
    });
  }

  @override
  Future<Map<String, dynamic>?> fetchUserPreferencesRow(String userId) {
    return _guard(() async {
      final row = await client
          .from('user_preferences')
          .select()
          .eq('user_id', userId)
          .maybeSingle();
      return row == null ? null : Map<String, dynamic>.from(row);
    });
  }

  Future<Map<String, dynamic>> _upsertTimestampedRow(
    String table,
    Map<String, dynamic> row,
  ) async {
    final userId = row['user_id'] as String;
    final id = row['id'] as String;
    final localUpdatedAt = LibraryConflictResolver.parseUpdatedAt(row);
    final localDeletedAt = LibraryConflictResolver.parseDeletedAt(row);

    for (var attempt = 0; attempt < 3; attempt++) {
      final existing = await client
          .from(table)
          .select()
          .eq('user_id', userId)
          .eq('id', id)
          .maybeSingle();

      if (existing == null) {
        try {
          final inserted =
              await client.from(table).insert(row).select().single();
          return Map<String, dynamic>.from(inserted);
        } on PostgrestException catch (e) {
          if (e.code == '23505') {
            // Concurrent insert from another device; re-fetch and resolve.
            continue;
          }
          rethrow;
        }
      }

      final remoteUpdatedAt = LibraryConflictResolver.parseUpdatedAt(existing);
      final remoteDeletedAt = LibraryConflictResolver.parseDeletedAt(existing);

      final localWins = LibraryConflictResolver.shouldIncomingWin(
        incomingUpdatedAt: localUpdatedAt,
        existingUpdatedAt: remoteUpdatedAt,
        incomingDeletedAt: localDeletedAt,
        existingDeletedAt: remoteDeletedAt,
      );

      if (!localWins) {
        return Map<String, dynamic>.from(existing);
      }

      final updated = await client
          .from(table)
          .update(row)
          .eq('user_id', userId)
          .eq('id', id)
          .eq('updated_at', existing['updated_at'])
          .select()
          .maybeSingle();

      if (updated != null) {
        return Map<String, dynamic>.from(updated);
      }
      // Concurrent modification between read and update; retry resolution.
    }

    throw const CloudSyncRemoteException(
      message: 'Concurrent update conflict; will retry.',
      code: 'concurrent_conflict',
      isTransient: true,
    );
  }

  Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on PostgrestException catch (e) {
      throw _mapPostgrestException(e);
    } on AuthException catch (e) {
      throw CloudSyncRemoteException(
        message: e.message,
        code: e.code,
        statusCode: int.tryParse(e.statusCode ?? ''),
        isAuthExpired: true,
        isTransient: false,
        isPermanent: false,
      );
    } on SocketException catch (e) {
      throw CloudSyncRemoteException(
        message: e.message,
        code: 'network_error',
        isTransient: true,
      );
    } on TimeoutException catch (e) {
      throw CloudSyncRemoteException(
        message: e.message ?? 'Request timed out',
        code: 'timeout',
        isTransient: true,
      );
    }
  }

  CloudSyncRemoteException _mapPostgrestException(PostgrestException e) {
    final code = (e.code ?? '').toUpperCase();
    final msg = e.message.toLowerCase();

    if (code == 'PGRST301' ||
        code == 'PGRST302' ||
        msg.contains('jwt') ||
        msg.contains('authentication required')) {
      return CloudSyncRemoteException(
        message: e.message,
        code: e.code,
        statusCode: 401,
        isAuthExpired: true,
      );
    }

    if (code == '42501' ||
        code == '23505' ||
        code == '23514' ||
        code == '23502' ||
        code == '22P02' ||
        code == 'PGRST116') {
      return CloudSyncRemoteException(
        message: e.message,
        code: e.code,
        statusCode: code == '42501' ? 403 : 400,
        isPermanent: true,
      );
    }

    return CloudSyncRemoteException(
      message: e.message,
      code: e.code,
      isTransient: true,
    );
  }
}
