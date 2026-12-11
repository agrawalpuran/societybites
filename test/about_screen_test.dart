import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:societybites/screens/about_screen.dart';
import 'package:societybites/web/web_footer.dart';

void main() {
  testWidgets('about tells the story and keeps the version', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: AboutScreen(versionLabel: '1.0.0 (63)'),
      ),
    );

    expect(find.text(aboutOpening), findsOneWidget);
    for (final text in [
      'Homemade',
      'Hyperlocal',
      'Hygiene',
      'Trust',
      'If you eat',
      'If you cook',
      aboutCloser,
      'Version 1.0.0 (63)',
    ]) {
      await tester.scrollUntilVisible(
        find.text(text),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text(text), findsOneWidget);
    }
  });

  testWidgets('the website footer opens about beside help', (tester) async {
    var aboutTaps = 0;
    tester.view.physicalSize = const Size(1100, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WebFooter(
            onPrivacy: () {},
            onTerms: () {},
            onHelp: () {},
            onAbout: () => aboutTaps++,
            onExplore: () {},
            onOrders: () {},
            onKitchen: () {},
            onProfile: () {},
          ),
        ),
      ),
    );

    expect(find.text('Help Center'), findsOneWidget);
    await tester.tap(find.text('About Us'));
    expect(aboutTaps, 1);
  });
}
