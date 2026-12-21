import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/errors/result.dart';
import '../../../core/logging/app_logger.dart';
import '../domain/auth_models.dart';
import '../domain/auth_repository.dart';
import 'auth_fetch_diagnostics.dart';

/// Supabase-backed [AuthRepository] using email/password authentication.
///
/// Relies on Supabase's built-in session persistence and never stores passwords
/// or raw tokens manually.
class SupabaseAuthRepository implements AuthRepository {
  SupabaseAuthRepository({
    required GoTrueClient authClient,
    required this.logger,
    AuthFetchDiagnostic? Function()? readLastHttpDiagnostic,
    this.roleLookup,
  })  : _auth = authClient,
        _readLastHttpDiagnostic = readLastHttpDiagnostic ?? _defaultReadDiag {
    final initialUser = _auth.currentSession?.user;
    if (initialUser != null) {
      unawaited(_resolveAndEmitRole(initialUser));
    }
    _subscription = _auth.onAuthStateChange.listen(
      (state) {
        final user = state.session?.user;
        if (user == null) {
          _cachedRoleUserId = null;
          _cachedRole = null;
          if (!_controller.isClosed) {
            _controller.add(const AuthAccount.guest());
          }
          return;
        }
        if (!_controller.isClosed) {
          _controller.add(_mapUser(user));
        }
        unawaited(_resolveAndEmitRole(user));
      },
      onError: (Object error, StackTrace st) {
        logger.warning('Auth', 'Auth state stream error', error, st);
      },
    );
  }

  final GoTrueClient _auth;
  final AppLogger logger;
  final AuthFetchDiagnostic? Function() _readLastHttpDiagnostic;
  final Future<String?> Function(String userId)? roleLookup;
  String? _cachedRoleUserId;
  String? _cachedRole;

  static AuthFetchDiagnostic? _defaultReadDiag() =>
      kDebugMode ? DiagnosticHttpClient.latestDiagnostic : null;
  final StreamController<AuthAccount> _controller =
      StreamController<AuthAccount>.broadcast();
  StreamSubscription<AuthState>? _subscription;

  @override
  bool get isCloudAuthAvailable => true;

  @override
  AuthAccount get currentAccount => _mapUser(_auth.currentSession?.user);

  @override
  Stream<AuthAccount> watchAuthState() => _controller.stream;

  @override
  Future<Result<AuthAccount>> signInWithEmail({
    required String email,
    required String password,
  }) async {
    final trimmedEmail = email.trim();
    final validationError = _validateCredentials(trimmedEmail, password);
    if (validationError != null) {
      return FailureResult<AuthAccount>(validationError);
    }

    try {
      if (kDebugMode) DiagnosticHttpClient.clearLatest();
      final response = await _auth.signInWithPassword(
        email: trimmedEmail,
        password: password,
      );
      final user = response.user ?? _auth.currentSession?.user;
      if (user == null) {
        return const FailureResult<AuthAccount>(
          AuthFailure(
            message: 'Sign-in did not establish an active session.',
            code: 'missing_session',
          ),
        );
      }
      final account = _mapUser(user);
      if (!_controller.isClosed) _controller.add(account);
      logger.info('Auth', 'Signed in user ${user.id}');
      return Success<AuthAccount>(account);
    } catch (e, st) {
      return FailureResult<AuthAccount>(_mapFailure('sign_in', e, st));
    }
  }

  @override
  Future<Result<AuthAccount>> signUpWithEmail({
    required String email,
    required String password,
    String? displayName,
  }) async {
    final trimmedEmail = email.trim();
    final validationError = _validateCredentials(trimmedEmail, password);
    if (validationError != null) {
      return FailureResult<AuthAccount>(validationError);
    }

    final cleanName = displayName?.trim();
    final metadata = (cleanName != null && cleanName.isNotEmpty)
        ? <String, dynamic>{'display_name': cleanName}
        : null;

    try {
      if (kDebugMode) DiagnosticHttpClient.clearLatest();
      final response = await _auth.signUp(
        email: trimmedEmail,
        password: password,
        data: metadata,
      );
      final user = response.user ?? _auth.currentSession?.user;
      if (user == null) {
        return const FailureResult<AuthAccount>(
          AuthFailure(
            message:
                'Account created, but no active session was returned. Check your email to confirm your account.',
            code: 'confirmation_required',
          ),
        );
      }
      final account = _mapUser(user);
      if (response.session != null && !_controller.isClosed) {
        _controller.add(account);
      }
      logger.info('Auth', 'Signed up user ${user.id}');
      return Success<AuthAccount>(account);
    } catch (e, st) {
      return FailureResult<AuthAccount>(_mapFailure('sign_up', e, st));
    }
  }

