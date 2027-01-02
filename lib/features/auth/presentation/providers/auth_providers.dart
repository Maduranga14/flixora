import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../app/providers.dart';
import '../../../../core/errors/app_failure.dart';
import '../../data/auth_fetch_diagnostics.dart';
import '../../data/guest_merge_service.dart';
import '../../data/guest_only_auth_repository.dart';
import '../../data/safe_sign_out_service.dart';
import '../../data/supabase_auth_repository.dart';
import '../../domain/auth_models.dart';
import '../../domain/auth_repository.dart';
import '../../domain/guest_merge_models.dart';

enum AuthFormMode { signIn, signUp, resetPassword }

class AuthActionState {
  const AuthActionState({
    this.isLoading = false,
    this.mode = AuthFormMode.signIn,
    this.errorMessage,
    this.infoMessage,
    this.debugDiagnostic,
    this.pendingGuestMerge,
  });

  final bool isLoading;
  final AuthFormMode mode;
  final String? errorMessage;
  final String? infoMessage;
  final String? debugDiagnostic;
  final GuestDataSummary? pendingGuestMerge;

  AuthActionState copyWith({
    bool? isLoading,
    AuthFormMode? mode,
    String? errorMessage,
    bool clearError = false,
    String? infoMessage,
    bool clearInfo = false,
    String? debugDiagnostic,
    bool clearDebugDiagnostic = false,
    GuestDataSummary? pendingGuestMerge,
    bool clearPendingMerge = false,
  }) {
    return AuthActionState(
      isLoading: isLoading ?? this.isLoading,
      mode: mode ?? this.mode,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      infoMessage: clearInfo ? null : (infoMessage ?? this.infoMessage),
      debugDiagnostic: clearDebugDiagnostic
          ? null
          : (debugDiagnostic ?? this.debugDiagnostic),
      pendingGuestMerge: clearPendingMerge
          ? null
          : (pendingGuestMerge ?? this.pendingGuestMerge),
    );
  }
}

final guestMergeServiceProvider = Provider<GuestMergeService>((ref) {
  return GuestMergeService(
    database: ref.watch(appDatabaseProvider),
    logger: ref.watch(appLoggerProvider),
  );
});

final safeSignOutServiceProvider = Provider<SafeSignOutService>((ref) {
  return SafeSignOutService(
    database: ref.watch(appDatabaseProvider),
    authRepository: ref.watch(authRepositoryProvider),
    cloudSyncPort: ref.watch(cloudSyncPortProvider),
    logger: ref.watch(appLoggerProvider),
  );
});

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  final bootstrap = ref.watch(supabaseBootstrapStatusProvider);
  if (!bootstrap.initialized) {
    return const GuestOnlyAuthRepository();
  }

  final repo = SupabaseAuthRepository(
    authClient: Supabase.instance.client.auth,
    logger: ref.watch(appLoggerProvider),
    roleLookup: (_) async {
      final res = await Supabase.instance.client.rpc<dynamic>('get_my_role');
      return res?.toString();
    },
  );
  ref.onDispose(repo.dispose);
  return repo;
});

/// Informational UI flag indicating whether the active account holds `'admin'`
/// in `public.user_roles`. All admin authorization is enforced server-side.
final isAdminProvider = Provider<bool>((ref) {
  final account = ref.watch(currentAuthAccountProvider);
  return !account.isGuest && account.role == 'admin';
});

/// Streams the current [AuthAccount], starting immediately with any restored
/// session (or [AuthAccount.guest()] when unauthenticated/unavailable).
final authStateStreamProvider = StreamProvider<AuthAccount>((ref) async* {
  final repo = ref.watch(authRepositoryProvider);
  yield repo.currentAccount;
  yield* repo.watchAuthState();
});

/// Synchronous view of the current [AuthAccount] for UI widgets.
final currentAuthAccountProvider = Provider<AuthAccount>((ref) {
  final repo = ref.watch(authRepositoryProvider);
  final asyncAccount = ref.watch(authStateStreamProvider);
  return asyncAccount.value ?? repo.currentAccount;
});

class AuthController extends Notifier<AuthActionState> {
  @override
  AuthActionState build() => const AuthActionState();

  void setMode(AuthFormMode mode) {
    state = state.copyWith(
      mode: mode,
      clearError: true,
      clearInfo: true,
      clearDebugDiagnostic: true,
    );
  }

  void clearMessages() {
    state = state.copyWith(
      clearError: true,
      clearInfo: true,
      clearDebugDiagnostic: true,
    );
  }

  String? _extractDebugDiagnostic(AppFailure failure) {
    if (!kDebugMode) return null;
    final cause = failure.cause;
    if (cause is AuthFetchDiagnostic) {
      return cause.formatSummary();
    }
    return null;
  }

