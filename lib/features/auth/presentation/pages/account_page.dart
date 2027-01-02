import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../discovery/presentation/pages/about_page.dart';
import '../../../discovery/presentation/providers/discovery_providers.dart';
import '../../../discovery/presentation/widgets/media_details_chrome.dart';
import '../../domain/auth_models.dart';
import '../../domain/guest_merge_models.dart';
import '../providers/auth_providers.dart';

/// Account management, email/password authentication, and guest-mode page.
class AccountPage extends ConsumerStatefulWidget {
  const AccountPage({super.key});

  @override
  ConsumerState<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends ConsumerState<AccountPage> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _displayNameController = TextEditingController();
  bool _obscurePassword = true;
  bool _mergeDialogOpen = false;
  bool _navigatedHomeAfterAuth = false;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _displayNameController.dispose();
    super.dispose();
  }

  void _navigateHomeAfterAuth() {
    if (!mounted || _navigatedHomeAfterAuth) return;
    _navigatedHomeAfterAuth = true;
    ref.read(postAuthHomeNavigationProvider.notifier).requestNavigateHome();
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  Future<void> _submit(AuthFormMode mode) async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final controller = ref.read(authControllerProvider.notifier);
    final email = _emailController.text.trim();
    final password = _passwordController.text;

    switch (mode) {
      case AuthFormMode.signIn:
        final ok = await controller.signIn(email: email, password: password);
        if (ok) {
          _passwordController.clear();
          if (mounted &&
              ref.read(authControllerProvider).pendingGuestMerge == null) {
            _navigateHomeAfterAuth();
          }
        }
        break;
      case AuthFormMode.signUp:
        final ok = await controller.signUp(
          email: email,
          password: password,
          displayName: _displayNameController.text.trim(),
        );
        if (ok) {
          _passwordController.clear();
          if (mounted &&
              ref.read(authControllerProvider).pendingGuestMerge == null &&
              !ref.read(authRepositoryProvider).currentAccount.isGuest) {
            _navigateHomeAfterAuth();
          }
        }
        break;
      case AuthFormMode.resetPassword:
        await controller.sendPasswordReset(email: email);
        break;
    }
  }

  Future<void> _confirmSignOut() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: DetailsColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: DetailsColors.border),
        ),
        title: const Text(
          'Sign Out',
          style: TextStyle(color: DetailsColors.primaryText),
        ),
        content: const Text(
          'Sign out of this account and return to guest mode? '
          'Your existing local account records will remain isolated.',
          style: TextStyle(color: DetailsColors.secondaryText),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: DetailsColors.accent,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Sign Out'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      await ref.read(authControllerProvider.notifier).signOut();
    }
  }

  Future<void> _showGuestMergeDialog(GuestDataSummary summary) async {
    if (_mergeDialogOpen || !mounted) return;
    _mergeDialogOpen = true;
    try {
      final shouldMerge = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          backgroundColor: DetailsColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: DetailsColors.border),
          ),
          title: const Text(
            'Merge Guest Library',
            style: TextStyle(color: DetailsColors.primaryText),
          ),
          content: Text(
            'Would you like to merge your guest watchlist, favourites, and playback progress into your account?\n\n'
            'Found ${summary.watchlistCount} watchlist, '
            '${summary.favouritesCount} favourites, '
            '${summary.progressCount} playback progress, and '
            '${summary.historyEventsCount} history item(s).',
            style: const TextStyle(color: DetailsColors.secondaryText),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Keep separate'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: DetailsColors.accent,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Merge'),
            ),
          ],
        ),
      );

      if (!mounted) return;
      final controller = ref.read(authControllerProvider.notifier);
      if (shouldMerge == true) {
        await controller.confirmGuestMerge();
      } else {
        controller.dismissGuestMerge();
      }
      if (mounted &&
          ref.read(authControllerProvider).pendingGuestMerge == null &&
          !ref.read(authRepositoryProvider).currentAccount.isGuest) {
        _navigateHomeAfterAuth();
      }
    } finally {
      _mergeDialogOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<GuestDataSummary?>(
      authControllerProvider.select((s) => s.pendingGuestMerge),
      (prev, next) {
        if (next != null && next.hasData && prev == null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _showGuestMergeDialog(next);
          });
        }
      },
    );

    final account = ref.watch(currentAuthAccountProvider);
    if (account.isGuest && _navigatedHomeAfterAuth) {
      _navigatedHomeAfterAuth = false;
    }
    final authRepo = ref.watch(authRepositoryProvider);
    final actionState = ref.watch(authControllerProvider);

    return Scaffold(
      backgroundColor: DetailsColors.background,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _AccountHeader(account: account),
                  const SizedBox(height: 20),
                  if (actionState.errorMessage != null) ...[
                    _StatusBanner(
                      message: actionState.errorMessage!,
                      isError: true,
                    ),
                    const SizedBox(height: 14),
                  ],
                  if (kDebugMode && actionState.debugDiagnostic != null) ...[
                    _DebugDiagnosticBox(
                      diagnostic: actionState.debugDiagnostic!,
                    ),
                    const SizedBox(height: 14),
                  ],
                  if (actionState.infoMessage != null) ...[
                    _StatusBanner(
                      message: actionState.infoMessage!,
                      isError: false,
                    ),
                    const SizedBox(height: 14),
                  ],
                  if (!account.isGuest)
                    _AuthenticatedCard(
                      account: account,
                      isLoading: actionState.isLoading,
                      onSignOut: _confirmSignOut,
                    )
                  else
                    _GuestAuthCard(
                      formKey: _formKey,
                      mode: actionState.mode,
                      isLoading: actionState.isLoading,
                      isCloudAvailable: authRepo.isCloudAuthAvailable,
                      emailController: _emailController,
                      passwordController: _passwordController,
                      displayNameController: _displayNameController,
                      obscurePassword: _obscurePassword,
                      onToggleObscure: () =>
                          setState(() => _obscurePassword = !_obscurePassword),
                      onSelectMode: (m) =>
                          ref.read(authControllerProvider.notifier).setMode(m),
                      onSubmit: () => _submit(actionState.mode),
                    ),
                  const SizedBox(height: 18),
                  const _AccountPreferencesCard(),
                  const SizedBox(height: 20),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => Scaffold(
                              backgroundColor: DetailsColors.background,
                              appBar: AppBar(
                                title: const Text('About Flixora'),
                                backgroundColor: Colors.transparent,
                              ),
                              body: const AboutPage(showInlineHeader: false),
                            ),
                          ),
                        );
                      },
                      icon: const Icon(Icons.info_outline_rounded, size: 18),
                      label: const Text('About Flixora'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AccountHeader extends StatelessWidget {
  const _AccountHeader({required this.account});

  final AuthAccount account;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: account.isGuest
                ? DetailsColors.secondarySurface
                : DetailsColors.accent.withValues(alpha: 0.2),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: account.isGuest
                  ? DetailsColors.border
                  : DetailsColors.accent.withValues(alpha: 0.5),
            ),
          ),
          child: Icon(
            account.isGuest
                ? Icons.person_outline_rounded
                : Icons.verified_user_rounded,
            color: account.isGuest
                ? DetailsColors.secondaryText
                : const Color(0xFFC5B6FF),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                account.isGuest ? 'Guest Mode' : account.displayLabel,
                style: const TextStyle(
                  color: DetailsColors.primaryText,
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                account.isGuest
                    ? 'Local discovery, playback, and watchlist active'
                    : (account.email ?? 'Signed in'),
                style: const TextStyle(
                  color: DetailsColors.secondaryText,
                  fontSize: 13.5,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _AuthenticatedCard extends StatelessWidget {
  const _AuthenticatedCard({
    required this.account,
    required this.isLoading,
    required this.onSignOut,
  });

  final AuthAccount account;
  final bool isLoading;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: DetailsColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: DetailsColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Account Details',
            style: TextStyle(
              color: DetailsColors.primaryText,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 14),
          _InfoRow(label: 'Email', value: account.email ?? 'Not available'),
          if (account.displayName != null) ...[
            const SizedBox(height: 8),
            _InfoRow(label: 'Display Name', value: account.displayName!),
          ],
          const SizedBox(height: 8),
          _InfoRow(label: 'Account Scope', value: account.id),
          if (account.role != null) ...[
            const SizedBox(height: 8),
            _InfoRow(label: 'Session Role', value: account.role!),
          ],
          const SizedBox(height: 20),
          OutlinedButton.icon(
            onPressed: isLoading ? null : onSignOut,
            style: OutlinedButton.styleFrom(
              foregroundColor: DetailsColors.primaryText,
              side: const BorderSide(color: DetailsColors.border),
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            icon: isLoading
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.logout_rounded, size: 18),
            label: Text(isLoading ? 'Signing Out...' : 'Sign Out'),
          ),
        ],
      ),
    );
  }
}

