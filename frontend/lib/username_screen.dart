import 'package:chatbotui/design/design.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

class UsernameScreen extends StatefulWidget {
  const UsernameScreen({
    super.key,
    required this.onSaved,
    this.initialUsername,
  });

  /// Called after the username is stored. AuthGate then shows the request
  /// screen, so sign-out keeps working from there.
  final ValueChanged<String> onSaved;

  /// Set when changing an existing username from the Profile tab: the
  /// field is prefilled and a back button is shown.
  final String? initialUsername;

  bool get isEditing => initialUsername != null;

  @override
  State<UsernameScreen> createState() => _UsernameScreenState();
}

class _UsernameScreenState extends State<UsernameScreen> {
  late final _usernameController = TextEditingController(
    text: widget.initialUsername,
  );
  final _supabase = Supabase.instance.client;
  bool _isLoading = false;

  Future<void> _saveUsername() async {
    final username = _usernameController.text.trim();
    if (username.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Please enter a username')));
      return;
    }

    setState(() => _isLoading = true);
    try {
      final user = _supabase.auth.currentUser!;
      await _supabase.from('profiles').upsert({
        'id': user.id,
        'username': username,
      });
      if (mounted) widget.onSaved(username);
    } on PostgrestException catch (e) {
      if (!mounted) return;
      final msg = e.code == '42501'
          ? 'Permission denied on the "profiles" table. Run the GRANT '
                'statements in backend/db/schema.sql.'
          : 'Could not save username: ${e.message}';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not save username: $e')));
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  void dispose() {
    _usernameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;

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
                    if (widget.isEditing) ...[
                      IconTileButton(
                        icon: PhosphorIconsRegular.arrowLeft,
                        tooltip: 'Back',
                        onPressed: () => Navigator.of(context).maybePop(),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                    ],
                    const BrandMark(),
                  ],
                ),
              ),
            ),
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
                  child: ContentWidth(
                    maxWidth: 480,
                    child: AppCard(
                      elevated: true,
                      padding: EdgeInsets.all(
                        Responsive.value(
                          context,
                          mobile: AppSpacing.lg - AppSpacing.xxs,
                          tablet: AppSpacing.xl,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Align(
                            alignment: Alignment.centerLeft,
                            child: IconTile(icon: PhosphorIconsRegular.user),
                          ),
                          const SizedBox(height: AppSpacing.md),
                          Semantics(
                            header: true,
                            child: Text(
                              'What should we call you?',
                              style: Responsive.isMobile(context)
                                  ? text.headlineMedium
                                  : text.headlineLarge,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.xs),
                          Text(
                            'This name is shown on your reviews and in greetings.',
                            style: text.bodyLarge!.copyWith(
                              color: c.textSecondary,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.lg),
                          TextField(
                            controller: _usernameController,
                            autofocus: true,
                            autofillHints: const [AutofillHints.nickname],
                            decoration: const InputDecoration(
                              hintText: 'e.g., Alex, Sarah, TechGuru',
                              labelText: 'Your username',
                              prefixIcon: Icon(PhosphorIconsRegular.identificationCard),
                            ),
                            textInputAction: TextInputAction.done,
                            onSubmitted: (_) => _saveUsername(),
                          ),
                          const SizedBox(height: AppSpacing.lg),
                          PillButton(
                            label: _isLoading
                                ? 'Saving…'
                                : (widget.isEditing
                                      ? 'Save username'
                                      : 'Continue to Chat'),
                            trailingIcon: _isLoading
                                ? null
                                : PhosphorIconsRegular.arrowRight,
                            expand: true,
                            onPressed: _isLoading ? null : _saveUsername,
                          ),
                          if (_isLoading) ...[
                            const SizedBox(height: AppSpacing.sm),
                            const LinearProgressIndicator(),
                          ],
                        ],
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
