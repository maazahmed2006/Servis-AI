// Layout smoke tests for the stage 1 redesign. They pump the landing page,
// the request screen and the loading state at mobile, tablet and desktop
// sizes in light and dark themes, and fail on any overflow or exception.
//
// Themes are built with useGoogleFonts: false so google_fonts does not try
// to download fonts during tests. The test font (Ahem) is wider than the
// real fonts, which makes overflow checks stricter, not looser.

import 'package:chatbotui/design/design.dart';
import 'package:chatbotui/homepage.dart';
import 'package:chatbotui/screens/request_screen.dart';
import 'package:chatbotui/themepage.dart';
import 'package:chatbotui/widgets/agent_stages.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _sizes = <String, Size>{
  'mobile 360x780': Size(360, 780),
  'tablet 768x1024': Size(768, 1024),
  'desktop 1440x900': Size(1440, 900),
};

Future<void> _pump(
  WidgetTester tester,
  Widget home,
  Size size,
  Brightness brightness, {
  bool settle = true,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: AppTheme.build(Brightness.light, useGoogleFonts: false),
        darkTheme: AppTheme.build(Brightness.dark, useGoogleFonts: false),
        themeMode: brightness == Brightness.dark
            ? ThemeMode.dark
            : ThemeMode.light,
        home: home,
      ),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump(const Duration(milliseconds: 300));
  }
}

void main() {
  for (final brightness in Brightness.values) {
    for (final entry in _sizes.entries) {
      final label = '${entry.key} ${brightness.name}';

      testWidgets('HomePage lays out without errors: $label', (tester) async {
        await _pump(tester, const HomePage(), entry.value, brightness);
        expect(tester.takeException(), isNull);
        expect(find.text('Get started'), findsOneWidget);
        expect(find.text('Sign in'), findsOneWidget);
      });

      testWidgets('RequestScreen lays out without errors: $label', (
        tester,
      ) async {
        await _pump(
          tester,
          const RequestScreen(username: 'Ayesha'),
          entry.value,
          brightness,
        );
        expect(tester.takeException(), isNull);
        expect(find.byType(PromptInput), findsOneWidget);
        expect(find.textContaining('Ayesha'), findsOneWidget);
      });

      testWidgets('AgentWorkingState lays out without errors: $label', (
        tester,
      ) async {
        // Indeterminate indicator animates forever, so don't settle.
        await _pump(
          tester,
          const Scaffold(body: AgentWorkingState()),
          entry.value,
          brightness,
          settle: false,
        );
        expect(tester.takeException(), isNull);
        expect(find.byType(LinearProgressIndicator), findsOneWidget);
        for (final stage in kOrchestrateStages) {
          expect(find.text(stage.title), findsOneWidget);
        }
        // No per-stage completion marks.
        expect(find.byIcon(Icons.check_circle), findsNothing);
      });
    }
  }

  testWidgets('Request screen example chip fills the prompt', (tester) async {
    await _pump(
      tester,
      const RequestScreen(),
      const Size(360, 780),
      Brightness.light,
    );
    // The "Use my current location" row sits above the examples, so the
    // chip can be below the fold at phone height.
    await tester.ensureVisible(find.text('Plumber chahiye in G-13'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Plumber chahiye in G-13'));
    await tester.pump();
    final field = tester.widget<TextField>(
      find.descendant(
        of: find.byType(PromptInput),
        matching: find.byType(TextField),
      ),
    );
    expect(field.controller!.text, 'Plumber chahiye in G-13');
  });

  testWidgets('Home has no developer options, simulation toggles or '
      'how-it-works section', (tester) async {
    await _pump(
      tester,
      const RequestScreen(),
      const Size(360, 780),
      Brightness.dark,
    );
    expect(tester.takeException(), isNull);
    expect(find.byTooltip('Developer options'), findsNothing);
    expect(find.byType(SwitchListTile), findsNothing);
    expect(find.text('What happens when you send'), findsNothing);
    expect(find.byType(AgentStageList), findsNothing);
    expect(find.text('Tips for better matches'), findsOneWidget);
  });

  testWidgets('Home and landing page have no Urdu-script text', (tester) async {
    final urdu = RegExp(
      r'[\u0600-\u06FF\u0750-\u077F\uFB50-\uFDFF\uFE70-\uFEFF]',
    );
    for (final page in const [HomePage(), RequestScreen()]) {
      await _pump(tester, page, const Size(1440, 900), Brightness.light);
      final texts = tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '')
          .where(urdu.hasMatch)
          .toList();
      expect(texts, isEmpty);
    }
  });

  testWidgets('PromptInput send button is disabled until text is entered', (
    tester,
  ) async {
    var submits = 0;
    final controller = TextEditingController();
    addTearDown(controller.dispose);

    await _pump(
      tester,
      Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: PromptInput(controller: controller, onSubmit: () => submits++),
        ),
      ),
      const Size(360, 780),
      Brightness.light,
    );

    final send = find.byKey(const ValueKey('prompt-send-button'));
    await tester.tap(send);
    expect(submits, 0);

    await tester.enterText(find.byType(TextField), 'AC repair in G-13');
    await tester.pump();
    await tester.tap(send);
    expect(submits, 1);
  });
}
