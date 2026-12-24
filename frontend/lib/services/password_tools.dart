/// Email and password rules for sign-up (CONTRACT.md "Sign-up without email
/// confirmation"). The backend enforces the same rules.
library;

import 'dart:math';

/// True when [email] has exactly one '@' with text on both sides. No other
/// format checks.
bool isAcceptableEmail(String email) {
  final parts = email.trim().split('@');
  return parts.length == 2 && parts[0].isNotEmpty && parts[1].isNotEmpty;
}

/// One rule of the password checklist.
enum PasswordRule {
  length('At least 8 characters'),
  upper('An uppercase letter'),
  lower('A lowercase letter'),
  digit('A digit'),
  symbol('A symbol, e.g. ! @ # %');

  const PasswordRule(this.label);

  final String label;

  bool test(String password) => switch (this) {
    PasswordRule.length => password.length >= 8,
    PasswordRule.upper => password.contains(RegExp(r'[A-Z]')),
    PasswordRule.lower => password.contains(RegExp(r'[a-z]')),
    PasswordRule.digit => password.contains(RegExp(r'[0-9]')),
    // Anything that is not a letter, digit or whitespace.
    PasswordRule.symbol => password.contains(RegExp(r'[^A-Za-z0-9\s]')),
  };
}

enum PasswordStrength {
  empty(''),
  weak('Weak'),
  fair('Fair'),
  good('Good'),
  strong('Strong');

  const PasswordStrength(this.label);

  final String label;
}

/// Result of checking a password against every [PasswordRule].
class PasswordCheck {
  PasswordCheck(this.password)
    : passed = {
        for (final r in PasswordRule.values)
          if (r.test(password)) r,
      };

  final String password;
  final Set<PasswordRule> passed;

  bool get allPassed => passed.length == PasswordRule.values.length;

  PasswordStrength get strength {
    if (password.isEmpty) return PasswordStrength.empty;
    if (allPassed) {
      return password.length >= 12
          ? PasswordStrength.strong
          : PasswordStrength.good;
    }
    return passed.length >= 3 ? PasswordStrength.fair : PasswordStrength.weak;
  }

  /// 0..1 for the strength meter.
  double get meter => switch (strength) {
    PasswordStrength.empty => 0,
    PasswordStrength.weak => 0.25,
    PasswordStrength.fair => 0.5,
    PasswordStrength.good => 0.75,
    PasswordStrength.strong => 1,
  };
}

const _upper = 'ABCDEFGHJKLMNPQRSTUVWXYZ';
const _lower = 'abcdefghijkmnopqrstuvwxyz';
const _digits = '23456789';
const _symbols = '!@#\$%^&*-_=+?';

/// A random password of [length] characters (default 16) from
/// [Random.secure], with at least one uppercase letter, lowercase letter,
/// digit and symbol. Look-alike characters (0/O, 1/l/I) are left out.
String generateStrongPassword({int length = 16, Random? random}) {
  assert(length >= 4);
  final rng = random ?? Random.secure();
  String pick(String set) => set[rng.nextInt(set.length)];
  const all = _upper + _lower + _digits + _symbols;
  final chars = <String>[
    pick(_upper),
    pick(_lower),
    pick(_digits),
    pick(_symbols),
    for (var i = 4; i < length; i++) pick(all),
  ]..shuffle(rng);
  return chars.join();
}
