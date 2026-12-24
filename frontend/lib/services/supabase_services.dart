import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'api_service.dart';

/// Supabase project used by the app. The publishable key is meant to ship in
/// the client; access is enforced by RLS and grants on the database side.
const String kSupabaseUrl = 'https://mdsornphmudncsblmloh.supabase.co';
const String kSupabaseAnonKey =
    'sb_publishable_H6bPQrmasGSiqMtWYYSMgg_P8P4sb7r';

/// Where Supabase sends the user back after a Google sign-in.
///
/// Web: the address the app is served from (for example
/// http://localhost:5000). Mobile: the deep link registered in
/// AndroidManifest.xml. Every value must also be listed under
/// Authentication > URL Configuration > Redirect URLs in Supabase, otherwise
/// Supabase falls back to the Site URL.
String authRedirectUrl() {
  if (kIsWeb) return Uri.base.origin;
  return 'com.servis.ai://login-callback';
}

class SupabaseService {
  SupabaseService({ApiService? api}) : _api = api ?? ApiService();

  final supabase = Supabase.instance.client;
  final ApiService _api;

  /// Username typed at sign-up, keyed by lower-case email. [AuthGate] reads
  /// it when the new user has no `profiles` row yet, so the user is not
  /// asked for a username twice. Kept in memory only.
  static final Map<String, String> _pendingUsernames = {};

  /// Returns and forgets the username typed at sign-up for [email].
  static String? takePendingUsername(String? email) {
    if (email == null) return null;
    return _pendingUsernames.remove(email.trim().toLowerCase());
  }

  /// Creates the account through `POST /api/auth/signup` (confirmed right
  /// away, no email is sent), then signs in with the same password.
  ///
  /// Throws [ApiException] when the account could not be created and
  /// [SignInAfterSignUpException] when it was created but the sign-in that
  /// follows failed.
  Future<void> signUp(String email, String password, String username) async {
    await _api.signUp(email: email, password: password, username: username);
    final name = username.trim();
    if (name.isNotEmpty) {
      _pendingUsernames[email.trim().toLowerCase()] = name;
    }
    try {
      await signIn(email, password);
    } catch (e) {
      throw SignInAfterSignUpException(e);
    }
  }

  Future<void> signIn(String email, String password) async {
    await supabase.auth.signInWithPassword(email: email, password: password);
  }

  Future<void> signInWithGoogle() async {
    if (!await _isGoogleEnabled()) {
      throw const AuthException(
        'Google sign-in is turned off for this Supabase project. Enable it '
        'under Authentication > Sign In / Providers > Google.',
        code: 'google_provider_disabled',
      );
    }
    await supabase.auth.signInWithOAuth(
      OAuthProvider.google,
      redirectTo: authRedirectUrl(),
      // Web: same tab, the app reloads and Supabase picks up the session.
      // Mobile: external browser, then the deep link brings the user back.
      authScreenLaunchMode: kIsWeb
          ? LaunchMode.platformDefault
          : LaunchMode.externalApplication,
    );
  }

  /// Asks Supabase whether the Google provider is on. Without this check a
  /// disabled provider sends the browser to a raw JSON error page. If the
  /// check itself fails (offline, timeout), the sign-in is attempted anyway.
  Future<bool> _isGoogleEnabled() async {
    try {
      final res = await http
          .get(
            Uri.parse('$kSupabaseUrl/auth/v1/settings'),
            headers: {'apikey': kSupabaseAnonKey},
          )
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return true;
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      final external = body['external'] as Map<String, dynamic>?;
      return external?['google'] != false;
    } catch (_) {
      return true;
    }
  }
}

/// The account was created but the automatic sign-in after it failed.
class SignInAfterSignUpException implements Exception {
  const SignInAfterSignUpException(this.cause);

  final Object cause;

  @override
  String toString() => 'SignInAfterSignUpException: $cause';
}

/// Plain message for a failed `signInWithPassword`.
///
/// Supabase answers a wrong password and an unknown email with the same
/// `invalid_credentials` error (it does not reveal which accounts exist),
/// so one message covers both.
String signInErrorMessage(Object error) {
  if (error is AuthRetryableFetchException) {
    return 'Could not reach the sign-in service. Check your internet '
        'connection and try again.';
  }
  if (error is AuthException) {
    final code = error.code;
    final status = error.statusCode;
    final msg = error.message.toLowerCase();
    if (code == 'invalid_credentials' ||
        msg.contains('invalid login credentials')) {
      return 'Wrong email or password. Check both and try again. No account '
          'yet? Choose Sign Up.';
    }
    if (code == 'email_not_confirmed' || msg.contains('email not confirmed')) {
      return 'This account was created before email confirmation was turned '
          'off and was never confirmed. Sign up again with another email.';
    }
    if (code == 'user_banned') {
      return 'This account has been disabled.';
    }
    if (status == '429' ||
        code == 'over_request_rate_limit' ||
        code == 'over_email_send_rate_limit') {
      return 'Too many attempts. Wait a minute and try again.';
    }
    return error.message;
  }
  return 'Sign-in failed. Please try again.';
}
