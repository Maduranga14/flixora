import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flixora/app/app.dart';
import 'package:flixora/app/providers.dart';
import 'package:flixora/core/config/app_config.dart';
import 'package:flixora/core/config/supabase_bootstrap.dart';
import 'package:flixora/core/database/app_database.dart' hide WatchHistoryEvent;
import 'package:flixora/core/errors/app_failure.dart';
import 'package:flixora/core/errors/result.dart';
import 'package:flixora/core/logging/app_logger.dart';
import 'package:flixora/features/auth/data/auth_fetch_diagnostics.dart';
import 'package:flixora/features/auth/data/guest_only_auth_repository.dart';
import 'package:flixora/features/auth/data/supabase_auth_repository.dart';
import 'package:flixora/features/discovery/domain/media_item.dart';
import 'package:flixora/features/discovery/domain/metadata_repository.dart';
import 'package:flixora/features/discovery/presentation/pages/discovery_page.dart';
import 'package:flixora/features/discovery/presentation/providers/discovery_providers.dart';
import 'package:flixora/features/playback/presentation/providers/playback_providers.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' as http_testing;
import 'package:flixora/features/auth/domain/auth_models.dart';
import 'package:flixora/features/auth/presentation/pages/account_page.dart';
import 'package:flixora/features/auth/presentation/providers/auth_providers.dart';
import 'package:flixora/features/library/domain/library_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

class _FakeGoTrueClient implements sb.GoTrueClient {
  _FakeGoTrueClient({this.initialSession});

  sb.Session? initialSession;
  final StreamController<sb.AuthState> _controller =
      StreamController<sb.AuthState>.broadcast();

  Object? nextError;
  String? lastResetEmail;
  bool signOutCalled = false;

  static sb.User makeUser({
    required String id,
    required String email,
    String? displayName,
  }) {
    return sb.User(
      id: id,
      appMetadata: const {'role': 'user'},
      userMetadata: displayName != null ? {'display_name': displayName} : null,
      aud: 'authenticated',
      email: email,
      createdAt: '2026-12-19T00:00:00Z',
    );
  }

  static sb.Session makeSession(sb.User user) {
    return sb.Session(
      accessToken: 'fake-jwt-access-token',
      tokenType: 'bearer',
      user: user,
    );
  }

  void emitAuthEvent(sb.AuthChangeEvent event, sb.Session? session) {
    initialSession = session;
    _controller.add(sb.AuthState(event, session));
  }

  @override
  sb.Session? get currentSession => initialSession;

  @override
  Stream<sb.AuthState> get onAuthStateChange => _controller.stream;

  @override
  Future<sb.AuthResponse> signInWithPassword({
    String? email,
    String? phone,
    required String password,
    String? captchaToken,
  }) async {
    if (nextError != null) throw nextError!;
    final user = makeUser(
      id: 'user-uuid-123',
      email: email ?? 'user@flixora.test',
      displayName: 'Flixora User',
    );
    final session = makeSession(user);
    initialSession = session;
    _controller.add(sb.AuthState(sb.AuthChangeEvent.signedIn, session));
    return sb.AuthResponse(session: session, user: user);
  }

  @override
  Future<sb.AuthResponse> signUp({
    String? email,
    String? phone,
    required String password,
    String? emailRedirectTo,
    Map<String, dynamic>? data,
    String? captchaToken,
    sb.OtpChannel channel = sb.OtpChannel.sms,
  }) async {
    if (nextError != null) throw nextError!;
    final user = makeUser(
      id: 'new-user-uuid-456',
      email: email ?? 'new@flixora.test',
      displayName: data?['display_name']?.toString(),
    );
    final session = makeSession(user);
    initialSession = session;
    _controller.add(sb.AuthState(sb.AuthChangeEvent.signedIn, session));
    return sb.AuthResponse(session: session, user: user);
  }

  @override
  Future<void> signOut({
    sb.SignOutScope scope = sb.SignOutScope.local,
  }) async {
    signOutCalled = true;
    if (nextError != null) throw nextError!;
    initialSession = null;
    _controller.add(const sb.AuthState(sb.AuthChangeEvent.signedOut, null));
  }

  @override
  Future<void> resetPasswordForEmail(
    String email, {
    String? redirectTo,
    String? captchaToken,
  }) async {
    if (nextError != null) throw nextError!;
    lastResetEmail = email;
  }

