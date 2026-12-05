import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'deep_link_service.dart';
import 'home_feed_cache.dart';
import 'my_listings_cache.dart';
import 'order_message_cache.dart';

class SessionService {
  static const _secureStorage = FlutterSecureStorage();
  static const _userIdKey = 'user_id';
  static const _phoneKey = 'phone';
  static const _userNameKey = 'user_name';
  static const _societyIdKey = 'society_id';
  static const _societyNameKey = 'society_name';
  static const _flatIdKey = 'flat_id';
  static const _flatNumberKey = 'flat_number';
  static const _roleKey = 'user_role';
  static const _consoleAdminKey = 'user_console_admin';
  static const _upiIdKey = 'seller_upi_id';
  static const _upiIdCachedKey = 'seller_upi_id_cached';
  static const _jwtKey = 'auth_token';
  static const _refreshTokenKey = 'refresh_token';
  static const _authProviderKey = 'auth_provider';
  /// New-user path after OTP: [onboardingIntentBuyer] or [onboardingIntentSeller].
  static const _onboardingIntentKey = 'onboarding_intent';
  /// Last metro selected in admin city scope (device-local, not secret).
  static const _adminCityScopeKey = 'admin_city_scope_key';
  static const onboardingIntentBuyer = 'buyer';
  static const onboardingIntentSeller = 'seller';

  /// In-process cache so clear()/isSignedIn stay responsive if the secure
  /// storage plugin hangs (common in widget tests / some desktop hosts).
  static String? _memoryJwt;
  static String? _memoryRefresh;
  /// Last address list for this signed-in session. Cleared on logout.
  static List<Map<String, dynamic>>? rememberedBuyerAddresses;
  static bool _clearedThisProcess = false;
  /// True when a secure-storage read threw during the latest warm-up.
  static bool _authStorageReadFailed = false;

  /// Test seam: pretend the Keystore/Keychain read failed (do not sign out).
  @visibleForTesting
  static bool debugSecureReadError = false;

  static void _secureBestEffort(Future<dynamic> Function() action) {
    if (_skipSecureStoragePlugin) return;
    action().then((_) {}, onError: (_) {});
  }

  static bool get _skipSecureStoragePlugin {
    if (kIsWeb) return false;
    return Platform.environment.containsKey('FLUTTER_TEST');
  }

  static Future<String?> _secureRead(String key) async {
    if (debugSecureReadError) {
      _authStorageReadFailed = true;
      return null;
    }
    if (_skipSecureStoragePlugin) return null;
    if (_clearedThisProcess &&
        (key == _jwtKey ? _memoryJwt : _memoryRefresh) == null) {
      return null;
    }
    try {
      return await _secureStorage
          .read(key: key)
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      _authStorageReadFailed = true;
      return null;
    }
  }

  static Future<void> saveUser({
    required String userId,
    required String phone,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_userIdKey, userId);
    await prefs.setString(_phoneKey, phone);
  }

  static Future<void> saveSociety({
    required String societyId,
    required String societyName,
    required String flatId,
    String? flatNumber,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_societyIdKey, societyId);
    await prefs.setString(_societyNameKey, societyName);
    await prefs.setString(_flatIdKey, flatId);
    if (flatNumber != null) {
      await prefs.setString(_flatNumberKey, flatNumber);
    }
    await HomeFeedCache.retainOnly(societyId);
  }

  /// Remembers the buyer's selected place. A place can omit the flat.
  static Future<void> applySelectedPlace({
    required String societyId,
    required String societyName,
    String? flatId,
    String? flatNumber,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_societyIdKey, societyId);
    await prefs.setString(_societyNameKey, societyName);
    if (flatId != null && flatId.isNotEmpty) {
      await prefs.setString(_flatIdKey, flatId);
    } else {
      await prefs.remove(_flatIdKey);
    }
    if (flatNumber != null && flatNumber.isNotEmpty) {
      await prefs.setString(_flatNumberKey, flatNumber);
    } else {
      await prefs.remove(_flatNumberKey);
    }
    await HomeFeedCache.retainOnly(societyId);
  }

