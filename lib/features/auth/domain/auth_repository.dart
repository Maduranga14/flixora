import '../../../core/errors/result.dart';
import 'auth_models.dart';

/// Contract for authentication and session observation.
///
/// Keeps cloud provider details outside the domain layer.
abstract interface class AuthRepository {
  bool get isCloudAuthAvailable;

  AuthAccount get currentAccount;

  Stream<AuthAccount> watchAuthState();

  Future<Result<AuthAccount>> signInWithEmail({
    required String email,
    required String password,
  });

  Future<Result<AuthAccount>> signUpWithEmail({
    required String email,
    required String password,
    String? displayName,
  });

  Future<Result<void>> signOut();

  Future<Result<void>> sendPasswordResetEmail({required String email});

  /// Refreshes the active user's role from the server (`public.user_roles`).
  Future<AuthAccount> refreshAccountRole();

  Future<void> dispose();
}
