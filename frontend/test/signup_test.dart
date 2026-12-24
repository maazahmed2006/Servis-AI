// Sign-up without email confirmation (CONTRACT.md): POST /auth/signup
// through ApiService, the email rule, the password rules, the generator and
// the sign-up form's checklist, strength meter and suggest/copy buttons.

import 'dart:convert';
import 'dart:math';

import 'package:chatbotui/login_page.dart';
import 'package:chatbotui/services/api_service.dart';
import 'package:chatbotui/services/auth_session.dart';
import 'package:chatbotui/services/password_tools.dart';
import 'package:chatbotui/themepage.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

http.Response _json(Object body, int status) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

ApiService _api(Future<http.Response> Function(http.Request) handler) =>
    ApiService(
      client: MockClient(handler),
      // A leftover session must not be sent with the sign-up call.
      auth: const StaticAuthSession(accessToken: 'old-token', userId: 'u'),
    );

Future<ApiException> _signUpError(http.Response response) async {
  final api = _api((_) async => response);
  try {
    await api.signUp(email: 'a@b', password: 'Abcdef1!');
  } on ApiException catch (e) {
    return e;
  }
  fail('expected an ApiException');
}

TextField _passwordField(WidgetTester tester) =>
    tester.widget<TextField>(find.byKey(const ValueKey('password-field')));

