// Layout tests for the sign-in / sign-up screen and the username screen at
// phone and desktop widths in light and dark mode.
//
// Both screens read Supabase.instance.client when they are created, so
// Supabase is initialised once with a fake project and in-memory
// SharedPreferences. No test submits a form, so nothing reaches the network.

import 'package:chatbotui/design/design.dart';
import 'package:chatbotui/login_page.dart';
import 'package:chatbotui/themepage.dart';
import 'package:chatbotui/username_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _sizes = <String, Size>{
  'phone 360x780': Size(360, 780),
  'desktop 1440x900': Size(1440, 900),
};

Future<void> _pump(
  WidgetTester tester,
  Widget home,
  Size size,
  Brightness brightness,
) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.build(Brightness.light, useGoogleFonts: false),
      darkTheme: AppTheme.build(Brightness.dark, useGoogleFonts: false),
      themeMode: brightness == Brightness.dark
          ? ThemeMode.dark
          : ThemeMode.light,
      home: home,
    ),
  );
  await tester.pumpAndSettle();
}

/// The headline uses the theme's text colour, so it stays readable in both
/// modes (the old screen used fixed purple on white).
void _expectThemedText(WidgetTester tester, String text, Brightness b) {
  final expected = b == Brightness.dark
      ? AppColors.dark.textPrimary
      : AppColors.light.textPrimary;
  final widget = tester.widget<Text>(find.text(text));
  expect(widget.style?.color, expected);
}

TextField _field(WidgetTester tester, String label) => tester.widget<TextField>(
  find.ancestor(of: find.text(label), matching: find.byType(TextField)),
);

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://example.supabase.co',
      anonKey: 'test-anon-key',
      debug: false,
    );
  });

  for (final brightness in Brightness.values) {
    for (final entry in _sizes.entries) {
      final label = '${entry.key} ${brightness.name}';

      testWidgets('LoginScreen sign in lays out without errors: $label', (
        tester,
      ) async {
        await _pump(tester, const LoginScreen(), entry.value, brightness);
        expect(tester.takeException(), isNull);

        expect(find.byType(BrandMark), findsOneWidget);
        expect(find.text('Welcome back'), findsOneWidget);
        _expectThemedText(tester, 'Welcome back', brightness);
        expect(find.text('Sign In'), findsNWidgets(2)); // tab + button
        expect(find.text('Sign Up'), findsOneWidget);
        expect(find.text('Email'), findsOneWidget);
        expect(find.text('Password'), findsOneWidget);
        expect(find.text('Username'), findsNothing);
        expect(find.text('Continue with Google'), findsOneWidget);
        expect(find.textContaining('Terms & Privacy Policy'), findsOneWidget);
        expect(
          tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
          isNull,
          reason: 'Background must come from the theme',
        );
      });

      testWidgets('LoginScreen sign up lays out without errors: $label', (
        tester,
      ) async {
        await _pump(tester, const LoginScreen(), entry.value, brightness);
        await tester.tap(find.text('Sign Up'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        expect(find.text('Create your account'), findsOneWidget);
        _expectThemedText(tester, 'Create your account', brightness);
        expect(find.text('Username'), findsOneWidget);
        expect(find.text('Email'), findsOneWidget);
        expect(find.text('Password'), findsOneWidget);
        expect(find.text('Create Account'), findsOneWidget);
        expect(find.text('Continue with Google'), findsOneWidget);

        await tester.tap(find.text('Sign In'));
        await tester.pumpAndSettle();
        expect(find.text('Welcome back'), findsOneWidget);
        expect(find.text('Username'), findsNothing);
      });

      testWidgets('UsernameScreen lays out without errors: $label', (
        tester,
      ) async {
        await _pump(
          tester,
          UsernameScreen(onSaved: (_) {}),
          entry.value,
          brightness,
        );
        expect(tester.takeException(), isNull);
        expect(find.text('What should we call you?'), findsOneWidget);
        _expectThemedText(tester, 'What should we call you?', brightness);
        expect(find.text('Your username'), findsOneWidget);
        expect(find.text('Continue to Chat'), findsOneWidget);
        expect(
          tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
          isNull,
        );
      });
    }
  }

  testWidgets('password field has a show/hide toggle', (tester) async {
    await _pump(
      tester,
      const LoginScreen(),
      const Size(360, 780),
      Brightness.dark,
    );
    expect(_field(tester, 'Password').obscureText, isTrue);

    await tester.tap(find.byTooltip('Show password'));
    await tester.pump();
    expect(_field(tester, 'Password').obscureText, isFalse);

    await tester.tap(find.byTooltip('Hide password'));
    await tester.pump();
    expect(_field(tester, 'Password').obscureText, isTrue);
  });

  testWidgets('empty sign-in shows the existing validation message', (
    tester,
  ) async {
    await _pump(
      tester,
      const LoginScreen(),
      const Size(360, 780),
      Brightness.light,
    );
    await tester.tap(find.byKey(const ValueKey('auth-submit')));
    await tester.pumpAndSettle();
    expect(find.text('Please fill in all fields'), findsOneWidget);
  });

  testWidgets('empty username shows the existing validation message', (
    tester,
  ) async {
    var saved = false;
    await _pump(
      tester,
      UsernameScreen(onSaved: (_) => saved = true),
      const Size(360, 780),
      Brightness.dark,
    );
    await tester.tap(find.text('Continue to Chat'));
    await tester.pumpAndSettle();
    expect(find.text('Please enter a username'), findsOneWidget);
    expect(saved, isFalse);
  });
}