class _GuestAuthCard extends StatelessWidget {
  const _GuestAuthCard({
    required this.formKey,
    required this.mode,
    required this.isLoading,
    required this.isCloudAvailable,
    required this.emailController,
    required this.passwordController,
    required this.displayNameController,
    required this.obscurePassword,
    required this.onToggleObscure,
    required this.onSelectMode,
    required this.onSubmit,
  });

  final GlobalKey<FormState> formKey;
  final AuthFormMode mode;
  final bool isLoading;
  final bool isCloudAvailable;
  final TextEditingController emailController;
  final TextEditingController passwordController;
  final TextEditingController displayNameController;
  final bool obscurePassword;
  final VoidCallback onToggleObscure;
  final ValueChanged<AuthFormMode> onSelectMode;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: DetailsColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: DetailsColors.border),
      ),
      child: Form(
        key: formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!isCloudAvailable) ...[
              const _StatusBanner(
                message:
                    'Cloud sign-in is unavailable in this build. Local guest mode remains fully active.',
                isError: false,
              ),
              const SizedBox(height: 16),
            ],
            SegmentedButton<AuthFormMode>(
              segments: const [
                ButtonSegment(
                  value: AuthFormMode.signIn,
                  label: Text('Sign In'),
                ),
                ButtonSegment(
                  value: AuthFormMode.signUp,
                  label: Text('Create'),
                ),
                ButtonSegment(
                  value: AuthFormMode.resetPassword,
                  label: Text('Reset'),
                ),
              ],
              selected: {mode},
              onSelectionChanged: isLoading
                  ? null
                  : (selected) => onSelectMode(selected.first),
            ),
            const SizedBox(height: 18),
            if (mode == AuthFormMode.signUp) ...[
              TextFormField(
                controller: displayNameController,
                enabled: !isLoading,
                style: const TextStyle(color: DetailsColors.primaryText),
                decoration: _inputDecoration('Display Name (optional)'),
              ),
              const SizedBox(height: 12),
            ],
            TextFormField(
              controller: emailController,
              enabled: !isLoading,
              keyboardType: TextInputType.emailAddress,
              style: const TextStyle(color: DetailsColors.primaryText),
              decoration: _inputDecoration('Email'),
              validator: (v) {
                final text = (v ?? '').trim();
                if (text.isEmpty || !text.contains('@') || !text.contains('.')) {
                  return 'Enter a valid email address';
                }
                return null;
              },
            ),
            if (mode != AuthFormMode.resetPassword) ...[
              const SizedBox(height: 12),
              TextFormField(
                controller: passwordController,
                enabled: !isLoading,
                obscureText: obscurePassword,
                style: const TextStyle(color: DetailsColors.primaryText),
                decoration: _inputDecoration('Password').copyWith(
                  suffixIcon: IconButton(
                    tooltip:
                        obscurePassword ? 'Show password' : 'Hide password',
                    onPressed: onToggleObscure,
                    icon: Icon(
                      obscurePassword
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      size: 19,
                      color: DetailsColors.secondaryText,
                    ),
                  ),
                ),
                validator: (v) {
                  if ((v ?? '').length < 6) {
                    return 'Password must be at least 6 characters';
                  }
                  return null;
                },
              ),
            ],
            const SizedBox(height: 18),
            FilledButton(
              onPressed: isLoading ? null : onSubmit,
              style: FilledButton.styleFrom(
                backgroundColor: DetailsColors.accent,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: isLoading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : Text(switch (mode) {
                      AuthFormMode.signIn => 'Sign In',
                      AuthFormMode.signUp => 'Create Account',
                      AuthFormMode.resetPassword => 'Send Reset Email',
                    }),
            ),
          ],
        ),
      ),
    );
  }

  InputDecoration _inputDecoration(String label) {
    return InputDecoration(
      labelText: label,
      labelStyle: const TextStyle(color: DetailsColors.secondaryText),
      filled: true,
      fillColor: DetailsColors.secondarySurface,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: DetailsColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: DetailsColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: DetailsColors.accent),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 112,
          child: Text(
            label,
            style: const TextStyle(
              color: DetailsColors.secondaryText,
              fontSize: 13,
            ),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(
              color: DetailsColors.primaryText,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }
}

class _AccountPreferencesCard extends ConsumerWidget {
  const _AccountPreferencesCard();

  static const String _autoResumeKey = 'auto_resume_enabled';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefsAsync = ref.watch(accountPreferencesProvider);
    final prefs = prefsAsync.value ?? const <String, dynamic>{};
    final autoResume = (prefs[_autoResumeKey] as bool?) ?? true;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: DetailsColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: DetailsColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Account Preferences',
            style: TextStyle(
              color: DetailsColors.primaryText,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Synced per account. Provider settings remain device-local.',
            style: TextStyle(
              color: DetailsColors.secondaryText,
              fontSize: 12.5,
            ),
          ),
          const SizedBox(height: 8),
          Material(
            color: Colors.transparent,
            child: SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Auto-resume playback',
                style: TextStyle(color: DetailsColors.primaryText, fontSize: 14),
              ),
              subtitle: const Text(
                'Resume movies and episodes from your last saved position',
                style: TextStyle(
                  color: DetailsColors.secondaryText,
                  fontSize: 12,
                ),
              ),
              value: autoResume,
              activeThumbColor: DetailsColors.accent,
              onChanged: (nextValue) async {
                final nextPrefs = <String, dynamic>{
                  ...prefs,
                  _autoResumeKey: nextValue,
                };
                await ref
                    .read(libraryRepositoryProvider)
                    .upsertAccountPreferences(nextPrefs);
                ref.invalidate(accountPreferencesProvider);
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _DebugDiagnosticBox extends StatelessWidget {
  const _DebugDiagnosticBox({required this.diagnostic});

  final String diagnostic;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: DetailsColors.secondarySurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: DetailsColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Debug Diagnostics (dev only)',
            style: TextStyle(
              color: Color(0xFFFFB74D),
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          SelectableText(
            diagnostic,
            style: const TextStyle(
              color: DetailsColors.secondaryText,
              fontSize: 11.5,
              fontFamily: 'monospace',
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusBanner extends StatelessWidget {
  const _StatusBanner({
    required this.message,
    required this.isError,
  });

  final String message;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final color = isError ? const Color(0xFFE57373) : const Color(0xFF9E8CFF);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(
        message,
        style: const TextStyle(
          color: DetailsColors.primaryText,
          fontSize: 13,
        ),
      ),
    );
  }
}
