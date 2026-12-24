import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// The signed-in user as far as the backend calls need it.
///
/// Abstracted so widget tests (where Supabase is not initialised) and unit
/// tests can supply a fixed token.
abstract interface class AuthSession {
  /// Current Supabase access token, or null when signed out.
  String? get accessToken;

  /// Supabase user id, or null when signed out.
  String? get userId;

  String? get email;
}

/// Reads the Supabase session. Returns nulls when Supabase is not
/// initialised (widget tests) instead of throwing.
class SupabaseAuthSession implements AuthSession {
  const SupabaseAuthSession();

  static Session? _session() {
    try {
      return Supabase.instance.client.auth.currentSession;
    } catch (_) {
      return null;
    }
  }

  @override
  String? get accessToken => _session()?.accessToken;

  @override
  String? get userId => _session()?.user.id;

  @override
  String? get email => _session()?.user.email;
}

/// Fixed values, for tests.
class StaticAuthSession implements AuthSession {
  const StaticAuthSession({this.accessToken, this.userId, this.email});

  @override
  final String? accessToken;
  @override
  final String? userId;
  @override
  final String? email;
}

final authSessionProvider = Provider<AuthSession>(
  (ref) => const SupabaseAuthSession(),
);

/// Id of the signed-in user; null when signed out. Follows Supabase auth
/// events so per-user data (favorites, history) reloads on sign-in and is
/// cleared on sign-out.
class AuthUserNotifier extends Notifier<String?> {
  @override
  String? build() {
    try {
      final sub = Supabase.instance.client.auth.onAuthStateChange.listen(
        (event) => state = event.session?.user.id,
        onError: (Object _) {},
      );
      ref.onDispose(sub.cancel);
    } catch (_) {
      // Supabase not initialised (tests): stay with the static session.
    }
    return ref.watch(authSessionProvider).userId;
  }
}

final authUserIdProvider = NotifierProvider<AuthUserNotifier, String?>(
  AuthUserNotifier.new,
);
