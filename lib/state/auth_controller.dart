import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

import '../api/api_client.dart';
import '../api/auth_api.dart';
import '../api/checkout_api.dart';
import '../api/user_api.dart';
import '../core/config.dart';
import '../services/push_service.dart';
import '../services/token_storage.dart';

// ── Core service providers ──────────────────────────────────────────────────

final tokenStorageProvider = Provider<TokenStorage>((ref) => TokenStorage());

final apiClientProvider = Provider<ApiClient>((ref) {
  final client = ApiClient(ref.watch(tokenStorageProvider));
  client.onUnauthorized = () {
    // Drop to signed-out on any 401; the router redirect handles navigation.
    ref.read(authControllerProvider.notifier).handleUnauthorized();
  };
  return client;
});

final authApiProvider = Provider<AuthApi>((ref) => AuthApi());

final userApiProvider =
    Provider<UserApi>((ref) => UserApi(ref.watch(apiClientProvider)));

final checkoutApiProvider =
    Provider<CheckoutApi>((ref) => CheckoutApi(ref.watch(apiClientProvider)));

// ── Auth state ──────────────────────────────────────────────────────────────

enum AuthStatus { unknown, signedOut, signedIn }

class AuthState {
  const AuthState({required this.status, this.user});

  final AuthStatus status;
  final UserProfile? user;

  const AuthState.unknown() : this(status: AuthStatus.unknown);
  const AuthState.signedOut() : this(status: AuthStatus.signedOut);
  AuthState.signedIn(UserProfile user)
      : this(status: AuthStatus.signedIn, user: user);

  bool get isSignedIn => status == AuthStatus.signedIn;
}

final authControllerProvider =
    NotifierProvider<AuthController, AuthState>(AuthController.new);

class AuthController extends Notifier<AuthState> {
  @override
  AuthState build() {
    // Kick off the token bootstrap; state starts as unknown (splash/loading).
    _bootstrap();
    return const AuthState.unknown();
  }

  TokenStorage get _tokens => ref.read(tokenStorageProvider);
  AuthApi get _auth => ref.read(authApiProvider);
  UserApi get _user => ref.read(userApiProvider);

  Future<void> _bootstrap() async {
    // Run the real work concurrently with a minimum delay so the animated
    // splash gets to play before we navigate.
    final minSplash =
        Future<void>.delayed(const Duration(milliseconds: 3500));
    final token = await _tokens.read();
    if (token == null) {
      await minSplash;
      state = const AuthState.signedOut();
      return;
    }
    final res = await _user.getUser();
    await minSplash;
    if (res.isOk && res.data != null) {
      state = AuthState.signedIn(res.data!);
    } else {
      await _tokens.clear();
      state = const AuthState.signedOut();
    }
  }

  /// Loads the profile for the stored token; signs out if it's rejected.
  Future<void> _loadUser() async {
    final res = await _user.getUser();
    if (res.isOk && res.data != null) {
      state = AuthState.signedIn(res.data!);
      // Register this device for render-done push notifications.
      PushService.instance.registerToken(ref.read(apiClientProvider));
      _sendAttribution();
    } else {
      await _tokens.clear();
      state = const AuthState.signedOut();
    }
  }

  Future<void> refreshUser() => _loadUser();

  static bool _attributionSent = false;

  /// Tells the web which platform a NEW account signed up on (web `/api/attribution`;
  /// it only records accounts created in the last 48 h, once, so later launches and
  /// existing accounts change nothing). Once per app run, fire-and-forget.
  void _sendAttribution() {
    if (_attributionSent) return;
    _attributionSent = true;
    try {
      unawaited(
        ref
            .read(apiClientProvider)
            .post<dynamic>(
              '/api/attribution',
              body: {'client': Platform.isIOS ? 'ios' : 'android', 'source': 'app'},
            )
            .then((_) {}, onError: (_) {}),
      );
    } catch (_) {
      /* never blocks sign-in */
    }
  }

  Future<void> signInEmail(String email, String password) async {
    final token = await _auth.signInEmail(email.trim(), password);
    await _tokens.write(token);
    await _loadUser();
  }

  Future<void> resendVerification(String email) =>
      _auth.resendVerification(email.trim());

  Future<void> signUpEmail(String name, String email, String password) async {
    final token = await _auth.signUpEmail(name.trim(), email.trim(), password);
    await _tokens.write(token);
    await _loadUser();
  }

  /// Google sign-in via the system browser (ASWebAuthenticationSession on iOS,
  /// Chrome Custom Tabs on Android). Google blocks OAuth inside embedded
  /// WebViews, so this must NOT use a WebView. Captures the `imagia://` redirect
  /// and its `?token=`.
  Future<void> signInWithGoogle() async {
    // Android: the phone's own Google account picker — no browser, so nothing can get
    // lost handing the login back to the app (Samsung Internet kept doing that:
    // 2026-12-05, users stuck signing in 5+ times). If native sign-in isn't available
    // (no Google Play services, not set up in Google Cloud yet, …) it falls back to the
    // browser flow below, exactly as before. Cancelling the picker just stops.
    if (Platform.isAndroid) {
      final native = await _tryNativeGoogle();
      if (native == _NativeGoogle.done || native == _NativeGoogle.cancelled) return;
    }
    await _signInWithGoogleBrowser();
  }

