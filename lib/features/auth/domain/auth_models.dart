import '../../library/domain/library_models.dart';

enum AuthSessionStatus { guest, authenticated }

/// Domain representation of the current Flixora account.
///
/// [role] is informational only for UI presentation; all authorization is
/// enforced server-side via PostgreSQL RLS and RPCs.
class AuthAccount {
  const AuthAccount({
    required this.id,
    this.email,
    this.displayName,
    this.role,
    required this.isGuest,
  });

  const AuthAccount.guest()
      : id = kGuestAccountId,
        email = null,
        displayName = null,
        role = null,
        isGuest = true;

  final String id;
  final String? email;
  final String? displayName;
  final String? role;
  final bool isGuest;

  AuthSessionStatus get status =>
      isGuest ? AuthSessionStatus.guest : AuthSessionStatus.authenticated;

  String get displayLabel {
    if (isGuest) return 'Guest';
    final name = displayName?.trim();
    if (name != null && name.isNotEmpty) return name;
    final mail = email?.trim();
    if (mail != null && mail.isNotEmpty) return mail;
    return 'Account';
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AuthAccount &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          email == other.email &&
          displayName == other.displayName &&
          role == other.role &&
          isGuest == other.isGuest;

  @override
  int get hashCode => Object.hash(id, email, displayName, role, isGuest);
}
