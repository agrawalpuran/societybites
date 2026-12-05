import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:societybites/main.dart';
import 'package:societybites/screens/home_screen.dart';
import 'package:societybites/screens/login_screen.dart';
import 'package:societybites/screens/main_shell_screen.dart';
import 'package:societybites/services/api_service.dart';
import 'package:societybites/services/session_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SessionService.debugResetAuthCache();
    ApiService.debugResetTokenlessInvalidationGuard();
    ApiService.onSessionInvalidated = null;
    SharedPreferences.setMockInitialValues({
      'auth_provider': '2factor',
      'user_id': 'user-1',
      'society_id': 'society-1',
      'flat_id': 'flat-1',
    });
  });

  tearDown(() {
    SessionService.debugSecureReadError = false;
    ApiService.onSessionInvalidated = null;
    ApiService.debugResetTokenlessInvalidationGuard();
  });

  test('onboarded device with no tokens opens Login', () async {
    final screen = await resolveAuthStartScreen();
    expect(screen, isA<LoginScreen>());
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('user_id'), isNull);
  });

  test('onboarded device with a stored token still opens Home', () async {
    SharedPreferences.setMockInitialValues({
      'auth_provider': '2factor',
      'user_id': 'user-1',
      'society_id': 'society-1',
      'auth_token': 'access-token',
    });
    SessionService.debugResetAuthCache();
    final screen = await resolveAuthStartScreen();
    expect(screen, isA<MainShellScreen>());
  });

  test('transient secure-storage error does not sign the user out', () async {
    SessionService.debugSecureReadError = true;
    final screen = await resolveAuthStartScreen();
    expect(screen, isA<MainShellScreen>());
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('user_id'), 'user-1');
  });

  test('tokenless 401 on an auth endpoint invalidates once', () async {
    var count = 0;
    ApiService.onSessionInvalidated = () => count++;
    final listings = Uri.parse('https://example.com/listings?societyId=s1');
    await ApiService.debugHandleTokenlessUnauthorized(listings);
    await ApiService.debugHandleTokenlessUnauthorized(listings);
    expect(count, 1);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('user_id'), isNull);
  });

  test('guest and public endpoints are not signed out on 401', () async {
    var count = 0;
    ApiService.onSessionInvalidated = () => count++;
    await ApiService.debugHandleTokenlessUnauthorized(
      Uri.parse('https://example.com/listings/guest-kitchens?city=bengaluru'),
    );
    await ApiService.debugHandleTokenlessUnauthorized(
      Uri.parse('https://example.com/public/kitchens/demo'),
    );
    await ApiService.debugHandleTokenlessUnauthorized(
      Uri.parse('https://example.com/auth/send-otp'),
    );
    expect(count, 0);
    expect(ApiService.endpointRequiresAuth(Uri.parse('/listings')), isTrue);
    expect(
      ApiService.endpointRequiresAuth(Uri.parse('/listings/guest-kitchens')),
      isFalse,
    );
  });

  testWidgets('dead login asks the buyer to sign in', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          fetchListings: () async {
            throw TokenExpiredException('Token expired');
          },
        ),
      ),
    );

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Sign in again to load sellers.'), findsOneWidget);
    expect(
      find.text(
        'No listings yet. Be the first to add food from the seller dashboard.',
      ),
      findsNothing,
    );
  });

  testWidgets('missing authorization header asks the buyer to sign in', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          fetchListings: () async {
            throw Exception('Missing or invalid Authorization header');
          },
        ),
      ),
    );

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Sign in again to load sellers.'), findsOneWidget);
    expect(find.text('Unable to load sellers right now.'), findsNothing);
    expect(
      find.text(
        'No listings yet. Be the first to add food from the seller dashboard.',
      ),
      findsNothing,
    );
  });

  testWidgets('dead login offers Sign in again and no Retry', (tester) async {
    var invalidated = 0;
    ApiService.onSessionInvalidated = () => invalidated++;
    addTearDown(() => ApiService.onSessionInvalidated = null);

    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          fetchListings: () async {
            throw Exception('Missing or invalid Authorization header');
          },
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byKey(const ValueKey('home-error-retry')), findsNothing);
    final signIn = find.byKey(const ValueKey('home-error-sign-in'));
    expect(signIn, findsOneWidget);

    await tester.tap(signIn);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(invalidated, 1);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('society_id'), isNull);
  });

  testWidgets('network failure keeps Retry and offers a clean start after 3', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          fetchListings: () async {
            calls++;
            throw Exception('boom');
          },
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final retry = find.byKey(const ValueKey('home-error-retry'));
    final startFresh = find.byKey(const ValueKey('home-error-start-fresh'));
    expect(find.text('Unable to load sellers right now.'), findsOneWidget);
    expect(find.byKey(const ValueKey('home-error-sign-in')), findsNothing);
    expect(retry, findsOneWidget);
    expect(startFresh, findsNothing);

    for (var i = 0; i < 2; i++) {
      await tester.ensureVisible(retry);
      await tester.tap(retry);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(calls, 3);
    expect(startFresh, findsOneWidget);
  });
}
