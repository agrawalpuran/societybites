import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:societybites/screens/help_center_screen.dart';
import 'package:societybites/screens/legal_screen.dart';
import 'package:societybites/screens/login_screen.dart';

Future<void> _openLogin(WidgetTester tester, {required bool web}) async {
  tester.view.physicalSize = web ? const Size(1200, 1100) : const Size(400, 1100);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    MaterialApp(
      home: LoginScreen(debugForceWebLayout: web),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pump();
}

Future<void> _pumpAway(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 25; i++) {
    if (finder.evaluate().isEmpty) return;
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _openLink(WidgetTester tester, Key key) async {
  await _pumpAway(tester, find.byType(LegalScreen));
  await _pumpAway(tester, find.byType(HelpCenterScreen));
  final inkWell = tester.widget<InkWell>(find.byKey(key));
  expect(inkWell.onTap, isNotNull);
  inkWell.onTap!();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _popOpened(WidgetTester tester, Finder opened) async {
  Navigator.of(tester.element(opened), rootNavigator: true).pop();
  await tester.pump();
  await _pumpAway(tester, opened);
  expect(opened, findsNothing);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> runFooterChecks(WidgetTester tester, {required bool web}) async {
    await _openLogin(tester, web: web);
    expect(find.byKey(const ValueKey('login-footer-terms')), findsOneWidget);
    expect(find.byKey(const ValueKey('login-footer-privacy')), findsOneWidget);
    expect(find.byKey(const ValueKey('login-footer-help')), findsOneWidget);

    await _openLink(tester, const ValueKey('login-footer-terms'));
    expect(
      find.descendant(
        of: find.byType(LegalScreen),
        matching: find.text('Terms of Service'),
      ),
      findsOneWidget,
    );
    await _popOpened(tester, find.byType(LegalScreen));

    await _openLink(tester, const ValueKey('login-footer-privacy'));
    expect(
      find.descendant(
        of: find.byType(LegalScreen),
        matching: find.text('Privacy Policy'),
      ),
      findsOneWidget,
    );
    await _popOpened(tester, find.byType(LegalScreen));

    await _openLink(tester, const ValueKey('login-footer-help'));
    expect(find.byType(HelpCenterScreen), findsOneWidget);
    await _popOpened(tester, find.byType(HelpCenterScreen));
  }

  testWidgets('phone login footer opens terms, privacy, and help', (
    tester,
  ) async {
    await runFooterChecks(tester, web: false);
  });

  testWidgets('web login footer opens terms, privacy, and help', (
    tester,
  ) async {
    await runFooterChecks(tester, web: true);
  });
}
