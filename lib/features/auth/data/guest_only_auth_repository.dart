import '../../../core/errors/app_failure.dart';
import '../../../core/errors/result.dart';
import '../domain/auth_models.dart';
import '../domain/auth_repository.dart';

/// Fallback [AuthRepository] used when Supabase is unconfigured or failed
/// to initialize, keeping Flixora fully usable in local guest mode.
class GuestOnlyAuthRepository implements AuthRepository {
  const GuestOnlyAuthRepository();

  static const _unavailableFailure = AuthFailure(
    message:
        'Cloud sign-in is unavailable in this build. You can continue using Flixora in guest mode.',
    code: 'auth_unavailable',
  );

  @override
  bool get isCloudAuthAvailable => false;

  @override
  AuthAccount get currentAccount => const AuthAccount.guest();

  @override
  Stream<AuthAccount> watchAuthState() =>
      Stream<AuthAccount>.value(const AuthAccount.guest());

  @override
  Future<Result<AuthAccount>> signInWithEmail({
    required String email,
    required String password,
  }) async =>
      const FailureResult<AuthAccount>(_unavailableFailure);

  @override
  Future<Result<AuthAccount>> signUpWithEmail({
    required String email,
    required String password,
    String? displayName,
  }) async =>
      const FailureResult<AuthAccount>(_unavailableFailure);

  @override
  Future<Result<void>> signOut() async => const Success<void>(null);

  @override
  Future<Result<void>> sendPasswordResetEmail({required String email}) async =>
      const FailureResult<void>(_unavailableFailure);

  @override
  Future<AuthAccount> refreshAccountRole() async => const AuthAccount.guest();

  @override
  Future<void> dispose() async {}
}
