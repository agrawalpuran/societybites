import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:societybites/config/store_links.dart';
import 'package:societybites/web/download_app_band.dart';
import 'package:societybites/web/web_footer.dart';
import 'package:societybites/widgets/support_email_link.dart';

void main() {
  test('one install link is the site, and each store has its own listing', () {
    expect(getTheAppUrl, 'https://www.societyeats.com/get');
    expect(
      playStoreListingUrl,
      'https://play.google.com/store/apps/details?id=com.puran.societybites',
    );
    expect(
      appStoreListingUrl,
      'https://apps.apple.com/in/app/societybites/id6807229918',
    );
  });

  testWidgets('a wide band shows both stores and one QR', (tester) async {
    final opened = <Uri>[];
    await _pumpBand(tester, width: 1000, onOpen: (uri) async {
      opened.add(uri);
    });

    expect(find.text('Download the app'), findsOneWidget);
    expect(find.byKey(const Key('download-app-qr')), findsOneWidget);
    expect(find.byType(QrImageView), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('download-app-store')));
    await tester.tap(find.byKey(const Key('download-app-store')));
    await tester.ensureVisible(find.byKey(const Key('download-google-play')));
    await tester.tap(find.byKey(const Key('download-google-play')));
    expect(opened, [appStoreListingUri, playStoreListingUri]);
  });

  testWidgets('a narrow band keeps the stores and hides the QR', (tester) async {
    await _pumpBand(tester, width: 420, onOpen: (_) async {});

    expect(find.text('Download the app'), findsOneWidget);
    expect(find.byKey(const Key('download-app-store')), findsOneWidget);
    expect(find.byKey(const Key('download-google-play')), findsOneWidget);
    expect(find.byKey(const Key('download-app-qr')), findsNothing);
  });

  testWidgets('the website footer leads with the download band', (tester) async {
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
            onAbout: () {},
            onExplore: () {},
            onOrders: () {},
            onKitchen: () {},
            onProfile: () {},
          ),
        ),
      ),
    );

    expect(find.byKey(const Key('download-app-band')), findsOneWidget);
    expect(find.text('Marketplace'), findsOneWidget);
    expect(find.text(supportEmailAddress), findsOneWidget);
  });

  testWidgets('the support address opens mail', (tester) async {
    final opened = <Uri>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SupportEmailLink(onOpen: (uri) async => opened.add(uri)),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('support-email-link')));
    expect(opened, [supportEmailUri]);
  });
}

Future<void> _pumpBand(
  WidgetTester tester, {
  required double width,
  required Future<void> Function(Uri uri) onOpen,
}) async {
  tester.view.physicalSize = Size(width, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: width,
          child: DownloadAppBand(onOpen: onOpen),
        ),
      ),
    ),
  );
}