  Future<bool> signIn({
    required String email,
    required String password,
  }) async {
    state = state.copyWith(
      isLoading: true,
      clearError: true,
      clearInfo: true,
      clearDebugDiagnostic: true,
      clearPendingMerge: true,
    );
    final repo = ref.read(authRepositoryProvider);
    final result = await repo.signInWithEmail(email: email, password: password);
    if (result.isFailure) {
      final failure = result.failureOrNull!;
      state = state.copyWith(
        isLoading: false,
        errorMessage: failure.message,
        debugDiagnostic: _extractDebugDiagnostic(failure),
      );
      return false;
    }

    final account = result.valueOrNull!;
    final guestSummary =
        await ref.read(guestMergeServiceProvider).inspectGuestData();

    state = state.copyWith(
      isLoading: false,
      infoMessage: 'Signed in as ${account.email ?? account.displayLabel}.',
      pendingGuestMerge: guestSummary.hasData ? guestSummary : null,
    );
    return true;
  }

  Future<bool> signUp({
    required String email,
    required String password,
    String? displayName,
  }) async {
    state = state.copyWith(
      isLoading: true,
      clearError: true,
      clearInfo: true,
      clearDebugDiagnostic: true,
      clearPendingMerge: true,
    );
    final repo = ref.read(authRepositoryProvider);
    final result = await repo.signUpWithEmail(
      email: email,
      password: password,
      displayName: displayName,
    );
    if (result.isFailure) {
      final failure = result.failureOrNull!;
      state = state.copyWith(
        isLoading: false,
        errorMessage: failure.message,
        debugDiagnostic: _extractDebugDiagnostic(failure),
      );
      return false;
    }

    final account = result.valueOrNull!;
    final guestSummary =
        await ref.read(guestMergeServiceProvider).inspectGuestData();

    state = state.copyWith(
      isLoading: false,
      infoMessage:
          'Account created for ${account.email ?? account.displayLabel}.',
      pendingGuestMerge: guestSummary.hasData ? guestSummary : null,
    );
    return true;
  }

  Future<bool> confirmGuestMerge() async {
    final account = ref.read(currentAuthAccountProvider);
    if (account.isGuest) return false;

    state = state.copyWith(isLoading: true, clearError: true);
    final result = await ref
        .read(guestMergeServiceProvider)
        .mergeGuestDataToAccount(account.id);

    return result.fold(
      onSuccess: (merged) {
        state = state.copyWith(
          isLoading: false,
          clearPendingMerge: true,
          infoMessage: 'Merged guest library into your account.',
        );
        unawaited(ref.read(cloudSyncPortProvider).syncIfAvailable());
        return true;
      },
      onFailure: (failure) {
        state = state.copyWith(
          isLoading: false,
          errorMessage: failure.message,
        );
        return false;
      },
    );
  }

  void dismissGuestMerge() {
    state = state.copyWith(
      clearPendingMerge: true,
      infoMessage: 'Guest library kept separate on this device.',
    );
  }

  Future<bool> sendPasswordReset({required String email}) async {
    state = state.copyWith(isLoading: true, clearError: true, clearInfo: true);
    final repo = ref.read(authRepositoryProvider);
    final result = await repo.sendPasswordResetEmail(email: email);
    return result.fold(
      onSuccess: (_) {
        state = state.copyWith(
          isLoading: false,
          infoMessage:
              'If an account exists for that email, a password reset link has been sent.',
        );
        return true;
      },
      onFailure: (failure) {
        state = state.copyWith(
          isLoading: false,
          errorMessage: failure.message,
        );
        return false;
      },
    );
  }

  Future<bool> signOut() async {
    state = state.copyWith(
      isLoading: true,
      clearError: true,
      clearInfo: true,
      clearPendingMerge: true,
    );
    final result = await ref.read(safeSignOutServiceProvider).signOutSafely();
    return result.fold(
      onSuccess: (outcome) {
        state = state.copyWith(
          isLoading: false,
          mode: AuthFormMode.signIn,
          infoMessage: outcome.warningMessage ??
              'Signed out. You are now browsing in guest mode.',
        );
        return true;
      },
      onFailure: (failure) {
        state = state.copyWith(
          isLoading: false,
          errorMessage: failure.message,
        );
        return false;
      },
    );
  }
}

final authControllerProvider =
    NotifierProvider<AuthController, AuthActionState>(AuthController.new);

class PostAuthHomeNavigationNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void requestNavigateHome() => state++;
}

final postAuthHomeNavigationProvider =
    NotifierProvider<PostAuthHomeNavigationNotifier, int>(
  PostAuthHomeNavigationNotifier.new,
);
