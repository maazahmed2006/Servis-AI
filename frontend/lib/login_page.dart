import 'dart:async';
import 'package:chatbotui/design/design.dart';
import 'package:chatbotui/services/api_service.dart';
import 'package:chatbotui/services/password_tools.dart';
import 'package:chatbotui/services/supabase_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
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

  /// The last password from "Suggest strong password", while the field
  /// still holds it. Shows the copy row.
  String? _suggested;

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
    _passwordController.addListener(_onPasswordChanged);
  }

  @override
  void dispose() {
    _authStateSubscription.cancel();
    _passwordController.removeListener(_onPasswordChanged);
    _emailController.dispose();
    _passwordController.dispose();
    _usernameController.dispose();
    super.dispose();
  }

  void _onPasswordChanged() {
    if (!mounted) return;
    setState(() {
      if (_suggested != null && _passwordController.text != _suggested) {
        _suggested = null;
      }
    });
  }

  PasswordCheck get _passwordCheck =>
      PasswordCheck(_passwordController.text.trim());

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

  void _switchMode(bool isLogin) {
    setState(() {
      _isLogin = isLogin;
      _suggested = null;
    });
  }

  Future<void> _submitAuth() async {
    final email = _emailController.text.trim();
    final password = _passwordController.text.trim();
    final username = _usernameController.text.trim();

    if (email.isEmpty || password.isEmpty) {
      _showMessage('Please fill in all fields');
      return;
    }
    if (!isAcceptableEmail(email)) {
      _showMessage('Enter an email address with an @, e.g. name@example.com.');
      return;
    }
    if (!_isLogin && username.isEmpty) {
      _showMessage('Please enter a username');
      return;
    }
    if (!_isLogin && !PasswordCheck(password).allPassed) {
      _showMessage('The password does not meet every rule in the list yet.');
      return;
    }

    setState(() => _isLoading = true);
    try {
      if (_isLogin) {
        await _supabaseService.signIn(email, password);
      } else {
        await _supabaseService.signUp(email, password, username);
      }
      // On success the auth listener above closes this screen.
    } on ApiException catch (e) {
      _showSignUpError(e);
    } on SignInAfterSignUpException catch (e) {
      if (mounted) _switchMode(true);
      _showMessage(
        'Your account was created, but signing in failed: '
        '${signInErrorMessage(e.cause)} Sign in with your email and password.',
        duration: const Duration(seconds: 8),
      );
    } catch (e) {
      _showMessage(signInErrorMessage(e), duration: const Duration(seconds: 6));
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _showSignUpError(ApiException e) {
    if (e.isOffline) {
      _showMessage(
        'Could not reach the Servis AI server. Check your internet '
        'connection and try again.',
        duration: const Duration(seconds: 6),
      );
      return;
    }
    if (e.kind == ApiErrorKind.emailExists) {
      _showMessage(
        e.message,
        duration: const Duration(seconds: 8),
        action: SnackBarAction(
          label: 'Sign in',
          onPressed: () => _switchMode(true),
        ),
      );
      return;
    }
    _showMessage(e.message, duration: const Duration(seconds: 6));
  }

  void _suggestPassword() {
    final password = generateStrongPassword();
    setState(() {
      _suggested = password;
      _obscurePassword = false;
    });
    _passwordController.text = password;
  }

  Future<void> _copySuggested() async {
    final value = _suggested;
    if (value == null) return;
    await Clipboard.setData(ClipboardData(text: value));
    _showMessage('Password copied. Keep it somewhere safe.');
  }

  Future<void> _signInWithGoogle() async {
    setState(() => _isLoading = true);
    try {
      await _supabaseService.signInWithGoogle();
    } on AuthException catch (e) {
      _showMessage(e.message);
    } catch (e) {
      _showMessage('Google sign-in failed: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    final canPop = Navigator.canPop(context);
    final check = _passwordCheck;
    final canSubmit = !_isLoading && (_isLogin || check.allPassed);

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
              ? 'Sign in to search for and save providers'
              : 'Create an account to search for and save providers',
          style: text.bodyLarge!.copyWith(color: c.textSecondary),
        ),
        const SizedBox(height: AppSpacing.lg),

        SegmentedTabs<bool>(
          segments: const [(true, 'Sign In'), (false, 'Sign Up')],
          selected: _isLogin,
          onChanged: _switchMode,
        ),
        const SizedBox(height: AppSpacing.lg),

        if (!_isLogin) ...[
          TextField(
            controller: _usernameController,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.username],
            decoration: const InputDecoration(
              labelText: 'Username',
              prefixIcon: Icon(PhosphorIconsRegular.user),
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
            prefixIcon: Icon(PhosphorIconsRegular.envelope),
          ),
        ),
        const SizedBox(height: AppSpacing.md),

        TextField(
          key: const ValueKey('password-field'),
          controller: _passwordController,
          obscureText: _obscurePassword,
          textInputAction: TextInputAction.done,
          autofillHints: [
            _isLogin ? AutofillHints.password : AutofillHints.newPassword,
          ],
          onSubmitted: (_) {
            if (canSubmit) _submitAuth();
          },
          decoration: InputDecoration(
            labelText: 'Password',
            prefixIcon: const Icon(PhosphorIconsRegular.lock),
            suffixIcon: IconButton(
              tooltip: _obscurePassword ? 'Show password' : 'Hide password',
              icon: Icon(
                _obscurePassword
                    ? PhosphorIconsRegular.eye
                    : PhosphorIconsRegular.eyeSlash,
              ),
              onPressed: () =>
                  setState(() => _obscurePassword = !_obscurePassword),
            ),
          ),
        ),

        if (!_isLogin) ...[
          const SizedBox(height: AppSpacing.sm),
          _PasswordStrength(check: check),
          const SizedBox(height: AppSpacing.xs),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xxs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TextButton.icon(
                key: const ValueKey('suggest-password'),
                onPressed: _isLoading ? null : _suggestPassword,
                icon: const Icon(PhosphorIconsRegular.key, size: 18),
                label: const Text('Suggest strong password'),
              ),
              if (_suggested != null)
                TextButton.icon(
                  key: const ValueKey('copy-password'),
                  onPressed: _copySuggested,
                  icon: const Icon(PhosphorIconsRegular.copy, size: 18),
                  label: const Text('Copy'),
                ),
            ],
          ),
        ],
        const SizedBox(height: AppSpacing.lg),

        // Main auth button (email/password).
        PillButton(
          key: const ValueKey('auth-submit'),
          label: _isLoading
              ? 'Please wait…'
              : (_isLogin ? 'Sign In' : 'Create Account'),
          trailingIcon: _isLoading ? null : PhosphorIconsRegular.arrowRight,
          expand: true,
          onPressed: canSubmit ? _submitAuth : null,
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
                  PhosphorIconsRegular.googleLogo,
                  color: Color(0xFF4285F4),
                  size: 24,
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
                        icon: PhosphorIconsRegular.arrowLeft,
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

/// Live strength meter plus the rule checklist for the sign-up password.
class _PasswordStrength extends StatelessWidget {
  const _PasswordStrength({required this.check});

  final PasswordCheck check;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    final strength = check.strength;
    final color = switch (strength) {
      PasswordStrength.empty || PasswordStrength.weak => c.error,
      PasswordStrength.fair => c.warning,
      PasswordStrength.good || PasswordStrength.strong => c.success,
    };
    return Column(
      key: const ValueKey('password-strength'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: AppRadii.pillAll,
                child: LinearProgressIndicator(
                  value: check.meter,
                  minHeight: 6,
                  color: color,
                  backgroundColor: c.border,
                  semanticsLabel: 'Password strength',
                  semanticsValue: strength.label,
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            SizedBox(
              width: 56,
              child: Text(
                strength.label,
                key: const ValueKey('password-strength-label'),
                textAlign: TextAlign.end,
                style: text.labelMedium!.copyWith(color: color),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xs),
        for (final rule in PasswordRule.values)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xxs),
            child: Row(
              key: ValueKey('rule-${rule.name}'),
              children: [
                Icon(
                  check.passed.contains(rule)
                      ? PhosphorIconsFill.checkCircle
                      : PhosphorIconsRegular.circle,
                  size: 16,
                  color: check.passed.contains(rule) ? c.success : c.textMuted,
                  semanticLabel: check.passed.contains(rule)
                      ? 'Met'
                      : 'Not met',
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Text(
                    rule.label,
                    style: text.bodySmall!.copyWith(
                      color: check.passed.contains(rule)
                          ? c.textPrimary
                          : c.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
