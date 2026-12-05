import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'firebase_options.dart';
import 'screens/main_shell_screen.dart';
import 'screens/guest_landing_screen.dart';
import 'screens/login_screen.dart';
import 'screens/force_update_screen.dart';
import 'screens/society_selection_screen.dart';
import 'theme/app_theme.dart';
import 'web/web_marketplace_states.dart';
import 'widgets/app_header.dart' show kAppDisplayName;
import 'widgets/mobile_startup_frame.dart';
import 'services/api_service.dart';
import 'services/auth_config.dart';
import 'services/deep_link_service.dart';
import 'navigation/kitchen_site_navigation.dart';
import 'screens/seller_kitchen_site_screen.dart';
import 'services/force_update_service.dart';
import 'services/session_service.dart';
import 'services/push_notification_service.dart';

/// Resolved before async startup so kitchen hosts never fall through to [AuthGate].
String? _initialWebKitchenSlug;

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (kIsWeb) {
    usePathUrlStrategy();
    await KitchenSiteNavigation.warmHeldSlug();
    await KitchenSiteNavigation.purgeInvalidHeldSlug();
    if (DeepLinkService.parseUri(Uri.base) != null) {
      await KitchenSiteNavigation.clearKitchenSiteContext();
      _initialWebKitchenSlug = null;
    } else {
      _initialWebKitchenSlug = KitchenSiteNavigation.activeKitchenSlug();
      if (_initialWebKitchenSlug != null) {
        await KitchenSiteNavigation.holdKitchenSlug(_initialWebKitchenSlug!);
      }
    }
  }

  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  await DeepLinkService.captureBrowserUrlIfWeb();

  ApiService.onSessionInvalidated = () {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (kIsWeb && KitchenSiteNavigation.isKitchenSiteContext) {
        return;
      }
      final navigator = PushNotificationService.navigatorKey.currentState;
      if (navigator == null) return;
      navigator.pushAndRemoveUntil(
        MaterialPageRoute(
          builder: (_) =>
              kIsWeb ? const MainShellScreen() : const LoginScreen(),
        ),
        (_) => false,
      );
    });
  };

  runApp(MyApp(initialKitchenSlug: _initialWebKitchenSlug));

  unawaited(PushNotificationService.init());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key, this.initialKitchenSlug});

  @visibleForTesting
  final String? initialKitchenSlug;

  @override
  Widget build(BuildContext context) {
    final slug = initialKitchenSlug?.trim();
    final home = (slug != null && slug.isNotEmpty)
        ? SellerKitchenSiteScreen(slug: slug)
        : const AuthGate();
    return MaterialApp(
      title: kAppDisplayName,
      debugShowCheckedModeBanner: false,
      theme: societyBitesTheme(),
      navigatorKey: PushNotificationService.navigatorKey,
      home: home,
      // Web may request /kitchen/{slug} as a route name; we always open [home].
      onUnknownRoute: (_) => MaterialPageRoute<void>(builder: (_) => home),
    );
  }
}

/// Logged-out start. Web opens the marketplace. Mobile keeps the landing page.
Widget signedOutStartScreen() {
  if (kIsWeb) return const MainShellScreen();
  return const GuestLandingScreen();
}

/// Dead session with no stored tokens. Matches [ApiService.onSessionInvalidated].
Widget signedOutLoginScreen() {
  if (kIsWeb) return const MainShellScreen();
  return const LoginScreen();
}

/// Normal auth/session routing. Throws are handled by [AuthGate].
Future<Widget> resolveAuthStartScreen() async {
  final warmTokens = SessionService.warmAuthCache();

  if (AuthConfig.usesTwoFactor) {
    final sessionProvider = await SessionService.getAuthProvider();
    if (sessionProvider != '2factor') {
      // Remove stale Firebase-session identity before the one-time migration
      // login. Firebase SDK/FCM initialization remains intact.
      await SessionService.clear();
      return signedOutStartScreen();
    }

    // Reuse the in-flight token warm-up (local secure-storage read only).
    if (await SessionService.isOnboarded()) {
      await warmTokens;
      if (SessionService.confirmedAuthTokensMissing) {
        await SessionService.clear();
        return signedOutLoginScreen();
      }
      return const MainShellScreen();
    }

    final refreshToken = await SessionService.getRefreshToken();
    if (refreshToken == null || refreshToken.isEmpty) {
      return signedOutStartScreen();
    }

    if (!await ApiService.restoreTwoFactorSession()) {
      return signedOutStartScreen();
    }
  } else {
    final token = await SessionService.getToken();
    if (token == null || token.isEmpty) {
      return signedOutStartScreen();
    }
  }

  if (await SessionService.isOnboarded()) {
    await warmTokens;
    return const MainShellScreen();
  }

  final userId = await SessionService.getUserId();
  if (userId != null) {
    return const SocietySelectionScreen();
  }

  return signedOutStartScreen();
}

class AuthGate extends StatefulWidget {
  const AuthGate({super.key, this.resolveStartScreen});

  /// Test seam. Production uses [resolveAuthStartScreen].
  final Future<Widget> Function()? resolveStartScreen;

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  late final Future<Widget> _startup;

  @override
  void initState() {
    super.initState();
    unawaited(SessionService.warmAuthCache());
    _startup = _safeResolve();
  }

  Future<Widget> _safeResolve() async {
    try {
      final forceUpdate = await ForceUpdateService.check();
      if (forceUpdate != null) {
        return ForceUpdateScreen(requirement: forceUpdate);
      }
      final resolve = widget.resolveStartScreen ?? resolveAuthStartScreen;
      return await resolve();
    } catch (error, stack) {
      debugPrint('[auth] startup resolve failed: $error\n$stack');
      return signedOutStartScreen();
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Widget>(
      future: _startup,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          debugPrint('[auth] startup future error: ${snapshot.error}');
          return signedOutStartScreen();
        }
        if (!snapshot.hasData) {
          if (kIsWeb) return const WebStartupFrame();
          return const MobileStartupFrame();
        }

        return snapshot.data!;
      },
    );
  }
}
