import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../discovery/presentation/pages/about_page.dart';
import '../../domain/auth_models.dart';
import '../../domain/guest_merge_models.dart';
import '../providers/auth_providers.dart';

const Color _authBackground = Color(0xFF090B10);
const Color _authSurface = Color(0xFF11151D);
const Color _authAccent = Color(0xFF7C5CFF);
const Color _authPrimaryText = Color(0xFFF3F5FA);
const Color _authSecondaryText = Color(0xFF98A2B3);

/// Account authentication (Sign In, Create Account, Password Reset) and
/// signed-in session management page.
class AccountPage extends ConsumerStatefulWidget {
  const AccountPage({super.key});

  @override
  ConsumerState<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends ConsumerState<AccountPage> {
  final _signInFormKey = GlobalKey<FormState>();
  final _signUpFormKey = GlobalKey<FormState>();
  final _resetFormKey = GlobalKey<FormState>();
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

  GlobalKey<FormState> _formKeyFor(AuthFormMode mode) => switch (mode) {
        AuthFormMode.signIn => _signInFormKey,
        AuthFormMode.signUp => _signUpFormKey,
        AuthFormMode.resetPassword => _resetFormKey,
      };

  void _switchMode(AuthFormMode nextMode) {
    _formKeyFor(ref.read(authControllerProvider).mode).currentState?.reset();
    ref.read(authControllerProvider.notifier).setMode(nextMode);
  }

  Future<void> _submit(AuthFormMode mode) async {
    if (!(_formKeyFor(mode).currentState?.validate() ?? false)) return;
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
        backgroundColor: _authSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        ),
        title: const Text(
          'Sign Out',
          style: TextStyle(color: _authPrimaryText),
        ),
        content: const Text(
          'Sign out of this account and return to guest mode? '
          'Your existing local account records will remain isolated.',
          style: TextStyle(color: _authSecondaryText),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: _authAccent,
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
          backgroundColor: _authSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
          ),
          title: const Text(
            'Merge Guest Library',
            style: TextStyle(color: _authPrimaryText),
          ),
          content: Text(
            'Would you like to merge your guest watchlist, favourites, and playback progress into your account?\n\n'
            'Found ${summary.watchlistCount} watchlist, '
            '${summary.favouritesCount} favourites, '
            '${summary.progressCount} playback progress, and '
            '${summary.historyEventsCount} history item(s).',
            style: const TextStyle(color: _authSecondaryText),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Keep separate'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: _authAccent,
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
    final canPop = Navigator.of(context).canPop();

    return Scaffold(
      backgroundColor: _authBackground,
      body: Stack(
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(0.0, -0.9),
                    radius: 1.1,
                    colors: [
                      _authAccent.withValues(alpha: 0.14),
                      _authBackground,
                    ],
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 28,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 400),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const _FlixoraBrandMark(),
                      const SizedBox(height: 28),
                      if (actionState.errorMessage != null) ...[
                        _StatusBanner(
                          message: actionState.errorMessage!,
                          isError: true,
                        ),
                        const SizedBox(height: 16),
                      ],
                      if (kDebugMode && actionState.debugDiagnostic != null) ...[
                        _DebugDiagnosticBox(
                          diagnostic: actionState.debugDiagnostic!,
                        ),
                        const SizedBox(height: 16),
                      ],
                      if (actionState.infoMessage != null) ...[
                        _StatusBanner(
                          message: actionState.infoMessage!,
                          isError: false,
                        ),
                        const SizedBox(height: 16),
                      ],
                      if (!account.isGuest)
                        _AuthenticatedSessionView(
                          account: account,
                          isLoading: actionState.isLoading,
                          onSignOut: _confirmSignOut,
                        )
                      else
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 220),
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeInCubic,
                          transitionBuilder: (child, animation) =>
                              FadeTransition(
                            opacity: animation,
                            child: SlideTransition(
                              position: Tween<Offset>(
                                begin: const Offset(0, 0.03),
                                end: Offset.zero,
                              ).animate(animation),
                              child: child,
                            ),
                          ),
                          child: switch (actionState.mode) {
                            AuthFormMode.signIn => _SignInView(
                                key: const ValueKey('auth_sign_in'),
                                formKey: _signInFormKey,
                                isLoading: actionState.isLoading,
                                isCloudAvailable:
                                    authRepo.isCloudAuthAvailable,
                                emailController: _emailController,
                                passwordController: _passwordController,
                                obscurePassword: _obscurePassword,
                                onToggleObscure: () => setState(
                                  () => _obscurePassword = !_obscurePassword,
                                ),
                                onForgotPassword: () =>
                                    _switchMode(AuthFormMode.resetPassword),
                                onCreateAccount: () =>
                                    _switchMode(AuthFormMode.signUp),
                                onContinueAsGuest: canPop
                                    ? () => Navigator.of(context).maybePop()
                                    : null,
                                onSubmit: () => _submit(AuthFormMode.signIn),
                              ),
                            AuthFormMode.signUp => _RegistrationView(
                                key: const ValueKey('auth_sign_up'),
                                formKey: _signUpFormKey,
                                isLoading: actionState.isLoading,
                                isCloudAvailable:
                                    authRepo.isCloudAuthAvailable,
                                displayNameController: _displayNameController,
                                emailController: _emailController,
                                passwordController: _passwordController,
                                obscurePassword: _obscurePassword,
                                onToggleObscure: () => setState(
                                  () => _obscurePassword = !_obscurePassword,
                                ),
                                onSignIn: () =>
                                    _switchMode(AuthFormMode.signIn),
                                onSubmit: () => _submit(AuthFormMode.signUp),
                              ),
                            AuthFormMode.resetPassword => _PasswordResetView(
                                key: const ValueKey('auth_reset'),
                                formKey: _resetFormKey,
                                isLoading: actionState.isLoading,
                                isCloudAvailable:
                                    authRepo.isCloudAuthAvailable,
                                emailController: _emailController,
                                onBackToSignIn: () =>
                                    _switchMode(AuthFormMode.signIn),
                                onSubmit: () =>
                                    _submit(AuthFormMode.resetPassword),
                              ),
                          },
                        ),
                      const SizedBox(height: 28),
                      Center(
                        child: TextButton.icon(
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => Scaffold(
                                  backgroundColor: _authBackground,
                                  appBar: AppBar(
                                    title: const Text('About Flixora'),
                                    backgroundColor: Colors.transparent,
                                  ),
                                  body: const AboutPage(
                                    showInlineHeader: false,
                                  ),
                                ),
                              ),
                            );
                          },
                          style: TextButton.styleFrom(
                            foregroundColor: _authSecondaryText,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                          ),
                          icon: const Icon(
                            Icons.info_outline_rounded,
                            size: 16,
                          ),
                          label: const Text(
                            'About Flixora',
                            style: TextStyle(fontSize: 13),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FlixoraBrandMark extends StatelessWidget {
  const _FlixoraBrandMark();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: _authAccent.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _authAccent.withValues(alpha: 0.45),
            ),
          ),
          child: const Icon(
            Icons.play_arrow_rounded,
            color: Color(0xFFD9D0FF),
            size: 20,
          ),
        ),
        const SizedBox(width: 10),
        const Text(
          'FLIXORA',
          style: TextStyle(
            color: _authPrimaryText,
            fontSize: 15,
            fontWeight: FontWeight.w800,
            letterSpacing: 2.2,
          ),
        ),
      ],
    );
  }
}