  @override
  Future<Result<void>> signOut() async {
    try {
      await _auth.signOut();
      if (!_controller.isClosed) {
        _controller.add(const AuthAccount.guest());
      }
      logger.info('Auth', 'Signed out to guest mode.');
      return const Success<void>(null);
    } catch (e, st) {
      return FailureResult<void>(_mapFailure('sign_out', e, st));
    }
  }

  @override
  Future<Result<void>> sendPasswordResetEmail({required String email}) async {
    final trimmedEmail = email.trim();
    if (!_looksLikeEmail(trimmedEmail)) {
      return const FailureResult<void>(
        ValidationFailure(
          message: 'Please enter a valid email address.',
          code: 'invalid_email',
        ),
      );
    }

    try {
      if (kDebugMode) DiagnosticHttpClient.clearLatest();
      await _auth.resetPasswordForEmail(trimmedEmail);
      logger.info('Auth', 'Password reset email requested.');
      return const Success<void>(null);
    } catch (e, st) {
      return FailureResult<void>(_mapFailure('password_reset', e, st));
    }
  }

  @override
  Future<AuthAccount> refreshAccountRole() async {
    final user = _auth.currentSession?.user;
    if (user == null) {
      _cachedRoleUserId = null;
      _cachedRole = null;
      const guest = AuthAccount.guest();
      if (!_controller.isClosed) _controller.add(guest);
      return guest;
    }
    return _resolveAndEmitRole(user);
  }

  Future<AuthAccount> _resolveAndEmitRole(User user) async {
    final lookup = roleLookup;
    if (lookup != null) {
      try {
        final rawRole = (await lookup(user.id))?.trim().toLowerCase();
        _cachedRoleUserId = user.id;
        _cachedRole = rawRole == 'admin' ? 'admin' : 'user';
      } catch (e, st) {
        logger.warning('Auth', 'Failed to resolve user role; defaulting to user', e, st);
      }
    }
    final mapped = _mapUser(user);
    if (!_controller.isClosed) {
      _controller.add(mapped);
    }
    return mapped;
  }

  @override
  Future<void> dispose() async {
    await _subscription?.cancel();
    await _controller.close();
  }

  AuthAccount _mapUser(User? user) {
    if (user == null) return const AuthAccount.guest();
    final metaName = user.userMetadata?['display_name']?.toString().trim();
    final resolvedRole =
        _cachedRoleUserId == user.id ? _cachedRole : 'user';
    return AuthAccount(
      id: user.id,
      email: user.email,
      displayName: (metaName != null && metaName.isNotEmpty) ? metaName : null,
      role: resolvedRole,
      isGuest: false,
    );
  }

  ValidationFailure? _validateCredentials(String email, String password) {
    if (!_looksLikeEmail(email)) {
      return const ValidationFailure(
        message: 'Please enter a valid email address.',
        code: 'invalid_email',
      );
    }
    if (password.length < 6) {
      return const ValidationFailure(
        message: 'Password must be at least 6 characters long.',
        code: 'weak_password',
      );
    }
    return null;
  }

  bool _looksLikeEmail(String email) {
    return email.isNotEmpty && email.contains('@') && email.contains('.');
  }

  AppFailure _mapFailure(String operation, Object error, StackTrace st) {
    if (error is AuthException) {
      final code = error.code ?? 'auth_error';
      final status = error.statusCode ?? 'none';
      final safeMsg = _sanitizeErrorDetail(error.message);
      logger.warning(
        'Auth',
        '$operation failed (type=${error.runtimeType}, status=$status, code=$code, detail=$safeMsg)',
        error.runtimeType,
        st,
      );
      if (error is AuthRetryableFetchException &&
          (error.statusCode == null || error.statusCode!.trim().isEmpty)) {
        AuthFetchDiagnostic? diagnostic;
        if (kDebugMode) {
          diagnostic = _readLastHttpDiagnostic() ??
              AuthFetchDiagnosticsClassifier.fromException(error, st);
          debugPrint('[Flixora][AuthDiag] ${diagnostic.formatSummary()}');
        }
        return NetworkFailure(
          message:
              'Unable to reach the authentication server. Check your internet connection and Supabase configuration.',
          code: 'auth_network_error',
          isRetryable: true,
          cause: diagnostic,
        );
      }
      return AuthFailure(
        message: _friendlyAuthMessage(error),
        code: code,
      );
    }
    if (error is SocketException) {
      logger.warning('Auth', '$operation network error', error, st);
      AuthFetchDiagnostic? diagnostic;
      if (kDebugMode) {
        diagnostic = AuthFetchDiagnosticsClassifier.fromException(error, st);
        debugPrint('[Flixora][AuthDiag] ${diagnostic.formatSummary()}');
      }
      return NetworkFailure(
        message: 'Unable to reach the authentication server. Check your connection.',
        code: 'auth_network_error',
        isRetryable: true,
        cause: diagnostic,
      );
    }
    logger.warning('Auth', '$operation unexpected error', error, st);
    return const AuthFailure(
      message: 'Authentication failed. Please try again.',
      code: 'auth_unexpected_error',
    );
  }