  static Future<void>? _googleInit;

  /// Native Android Google sign-in. [_NativeGoogle.unavailable] → use the browser.
  Future<_NativeGoogle> _tryNativeGoogle() async {
    final String idToken;
    try {
      final serverClientId = await _auth.googleServerClientId();
      if (serverClientId == null) return _NativeGoogle.unavailable;
      _googleInit ??= GoogleSignIn.instance.initialize(serverClientId: serverClientId);
      await _googleInit;
      if (!GoogleSignIn.instance.supportsAuthenticate()) return _NativeGoogle.unavailable;
      final account = await GoogleSignIn.instance.authenticate(scopeHint: const ['email']);
      final token = account.authentication.idToken;
      if (token == null || token.isEmpty) return _NativeGoogle.unavailable;
      idToken = token;
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) return _NativeGoogle.cancelled;
      debugPrint('[auth] native Google sign-in unavailable (${e.code}): ${e.description}');
      _googleInit = null; // try a fresh initialize next time
      return _NativeGoogle.unavailable;
    } catch (e) {
      debugPrint('[auth] native Google sign-in unavailable: $e');
      _googleInit = null;
      return _NativeGoogle.unavailable;
    }
    // Got Google's token: from here a failure is a real error (shown to the user),
    // not a reason to open the browser.
    final token = await _auth.signInGoogleNative(idToken);
    await _tokens.write(token);
    await _loadUser();
    return _NativeGoogle.done;
  }

  /// The browser flow (iOS always; Android when native sign-in isn't available).
  Future<void> _signInWithGoogleBrowser() async {
    final startUrl = _auth.googleStartUrl();
    final result = await FlutterWebAuth2.authenticate(
      url: startUrl,
      callbackUrlScheme: AppConfig.deepLinkScheme,
    );
    final token = _auth.tokenFromRedirect(Uri.parse(result));
    if (token == null || token.isEmpty) {
      throw const AuthException('No token received from Google sign-in.');
    }
    await _tokens.write(token);
    await _loadUser();
  }

  /// Native Sign in with Apple (iOS). Gets an Apple identity token on-device,
  /// has the server verify it, then stores the returned session token. The
  /// nonce is hashed (sha256) before being sent to Apple and re-checked server
  /// side against the token's `nonce` claim.
  Future<void> signInWithApple() async {
    final rawNonce = _generateNonce();
    final hashedNonce =
        sha256.convert(utf8.encode(rawNonce)).toString();

    final credential = await SignInWithApple.getAppleIDCredential(
      scopes: const [
        AppleIDAuthorizationScopes.email,
        AppleIDAuthorizationScopes.fullName,
      ],
      nonce: hashedNonce,
    );

    final identityToken = credential.identityToken;
    if (identityToken == null || identityToken.isEmpty) {
      throw const AuthException('No Apple identity token received.');
    }
    // Name is only provided on the first authorization.
    final fullName = [credential.givenName, credential.familyName]
        .whereType<String>()
        .where((s) => s.isNotEmpty)
        .join(' ');

    final token = await _auth.signInApple(
      identityToken: identityToken,
      rawNonce: rawNonce,
      fullName: fullName.isEmpty ? null : fullName,
    );
    await _tokens.write(token);
    await _loadUser();
  }

  String _generateNonce([int length = 32]) {
    const chars =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._';
    final rand = Random.secure();
    return List.generate(length, (_) => chars[rand.nextInt(chars.length)])
        .join();
  }

  Future<void> signOut() async {
    // Android native Google sign-in: forget the chosen account, so the next sign-in
    // shows the account picker again (best effort; never blocks signing out).
    if (Platform.isAndroid && _googleInit != null) {
      try {
        await GoogleSignIn.instance.signOut();
      } catch (_) {}
    }
    final token = await _tokens.read();
    if (token != null) {
      // Best-effort server-side revoke; ignore failures.
      try {
        await ref.read(apiClientProvider).post<dynamic>('/api/auth/sign-out');
      } catch (_) {}
    }
    await _tokens.clear();
    state = const AuthState.signedOut();
  }

  /// Permanently deletes the account + all its data, then signs out locally.
  /// Throws [AuthException] if the server delete fails (so the UI can surface it
  /// and NOT pretend the account was removed).
  Future<void> deleteAccount() async {
    final res = await _user.deleteAccount();
    if (!res.isOk) {
      throw AuthException(res.error ?? 'Could not delete account.');
    }
    await _tokens.clear();
    state = const AuthState.signedOut();
  }

  void handleUnauthorized() {
    _tokens.clear();
    state = const AuthState.signedOut();
  }
}

/// How the native Android Google sign-in ended.
enum _NativeGoogle { done, cancelled, unavailable }
