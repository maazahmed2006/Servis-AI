import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

/// Supabase project used by the app. The publishable key is meant to ship in
/// the client; access is enforced by RLS and grants on the database side.
const String kSupabaseUrl = 'https://mdsornphmudncsblmloh.supabase.co';
const String kSupabaseAnonKey =
    'sb_publishable_H6bPQrmasGSiqMtWYYSMgg_P8P4sb7r';

/// Where Supabase sends the user back after an email confirmation link or a
/// Google sign-in.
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
  final supabase = Supabase.instance.client;

  /// Returns true when the user is signed in straight away (email
  /// confirmation turned off), false when they must confirm by email first.
  Future<bool> signUp(String email, String password, String username) async {
    final res = await supabase.auth.signUp(
      email: email,
      password: password,
      data: {'username': username},
      emailRedirectTo: authRedirectUrl(),
    );
    final identities = res.user?.identities;
    if (res.user != null && identities != null && identities.isEmpty) {
      // Supabase returns a user with no identities when the email is
      // already registered, instead of an error.
      throw const AuthException(
        'An account with this email already exists. Sign in instead.',
      );
    }
    return res.session != null;
  }

  Future<void> signIn(String email, String password) async {
    await supabase.auth.signInWithPassword(email: email, password: password);
  }

  Future<void> resendConfirmation(String email) async {
    await supabase.auth.resend(
      type: OtpType.signup,
      email: email,
      emailRedirectTo: authRedirectUrl(),
    );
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