  String _sanitizeErrorDetail(String raw) {
    final redacted = StructuredAppLogger.redact(raw);
    return redacted.replaceAll(
      RegExp(r'[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}'),
      '***@***',
    );
  }

  String _friendlyAuthMessage(AuthException error) {
    final extracted = _extractGoTrueError(error);
    final code = extracted.code.toLowerCase();
    final status = (error.statusCode ?? '').trim();
    final lowerMsg = extracted.message.toLowerCase();

    if (code == 'invalid_credentials' ||
        lowerMsg.contains('invalid login credentials')) {
      return 'Invalid email or password.';
    }
    if (code == 'email_not_confirmed' ||
        lowerMsg.contains('email not confirmed')) {
      return 'Please confirm your email address before signing in.';
    }
    if (code == 'user_already_exists' ||
        code == 'email_exists' ||
        lowerMsg.contains('already registered') ||
        lowerMsg.contains('already exists')) {
      return 'An account with this email already exists.';
    }
    if (error is AuthWeakPasswordException) {
      final reason = error.reasons.isNotEmpty
          ? ' (${error.reasons.join(', ')})'
          : '';
      return 'Password does not meet security requirements$reason.';
    }
    if (code == 'weak_password' || lowerMsg.contains('password')) {
      return 'Password does not meet security requirements (minimum 6 characters).';
    }
    if (code == 'email_address_invalid' ||
        code == 'validation_failed' ||
        lowerMsg.contains('unable to validate email') ||
        lowerMsg.contains('invalid email')) {
      return 'Please enter a valid email address.';
    }
    if (code == 'email_address_not_authorized' ||
        lowerMsg.contains('not authorized')) {
      return 'This email address is not authorized for registration on this project.';
    }
    if (code == 'signup_disabled' ||
        code == 'email_provider_disabled' ||
        lowerMsg.contains('signups not allowed') ||
        lowerMsg.contains('signup is disabled')) {
      return 'Email registration is currently disabled on this Supabase project.';
    }
    if (code == 'over_request_rate_limit' ||
        code == 'over_email_send_rate_limit' ||
        status == '429' ||
        lowerMsg.contains('rate limit')) {
      return 'Too many attempts. Please wait a moment and try again.';
    }
    if (status == '401' ||
        status == '403' ||
        lowerMsg.contains('invalid api key') ||
        lowerMsg.contains('no api key found')) {
      return 'Supabase client configuration (URL or publishable key) was rejected by the server.';
    }
    if (code == 'unexpected_failure' ||
        status.startsWith('5') ||
        lowerMsg.contains('database error saving new user') ||
        lowerMsg.contains('error sending confirmation')) {
      final safeReason = _sanitizeErrorDetail(extracted.message);
      final suffix = safeReason.isNotEmpty ? ': $safeReason' : '';
      return 'Server error while creating account (HTTP ${status.isEmpty ? '500' : status}$suffix). Check Supabase Auth logs or SMTP/trigger configuration.';
    }
    final detail = [
      if (code.isNotEmpty) code,
      if (status.isNotEmpty) 'HTTP $status',
    ].join(', ');
    if (detail.isNotEmpty) {
      return 'Authentication request failed ($detail). Please try again.';
    }
    return 'Unable to complete authentication request. Please try again.';
  }

  ({String code, String message}) _extractGoTrueError(AuthException error) {
    var code = error.code ?? '';
    var message = error.message;
    try {
      final decoded = jsonDecode(error.message);
      if (decoded is Map<String, dynamic>) {
        final rawCode = decoded['error_code'] ?? decoded['code'];
        if (rawCode is String && rawCode.isNotEmpty && code.isEmpty) {
          code = rawCode;
        }
        final rawMsg =
            decoded['msg'] ?? decoded['message'] ?? decoded['error_description'];
        if (rawMsg is String && rawMsg.isNotEmpty) {
          message = rawMsg;
        }
      }
    } catch (_) {
      // Non-JSON message; keep original.
    }
    return (code: code, message: message);
  }
}