  Future<void> close() => _controller.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('GuestOnlyAuthRepository', () {
    test('operates in guest mode and rejects cloud auth operations safely',
        () async {
      const repo = GuestOnlyAuthRepository();
      expect(repo.isCloudAuthAvailable, isFalse);
      expect(repo.currentAccount.isGuest, isTrue);
      expect(repo.currentAccount.id, kGuestAccountId);
      expect(await repo.watchAuthState().first, const AuthAccount.guest());

      final signInRes = await repo.signInWithEmail(
        email: 'a@b.com',
        password: 'password123',
      );
      expect(signInRes.isFailure, isTrue);
      expect(signInRes.failureOrNull, isA<AuthFailure>());

      final signOutRes = await repo.signOut();
      expect(signOutRes.isSuccess, isTrue);
    });
  });

  group('SupabaseAuthRepository', () {
    late _FakeGoTrueClient fakeClient;
    late List<LogEntry> logs;
    late SupabaseAuthRepository repo;

    setUp(() {
      fakeClient = _FakeGoTrueClient();
      logs = <LogEntry>[];
      repo = SupabaseAuthRepository(
        authClient: fakeClient,
        logger: StructuredAppLogger(verbose: true, sink: logs.add),
      );
    });

    tearDown(() async {
      await repo.dispose();
      await fakeClient.close();
    });

    test('restores existing authenticated session on startup', () async {
      final restoredUser = _FakeGoTrueClient.makeUser(
        id: 'restored-user-1',
        email: 'restored@flixora.test',
        displayName: 'Restored',
      );
      final clientWithSession = _FakeGoTrueClient(
        initialSession: _FakeGoTrueClient.makeSession(restoredUser),
      );
      final restoredRepo = SupabaseAuthRepository(
        authClient: clientWithSession,
        logger: StructuredAppLogger(verbose: false),
      );

      expect(restoredRepo.currentAccount.isGuest, isFalse);
      expect(restoredRepo.currentAccount.id, 'restored-user-1');
      expect(restoredRepo.currentAccount.email, 'restored@flixora.test');
      expect(restoredRepo.currentAccount.displayName, 'Restored');

      await restoredRepo.dispose();
      await clientWithSession.close();
    });

    test('signs in, signs up, resets password, and signs out cleanly',
        () async {
      final emitted = <AuthAccount>[];
      final sub = repo.watchAuthState().listen(emitted.add);

      final signInRes = await repo.signInWithEmail(
        email: 'user@flixora.test',
        password: 'super_secret_password',
      );
      expect(signInRes.isSuccess, isTrue);
      expect(signInRes.valueOrNull?.id, 'user-uuid-123');

      final signUpRes = await repo.signUpWithEmail(
        email: 'new@flixora.test',
        password: 'super_secret_password',
        displayName: 'New Viewer',
      );
      expect(signUpRes.isSuccess, isTrue);
      expect(signUpRes.valueOrNull?.id, 'new-user-uuid-456');
      expect(signUpRes.valueOrNull?.displayName, 'New Viewer');

      final resetRes =
          await repo.sendPasswordResetEmail(email: 'user@flixora.test');
      expect(resetRes.isSuccess, isTrue);
      expect(fakeClient.lastResetEmail, 'user@flixora.test');

      final signOutRes = await repo.signOut();
      expect(signOutRes.isSuccess, isTrue);
      expect(fakeClient.signOutCalled, isTrue);
      expect(repo.currentAccount.isGuest, isTrue);

      await Future<void>.delayed(Duration.zero);
      expect(emitted.last.isGuest, isTrue);
      // Verify passwords/tokens are never logged.
      for (final entry in logs) {
        expect(entry.message, isNot(contains('super_secret_password')));
        expect(entry.message, isNot(contains('fake-jwt-access-token')));
      }
      await sub.cancel();
    });

    test('maps invalid credentials and network errors without exposing raw internals',
        () async {
      fakeClient.nextError = const sb.AuthApiException(
        'Invalid login credentials (internal debug detail)',
        code: 'invalid_credentials',
      );
      final badCreds = await repo.signInWithEmail(
        email: 'user@flixora.test',
        password: 'wrongpassword',
      );
      expect(badCreds.failureOrNull, isA<AuthFailure>());
      expect(badCreds.failureOrNull?.message, 'Invalid email or password.');

      fakeClient.nextError = const SocketException('Connection refused');
      final netErr = await repo.signInWithEmail(
        email: 'user@flixora.test',
        password: 'password123',
      );
      expect(netErr.failureOrNull, isA<NetworkFailure>());
      expect(
        (netErr.failureOrNull! as NetworkFailure).isRetryable,
        isTrue,
      );

      // AuthRetryableFetchException (gotrue network/TLS failure)
      fakeClient.nextError = sb.AuthRetryableFetchException(
        message: 'ClientException: Failed host lookup for user@flixora.test',
      );
      final retryableErr = await repo.signUpWithEmail(
        email: 'user@flixora.test',
        password: 'password123',
      );
      expect(retryableErr.failureOrNull, isA<NetworkFailure>());
      expect(
        retryableErr.failureOrNull?.message,
        contains('Unable to reach the authentication server'),
      );

      // signup_disabled
      fakeClient.nextError = const sb.AuthApiException(
        'Signups not allowed for this instance',
        statusCode: '422',
        code: 'signup_disabled',
      );
      final disabledErr = await repo.signUpWithEmail(
        email: 'user@flixora.test',
        password: 'password123',
      );
      expect(
        disabledErr.failureOrNull?.message,
        contains('Email registration is currently disabled'),
      );

      // unexpected_failure / 500 (e.g., DB trigger or SMTP error)
      fakeClient.nextError = const sb.AuthApiException(
        'Database error saving new user',
        statusCode: '500',
        code: 'unexpected_failure',
      );
      final serverErr = await repo.signUpWithEmail(
        email: 'user@flixora.test',
        password: 'password123',
      );
      expect(
        serverErr.failureOrNull?.message,
        contains(
          'Server error while creating account (HTTP 500: Database error saving new user)',
        ),
      );

      // AuthRetryableFetchException with HTTP 500 JSON body (e.g., DB trigger or SMTP error)
      fakeClient.nextError = sb.AuthRetryableFetchException(
        message:
            '{"code":500,"error_code":"unexpected_failure","msg":"Database error saving new user"}',
        statusCode: '500',
      );
      final retryable500 = await repo.signUpWithEmail(
        email: 'user@flixora.test',
        password: 'password123',
      );
      expect(retryable500.failureOrNull, isA<AuthFailure>());
      expect(
        retryable500.failureOrNull?.message,
        contains('Server error while creating account (HTTP 500: Database error saving new user)'),
      );

      // Verify logs never leak email addresses.
      for (final entry in logs) {
        expect(entry.message, isNot(contains('user@flixora.test')));
      }
    });

    test('classifies DNS, socket, TLS, certificate, timeout, and sanitizes DiagnosticHttpClient errors',
        () async {
      expect(
        AuthFetchDiagnosticsClassifier.classify(
          const SocketException('Failed host lookup: example.supabase.co'),
        ),
        AuthNetworkErrorCategory.dns,
      );
      expect(
        AuthFetchDiagnosticsClassifier.classify(
          const SocketException('Connection refused'),
        ),
        AuthNetworkErrorCategory.socketConnection,
      );
      expect(
        AuthFetchDiagnosticsClassifier.classify(
          const HandshakeException('Handshake error in client'),
        ),
        AuthNetworkErrorCategory.tlsHandshake,
      );
      expect(
        AuthFetchDiagnosticsClassifier.classify(
          const CertificateException('CERTIFICATE_VERIFY_FAILED'),
        ),
        AuthNetworkErrorCategory.certificateValidation,
      );
      expect(
        AuthFetchDiagnosticsClassifier.classify(
          TimeoutException('Request timed out'),
        ),
        AuthNetworkErrorCategory.timeout,
      );

      // DiagnosticHttpClient captures and sanitizes underlying error + stack trace
      DiagnosticHttpClient.clearLatest();
      final client = DiagnosticHttpClient(
        http_testing.MockClient((_) async {
          throw const HandshakeException(
            'TLS failed for user@flixora.test apikey=sb_publishable_secret123',
          );
        }),
      );
      await expectLater(
        client.get(Uri.parse('https://example.supabase.co/auth/v1/signup')),
        throwsA(isA<HandshakeException>()),
      );
      final captured = DiagnosticHttpClient.latestDiagnostic;
      expect(captured, isNotNull);
      expect(captured!.category, AuthNetworkErrorCategory.tlsHandshake);
      expect(captured.exceptionType, 'HandshakeException');
      expect(captured.sanitizedMessage, isNot(contains('user@flixora.test')));
      expect(
        captured.sanitizedMessage,
        isNot(contains('sb_publishable_secret123')),
      );
      expect(captured.stackTraceSummary, isNotNull);
    });

    test('constructs valid Auth signup and PostgREST URLs from normalized SUPABASE_URL',
        () async {
      final requestedUrls = <Uri>[];
      final mockHttp = DiagnosticHttpClient(
        http_testing.MockClient((request) async {
          requestedUrls.add(request.url);
          if (request.url.path.endsWith('/auth/v1/signup')) {
            return http.Response(
              jsonEncode({
                'user': {
                  'id': 'u-1',
                  'aud': 'authenticated',
                  'email': 'viewer@flixora.test',
                  'app_metadata': {'role': 'user'},
                  'created_at': '2026-12-19T00:00:00Z',
                },
                'session': null,
              }),
              200,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(
            '[]',
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }),
      );

      final normalized = AppConfig.normalizeSupabaseUrl(
        'https://https//example.supabase.co/rest/v1/',
      );
      final client = sb.SupabaseClient(
        normalized,
        'sb_publishable_test_key',
        httpClient: mockHttp,
        authOptions: const sb.AuthClientOptions(
          autoRefreshToken: false,
          authFlowType: sb.AuthFlowType.implicit,
        ),
      );
      addTearDown(client.dispose);

      await client.auth.signUp(
        email: 'viewer@flixora.test',
        password: 'password123',
      );
      await client.from('watchlist').select();

      expect(requestedUrls, hasLength(2));
      expect(
        '${requestedUrls[0].scheme}://${requestedUrls[0].authority}${requestedUrls[0].path}',
        'https://example.supabase.co/auth/v1/signup',
      );
      expect(
        '${requestedUrls[1].scheme}://${requestedUrls[1].authority}${requestedUrls[1].path}',
        'https://example.supabase.co/rest/v1/watchlist',
      );
    });
  });

  group('Riverpod authState & activeAccountIdProvider', () {
    test('falls back to guest when Supabase is unavailable', () {
      final container = ProviderContainer(
        overrides: [
          supabaseBootstrapStatusProvider.overrideWithValue(
            const SupabaseBootstrapStatus(initialized: false, configured: false),
          ),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(authRepositoryProvider),
          isA<GuestOnlyAuthRepository>());
      // Keep activeAccountIdProvider subscribed just like UI widgets do.
      final sub = container.listen(activeAccountIdProvider, (_, _) {});
      addTearDown(sub.close);

      expect(container.read(activeAccountIdProvider), kGuestAccountId);
    });

    test('updates activeAccountIdProvider across sign-in and sign-out',
        () async {
      final fakeClient = _FakeGoTrueClient();
      final db = AppDatabase(NativeDatabase.memory());
      final repo = SupabaseAuthRepository(
        authClient: fakeClient,
        logger: StructuredAppLogger(verbose: false),
      );
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          authRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await repo.dispose();
        await fakeClient.close();
        await db.close();
      });

      // Keep activeAccountIdProvider subscribed just like UI widgets do.
      final sub = container.listen(activeAccountIdProvider, (_, _) {});
      addTearDown(sub.close);

      expect(container.read(activeAccountIdProvider), kGuestAccountId);

      await container.read(authControllerProvider.notifier).signIn(
            email: 'user@flixora.test',
            password: 'password123',
          );
      await Future<void>.delayed(Duration.zero);
      expect(container.read(activeAccountIdProvider), 'user-uuid-123');

      await container.read(authControllerProvider.notifier).signOut();
      await Future<void>.delayed(Duration.zero);
      expect(container.read(activeAccountIdProvider), kGuestAccountId);
    });
  });

  group('AccountPage UI', () {
    testWidgets('shows guest auth form, validates input, and signs in & out',
        (tester) async {
      final fakeClient = _FakeGoTrueClient();
      final db = AppDatabase(NativeDatabase.memory());
      final repo = SupabaseAuthRepository(
        authClient: fakeClient,
        logger: StructuredAppLogger(verbose: false),
      );
      addTearDown(() async {
        await repo.dispose();
        await fakeClient.close();
        await db.close();
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            authRepositoryProvider.overrideWithValue(repo),
          ],
          child: const MaterialApp(home: AccountPage()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Welcome back'), findsOneWidget);
      expect(find.text('FLIXORA'), findsOneWidget);
      expect(find.text('Account Preferences'), findsNothing);
      expect(find.byType(SegmentedButton<AuthFormMode>), findsNothing);
      expect(find.text('Sign In'), findsWidgets);

      // Submit empty form -> validation errors appear.
      await tester.tap(find.widgetWithText(FilledButton, 'Sign In'));
      await tester.pump();
      expect(find.text('Enter a valid email address'), findsOneWidget);

      // Fill valid credentials and sign in.
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Email'),
        'user@flixora.test',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Password'),
        'password123',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Sign In'));
      await tester.pumpAndSettle();

      expect(find.text('Account Details'), findsOneWidget);
      expect(find.text('user@flixora.test'), findsWidgets);

      // Tap Sign Out -> confirmation dialog -> confirm.
      await tester.tap(find.widgetWithText(OutlinedButton, 'Sign Out'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Sign out of this account'),
        findsOneWidget,
      );

      await tester.tap(find.widgetWithText(FilledButton, 'Sign Out'));
      await tester.pumpAndSettle();

      expect(find.text('Welcome back'), findsOneWidget);
      expect(fakeClient.signOutCalled, isTrue);
    });

    testWidgets(
        'navigates between sign-in, registration, password reset, toggles password visibility, and supports Continue as Guest and responsive layouts',
        (tester) async {
      for (final size in const <Size>[Size(1280, 800), Size(390, 844)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeClient = _FakeGoTrueClient();
        final db = AppDatabase(NativeDatabase.memory());
        final repo = SupabaseAuthRepository(
          authClient: fakeClient,
          logger: StructuredAppLogger(verbose: false),
        );
        addTearDown(() async {
          await repo.dispose();
          await fakeClient.close();
          await db.close();
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              authRepositoryProvider.overrideWithValue(repo),
            ],
            child: MaterialApp(
              home: Builder(
                builder: (context) => Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const AccountPage(),
                        ),
                      ),
                      child: const Text('Open Auth'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open Auth'));
        await tester.pumpAndSettle();

        // Sign-in screen
        expect(find.text('Welcome back'), findsOneWidget);
        expect(find.text('Forgot password?'), findsOneWidget);
        expect(find.text('Create account'), findsOneWidget);
        expect(find.text('Continue as Guest'), findsOneWidget);

        // Password visibility toggle
        expect(find.byTooltip('Show password'), findsOneWidget);
        await tester.tap(find.byTooltip('Show password'));
        await tester.pump();
        expect(find.byTooltip('Hide password'), findsOneWidget);

        // Navigate to Registration screen and back
        await tester.ensureVisible(find.text('Create account'));
        await tester.tap(find.text('Create account'));
        await tester.pumpAndSettle();
        expect(find.text('Create your account'), findsOneWidget);
        expect(find.text('Display Name (optional)'), findsOneWidget);
        expect(
          find.widgetWithText(FilledButton, 'Create Account'),
          findsOneWidget,
        );

        await tester.ensureVisible(find.text('Sign in'));
        await tester.tap(find.text('Sign in'));
        await tester.pumpAndSettle();
        expect(find.text('Welcome back'), findsOneWidget);

        // Navigate to Password Reset screen and back
        await tester.ensureVisible(find.text('Forgot password?'));
        await tester.tap(find.text('Forgot password?'));
        await tester.pumpAndSettle();
        expect(find.text('Reset password'), findsOneWidget);
        expect(
          find.widgetWithText(FilledButton, 'Send Reset Link'),
          findsOneWidget,
        );

        await tester.ensureVisible(find.text('Back to Sign In'));
        await tester.tap(find.text('Back to Sign In'));
        await tester.pumpAndSettle();
        expect(find.text('Welcome back'), findsOneWidget);

        // Continue as Guest pops back to the app
        await tester.ensureVisible(find.text('Continue as Guest'));
        await tester.tap(find.text('Continue as Guest'));
        await tester.pumpAndSettle();
        expect(find.text('Open Auth'), findsOneWidget);
        expect(find.byType(AccountPage), findsNothing);
      }
    });

    test('resolves role from roleLookup (user_roles), ignores appMetadata, and updates on refreshAccountRole', () async {
      var serverRole = 'user';
      final user = sb.User(
        id: 'u-role-1',
        appMetadata: const {'role': 'admin'},
        userMetadata: const {'display_name': 'Role User'},
        aud: 'authenticated',
        email: 'role@flixora.test',
        createdAt: DateTime.utc(2026, 12, 20).toIso8601String(),
      );
      final fakeClient = _FakeGoTrueClient(
        initialSession: _FakeGoTrueClient.makeSession(user),
      );

      final repo = SupabaseAuthRepository(
        authClient: fakeClient,
        logger: StructuredAppLogger(verbose: false),
        roleLookup: (_) async => serverRole,
      );
      addTearDown(repo.dispose);
      addTearDown(fakeClient.close);

      // Even though appMetadata claims admin, server roleLookup ('user') wins.
      final initial = await repo.refreshAccountRole();
      expect(initial.role, 'user');
      expect(repo.currentAccount.role, 'user');

      // Promote on server -> refreshAccountRole picks up 'admin'.
      serverRole = 'admin';
      final updated = await repo.refreshAccountRole();
      expect(updated.role, 'admin');
      expect(repo.currentAccount.role, 'admin');

      // isAdminProvider reflects guest / user / admin accurately.
      final guestContainer = ProviderContainer();
      addTearDown(guestContainer.dispose);
      expect(guestContainer.read(isAdminProvider), isFalse);

      final adminContainer = ProviderContainer(
        overrides: [authRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(adminContainer.dispose);
      expect(adminContainer.read(isAdminProvider), isTrue);
    });

    test('falls back safely to user role when roleLookup fails offline', () async {
      final user = sb.User(
        id: 'u-offline',
        appMetadata: const {'role': 'admin'},
        userMetadata: const {},
        aud: 'authenticated',
        email: 'offline@flixora.test',
        createdAt: DateTime.utc(2026, 12, 20).toIso8601String(),
      );
      final fakeClient = _FakeGoTrueClient(
        initialSession: _FakeGoTrueClient.makeSession(user),
      );

      final repo = SupabaseAuthRepository(
        authClient: fakeClient,
        logger: StructuredAppLogger(verbose: false),
        roleLookup: (_) async => throw StateError('offline'),
      );
      addTearDown(repo.dispose);
      addTearDown(fakeClient.close);

      final account = await repo.refreshAccountRole();
      expect(account.isGuest, isFalse);
      expect(account.role, 'user');
    });

    testWidgets(
      'FlixoraApp navigates to Home and clears AccountPage from back stack after sign-in and sign-up, stays on error, and preserves session restoration',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeClient = _FakeGoTrueClient();
        final db = AppDatabase(NativeDatabase.memory());
        final repo = SupabaseAuthRepository(
          authClient: fakeClient,
          logger: StructuredAppLogger(verbose: false),
        );
        addTearDown(() async {
          await repo.dispose();
          await fakeClient.close();
          await db.close();
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              authRepositoryProvider.overrideWithValue(repo),
              tmdbMetadataRepositoryProvider.overrideWithValue(
                _TestEmptyMetadataRepo(MetadataProviderId.tmdb),
              ),
              anilistMetadataRepositoryProvider.overrideWithValue(
                _TestEmptyMetadataRepo(MetadataProviderId.anilist),
              ),
              providerCatalogSyncProvider.overrideWithValue(() async {}),
            ],
            child: const FlixoraApp(),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(DiscoveryPage), findsOneWidget);

        // Open User menu -> Sign In (pushes AccountPage)
        await tester.tap(find.byTooltip('Dashboard & Sign In (Guest)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sign In'));
        await tester.pumpAndSettle();
        expect(find.byType(AccountPage), findsOneWidget);

        // Auth failure stays on AccountPage
        fakeClient.nextError = const sb.AuthException('Invalid login credentials');
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Email'),
          'user@flixora.test',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Password'),
          'wrongpass',
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Sign In'));
        await tester.pumpAndSettle();
        expect(find.byType(AccountPage), findsOneWidget);
        expect(find.text('Invalid email or password.'), findsOneWidget);

        // Successful sign-in navigates to Home and clears AccountPage from back stack
        fakeClient.nextError = null;
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Password'),
          'password123',
        );
        await tester.ensureVisible(find.widgetWithText(FilledButton, 'Sign In'));
        await tester.tap(find.widgetWithText(FilledButton, 'Sign In'));
        await tester.pumpAndSettle();

        expect(find.byType(AccountPage), findsNothing);
        expect(find.byType(DiscoveryPage), findsOneWidget);
        expect(
          Navigator.of(tester.element(find.byType(DiscoveryPage))).canPop(),
          isFalse,
        );

        // Sign out returns to guest mode without breaking navigation
        await tester.tap(find.byTooltip('Dashboard & Sign Out (Signed In)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sign Out'));
        await tester.pumpAndSettle();
        expect(find.byTooltip('Dashboard & Sign In (Guest)'), findsOneWidget);

        // Registration flow navigates to Home when session is active
        await tester.tap(find.byTooltip('Dashboard & Sign In (Guest)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sign In'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Create account'));
        await tester.tap(find.text('Create account'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Email'),
          'new@flixora.test',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Password'),
          'password123',
        );
        await tester.ensureVisible(
          find.widgetWithText(FilledButton, 'Create Account'),
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Create Account'));
        await tester.pumpAndSettle();
        expect(find.byType(AccountPage), findsNothing);
        expect(find.byType(DiscoveryPage), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );

    testWidgets('FlixoraApp restores existing authenticated session on Home without redirect errors', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final user = _FakeGoTrueClient.makeUser(
        id: 'restored-1',
        email: 'restored@flixora.test',
      );
      final fakeClient = _FakeGoTrueClient(
        initialSession: _FakeGoTrueClient.makeSession(user),
      );
      final db = AppDatabase(NativeDatabase.memory());
      final repo = SupabaseAuthRepository(
        authClient: fakeClient,
        logger: StructuredAppLogger(verbose: false),
      );
      addTearDown(() async {
        await repo.dispose();
        await fakeClient.close();
        await db.close();
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            authRepositoryProvider.overrideWithValue(repo),
            tmdbMetadataRepositoryProvider.overrideWithValue(
              _TestEmptyMetadataRepo(MetadataProviderId.tmdb),
            ),
            anilistMetadataRepositoryProvider.overrideWithValue(
              _TestEmptyMetadataRepo(MetadataProviderId.anilist),
            ),
            providerCatalogSyncProvider.overrideWithValue(() async {}),
          ],
          child: const FlixoraApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(DiscoveryPage), findsOneWidget);
      expect(find.byType(AccountPage), findsNothing);
      expect(find.byTooltip('Dashboard & Sign Out (Signed In)'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  });
}

class _TestEmptyMetadataRepo implements MetadataRepository {
  _TestEmptyMetadataRepo(this.providerId);

  @override
  final MetadataProviderId providerId;

  @override
  Future<Result<MediaItem>> getDetails({
    required String externalId,
    required MediaType type,
    CancelToken? cancelToken,
  }) async =>
      const Success<MediaItem>(
        MediaItem(
          externalId: '1',
          provider: MetadataProviderId.tmdb,
          mediaType: MediaType.movie,
          title: 'Sample',
        ),
      );

  @override
  Future<Result<PagedMediaResult>> getPopular({
    required MediaType type,
    int page = 1,
    CancelToken? cancelToken,
  }) async =>
      const Success<PagedMediaResult>(
        PagedMediaResult(items: <MediaItem>[], page: 1, hasNextPage: false),
      );

  @override
  Future<Result<PagedMediaResult>> getTrending({
    MediaType? type,
    int page = 1,
    CancelToken? cancelToken,
  }) async =>
      const Success<PagedMediaResult>(
        PagedMediaResult(items: <MediaItem>[], page: 1, hasNextPage: false),
      );

  @override
  Future<Result<List<EpisodeSummary>>> getTvSeasonDetails({
    required String tvId,
    required int seasonNumber,
    CancelToken? cancelToken,
  }) async =>
      const Success<List<EpisodeSummary>>(<EpisodeSummary>[]);

  @override
  Future<Result<PagedMediaResult>> search({
    required String query,
    MediaType? type,
    int page = 1,
    CancelToken? cancelToken,
  }) async =>
      const Success<PagedMediaResult>(
        PagedMediaResult(items: <MediaItem>[], page: 1, hasNextPage: false),
      );
}