Future<void> _openSignUp(WidgetTester tester) async {
  tester.view.physicalSize = const Size(400, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.build(Brightness.light, useGoogleFonts: false),
      home: const LoginScreen(),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Sign Up'));
  await tester.pumpAndSettle();
}

bool _ruleMet(WidgetTester tester, PasswordRule rule) {
  final icon = tester.widget<Icon>(
    find.descendant(
      of: find.byKey(ValueKey('rule-${rule.name}')),
      matching: find.byType(Icon),
    ),
  );
  return icon.semanticLabel == 'Met';
}

void main() {
  group('ApiService.signUp', () {
    test('posts email, password and username without a token', () async {
      late http.Request sent;
      final api = _api((req) async {
        sent = req;
        return _json({'user_id': 'u1', 'email': 'x@y'}, 201);
      });
      await api.signUp(email: 'x@y', password: 'Abcdef1!', username: ' hamza ');
      expect(sent.method, 'POST');
      expect(sent.url.path, endsWith('/api/auth/signup'));
      expect(sent.headers.containsKey('Authorization'), isFalse);
      expect(jsonDecode(sent.body), {
        'email': 'x@y',
        'password': 'Abcdef1!',
        'username': 'hamza',
      });
    });

    test('maps the contract error codes to clear messages', () async {
      final exists = await _signUpError(_json({'detail': 'email_exists'}, 409));
      expect(exists.kind, ApiErrorKind.emailExists);
      expect(exists.message, contains('already exists'));

      final email = await _signUpError(_json({'detail': 'invalid_email'}, 422));
      expect(email.kind, ApiErrorKind.invalidEmail);
      expect(email.message, contains('@'));

      final weak = await _signUpError(_json({'detail': 'weak_password'}, 422));
      expect(weak.kind, ApiErrorKind.weakPassword);
      expect(weak.message, contains('8 characters'));

      final many = await _signUpError(
        _json({'detail': 'too_many_requests'}, 429),
      );
      expect(many.kind, ApiErrorKind.tooManyRequests);
      expect(many.message, contains('Wait a minute'));
    });

    test('network failure is reported as offline', () async {
      final api = _api((_) async => throw http.ClientException('down'));
      await expectLater(
        api.signUp(email: 'a@b', password: 'Abcdef1!'),
        throwsA(
          isA<ApiException>().having((e) => e.isOffline, 'isOffline', true),
        ),
      );
    });

    test('a missing endpoint does not say "item no longer exists"', () async {
      final e = await _signUpError(_json({'detail': 'Not Found'}, 404));
      expect(e.message, contains('Sign-up is not available'));
    });
  });

  group('rules', () {
    test('email needs one @ with text on both sides, nothing else', () {
      for (final ok in ['a@b', 'name@example.com', 'x.y+z@localhost']) {
        expect(isAcceptableEmail(ok), isTrue, reason: ok);
      }
      for (final bad in ['', 'ab', '@b', 'a@', 'a@b@c']) {
        expect(isAcceptableEmail(bad), isFalse, reason: bad);
      }
    });

    test('password rules and strength', () {
      expect(PasswordCheck('').strength, PasswordStrength.empty);
      expect(PasswordCheck('abc').strength, PasswordStrength.weak);
      expect(PasswordCheck('abcdefG1').strength, PasswordStrength.fair);
      expect(PasswordCheck('abcdefG1!').allPassed, isTrue);
      expect(PasswordCheck('abcdefG1!').strength, PasswordStrength.good);
      expect(PasswordCheck('abcdefG1!xyz').strength, PasswordStrength.strong);
    });

    test('generated password is 16 characters and passes every rule', () {
      final rng = Random(7);
      for (var i = 0; i < 200; i++) {
        final p = generateStrongPassword(random: rng);
        expect(p.length, 16);
        expect(PasswordCheck(p).allPassed, isTrue, reason: p);
      }
      expect(generateStrongPassword().length, 16);
    });
  });

  group('sign-up form', () {
    setUpAll(() async {
      SharedPreferences.setMockInitialValues({});
      try {
        await Supabase.initialize(
          url: 'https://example.supabase.co',
          anonKey: 'test-anon-key',
          debug: false,
        );
      } catch (_) {
        // Already initialised by another test in this isolate.
      }
    });

    testWidgets('checklist ticks as the user types; submit is blocked '
        'until every rule passes', (tester) async {
      await _openSignUp(tester);
      expect(find.byKey(const ValueKey('password-strength')), findsOneWidget);
      for (final rule in PasswordRule.values) {
        expect(find.text(rule.label), findsOneWidget);
        expect(_ruleMet(tester, rule), isFalse);
      }
      final submit = find.byKey(const ValueKey('auth-submit'));
      FilledButton button() => tester.widget<FilledButton>(
        find.descendant(of: submit, matching: find.byType(FilledButton)),
      );
      expect(button().onPressed, isNull);

      await tester.enterText(
        find.byKey(const ValueKey('password-field')),
        'abc',
      );
      await tester.pump();
      expect(_ruleMet(tester, PasswordRule.lower), isTrue);
      expect(_ruleMet(tester, PasswordRule.upper), isFalse);
      expect(find.text('Weak'), findsOneWidget);
      expect(button().onPressed, isNull);

      await tester.enterText(
        find.byKey(const ValueKey('password-field')),
        'abcdefG1!',
      );
      await tester.pump();
      for (final rule in PasswordRule.values) {
        expect(_ruleMet(tester, rule), isTrue, reason: rule.name);
      }
      expect(find.text('Good'), findsOneWidget);
      expect(button().onPressed, isNotNull);

      // Sign in does not show the checklist.
      await tester.tap(find.text('Sign In').first);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('password-strength')), findsNothing);
    });

    testWidgets('Suggest strong password fills, shows and copies it', (
      tester,
    ) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      await _openSignUp(tester);
      expect(_passwordField(tester).obscureText, isTrue);
      expect(find.byKey(const ValueKey('copy-password')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('suggest-password')));
      await tester.pump();
      final value = _passwordField(tester).controller!.text;
      expect(value.length, 16);
      expect(PasswordCheck(value).allPassed, isTrue);
      expect(_passwordField(tester).obscureText, isFalse, reason: 'shown');
      expect(find.text('Strong'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('copy-password')));
      await tester.pump();
      expect(copied, value);
      expect(find.textContaining('Password copied'), findsOneWidget);
    });

    testWidgets('no email-confirmation or resend wording', (tester) async {
      await _openSignUp(tester);
      expect(find.textContaining('confirmation'), findsNothing);
      expect(find.textContaining('inbox'), findsNothing);
      expect(find.text('Resend'), findsNothing);
    });
  });
}