class _SignInView extends StatelessWidget {
  const _SignInView({
    super.key,
    required this.formKey,
    required this.isLoading,
    required this.isCloudAvailable,
    required this.emailController,
    required this.passwordController,
    required this.obscurePassword,
    required this.onToggleObscure,
    required this.onForgotPassword,
    required this.onCreateAccount,
    required this.onContinueAsGuest,
    required this.onSubmit,
  });

  final GlobalKey<FormState> formKey;
  final bool isLoading;
  final bool isCloudAvailable;
  final TextEditingController emailController;
  final TextEditingController passwordController;
  final bool obscurePassword;
  final VoidCallback onToggleObscure;
  final VoidCallback onForgotPassword;
  final VoidCallback onCreateAccount;
  final VoidCallback? onContinueAsGuest;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    return Form(
      key: formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Welcome back',
            style: TextStyle(
              color: _authPrimaryText,
              fontSize: 28,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.6,
              height: 1.15,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Sign in to sync your watchlist, favourites, and playback progress.',
            style: TextStyle(
              color: _authSecondaryText,
              fontSize: 14,
              height: 1.45,
            ),
          ),
          if (!isCloudAvailable) ...[
            const SizedBox(height: 18),
            const _StatusBanner(
              message:
                  'Cloud sign-in is unavailable in this build. Local guest mode remains active.',
              isError: false,
            ),
          ],
          const SizedBox(height: 26),
          _EmailField(controller: emailController, enabled: !isLoading),
          const SizedBox(height: 14),
          _PasswordField(
            controller: passwordController,
            enabled: !isLoading,
            obscureText: obscurePassword,
            onToggleObscure: onToggleObscure,
            onSubmitted: (_) => onSubmit(),
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: isLoading ? null : onForgotPassword,
              style: TextButton.styleFrom(
                foregroundColor: _authSecondaryText,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                minimumSize: const Size(0, 36),
              ),
              child: const Text(
                'Forgot password?',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
              ),
            ),
          ),
          const SizedBox(height: 14),
          _PrimaryAuthButton(
            label: 'Sign In',
            isLoading: isLoading,
            onPressed: onSubmit,
          ),
          const SizedBox(height: 20),
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            children: [
              const Text(
                "Don't have an account?",
                style: TextStyle(color: _authSecondaryText, fontSize: 13.5),
              ),
              TextButton(
                onPressed: isLoading ? null : onCreateAccount,
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFFB9A8FF),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 6,
                  ),
                  minimumSize: const Size(0, 36),
                ),
                child: const Text(
                  'Create account',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          if (onContinueAsGuest != null) ...[
            const SizedBox(height: 4),
            Center(
              child: TextButton(
                onPressed: isLoading ? null : onContinueAsGuest,
                style: TextButton.styleFrom(
                  foregroundColor: _authSecondaryText,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  minimumSize: const Size(0, 40),
                ),
                child: const Text(
                  'Continue as Guest',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _RegistrationView extends StatelessWidget {
  const _RegistrationView({
    super.key,
    required this.formKey,
    required this.isLoading,
    required this.isCloudAvailable,
    required this.displayNameController,
    required this.emailController,
    required this.passwordController,
    required this.obscurePassword,
    required this.onToggleObscure,
    required this.onSignIn,
    required this.onSubmit,
  });

  final GlobalKey<FormState> formKey;
  final bool isLoading;
  final bool isCloudAvailable;
  final TextEditingController displayNameController;
  final TextEditingController emailController;
  final TextEditingController passwordController;
  final bool obscurePassword;
  final VoidCallback onToggleObscure;
  final VoidCallback onSignIn;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    return Form(
      key: formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Create your account',
            style: TextStyle(
              color: _authPrimaryText,
              fontSize: 28,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.6,
              height: 1.15,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Keep your watchlist, favourites, and watch history synced across devices.',
            style: TextStyle(
              color: _authSecondaryText,
              fontSize: 14,
              height: 1.45,
            ),
          ),
          if (!isCloudAvailable) ...[
            const SizedBox(height: 18),
            const _StatusBanner(
              message:
                  'Cloud sign-in is unavailable in this build. Local guest mode remains active.',
              isError: false,
            ),
          ],
          const SizedBox(height: 26),
          TextFormField(
            controller: displayNameController,
            enabled: !isLoading,
            textInputAction: TextInputAction.next,
            style: const TextStyle(color: _authPrimaryText, fontSize: 15),
            decoration: _authInputDecoration(
              'Display Name (optional)',
              icon: Icons.badge_outlined,
            ),
          ),
          const SizedBox(height: 14),
          _EmailField(controller: emailController, enabled: !isLoading),
          const SizedBox(height: 14),
          _PasswordField(
            controller: passwordController,
            enabled: !isLoading,
            obscureText: obscurePassword,
            onToggleObscure: onToggleObscure,
            onSubmitted: (_) => onSubmit(),
          ),
          const SizedBox(height: 24),
          _PrimaryAuthButton(
            label: 'Create Account',
            isLoading: isLoading,
            onPressed: onSubmit,
          ),
          const SizedBox(height: 20),
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            children: [
              const Text(
                'Already have an account?',
                style: TextStyle(color: _authSecondaryText, fontSize: 13.5),
              ),
              TextButton(
                onPressed: isLoading ? null : onSignIn,
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFFB9A8FF),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 6,
                  ),
                  minimumSize: const Size(0, 36),
                ),
                child: const Text(
                  'Sign in',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PasswordResetView extends StatelessWidget {
  const _PasswordResetView({
    super.key,
    required this.formKey,
    required this.isLoading,
    required this.isCloudAvailable,
    required this.emailController,
    required this.onBackToSignIn,
    required this.onSubmit,
  });

  final GlobalKey<FormState> formKey;
  final bool isLoading;
  final bool isCloudAvailable;
  final TextEditingController emailController;
  final VoidCallback onBackToSignIn;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    return Form(
      key: formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Reset password',
            style: TextStyle(
              color: _authPrimaryText,
              fontSize: 28,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.6,
              height: 1.15,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Enter the email linked to your account and we will send a reset link.',
            style: TextStyle(
              color: _authSecondaryText,
              fontSize: 14,
              height: 1.45,
            ),
          ),
          if (!isCloudAvailable) ...[
            const SizedBox(height: 18),
            const _StatusBanner(
              message:
                  'Cloud sign-in is unavailable in this build. Local guest mode remains active.',
              isError: false,
            ),
          ],
          const SizedBox(height: 26),
          _EmailField(
            controller: emailController,
            enabled: !isLoading,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => onSubmit(),
          ),
          const SizedBox(height: 24),
          _PrimaryAuthButton(
            label: 'Send Reset Link',
            isLoading: isLoading,
            onPressed: onSubmit,
          ),
          const SizedBox(height: 18),
          Center(
            child: TextButton.icon(
              onPressed: isLoading ? null : onBackToSignIn,
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xFFB9A8FF),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                minimumSize: const Size(0, 40),
              ),
              icon: const Icon(Icons.arrow_back_rounded, size: 17),
              label: const Text(
                'Back to Sign In',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AuthenticatedSessionView extends StatelessWidget {
  const _AuthenticatedSessionView({
    required this.account,
    required this.isLoading,
    required this.onSignOut,
  });

  final AuthAccount account;
  final bool isLoading;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          account.displayLabel,
          style: const TextStyle(
            color: _authPrimaryText,
            fontSize: 26,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.5,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          account.email ?? 'Signed in',
          style: const TextStyle(
            color: _authSecondaryText,
            fontSize: 14,
          ),
        ),
        const SizedBox(height: 24),
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: _authSurface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Account Details',
                style: TextStyle(
                  color: _authPrimaryText,
                  fontSize: 15,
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
            ],
          ),
        ),
        const SizedBox(height: 22),
        OutlinedButton.icon(
          onPressed: isLoading ? null : onSignOut,
          style: OutlinedButton.styleFrom(
            foregroundColor: _authPrimaryText,
            side: BorderSide(color: Colors.white.withValues(alpha: 0.14)),
            minimumSize: const Size.fromHeight(48),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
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
    );
  }
}

class _EmailField extends StatelessWidget {
  const _EmailField({
    required this.controller,
    required this.enabled,
    this.textInputAction = TextInputAction.next,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final bool enabled;
  final TextInputAction textInputAction;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      enabled: enabled,
      keyboardType: TextInputType.emailAddress,
      textInputAction: textInputAction,
      onFieldSubmitted: onSubmitted,
      style: const TextStyle(color: _authPrimaryText, fontSize: 15),
      decoration: _authInputDecoration(
        'Email',
        icon: Icons.mail_outline_rounded,
      ),
      validator: (v) {
        final text = (v ?? '').trim();
        if (text.isEmpty || !text.contains('@') || !text.contains('.')) {
          return 'Enter a valid email address';
        }
        return null;
      },
    );
  }
}

class _PasswordField extends StatelessWidget {
  const _PasswordField({
    required this.controller,
    required this.enabled,
    required this.obscureText,
    required this.onToggleObscure,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final bool enabled;
  final bool obscureText;
  final VoidCallback onToggleObscure;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      enabled: enabled,
      obscureText: obscureText,
      textInputAction: TextInputAction.done,
      onFieldSubmitted: onSubmitted,
      style: const TextStyle(color: _authPrimaryText, fontSize: 15),
      decoration: _authInputDecoration(
        'Password',
        icon: Icons.lock_outline_rounded,
      ).copyWith(
        suffixIcon: IconButton(
          tooltip: obscureText ? 'Show password' : 'Hide password',
          onPressed: onToggleObscure,
          icon: Icon(
            obscureText
                ? Icons.visibility_outlined
                : Icons.visibility_off_outlined,
            size: 19,
            color: _authSecondaryText,
          ),
        ),
      ),
      validator: (v) {
        if ((v ?? '').length < 6) {
          return 'Password must be at least 6 characters';
        }
        return null;
      },
    );
  }
}

class _PrimaryAuthButton extends StatelessWidget {
  const _PrimaryAuthButton({
    required this.label,
    required this.isLoading,
    required this.onPressed,
  });

  final String label;
  final bool isLoading;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: isLoading ? null : onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: _authAccent,
        disabledBackgroundColor: _authAccent.withValues(alpha: 0.5),
        foregroundColor: Colors.white,
        elevation: 0,
        minimumSize: const Size.fromHeight(50),
        textStyle: const TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.1,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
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
          : Text(label),
    );
  }
}

InputDecoration _authInputDecoration(String label, {required IconData icon}) {
  final idleBorder = OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
  );
  return InputDecoration(
    labelText: label,
    labelStyle: const TextStyle(color: _authSecondaryText, fontSize: 14),
    prefixIcon: Icon(icon, size: 19, color: _authSecondaryText),
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
    filled: true,
    fillColor: _authSurface,
    border: idleBorder,
    enabledBorder: idleBorder,
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: _authAccent, width: 1.5),
    ),
    errorBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: Color(0xFFE57373)),
    ),
    focusedErrorBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: Color(0xFFE57373), width: 1.5),
    ),
  );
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
              color: _authSecondaryText,
              fontSize: 13,
            ),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(
              color: _authPrimaryText,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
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
        color: _authSurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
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
              color: _authSecondaryText,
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
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isError ? Icons.error_outline_rounded : Icons.info_outline_rounded,
            size: 18,
            color: color,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                color: _authPrimaryText,
                fontSize: 13,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