  static Future<void> saveUserName(String name) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_userNameKey, name);
  }

  static Future<void> cacheProfileFromApi(Map<String, dynamic> profile) async {
    final prefs = await SharedPreferences.getInstance();
    final name = profile['name'] as String?;
    Map<String, dynamic>? asMap(dynamic value) {
      if (value is Map<String, dynamic>) return value;
      if (value is Map) return Map<String, dynamic>.from(value);
      return null;
    }

    final society = asMap(profile['society']);
    final flat = asMap(profile['flat']);

    if (name != null && name.isNotEmpty) {
      await prefs.setString(_userNameKey, name);
    }
    if (society?['name'] != null) {
      await prefs.setString(_societyNameKey, society!['name'] as String);
    }
    if (profile['societyId'] != null) {
      await prefs.setString(_societyIdKey, profile['societyId'] as String);
    }
    if (profile.containsKey('flatId')) {
      final flatId = profile['flatId'] as String?;
      if (flatId != null && flatId.isNotEmpty) {
        await prefs.setString(_flatIdKey, flatId);
      } else {
        await prefs.remove(_flatIdKey);
      }
    }
    if (profile.containsKey('flat')) {
      final flatNumber = flat?['flatNumber'] as String?;
      if (flatNumber != null && flatNumber.isNotEmpty) {
        await prefs.setString(_flatNumberKey, flatNumber);
      } else {
        await prefs.remove(_flatNumberKey);
      }
    }
    if (profile['role'] != null) {
      await prefs.setString(_roleKey, profile['role'] as String);
    }
    if (profile.containsKey('consoleAdmin')) {
      await prefs.setBool(
        _consoleAdminKey,
        profile['consoleAdmin'] == true,
      );
    }
    if (profile.containsKey('upiId')) {
      await prefs.setString(
        _upiIdKey,
        (profile['upiId'] as String?)?.trim() ?? '',
      );
      await prefs.setBool(_upiIdCachedKey, true);
    }
  }

  static Future<String?> getUserId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_userIdKey);
  }

  static Future<String?> getPhone() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_phoneKey);
  }

  static Future<String?> getSocietyId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_societyIdKey);
  }

  static Future<String?> getSocietyName() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_societyNameKey);
  }

  static Future<String?> getFlatId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_flatIdKey);
  }

  static Future<String?> getUserName() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_userNameKey);
  }

  static Future<String?> getFlatNumber() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_flatNumberKey);
  }

  static Future<String?> getRole() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_roleKey);
  }

  static Future<bool> isConsoleAdmin() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_consoleAdminKey) ?? false;
  }

  /// Cached from the last profile sync. Null when UPI has never been synced.
  static Future<String?> getUpiId() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_upiIdCachedKey) != true) return null;
    return prefs.getString(_upiIdKey);
  }

  static Future<bool> isOnboarded() async {
    final userId = await getUserId();
    final societyId = await getSocietyId();
    return userId != null && societyId != null && societyId.isNotEmpty;
  }

  static Future<bool> isSignedIn() async {
    final token = await getToken();
    return token != null && token.isNotEmpty;
  }

  static Future<void> saveToken(String token) async {
    _memoryJwt = token;
    _clearedThisProcess = false;
    final prefs = await SharedPreferences.getInstance();
    // Web secure storage does not survive a reload reliably. SharedPreferences
    // does, and on web it is the same browser storage the secure plugin uses.
    if (kIsWeb) {
      await prefs.setString(_jwtKey, token);
    } else {
      await prefs.remove(_jwtKey);
    }
    _secureBestEffort(() => _secureStorage.write(key: _jwtKey, value: token));
  }

  /// Loads Keychain tokens once so later API calls avoid repeated secure reads.
  static Future<void> warmAuthCache() async {
    _authStorageReadFailed = false;
    await Future.wait([getToken(), getRefreshToken()]);
  }

  /// True only when both JWT and refresh token are confirmed absent.
  /// A storage read error must not look like a signed-out user.
  static bool get confirmedAuthTokensMissing {
    if (_authStorageReadFailed) return false;
    final jwtMissing = _memoryJwt == null || _memoryJwt!.isEmpty;
    final refreshMissing = _memoryRefresh == null || _memoryRefresh!.isEmpty;
    return jwtMissing && refreshMissing;
  }

  @visibleForTesting
  static void debugResetAuthCache() {
    _memoryJwt = null;
    _memoryRefresh = null;
    _clearedThisProcess = false;
    _authStorageReadFailed = false;
    debugSecureReadError = false;
  }

  static Future<String?> getToken() async {
    if (_memoryJwt != null && _memoryJwt!.isNotEmpty) return _memoryJwt;
    if (_clearedThisProcess) return null;

    if (kIsWeb) {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getString(_jwtKey);
      if (stored != null && stored.isNotEmpty) {
        _memoryJwt = stored;
        return stored;
      }
    }

    final secureToken = await _secureRead(_jwtKey);
    if (secureToken != null && secureToken.isNotEmpty) {
      _memoryJwt = secureToken;
      return secureToken;
    }

    // Backward-compatible migration for existing Firebase demo sessions.
    final prefs = await SharedPreferences.getInstance();
    final legacyToken = prefs.getString(_jwtKey);
    if (legacyToken != null && legacyToken.isNotEmpty) {
      _memoryJwt = legacyToken;
      _secureBestEffort(
        () => _secureStorage.write(key: _jwtKey, value: legacyToken),
      );
      await prefs.remove(_jwtKey);
    }
    return legacyToken;
  }

  static Future<void> saveRefreshToken(String token) async {
    _memoryRefresh = token;
    _clearedThisProcess = false;
    if (kIsWeb) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_refreshTokenKey, token);
    }
    _secureBestEffort(
      () => _secureStorage.write(key: _refreshTokenKey, value: token),
    );
  }

  static Future<String?> getRefreshToken() async {
    if (_memoryRefresh != null && _memoryRefresh!.isNotEmpty) {
      return _memoryRefresh;
    }
    if (_clearedThisProcess) return null;
    if (kIsWeb) {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getString(_refreshTokenKey);
      if (stored != null && stored.isNotEmpty) {
        _memoryRefresh = stored;
        return stored;
      }
    }
    final token = await _secureRead(_refreshTokenKey);
    if (token != null && token.isNotEmpty) {
      _memoryRefresh = token;
    }
    return token;
  }

  static Future<void> saveAuthProvider(String provider) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_authProviderKey, provider);
  }

  static Future<String> getAuthProvider() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_authProviderKey) ?? 'firebase';
  }

  static Future<void> saveAuthSession({
    required String accessToken,
    required String provider,
    String? refreshToken,
  }) async {
    await saveToken(accessToken);
    await saveAuthProvider(provider);
    if (refreshToken != null && refreshToken.isNotEmpty) {
      await saveRefreshToken(refreshToken);
    } else {
      _memoryRefresh = null;
      _secureBestEffort(() => _secureStorage.delete(key: _refreshTokenKey));
    }
  }

  static Future<void> setOnboardingIntent(String intent) async {
    final normalized = intent == onboardingIntentSeller
        ? onboardingIntentSeller
        : onboardingIntentBuyer;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_onboardingIntentKey, normalized);
  }

  static Future<String?> getOnboardingIntent() async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getString(_onboardingIntentKey);
    if (value == onboardingIntentSeller || value == onboardingIntentBuyer) {
      return value;
    }
    return null;
  }

  /// Returns and clears the pending onboarding intent, if any.
  static Future<String?> consumeOnboardingIntent() async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getString(_onboardingIntentKey);
    await prefs.remove(_onboardingIntentKey);
    if (value == onboardingIntentSeller || value == onboardingIntentBuyer) {
      return value;
    }
    return null;
  }

  static Future<void> clearOnboardingIntent() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_onboardingIntentKey);
  }

  static Future<void> saveAdminCityScope(String? cityKey) async {
    final prefs = await SharedPreferences.getInstance();
    if (cityKey == null || cityKey.isEmpty) {
      await prefs.remove(_adminCityScopeKey);
    } else {
      await prefs.setString(_adminCityScopeKey, cityKey);
    }
  }

  static Future<String?> getAdminCityScope() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_adminCityScopeKey);
  }

  static Future<void> clear() async {
    MyListingsCache.clear();
    OrderMessageCache.clear();
    rememberedBuyerAddresses = null;
    _memoryJwt = null;
    _memoryRefresh = null;
    _clearedThisProcess = true;
    final prefs = await SharedPreferences.getInstance();
    // Keep share-link resume across logout / auth-provider migration clears.
    final pendingDeepLink = prefs.getString(DeepLinkService.prefsKey);
    await prefs.clear();
    if (pendingDeepLink != null && pendingDeepLink.isNotEmpty) {
      await prefs.setString(DeepLinkService.prefsKey, pendingDeepLink);
    }
    _secureBestEffort(() => _secureStorage.delete(key: _jwtKey));
    _secureBestEffort(() => _secureStorage.delete(key: _refreshTokenKey));
  }
}
