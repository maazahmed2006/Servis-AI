import 'dart:async';

import 'package:chatbotui/screens/main_shell.dart';
import 'package:chatbotui/services/supabase_services.dart';
import 'package:chatbotui/username_screen.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'homepage.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// Root of the app. Shows the landing page when signed out, and the username
/// setup or the main tabs ([MainShell]) when signed in.
///
/// It starts from the session Supabase already restored and then follows
/// auth events, so a sign-in from the login page, an OAuth redirect or a
/// sign-out always lands on the right screen.
class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  final SupabaseClient _client = Supabase.instance.client;
  late final StreamSubscription<AuthState> _authSub;

  Session? _session;
  Future<String?>? _usernameFuture;

  @override
  void initState() {
    super.initState();
    _session = _client.auth.currentSession;
    _usernameFuture = _session == null ? null : _loadUsername(_session!.user);

    _authSub = _client.auth.onAuthStateChange.listen(
      (state) {
        if (!mounted) return;
        final next = state.session;
        final userChanged = next?.user.id != _session?.user.id;
        setState(() {
          _session = next;
          if (userChanged) {
            _usernameFuture = next == null ? null : _loadUsername(next.user);
          }
        });
      },
      onError: (Object error) {
        // For example a failed OAuth redirect or an expired refresh token.
        if (!mounted) return;
        final message = error is AuthException ? error.message : '$error';
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(SnackBar(content: Text('Sign-in failed: $message')));
      },
    );
  }

  @override
  void dispose() {
    _authSub.cancel();
    super.dispose();
  }

  /// Reads the username from `profiles`. If there is no row yet but the user
  /// chose a username at email sign-up (user metadata, or the name typed on
  /// the sign-up form), saves that one so they are not asked twice. Returns
  /// null when the user still has to pick a username.
  Future<String?> _loadUsername(User user) async {
    final row = await _client
        .from('profiles')
        .select('username')
        .eq('id', user.id)
        .maybeSingle();

    final saved = (row?['username'] as String?)?.trim();
    if (saved != null && saved.isNotEmpty) return saved;

    final meta = (user.userMetadata?['username'] as String?)?.trim();
    final fromSignUp = (meta != null && meta.isNotEmpty)
        ? meta
        : SupabaseService.takePendingUsername(user.email);
    if (fromSignUp != null && fromSignUp.isNotEmpty) {
      await _client.from('profiles').upsert({
        'id': user.id,
        'username': fromSignUp,
      });
      return fromSignUp;
    }
    return null;
  }

  void _retry() {
    final session = _session;
    if (session == null) return;
    setState(() {
      _usernameFuture = _loadUsername(session.user);
    });
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    if (session == null) return const HomePage();

    return FutureBuilder<String?>(
      future: _usernameFuture,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        if (snap.hasError) {
          return _ProfileError(
            error: snap.error!,
            onRetry: _retry,
            onSignOut: () => _client.auth.signOut(),
          );
        }
        final username = snap.data;
        if (username == null) {
          return UsernameScreen(
            onSaved: (name) => setState(() {
              _usernameFuture = Future.value(name);
            }),
          );
        }
        return MainShell(
          key: ValueKey(session.user.id),
          username: username,
          onUsernameChanged: (name) => setState(() {
            _usernameFuture = Future.value(name);
          }),
        );
      },
    );
  }
}

/// Shown when the signed-in user's profile cannot be read or created,
/// instead of silently dropping them on another screen.
class _ProfileError extends StatelessWidget {
  const _ProfileError({
    required this.error,
    required this.onRetry,
    required this.onSignOut,
  });

  final Object error;
  final VoidCallback onRetry;
  final VoidCallback onSignOut;

  String get _message {
    final e = error;
    if (e is PostgrestException) {
      if (e.code == '42501') {
        return 'You are signed in, but the database refused access to your '
            'profile (permission denied on the "profiles" table). The '
            'table needs GRANTs for the "authenticated" role; see '
            'backend/db/schema.sql.';
      }
      return 'Could not load your profile: ${e.message}';
    }
    return 'Could not load your profile: $e';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Icon(
                    PhosphorIconsRegular.warningCircle,
                    size: 40,
                    color: Theme.of(context).colorScheme.error,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    _message,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                  const SizedBox(height: 24),
                  ElevatedButton(
                    onPressed: onRetry,
                    child: const Text('Try again'),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: onSignOut,
                    child: const Text('Sign out'),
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
