import 'dart:async';
import 'package:chatbotui/design/design.dart';
import 'package:chatbotui/services/supabase_services.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final supabase = Supabase.instance.client;
  final SupabaseService _supabaseService = SupabaseService();
  
  bool _isLoading = false;
  bool _isLogin = true; // Toggle between Login and Register

  late StreamSubscription<AuthState> _authStateSubscription;

  // Text Controllers
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _usernameController = TextEditingController();

  // UI only: whether the password field hides its text.
  bool _obscurePassword = true;

  @override
  void initState() {
    super.initState();

    // Listen for sign-in events (especially from deep links like Google OAuth)
    // and close the LoginScreen so AuthGate can take over.
    _authStateSubscription = supabase.auth.onAuthStateChange.listen((data) {
      if (data.event == AuthChangeEvent.signedIn) {
        if (mounted && Navigator.canPop(context)) {
          Navigator.of(context).popUntil((route) => route.isFirst);
        }
      }
    });
  }

  @override
  void dispose() {
    _authStateSubscription.cancel();
    _emailController.dispose();
    _passwordController.dispose();
    _usernameController.dispose();
    super.dispose();
  }

  void _showError(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _submitAuth() async {
    final email = _emailController.text.trim();
    final password = _passwordController.text.trim();
    final username = _usernameController.text.trim();

    if (email.isEmpty || password.isEmpty) {
      _showError('Please fill in all fields');
      return;
    }

    if (!_isLogin && username.isEmpty) {
      _showError('Please enter a username');
      return;
    }

    setState(() => _isLoading = true);

    try {
      if (_isLogin) {
        await _supabaseService.signIn(email, password);
        // On success the auth listener above closes this screen.
      } else {
        final signedIn =
            await _supabaseService.signUp(email, password, username);
        if (!signedIn && mounted) {
          setState(() => _isLogin = true);
          _showMessage(
            'Account created. We sent a confirmation link to $email. '
            'Open it, then sign in here.',
            duration: const Duration(seconds: 8),
          );
        }
      }
    } on AuthException catch (e) {
      if (_isEmailNotConfirmed(e)) {
        _showMessage(
          'Your email is not confirmed yet. Open the link we sent to '
          '$email, then sign in.',
          duration: const Duration(seconds: 10),
          action: SnackBarAction(
            label: 'Resend',
            onPressed: () => _resendConfirmation(email),
          ),
        );
      } else {
        _showError(e.message);
      }
    } catch (e) {
      _showError('An unexpected error occurred: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  bool _isEmailNotConfirmed(AuthException e) =>
      e.code == 'email_not_confirmed' ||
      e.message.toLowerCase().contains('email not confirmed');

  Future<void> _resendConfirmation(String email) async {
    try {
      await _supabaseService.resendConfirmation(email);
      _showMessage('Confirmation email sent again to $email.');
    } on AuthException catch (e) {
      _showError(e.message);
    } catch (e) {
      _showError('Could not resend the email: $e');
    }
  }

  void _showMessage(
    String message, {
    Duration duration = const Duration(seconds: 4),
    SnackBarAction? action,
  }) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: duration, action: action),
    );
  }

  Future<void> _signInWithGoogle() async {
    setState(() => _isLoading = true);
    try {
      await _supabaseService.signInWithGoogle();
    } on AuthException catch (e) {
      _showError(e.message);
    } catch (e) {
      _showError('Google sign-in failed: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    final canPop = Navigator.canPop(context);

    final form = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(
            _isLogin ? 'Welcome back' : 'Create your account',
            style: Responsive.isMobile(context)
                ? text.headlineMedium
                : text.headlineLarge,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          _isLogin
              ? 'Sign in to access your dashboard'
              : 'Sign up to start finding services instantly',
          style: text.bodyLarge!.copyWith(color: c.textSecondary),
        ),
        const SizedBox(height: AppSpacing.lg),

        SegmentedTabs<bool>(
          segments: const [(true, 'Sign In'), (false, 'Sign Up')],
          selected: _isLogin,
          onChanged: (isLogin) => setState(() => _isLogin = isLogin),
        ),
        const SizedBox(height: AppSpacing.lg),

        if (!_isLogin) ...[
          TextField(
            controller: _usernameController,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.username],
            decoration: const InputDecoration(
              labelText: 'Username',
              prefixIcon: Icon(Icons.person_outline),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
        ],

        TextField(
          controller: _emailController,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.next,
          autofillHints: const [AutofillHints.email],
          decoration: const InputDecoration(
            labelText: 'Email',
            prefixIcon: Icon(Icons.email_outlined),
          ),
        ),
        const SizedBox(height: AppSpacing.md),

        TextField(
          controller: _passwordController,
          obscureText: _obscurePassword,
          textInputAction: TextInputAction.done,
          autofillHints: [
            _isLogin ? AutofillHints.password : AutofillHints.newPassword,
          ],
          onSubmitted: (_) {
            if (!_isLoading) _submitAuth();
          },
          decoration: InputDecoration(
            labelText: 'Password',
            prefixIcon: const Icon(Icons.lock_outline),
            suffixIcon: IconButton(
              tooltip: _obscurePassword ? 'Show password' : 'Hide password',
              icon: Icon(
                _obscurePassword
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
              ),
              onPressed: () =>
                  setState(() => _obscurePassword = !_obscurePassword),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.lg),

        // Main auth button (email/password).
        PillButton(
          key: const ValueKey('auth-submit'),
          label: _isLoading
              ? 'Please wait…'
              : (_isLogin ? 'Sign In' : 'Create Account'),
          trailingIcon: _isLoading ? null : Icons.arrow_forward_rounded,
          expand: true,
          onPressed: _isLoading ? null : _submitAuth,
        ),
        if (_isLoading) ...[
          const SizedBox(height: AppSpacing.sm),
          const LinearProgressIndicator(),
        ],
        const SizedBox(height: AppSpacing.lg),

        Row(
          children: [
            const Expanded(child: Divider()),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
              child: Text(
                'or',
                style: text.labelMedium!.copyWith(color: c.textMuted),
              ),
            ),
            const Expanded(child: Divider()),
          ],
        ),
        const SizedBox(height: AppSpacing.lg),

        // Google sign-in button.
        OutlinedButton(
          onPressed: _isLoading ? null : _signInWithGoogle,
          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 56)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.network(
                'https://upload.wikimedia.org/wikipedia/commons/thumb/c/c1/Google_%22G%22_logo.svg/120px-Google_%22G%22_logo.svg.png',
                height: 22,
                width: 22,
                errorBuilder: (context, error, stackTrace) => const Icon(
                  Icons.g_mobiledata,
                  color: Color(0xFF4285F4),
                  size: 30,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              const Flexible(
                child: Text(
                  'Continue with Google',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.lg),

        Text(
          'By continuing, you agree to our Terms & Privacy Policy',
          textAlign: TextAlign.center,
          style: text.bodySmall!.copyWith(color: c.textMuted),
        ),
      ],
    );

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            ContentWidth(
              maxWidth: 1200,
              child: SizedBox(
                height: 64,
                child: Row(
                  children: [
                    if (canPop) ...[
                      IconTileButton(
                        icon: Icons.arrow_back_rounded,
                        tooltip: 'Back',
                        onPressed: () => Navigator.maybePop(context),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                    ],
                    const Flexible(child: BrandMark()),
                  ],
                ),
              ),
            ),
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  padding: EdgeInsets.symmetric(
                    vertical: Responsive.value(
                      context,
                      mobile: AppSpacing.md,
                      tablet: AppSpacing.xl,
                    ),
                  ),
                  child: ContentWidth(
                    maxWidth: 480,
                    child: AutofillGroup(
                      child: AppCard(
                        elevated: true,
                        padding: EdgeInsets.all(
                          Responsive.value(
                            context,
                            mobile: AppSpacing.lg - AppSpacing.xxs,
                            tablet: AppSpacing.xl,
                          ),
                        ),
                        child: form,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
