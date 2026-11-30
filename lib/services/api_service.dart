import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart'
    show VoidCallback, kIsWeb, visibleForTesting;
import 'package:http/http.dart' as http_client;

import '../models/app_settings.dart';
import '../models/coupon.dart';
import '../models/listing_discount.dart';
import '../models/issue_report.dart';
import '../models/seller_order_history.dart';
import '../models/seller_fssai.dart';
import '../models/selling_reach.dart';
import '../models/serving_city.dart';
import 'auth_config.dart';
import 'meal_plan_access.dart';
import 'session_service.dart';
import 'society_search.dart';

final http = _RefreshAwareHttp();

const Object _omitProfilePhoto = Object();

Map<String, dynamic> buildOrderReadyTimePayload({
  DateTime? expectedReadyAt,
  num? readyInMinutes,
}) {
  if (expectedReadyAt != null && readyInMinutes != null) {
    throw ArgumentError(
      'Provide either expectedReadyAt or readyInMinutes, not both',
    );
  }
  return {
    if (readyInMinutes != null)
      'readyInMinutes': readyInMinutes
    else
      'expectedReadyAt': expectedReadyAt?.toUtc().toIso8601String(),
  };
}

class _RefreshAwareHttp {
  Future<http_client.Response> get(Uri url, {Map<String, String>? headers}) {
    return _send('GET', url, headers: headers);
  }

  Future<http_client.Response> post(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
  }) {
    return _send('POST', url, headers: headers, body: body);
  }

  Future<http_client.Response> put(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
  }) {
    return _send('PUT', url, headers: headers, body: body);
  }

  Future<http_client.Response> patch(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
  }) {
    return _send('PATCH', url, headers: headers, body: body);
  }

  Future<http_client.Response> delete(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
  }) {
    return _send('DELETE', url, headers: headers, body: body);
  }

  Future<http_client.Response> _send(
    String method,
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    bool allowRefresh = true,
  }) async {
    final response = await _sendRaw(method, url, headers: headers, body: body);
    final wasAuthenticated = headers?.containsKey('Authorization') ?? false;

    if (allowRefresh &&
        wasAuthenticated &&
        ApiService._isUnauthorizedResponse(response)) {
      final requestAuthorization = headers?['Authorization'];
      final currentToken = await SessionService.getToken();
      final currentAuthorization = currentToken == null
          ? null
          : 'Bearer $currentToken';

      // Another request may already have completed the single-flight refresh.
      // In that case, retry once with its new token instead of rotating again.
      if (currentAuthorization != null &&
          currentAuthorization != requestAuthorization) {
        final retryHeaders = Map<String, String>.from(headers ?? const {});
        retryHeaders['Authorization'] = currentAuthorization;
        return _sendRaw(method, url, headers: retryHeaders, body: body);
      }

      if (!await ApiService._refreshAccessToken()) return response;

      final retryHeaders = Map<String, String>.from(headers ?? const {});
      final token = await SessionService.getToken();
      if (token != null) retryHeaders['Authorization'] = 'Bearer $token';
      return _sendRaw(method, url, headers: retryHeaders, body: body);
    }

    return response;
  }

  Future<http_client.Response> _sendRaw(
    String method,
    Uri url, {
    Map<String, String>? headers,
    Object? body,
  }) {
    switch (method) {
      case 'POST':
        return http_client.post(url, headers: headers, body: body);
      case 'PUT':
        return http_client.put(url, headers: headers, body: body);
      case 'PATCH':
        return http_client.patch(url, headers: headers, body: body);
      case 'DELETE':
        return http_client.delete(url, headers: headers, body: body);
      default:
        return http_client.get(url, headers: headers);
    }
  }
}

class TokenExpiredException implements Exception {
  final String message;
  TokenExpiredException(this.message);
  @override
  String toString() => message;
}

class ApiException implements Exception {
  ApiException(
    this.message, {
    this.code,
    this.statusCode,
    this.lateDates = const [],
  });

  final String message;
  final String? code;
  final int? statusCode;
  final List<String> lateDates;

  @override
  String toString() => 'Exception: $message';
}

class ApiService {
  static Future<bool>? _refreshInFlight;
  static VoidCallback? onSessionInvalidated;

  static String get baseUrl {
    const configured = String.fromEnvironment(
      'API_BASE_URL',
      defaultValue: 'https://societyeats-42ird.ondigitalocean.app',
    );
    final normalized = configured.trim();
    if (normalized.isEmpty) {
      return 'https://societyeats-42ird.ondigitalocean.app';
    }
    return normalized.endsWith('/')
        ? normalized.substring(0, normalized.length - 1)
        : normalized;
  }

  static String absoluteUrl(String path) {
    if (path.startsWith('http://') || path.startsWith('https://')) {
      return path;
    }
    if (path.startsWith('/')) {
      return '$baseUrl$path';
    }
    return '$baseUrl/$path';
  }

  /// Resolves a listing image path and busts browser cache when the listing changes.
  static String imageUrl(String path, {String? cacheKey}) {
    final url = absoluteUrl(path);
    if (cacheKey == null || cacheKey.isEmpty) return url;
    final key = cacheKey.trim();
    if (key.isEmpty || key == path.trim() || key == url) return url;
    final separator = url.contains('?') ? '&' : '?';
    return '$url${separator}v=${Uri.encodeComponent(key)}';
  }

  static Future<Map<String, String>> captureAuthHeaders() => _authHeaders();

  /// Best-effort logout cleanup. Callers pass credentials captured before
  /// the local session is cleared, then leave the screen without waiting.
  static Future<void> endSessionRemotely({
    Map<String, String>? headers,
    String? refreshToken,
  }) async {
    if (headers != null) {
      try {
        await http.delete(
          Uri.parse('$baseUrl/devices'),
          headers: headers,
          body: jsonEncode({}),
        );
      } catch (_) {}
    }
    if (refreshToken == null || refreshToken.isEmpty) return;
    try {
      await http_client.post(
        Uri.parse('$baseUrl/auth/logout'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'refreshToken': refreshToken}),
      );
    } catch (_) {}
  }

  /// Access token for a signed-in call. Refreshes when the access token was
  /// lost but a refresh token is still stored. Does not clear the session
  /// when there is nothing to refresh.
  static Future<String?> ensureAccessToken() async {
    final existing = await SessionService.getToken();
    if (existing != null && existing.isNotEmpty) return existing;
    final refresh = await SessionService.getRefreshToken();
    if (refresh == null || refresh.isEmpty) return null;
    final refreshed = await _refreshAccessToken(notifyOnFailure: false);
    if (!refreshed) return null;
    return SessionService.getToken();
  }

  static Future<Map<String, String>> _authHeaders({
    String? idempotencyKey,
  }) async {
    final token = await SessionService.getToken();
    return {
      'Content-Type': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
      if (idempotencyKey != null && idempotencyKey.isNotEmpty)
        'Idempotency-Key': idempotencyKey,
    };
  }

  /// Unique key for one intentional Place Order submission (server dedupes retries).
  static String newOrderIdempotencyKey() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  static dynamic _decodeResponse(http_client.Response response) {
    if (response.body.isEmpty) return null;
    return jsonDecode(response.body);
  }

  static String userFacingError(Object error) {
    var message = error.toString().trim();
    const prefixes = ['Exception: ', 'HttpException: ', 'ClientException: '];
    for (final prefix in prefixes) {
      if (message.startsWith(prefix)) {
        message = message.substring(prefix.length).trim();
      }
    }
    final lower = message.toLowerCase();
    if (lower.contains('timeoutexception') || lower.contains('timed out')) {
      return 'The request took too long. Check your connection and try again.';
    }
    if (lower.contains('failed to fetch') ||
        lower.contains('xmlhttprequest') ||
        lower.contains('connection refused') ||
        lower.contains('network is unreachable') ||
        lower.contains('socketexception') ||
        lower.contains('clientexception')) {
      return 'Could not reach the server. Please try again.';
    }
    if (isMissingSessionError(error)) {
      return 'Please sign in again to continue.';
    }
    if (message.isEmpty) {
      return 'Something went wrong. Please try again.';
    }
    return message;
  }

  /// The server rejected the call because no usable login token was sent.
  static bool isMissingSessionError(Object error) {
    final raw = error.toString().toLowerCase();
    return raw.contains('authorization header') ||
        raw.contains('invalid token') ||
        raw.contains('token expired') ||
        raw.contains('user not found');
  }

  static Never _throwFromResponse(http_client.Response response) {
    final body = _decodeResponse(response);
    final message = body is Map && body['error'] != null
        ? body['error'].toString()
        : response.body;

    if (response.statusCode == 401 &&
        body is Map &&
        body['code'] == 'TOKEN_EXPIRED') {
      throw TokenExpiredException(message);
    }

    final lateDates = body is Map && body['lateDates'] is List
        ? (body['lateDates'] as List).map((item) => item.toString()).toList()
        : const <String>[];
    throw ApiException(
      message,
      code: body is Map ? body['code']?.toString() : null,
      statusCode: response.statusCode,
      lateDates: lateDates,
    );
  }

  static bool _isUnauthorizedResponse(http_client.Response response) =>
      response.statusCode == 401;

  static Future<bool> _refreshAccessToken({bool notifyOnFailure = true}) {
    final active = _refreshInFlight;
    if (active != null) return active;

    final future = _performRefresh(notifyOnFailure: notifyOnFailure);
    _refreshInFlight = future;
    return future.whenComplete(() => _refreshInFlight = null);
  }

  static Future<bool> _performRefresh({bool notifyOnFailure = true}) async {
    if (!AuthConfig.usesTwoFactor ||
        await SessionService.getAuthProvider() != '2factor') {
      return false;
    }

    final refreshToken = await SessionService.getRefreshToken();
    if (refreshToken == null || refreshToken.isEmpty) {
      await _invalidateSession(notify: notifyOnFailure);
      return false;
    }

    try {
      final response = await http_client.post(
        Uri.parse('$baseUrl/auth/refresh'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'refreshToken': refreshToken}),
      );
      if (response.statusCode != 200) {
        await _invalidateSession(notify: notifyOnFailure);
        return false;
      }

      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      final access = data['token'] as String?;
      final refresh = data['refreshToken'] as String?;
      if (access == null || refresh == null) {
        await _invalidateSession(notify: notifyOnFailure);
        return false;
      }

      await SessionService.saveAuthSession(
        accessToken: access,
        refreshToken: refresh,
        provider: '2factor',
      );
      final user = data['user'];
      if (user is Map) {
        final profile = Map<String, dynamic>.from(user);
        await SessionService.cacheProfileFromApi(profile);
        final userId = profile['id'] as String?;
        final phone = profile['phone'] as String?;
        if (userId != null && phone != null) {
          await SessionService.saveUser(userId: userId, phone: phone);
        }
      }
      return true;
    } catch (_) {
      await _invalidateSession(notify: notifyOnFailure);
      return false;
    }
  }

  static Future<void> _invalidateSession({bool notify = true}) async {
    await SessionService.clear();
    if (notify) onSessionInvalidated?.call();
  }

  static Future<Map<String, dynamic>> firebaseLogin(
    String firebaseToken,
  ) async {
    final response = await http.post(
      Uri.parse('$baseUrl/auth/firebase-login'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'firebaseToken': firebaseToken}),
    );

    if (response.statusCode == 200 || response.statusCode == 201) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static const Duration _authRequestTimeout = Duration(seconds: 20);

  static Future<void> sendOtp(String phone) async {
    final response = await http_client
        .post(
          Uri.parse('$baseUrl/auth/send-otp'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'phone': phone}),
        )
        .timeout(_authRequestTimeout);
    if (response.statusCode == 200) return;
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> verifyOtp({
    required String phone,
    required String otp,
  }) async {
    final response = await http_client
        .post(
          Uri.parse('$baseUrl/auth/verify-otp'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'phone': phone, 'otp': otp}),
        )
        .timeout(_authRequestTimeout);
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<bool> restoreTwoFactorSession() async {
    if (!AuthConfig.usesTwoFactor) return false;
    if (await SessionService.getAuthProvider() != '2factor') return false;
    final refreshToken = await SessionService.getRefreshToken();
    if (refreshToken == null || refreshToken.isEmpty) {
      await _invalidateSession(notify: false);
      return false;
    }

    // Startup performs exactly one rotation. Successful refresh responses
    // already include and cache the authoritative backend user.
    return _refreshAccessToken(notifyOnFailure: false);
  }

  static Future<void> logoutTwoFactor() async {
    final refreshToken = await SessionService.getRefreshToken();
    if (refreshToken == null || refreshToken.isEmpty) return;
    try {
      await http_client.post(
        Uri.parse('$baseUrl/auth/logout'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'refreshToken': refreshToken}),
      );
    } catch (_) {
      // Local session clearing must still succeed if logout is offline.
    }
  }

  static Future<Map<String, dynamic>> getMe() async {
    final response = await http.get(
      Uri.parse('$baseUrl/auth/me'),
      headers: await _authHeaders(),
    );

    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  /// Permanently deletes the authenticated account (token-scoped).
  /// Does not clear local session — caller must clear on success.
  static Future<void> deleteMyAccount() async {
    final response = await http.delete(
      Uri.parse('$baseUrl/auth/me'),
      headers: await _authHeaders(),
    );

    if (response.statusCode == 200) return;
    _throwFromResponse(response);
  }

  static SellingReachLevel sellingReachLevelFromMe(Map<String, dynamic> me) {
    return parseSellingReachLevel(me['sellingReachLevel']);
  }

  static SellingReach sellingReachFromMe(Map<String, dynamic> me) {
    return SellingReach.fromAuthMe(me);
  }

  /// When set (widget tests), bypasses HTTP for [previewSellingReachChange].
  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    required String sellingReachLevel,
    int? sellingReachRadiusKm,
  })?
  previewSellingReachChangeForTest;

  static Future<Map<String, dynamic>> previewSellingReachChange({
    required String sellingReachLevel,
    int? sellingReachRadiusKm,
  }) async {
    final testPreview = previewSellingReachChangeForTest;
    if (testPreview != null) {
      return testPreview(
        sellingReachLevel: sellingReachLevel,
        sellingReachRadiusKm: sellingReachRadiusKm,
      );
    }
    final query = <String, String>{'sellingReachLevel': sellingReachLevel};
    if (sellingReachRadiusKm != null) {
      query['sellingReachRadiusKm'] = '$sellingReachRadiusKm';
    }
    final uri = Uri.parse(
      '$baseUrl/auth/me/selling-reach-change-preview',
    ).replace(queryParameters: query);
    final response = await http.get(uri, headers: await _authHeaders());
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> updateMyProfile({
    String? name,
    String? role,
    String? societyId,
    String? flatId,
    String? upiId,
    String? upiDisplayName,
    String? upiAccountType,
    bool? paymentEnabled,
    String? sellingReachLevel,
    int? sellingReachRadiusKm,
    String? fulfilmentMode,
    double? deliveryCharge,
    double? deliveryChargeInSociety,
    double? deliveryChargeNearby,
    double? deliveryChargeExtended,
    String? paymentPreference,
    String? planPayTiming,
    String? kitchenOpensAt,
    String? kitchenClosesAt,
    bool clearKitchenHours = false,
    bool? hideFlatNumber,
    String? fssaiNumber,
    String? fssaiExpiry,
    String? fssaiRegisteredName,
    String? storefrontSlug,
    String? storefrontAccentColor,
    String? storefrontBannerUrl,
    String? storefrontTagline,
    bool clearStorefrontSlug = false,
    bool clearStorefrontAccentColor = false,
    bool clearStorefrontBannerUrl = false,
    bool clearStorefrontTagline = false,
    Object? profilePhotoUrl = _omitProfilePhoto,
  }) async {
    final response = await http.patch(
      Uri.parse('$baseUrl/auth/me/profile'),
      headers: await _authHeaders(),
      body: jsonEncode({
        if (name != null) 'name': name,
        if (role != null) 'role': role,
        if (societyId != null) 'societyId': societyId,
        if (flatId != null) 'flatId': flatId,
        if (upiId != null) 'upiId': upiId,
        if (upiDisplayName != null) 'upiDisplayName': upiDisplayName,
        if (upiAccountType != null) 'upiAccountType': upiAccountType,
        if (paymentEnabled != null) 'paymentEnabled': paymentEnabled,
        if (sellingReachLevel != null) 'sellingReachLevel': sellingReachLevel,
        if (sellingReachRadiusKm != null)
          'sellingReachRadiusKm': sellingReachRadiusKm,
        if (fulfilmentMode != null) 'fulfilmentMode': fulfilmentMode,
        if (deliveryCharge != null) 'deliveryCharge': deliveryCharge,
        if (deliveryChargeInSociety != null)
          'deliveryChargeInSociety': deliveryChargeInSociety,
        if (deliveryChargeNearby != null)
          'deliveryChargeNearby': deliveryChargeNearby,
        if (deliveryChargeExtended != null)
          'deliveryChargeExtended': deliveryChargeExtended,
        if (paymentPreference != null) 'paymentPreference': paymentPreference,
        if (planPayTiming != null) 'planPayTiming': planPayTiming,
        if (clearKitchenHours) ...{
          'kitchenOpensAt': null,
          'kitchenClosesAt': null,
        } else ...{
          if (kitchenOpensAt != null) 'kitchenOpensAt': kitchenOpensAt,
          if (kitchenClosesAt != null) 'kitchenClosesAt': kitchenClosesAt,
        },
        if (hideFlatNumber != null) 'hideFlatNumber': hideFlatNumber,
        if (clearStorefrontSlug)
          'storefrontSlug': null
        else if (storefrontSlug != null)
          'storefrontSlug': storefrontSlug,
        if (clearStorefrontAccentColor)
          'storefrontAccentColor': null
        else if (storefrontAccentColor != null)
          'storefrontAccentColor': storefrontAccentColor,
        if (clearStorefrontBannerUrl)
          'storefrontBannerUrl': null
        else if (storefrontBannerUrl != null)
          'storefrontBannerUrl': storefrontBannerUrl,
        if (clearStorefrontTagline)
          'storefrontTagline': null
        else if (storefrontTagline != null)
          'storefrontTagline': storefrontTagline,
        if (!identical(profilePhotoUrl, _omitProfilePhoto))
          'profilePhotoUrl': profilePhotoUrl,
        if (fssaiNumber != null ||
            fssaiExpiry != null ||
            fssaiRegisteredName != null)
          'fssai': {
            if (fssaiNumber != null) 'number': fssaiNumber,
            if (fssaiExpiry != null) 'expiry': fssaiExpiry,
            if (fssaiRegisteredName != null)
              'registeredName': fssaiRegisteredName,
          },
      }),
    );

    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      if (data['token'] != null &&
          await SessionService.getAuthProvider() == 'firebase') {
        await SessionService.saveToken(data['token'] as String);
      }
      return Map<String, dynamic>.from(data['user'] as Map);
    }
    _throwFromResponse(response);
  }

  /// Records seller-terms acceptance and enables selling. The body must
  /// include the seller terms version. The server sets acceptedAt.
  static Future<Map<String, dynamic>> acceptSellerTerms(
    Map<String, dynamic> body,
  ) async {
    final response = await http.post(
      Uri.parse('$baseUrl/auth/me/seller-terms'),
      headers: await _authHeaders(),
      body: jsonEncode(body),
    );

    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      if (data['token'] != null &&
          await SessionService.getAuthProvider() == 'firebase') {
        await SessionService.saveToken(data['token'] as String);
      }
      return Map<String, dynamic>.from(data['user'] as Map);
    }
    _throwFromResponse(response);
  }

  static Future<List<Map<String, dynamic>>> getSocieties() async {
    final response = await http.get(
      Uri.parse('$baseUrl/societies'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      final data = _decodeResponse(response);
      if (data is List) {
        return data.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
      return [];
    }
    _throwFromResponse(response);
  }

  static Future<List<Map<String, dynamic>>> searchSocieties(
    String query,
  ) async {
    final q = query.trim();
    if (q.length < 2) return const [];

    try {
      final response = await http.get(
        Uri.parse(
          '$baseUrl/societies/places/search',
        ).replace(queryParameters: {'q': q}),
        headers: await _authHeaders(),
      );
      if (response.statusCode == 200) {
        final data = _decodeResponse(response);
        if (data is Map && data['results'] is List) {
          return (data['results'] as List)
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
        }
        if (data is List) {
          return data
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
        }
        return const [];
      }
      if (response.statusCode == 503 || response.statusCode == 404) {
        return _searchSocietiesFallback(q);
      }
      _throwFromResponse(response);
    } catch (e) {
      if (e is TokenExpiredException) rethrow;
      return _searchSocietiesFallback(q);
    }
  }

  static Future<List<Map<String, dynamic>>> _searchSocietiesFallback(
    String query,
  ) async {
    final societies = await getSocieties();
    return filterSocieties(societies: societies, query: query);
  }

  static Future<Map<String, dynamic>> previewSocietyPlace(
    String placeId,
  ) async {
    final response = await http.post(
      Uri.parse('$baseUrl/societies/places/preview'),
      headers: await _authHeaders(),
      body: jsonEncode({'placeId': placeId}),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> joinSociety({
    String? societyId,
    String? googlePlaceId,
    required String flatNumber,
    required String block,
    required String firstName,
    String? lastName,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/societies/join'),
      headers: await _authHeaders(),
      body: jsonEncode({
        if (googlePlaceId != null && googlePlaceId.trim().isNotEmpty)
          'googlePlaceId': googlePlaceId.trim(),
        if (societyId != null && societyId.trim().isNotEmpty)
          'societyId': societyId.trim(),
        'flatNumber': flatNumber,
        'block': block,
        'firstName': firstName,
        if (lastName != null && lastName.trim().isNotEmpty)
          'lastName': lastName.trim(),
      }),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> listBuyerAddresses() async {
    final response = await http.get(
      Uri.parse('$baseUrl/auth/me/addresses'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> addBuyerAddress({
    required String label,
    String? societyId,
    String? googlePlaceId,
    String? block,
    String? flatNumber,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/auth/me/addresses'),
      headers: await _authHeaders(),
      body: jsonEncode({
        'label': label,
        if (societyId != null && societyId.trim().isNotEmpty)
          'societyId': societyId.trim(),
        if (googlePlaceId != null && googlePlaceId.trim().isNotEmpty)
          'googlePlaceId': googlePlaceId.trim(),
        if (block != null && block.trim().isNotEmpty) 'block': block.trim(),
        if (flatNumber != null && flatNumber.trim().isNotEmpty)
          'flatNumber': flatNumber.trim(),
      }),
    );
    if (response.statusCode == 200 || response.statusCode == 201) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> selectBuyerAddress(String id) async {
    final response = await http.post(
      Uri.parse('$baseUrl/auth/me/addresses/$id/select'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> deleteBuyerAddress(String id) async {
    final response = await http.delete(
      Uri.parse('$baseUrl/auth/me/addresses/$id'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> validateFlat({
    required String societyId,
    required String flatNumber,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/societies/$societyId/validate-flat'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'flatNumber': flatNumber}),
    );

    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<List<Map<String, dynamic>>> getListings({
    required String societyId,
    String? sellerId,
    String? search,
    String? status,
    String? catalogType,
  }) async {
    final query = <String, String>{'societyId': societyId};
    if (sellerId != null) query['sellerId'] = sellerId;
    if (search != null && search.trim().isNotEmpty) {
      query['search'] = search.trim();
    }
    if (status != null && status.isNotEmpty) {
      query['status'] = status;
    }
    if (catalogType != null && catalogType.isNotEmpty) {
      query['catalogType'] = catalogType;
    }

    final uri = Uri.parse('$baseUrl/listings').replace(queryParameters: query);
    final response = await http.get(uri, headers: await _authHeaders());

    if (response.statusCode == 200) {
      final data = _decodeResponse(response) as List;
      return data.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
    _throwFromResponse(response);
  }

  static Future<List<String>> putCatalogOrder(
    List<String> orderedListingIds,
  ) async {
    final response = await http.put(
      Uri.parse('$baseUrl/listings/catalog-order'),
      headers: await _authHeaders(),
      body: jsonEncode({'orderedListingIds': orderedListingIds}),
    );
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      final raw = data['orderedListingIds'];
      if (raw is List) {
        return raw.map((id) => id.toString()).toList();
      }
      return orderedListingIds;
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> getNearbySellers({
    bool excludeOwnSociety = false,
  }) async {
    final uri = Uri.parse('$baseUrl/listings/nearby-sellers').replace(
      queryParameters: {if (excludeOwnSociety) 'excludeOwnSociety': '1'},
    );
    final response = await http.get(uri, headers: await _authHeaders());
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> getNearbySellerStorefront(
    String sellerId,
  ) async {
    final uri = Uri.parse('$baseUrl/listings/nearby-sellers/$sellerId');
    final response = await http.get(uri, headers: await _authHeaders());
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> getGuestKitchens({
    String city = 'bengaluru',
  }) async {
    final uri = Uri.parse(
      '$baseUrl/listings/guest-kitchens',
    ).replace(queryParameters: {'city': city});
    final response = await http.get(
      uri,
      headers: {'Accept': 'application/json'},
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> getPublicKitchenBySlug(
    String slug,
  ) async {
    final normalized = slug.trim().toLowerCase();
    final uri = Uri.parse('$baseUrl/public/kitchens/$normalized');
    final response = await http.get(
      uri,
      headers: {'Accept': 'application/json'},
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> getGuestKitchenStorefront(
    String sellerId, {
    String city = 'bengaluru',
  }) async {
    final uri = Uri.parse(
      '$baseUrl/listings/guest-kitchens/$sellerId',
    ).replace(queryParameters: {'city': city});
    final response = await http.get(
      uri,
      headers: {'Accept': 'application/json'},
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> createListing({
    required String societyId,
    required String name,
    required double price,
    int quantity = 1,
    String? description,
    DateTime? availableAt,
    String? pickupLocation,
    String? imageUrl,
    String? weightUnit,
    String? weightValue,
    List<String>? tags,
    String? category,
    List<String>? categories,
    required String foodType,
    String catalogType = 'REGULAR',
    String availabilityMode = 'READY_NOW',
    int? preparationTimeMinutes,
    int? maxDailyOrders,
    bool recurringEnabled = false,
    bool sameDayHours = false,
    List<int>? recurringWeekdays,
    int? recurringStartMinute,
    int? recurringEndMinute,
    int? recurringDailyLimit,
    List<Map<String, dynamic>>? variants,
    String? variantInventoryMode,
    num? sharedPoolQuantity,
    String? sharedPoolUnit,
    bool discountEnabled = false,
    int? discountPercent,
    DateTime? discountStartsAt,
    DateTime? discountEndsAt,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/listings'),
      headers: await _authHeaders(),
      body: jsonEncode({
        'societyId': societyId,
        'name': name,
        'price': price,
        'quantity': quantity,
        if (description != null && description.isNotEmpty)
          'description': description,
        if (availableAt != null) 'availableAt': availableAt.toIso8601String(),
        if (pickupLocation != null) 'pickupLocation': pickupLocation,
        if (imageUrl != null && imageUrl.isNotEmpty) 'imageUrl': imageUrl,
        if (weightUnit != null && weightUnit.isNotEmpty)
          'weightUnit': weightUnit,
        if (weightValue != null && weightValue.isNotEmpty)
          'weightValue': weightValue,
        if (tags != null && tags.isNotEmpty) 'tags': tags,
        if (category != null && category.isNotEmpty) 'category': category,
        if (categories != null && categories.isNotEmpty)
          'categories': categories,
        'foodType': foodType,
        'catalogType': catalogType,
        'availabilityMode': availabilityMode,
        if (preparationTimeMinutes != null)
          'preparationTimeMinutes': preparationTimeMinutes,
        if (maxDailyOrders != null) 'maxDailyOrders': maxDailyOrders,
        'recurringEnabled': recurringEnabled,
        'sameDayHours': sameDayHours,
        if (recurringWeekdays != null) 'recurringWeekdays': recurringWeekdays,
        if (recurringStartMinute != null)
          'recurringStartMinute': recurringStartMinute,
        if (recurringEndMinute != null)
          'recurringEndMinute': recurringEndMinute,
        if (recurringEnabled) 'recurringDailyLimit': recurringDailyLimit,
        if (variants != null && variants.isNotEmpty) 'variants': variants,
        if (variantInventoryMode != null && variantInventoryMode.isNotEmpty)
          'variantInventoryMode': variantInventoryMode,
        if (sharedPoolQuantity != null)
          'sharedPoolQuantity': sharedPoolQuantity,
        if (sharedPoolUnit != null && sharedPoolUnit.isNotEmpty)
          'sharedPoolUnit': sharedPoolUnit,
        ...listingDiscountFieldsForApi(
          enabled: discountEnabled,
          percent: discountPercent,
          startsAt: discountStartsAt,
          endsAt: discountEndsAt,
        ),
      }),
    );

    if (response.statusCode == 201) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<String> uploadListingImage({
    required List<int> bytes,
    String mimeType = 'image/jpeg',
    String purpose = 'listing',
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/media/upload'),
      headers: await _authHeaders(),
      body: jsonEncode({
        'imageBase64': base64Encode(bytes),
        'mimeType': mimeType,
        'purpose': purpose,
      }),
    );

    if (response.statusCode == 201) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      return data['imageUrl'] as String;
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> uploadMyProfilePhoto({
    required List<int> bytes,
    String mimeType = 'image/jpeg',
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/auth/me/profile-photo'),
      headers: await _authHeaders(),
      body: jsonEncode({
        'imageBase64': base64Encode(bytes),
        'mimeType': mimeType,
      }),
    );
    if (response.statusCode == 201 || response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      if (data['token'] != null &&
          await SessionService.getAuthProvider() == 'firebase') {
        await SessionService.saveToken(data['token'] as String);
      }
      return Map<String, dynamic>.from(data['user'] as Map);
    }
    _throwFromResponse(response);
  }

  static Future<CouponQuote?> validateCoupon(
    String code,
    double orderSubtotal, {
    String? sellerId,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/coupons/validate'),
      headers: await _authHeaders(),
      body: jsonEncode({
        'code': code,
        'orderSubtotal': orderSubtotal,
        if (sellerId != null && sellerId.isNotEmpty) 'sellerId': sellerId,
      }),
    );
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      if (data['valid'] == true) {
        return CouponQuote.fromJson(data);
      }
      throw Exception(
        couponReasonMessage(
          data['reason']?.toString(),
          minimumOrderValue: optionalCouponAmount(data['minimumOrderValue']),
          orderSubtotal:
              optionalCouponAmount(data['orderSubtotal']) ?? orderSubtotal,
        ),
      );
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> createOrder({
    required String societyId,
    required List<Map<String, dynamic>> items,
    String paymentMethod = 'upi',
    String type = 'regular',
    String? campaignId,
    String? fulfilmentMethod,
    String? fulfilmentNotes,
    DateTime? requestedReadyAt,
    String? couponCode,
    String? idempotencyKey,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/orders'),
      headers: await _authHeaders(
        idempotencyKey: idempotencyKey ?? newOrderIdempotencyKey(),
      ),
      body: jsonEncode({
        'societyId': societyId,
        'paymentMethod': paymentMethod,
        'type': type,
        if (campaignId != null) 'campaignId': campaignId,
        if (fulfilmentMethod != null) 'fulfilmentMethod': fulfilmentMethod,
        if (fulfilmentNotes != null && fulfilmentNotes.trim().isNotEmpty)
          'fulfilmentNotes': fulfilmentNotes.trim(),
        if (requestedReadyAt != null)
          'requestedReadyAt': requestedReadyAt.toUtc().toIso8601String(),
        if (couponCode != null && couponCode.trim().isNotEmpty)
          'couponCode': couponCode.trim(),
        'items': items,
      }),
    );

    if (response.statusCode == 201) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> updateListing({
    required String listingId,
    String? name,
    String? description,
    double? price,
    int? quantity,
    DateTime? availableAt,
    String? pickupLocation,
    String? imageUrl,
    String? status,
    String? weightUnit,
    String? weightValue,
    String? variantLabel,
    List<String>? tags,
    String? category,
    List<String>? categories,
    required String foodType,
    String? availabilityMode,
    int? preparationTimeMinutes,
    int? maxDailyOrders,
    bool clearMaxDailyOrders = false,
    bool clearAvailableAt = false,
    bool? recurringEnabled,
    bool? sameDayHours,
    List<int>? recurringWeekdays,
    int? recurringStartMinute,
    int? recurringEndMinute,
    int? recurringDailyLimit,
    bool? discountEnabled,
    int? discountPercent,
    DateTime? discountStartsAt,
    DateTime? discountEndsAt,
  }) async {
    final response = await http.patch(
      Uri.parse('$baseUrl/listings/$listingId'),
      headers: await _authHeaders(),
      body: jsonEncode({
        if (name != null) 'name': name,
        if (description != null) 'description': description,
        if (price != null) 'price': price,
        if (quantity != null) 'quantity': quantity,
        if (clearAvailableAt)
          'availableAt': null
        else if (availableAt != null)
          'availableAt': availableAt.toIso8601String(),
        if (pickupLocation != null) 'pickupLocation': pickupLocation,
        if (imageUrl != null) 'imageUrl': imageUrl,
        if (status != null) 'status': status,
        if (weightUnit != null) 'weightUnit': weightUnit,
        if (weightValue != null) 'weightValue': weightValue,
        if (variantLabel != null) 'variantLabel': variantLabel,
        if (tags != null) 'tags': tags,
        if (category != null) 'category': category,
        if (categories != null) 'categories': categories,
        'foodType': foodType,
        if (availabilityMode != null) 'availabilityMode': availabilityMode,
        if (preparationTimeMinutes != null)
          'preparationTimeMinutes': preparationTimeMinutes,
        if (clearMaxDailyOrders) 'maxDailyOrders': null,
        if (!clearMaxDailyOrders && maxDailyOrders != null)
          'maxDailyOrders': maxDailyOrders,
        if (recurringEnabled != null) 'recurringEnabled': recurringEnabled,
        if (sameDayHours != null) 'sameDayHours': sameDayHours,
        if (recurringWeekdays != null) 'recurringWeekdays': recurringWeekdays,
        if (recurringStartMinute != null)
          'recurringStartMinute': recurringStartMinute,
        if (recurringEndMinute != null)
          'recurringEndMinute': recurringEndMinute,
        if (recurringEnabled == true)
          'recurringDailyLimit': recurringDailyLimit,
        if (recurringEnabled == false) 'recurringDailyLimit': null,
        if (discountEnabled != null)
          ...listingDiscountFieldsForApi(
            enabled: discountEnabled,
            percent: discountPercent,
            startsAt: discountStartsAt,
            endsAt: discountEndsAt,
          ),
      }),
    );

    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<({bool liked, int likeCount})> toggleListingLike(
    String listingId,
  ) async {
    final response = await http.post(
      Uri.parse('$baseUrl/listings/$listingId/like'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      return (
        liked: data['liked'] == true,
        likeCount: (data['likeCount'] as num?)?.toInt() ?? 0,
      );
    }
    _throwFromResponse(response);
  }

  static Future<List<String>> getListingLikers(String listingId) async {
    final response = await http.get(
      Uri.parse('$baseUrl/listings/$listingId/likes'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      final rows = data['likes'];
      if (rows is! List) return const [];
      return rows
          .map((row) {
            if (row is Map) return row['name']?.toString().trim() ?? '';
            return '';
          })
          .where((name) => name.isNotEmpty)
          .toList();
    }
    _throwFromResponse(response);
  }

  static Future<bool> getPartnerDeliveryPreview({
    required String listingId,
    String? paymentMethod,
    String? fulfilmentMethod,
  }) async {
    final uri = Uri.parse('$baseUrl/listings/$listingId/partner-delivery')
        .replace(
      queryParameters: {
        if (paymentMethod != null && paymentMethod.isNotEmpty)
          'paymentMethod': paymentMethod,
        if (fulfilmentMethod != null && fulfilmentMethod.isNotEmpty)
          'fulfilmentMethod': fulfilmentMethod,
      },
    );
    final response = await http
        .get(uri, headers: await _authHeaders())
        .timeout(const Duration(seconds: 8));
    if (response.statusCode == 200) {
      final data = _decodeResponse(response);
      if (data is Map && data['eligible'] == true) return true;
      return false;
    }
    return false;
  }

  static Future<Map<String, dynamic>> getListing(String listingId) async {
    final response = await http
        .get(
          Uri.parse('$baseUrl/listings/$listingId'),
          headers: await _authHeaders(),
        )
        .timeout(const Duration(seconds: 8));
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<List<Map<String, dynamic>>> getListingVariants(
    String listingId,
  ) async {
    final response = await http
        .get(
          Uri.parse('$baseUrl/listings/$listingId/variants'),
          headers: await _authHeaders(),
        )
        .timeout(const Duration(seconds: 8));
    if (response.statusCode == 200) {
      final data = _decodeResponse(response) as List;
      return data.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> updateListingCatalog({
    required String listingId,
    required String catalogType,
  }) async {
    final response = await http.patch(
      Uri.parse('$baseUrl/listings/$listingId/catalog'),
      headers: await _authHeaders(),
      body: jsonEncode({'catalogType': catalogType}),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<void> deleteListing(String listingId) async {
    final response = await http.delete(
      Uri.parse('$baseUrl/listings/$listingId'),
      headers: await _authHeaders(),
    );

    if (response.statusCode == 200) {
      return;
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> pauseAllListings() async {
    final response = await http.patch(
      Uri.parse('$baseUrl/listings/bulk/pause'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> resumeAllListings() async {
    final response = await http.patch(
      Uri.parse('$baseUrl/listings/bulk/resume'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> publishListing(String listingId) async {
    final response = await http.patch(
      Uri.parse('$baseUrl/listings/$listingId/publish'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> publishAllDraftListings() async {
    final response = await http.patch(
      Uri.parse('$baseUrl/listings/bulk/publish'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> pauseListing(String listingId) async {
    final response = await http.patch(
      Uri.parse('$baseUrl/listings/$listingId/pause'),
      headers: await _authHeaders(),
    );

    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> resumeListing(String listingId) async {
    final response = await http.patch(
      Uri.parse('$baseUrl/listings/$listingId/resume'),
      headers: await _authHeaders(),
    );

    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> renewListing({
    required String listingId,
    required DateTime availableAt,
  }) async {
    final response = await http.patch(
      Uri.parse('$baseUrl/listings/$listingId/renew'),
      headers: await _authHeaders(),
      body: jsonEncode({'availableAt': availableAt.toIso8601String()}),
    );

    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<List<Map<String, dynamic>>> getOrders({
    String role = 'buyer',
    String? status,
    String? kitchenSellerId,
  }) async {
    final query = <String, String>{'role': role};
    if (status != null) query['status'] = status;
    if (kitchenSellerId != null && kitchenSellerId.isNotEmpty) {
      query['kitchenSellerId'] = kitchenSellerId;
    }

    final uri = Uri.parse('$baseUrl/orders').replace(queryParameters: query);
    final response = await http.get(uri, headers: await _authHeaders());

    if (response.statusCode == 200) {
      final data = _decodeResponse(response) as List;
      return data.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
    _throwFromResponse(response);
  }

  /// Seller My Kitchen buckets. Does not change GET /orders without [scope].
  static Future<SellerOrderListPage> getSellerOrderBucket({
    required String scope,
    int? page,
    int? limit,
    String? kitchenSellerId,
  }) async {
    final query = <String, String>{'role': 'seller', 'scope': scope};
    if (page != null) query['page'] = '$page';
    if (limit != null) query['limit'] = '$limit';
    if (kitchenSellerId != null && kitchenSellerId.isNotEmpty) {
      query['kitchenSellerId'] = kitchenSellerId;
    }

    final uri = Uri.parse('$baseUrl/orders').replace(queryParameters: query);
    final response = await http.get(uri, headers: await _authHeaders());

    if (response.statusCode == 200) {
      final data = _decodeResponse(response);
      if (data is List) {
        return SellerOrderListPage(
          orders: data.map((e) => Map<String, dynamic>.from(e as Map)).toList(),
        );
      }
      final map = Map<String, dynamic>.from(data as Map);
      final raw = map['orders'] as List? ?? const [];
      return SellerOrderListPage(
        orders: raw.map((e) => Map<String, dynamic>.from(e as Map)).toList(),
        hasMore: map['hasMore'] == true,
        hasOlder: map['hasOlder'] == true,
        pendingCount: (map['pendingCount'] as num?)?.toInt() ?? 0,
      );
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> getOrderById(String orderId) async {
    final response = await http.get(
      Uri.parse('$baseUrl/orders/$orderId'),
      headers: await _authHeaders(),
    );

    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> revealBuyerContact({
    required String orderId,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/orders/$orderId/buyer-contact'),
      headers: await _authHeaders(),
      body: jsonEncode({'acknowledged': true}),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> revealSellerContact({
    required String orderId,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/orders/$orderId/seller-contact'),
      headers: await _authHeaders(),
      body: jsonEncode({'acknowledged': true}),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<List<Map<String, dynamic>>> getOrderMessages(
    String orderId,
  ) async {
    final response = await http.get(
      Uri.parse('$baseUrl/orders/$orderId/messages'),
      headers: await _authHeaders(),
    );

    if (response.statusCode == 200) {
      final data = _decodeResponse(response) as List;
      return data.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> sendOrderMessage({
    required String orderId,
    required String message,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/orders/$orderId/messages'),
      headers: await _authHeaders(),
      body: jsonEncode({'message': message}),
    );

    if (response.statusCode == 201) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> updateOrderStatus({
    required String orderId,
    required String status,
    String? reason,
    String? otherText,
    double? deliveryCharge,
    String? deliveryCollectBy,
  }) async {
    final response = await http.patch(
      Uri.parse('$baseUrl/orders/$orderId/status'),
      headers: await _authHeaders(),
      body: jsonEncode({
        'status': status,
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
        if (otherText != null && otherText.trim().isNotEmpty)
          'otherText': otherText.trim(),
        if (deliveryCharge != null) 'deliveryCharge': deliveryCharge,
        if (deliveryCollectBy != null && deliveryCollectBy.trim().isNotEmpty)
          'deliveryCollectBy': deliveryCollectBy.trim(),
      }),
    );

    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  /// Seller status step (accept, mark ready, complete). One PATCH per action.
  static Future<Map<String, dynamic>> advanceOrderStatus({
    required String orderId,
    required String currentStatus,
    required String nextStatus,
    double? deliveryCharge,
    String? deliveryCollectBy,
  }) async {
    return updateOrderStatus(
      orderId: orderId,
      status: nextStatus,
      deliveryCharge: deliveryCharge,
      deliveryCollectBy: deliveryCollectBy,
    );
  }

  /// Set or clear optional Ready-by estimate. Pass null to clear.
  static Future<Map<String, dynamic>> setOrderReadyTime({
    required String orderId,
    DateTime? expectedReadyAt,
    num? readyInMinutes,
  }) async {
    final response = await http.patch(
      Uri.parse('$baseUrl/orders/$orderId/ready-time'),
      headers: await _authHeaders(),
      body: jsonEncode(
        buildOrderReadyTimePayload(
          expectedReadyAt: expectedReadyAt,
          readyInMinutes: readyInMinutes,
        ),
      ),
    );

    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> rejectOrder({
    required String orderId,
    required String reason,
    String? otherText,
  }) async {
    final trimmedReason = reason.trim();
    final response = await http.post(
      Uri.parse('$baseUrl/orders/$orderId/reject'),
      headers: await _authHeaders(),
      body: jsonEncode({
        'reason': trimmedReason,
        if (otherText != null && otherText.trim().isNotEmpty)
          'otherText': otherText.trim(),
      }),
    );

    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> getSellerStats({
    String? kitchenSellerId,
  }) async {
    final query = <String, String>{};
    if (kitchenSellerId != null && kitchenSellerId.isNotEmpty) {
      query['kitchenSellerId'] = kitchenSellerId;
    }
    final uri = Uri.parse(
      '$baseUrl/orders/seller/stats',
    ).replace(queryParameters: query.isEmpty ? null : query);
    final response = await http.get(uri, headers: await _authHeaders());

    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  /// Manager: owners with view-only access to this kitchen.
  static Future<List<Map<String, dynamic>>> listSellerStaffOwners() async {
    final response = await http.get(
      Uri.parse('$baseUrl/seller-staff/owners'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      final raw = data['owners'];
      if (raw is! List) return [];
      return raw.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
    _throwFromResponse(response);
  }

  /// Manager: invite an owner by phone (view-only, no revoke in MVP).
  static Future<Map<String, dynamic>> inviteSellerStaffOwner({
    required String phone,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/seller-staff/owners/invite'),
      headers: await _authHeaders(),
      body: jsonEncode({'phone': phone.trim()}),
    );
    if (response.statusCode == 201 || response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  /// Kitchens this user may oversee as owner (view-only).
  static Future<List<Map<String, dynamic>>> listSellerStaffAccess() async {
    final response = await http.get(
      Uri.parse('$baseUrl/seller-staff/access'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      final raw = data['staffAccess'];
      if (raw is! List) return [];
      return raw.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> getSellerReconciliationSummary({
    String preset = 'today',
    String? from,
    String? to,
    String? kitchenSellerId,
  }) async {
    final query = <String, String>{'preset': preset};
    if (from != null && from.isNotEmpty) query['from'] = from;
    if (to != null && to.isNotEmpty) query['to'] = to;
    if (kitchenSellerId != null && kitchenSellerId.isNotEmpty) {
      query['kitchenSellerId'] = kitchenSellerId;
    }
    final uri = Uri.parse(
      '$baseUrl/orders/seller/reconciliation/summary',
    ).replace(queryParameters: query);
    final response = await http.get(uri, headers: await _authHeaders());
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> getSellerReconciliationOrders({
    String preset = 'today',
    String? from,
    String? to,
    String? paymentPhase,
    String? locationType,
    String? societyId,
    String? buyerId,
    String? paymentMethod,
    String? search,
    int page = 1,
    int limit = 25,
    String? kitchenSellerId,
  }) async {
    final query = <String, String>{
      'preset': preset,
      'page': '$page',
      'limit': '$limit',
    };
    if (from != null && from.isNotEmpty) query['from'] = from;
    if (to != null && to.isNotEmpty) query['to'] = to;
    if (paymentPhase != null && paymentPhase.isNotEmpty) {
      query['paymentPhase'] = paymentPhase;
    }
    if (locationType != null && locationType.isNotEmpty) {
      query['locationType'] = locationType;
    }
    if (societyId != null && societyId.isNotEmpty)
      query['societyId'] = societyId;
    if (buyerId != null && buyerId.isNotEmpty) query['buyerId'] = buyerId;
    if (paymentMethod != null && paymentMethod.isNotEmpty) {
      query['paymentMethod'] = paymentMethod;
    }
    if (search != null && search.isNotEmpty) query['search'] = search;
    if (kitchenSellerId != null && kitchenSellerId.isNotEmpty) {
      query['kitchenSellerId'] = kitchenSellerId;
    }
    final uri = Uri.parse(
      '$baseUrl/orders/seller/reconciliation/orders',
    ).replace(queryParameters: query);
    final response = await http.get(uri, headers: await _authHeaders());
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> sendSellerPaymentReminder(
    String orderId,
  ) async {
    final response = await http.post(
      Uri.parse(
        '$baseUrl/orders/seller/reconciliation/orders/$orderId/payment-reminder',
      ),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200 || response.statusCode == 429) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> getSellerInsights({
    String preset = 'last_7_days',
    String? from,
    String? to,
    String? kitchenSellerId,
  }) async {
    final query = <String, String>{'preset': preset};
    if (from != null && from.isNotEmpty) query['from'] = from;
    if (to != null && to.isNotEmpty) query['to'] = to;
    if (kitchenSellerId != null && kitchenSellerId.isNotEmpty) {
      query['kitchenSellerId'] = kitchenSellerId;
    }
    final uri = Uri.parse(
      '$baseUrl/orders/seller/insights',
    ).replace(queryParameters: query);
    final response = await http.get(uri, headers: await _authHeaders());
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<List<Map<String, dynamic>>> getPreOrderCampaigns({
    required String societyId,
    String? sellerId,
    String? status,
  }) async {
    final query = <String, String>{'societyId': societyId};
    if (sellerId != null) query['sellerId'] = sellerId;
    if (status != null) query['status'] = status;
    final uri = Uri.parse(
      '$baseUrl/preorder-campaigns',
    ).replace(queryParameters: query);
    final response = await http.get(uri, headers: await _authHeaders());
    if (response.statusCode == 200) {
      final data = _decodeResponse(response) as List;
      return data.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> getPreOrderCampaign(String id) async {
    final response = await http.get(
      Uri.parse('$baseUrl/preorder-campaigns/$id'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> createPreOrderCampaign({
    required String title,
    String? description,
    required DateTime orderOpenAt,
    required DateTime orderCutoffAt,
    required DateTime fulfilmentAt,
    required List<String> offeredFulfilmentMethods,
    double defaultDeliveryCharge = 0,
    String status = 'draft',
    String? coverImageUrl,
    String? fulfilmentNotes,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/preorder-campaigns'),
      headers: await _authHeaders(),
      body: jsonEncode({
        'title': title,
        if (description != null && description.trim().isNotEmpty)
          'description': description.trim(),
        'orderOpenAt': orderOpenAt.toUtc().toIso8601String(),
        'orderCutoffAt': orderCutoffAt.toUtc().toIso8601String(),
        'fulfilmentAt': fulfilmentAt.toUtc().toIso8601String(),
        'offeredFulfilmentMethods': offeredFulfilmentMethods,
        'defaultDeliveryCharge': defaultDeliveryCharge,
        'status': status,
        if (coverImageUrl != null && coverImageUrl.trim().isNotEmpty)
          'coverImageUrl': coverImageUrl.trim(),
        if (fulfilmentNotes != null && fulfilmentNotes.trim().isNotEmpty)
          'fulfilmentNotes': fulfilmentNotes.trim(),
      }),
    );
    if (response.statusCode == 201) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> updatePreOrderCampaign({
    required String id,
    String? status,
    String? title,
    String? description,
    String? coverImageUrl,
    bool clearCoverImage = false,
    String? fulfilmentNotes,
    DateTime? orderOpenAt,
    DateTime? orderCutoffAt,
    DateTime? fulfilmentAt,
    List<String>? offeredFulfilmentMethods,
    double? defaultDeliveryCharge,
  }) async {
    final payload = <String, dynamic>{};
    if (status != null) payload['status'] = status;
    if (title != null) payload['title'] = title.trim();
    if (description != null) payload['description'] = description.trim();
    if (coverImageUrl != null) {
      payload['coverImageUrl'] = coverImageUrl.trim();
    } else if (clearCoverImage) {
      payload['coverImageUrl'] = null;
    }
    if (fulfilmentNotes != null) {
      payload['fulfilmentNotes'] = fulfilmentNotes.trim();
    }
    if (orderOpenAt != null) {
      payload['orderOpenAt'] = orderOpenAt.toUtc().toIso8601String();
    }
    if (orderCutoffAt != null) {
      payload['orderCutoffAt'] = orderCutoffAt.toUtc().toIso8601String();
    }
    if (fulfilmentAt != null) {
      payload['fulfilmentAt'] = fulfilmentAt.toUtc().toIso8601String();
    }
    if (offeredFulfilmentMethods != null) {
      payload['offeredFulfilmentMethods'] = offeredFulfilmentMethods;
    }
    if (defaultDeliveryCharge != null) {
      payload['defaultDeliveryCharge'] = defaultDeliveryCharge;
    }
    final response = await http.patch(
      Uri.parse('$baseUrl/preorder-campaigns/$id'),
      headers: await _authHeaders(),
      body: jsonEncode(payload),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> addPreOrderProduct({
    required String campaignId,
    required String name,
    required double price,
    required String inventoryMode,
    int? maxQuantity,
    String? description,
    String? imageUrl,
    String? weightUnit,
    String? weightValue,
    List<String>? tags,
    String? category,
    List<String>? categories,
    String? pickupLocation,
    required String foodType,
    String? listingId,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/preorder-campaigns/$campaignId/products'),
      headers: await _authHeaders(),
      body: jsonEncode({
        'name': name,
        'price': price,
        'inventoryMode': inventoryMode,
        if (listingId != null && listingId.isNotEmpty) 'listingId': listingId,
        if (inventoryMode == 'limited') 'quantity': maxQuantity,
        if (description != null && description.isNotEmpty)
          'description': description,
        if (imageUrl != null && imageUrl.isNotEmpty) 'imageUrl': imageUrl,
        if (weightUnit != null && weightUnit.isNotEmpty)
          'weightUnit': weightUnit,
        if (weightValue != null && weightValue.isNotEmpty)
          'weightValue': weightValue,
        if (tags != null && tags.isNotEmpty) 'tags': tags,
        if (category != null && category.isNotEmpty) 'category': category,
        if (categories != null && categories.isNotEmpty)
          'categories': categories,
        if (pickupLocation != null && pickupLocation.isNotEmpty)
          'pickupLocation': pickupLocation,
        'foodType': foodType,
      }),
    );
    if (response.statusCode == 201) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> updatePreOrderProduct({
    required String campaignId,
    required String productId,
    required String name,
    required double price,
    required String inventoryMode,
    int? maxQuantity,
    String? foodType,
  }) async {
    final response = await http.patch(
      Uri.parse('$baseUrl/preorder-campaigns/$campaignId/products/$productId'),
      headers: await _authHeaders(),
      body: jsonEncode({
        'name': name.trim(),
        'price': price,
        'inventoryMode': inventoryMode,
        'quantity': inventoryMode == 'limited' ? maxQuantity : 0,
        if (foodType != null) 'foodType': foodType,
      }),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<void> deletePreOrderProduct({
    required String campaignId,
    required String productId,
  }) async {
    final response = await http.delete(
      Uri.parse('$baseUrl/preorder-campaigns/$campaignId/products/$productId'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 204) return;
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> getPreOrderSummary(String id) async {
    final response = await http.get(
      Uri.parse('$baseUrl/preorder-campaigns/$id/summary'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<List<Map<String, dynamic>>> getPreOrderOrders(String id) async {
    final response = await http.get(
      Uri.parse('$baseUrl/preorder-campaigns/$id/orders'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      final data = _decodeResponse(response) as List;
      return data.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
    _throwFromResponse(response);
  }

  static Future<List<Map<String, dynamic>>> getListingReviews(
    String listingId,
  ) async {
    final response = await http.get(
      Uri.parse('$baseUrl/reviews/listing/$listingId'),
    );

    if (response.statusCode == 200) {
      final data = _decodeResponse(response) as List;
      return data.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
    _throwFromResponse(response);
  }

  static Future<List<Map<String, dynamic>>> getSellerReviews({
    String? kitchenSellerId,
  }) async {
    final query = <String, String>{};
    if (kitchenSellerId != null && kitchenSellerId.isNotEmpty) {
      query['kitchenSellerId'] = kitchenSellerId;
    }
    final uri = Uri.parse(
      '$baseUrl/reviews/seller/me',
    ).replace(queryParameters: query.isEmpty ? null : query);
    final response = await http.get(uri, headers: await _authHeaders());

    if (response.statusCode == 200) {
      final data = _decodeResponse(response) as List;
      return data.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> submitReview({
    required String orderId,
    required String listingId,
    required int rating,
    String? comment,
    List<String> tags = const [],
    bool wouldOrderAgain = true,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/reviews'),
      headers: await _authHeaders(),
      body: jsonEncode({
        'orderId': orderId,
        'listingId': listingId,
        'rating': rating,
        if (comment != null && comment.isNotEmpty) 'comment': comment,
        'tags': tags,
        'wouldOrderAgain': wouldOrderAgain,
      }),
    );

    if (response.statusCode == 201) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> markOrderPaid({
    required String orderId,
    String? upiTransactionRef,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/payments/$orderId/mark-paid'),
      headers: await _authHeaders(),
      body: jsonEncode({
        if (upiTransactionRef != null) 'upiTransactionRef': upiTransactionRef,
      }),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> confirmPayment({
    required String orderId,
    DateTime? expectedReadyAt,
    num? readyInMinutes,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/payments/$orderId/confirm'),
      headers: await _authHeaders(),
      body: jsonEncode({
        if (expectedReadyAt != null)
          'expectedReadyAt': expectedReadyAt.toUtc().toIso8601String(),
        if (readyInMinutes != null) 'readyInMinutes': readyInMinutes,
      }),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  /// Seller confirms delivery fee cash (UPI food + outside delivery on actuals).
  static Future<Map<String, dynamic>> confirmDeliveryCash({
    required String orderId,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/payments/$orderId/confirm-delivery-cash'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  /// Seller confirms COD/cash received after pickup.
  static Future<Map<String, dynamic>> confirmCashPayment({
    required String orderId,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/payments/$orderId/confirm-cash'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> getPaymentStatus({
    required String orderId,
  }) async {
    final response = await http.get(
      Uri.parse('$baseUrl/payments/$orderId'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  // ─── Admin APIs ───────────────────────────────────────────────────────

  static double? _cachedPlatformFee;
  static String? _cachedPlatformFeeScopeKey;
  static AppSettings? _cachedAppSettings;

  static double? get cachedPlatformFee => _cachedPlatformFee;

  @visibleForTesting
  static void clearPlatformFeeCache() {
    _cachedPlatformFee = null;
    _cachedPlatformFeeScopeKey = null;
  }

  static Future<AppSettings> getAppSettings({bool forceRefresh = false}) async {
    if (!forceRefresh && _cachedAppSettings != null) {
      return _cachedAppSettings!;
    }
    final response = await http.get(Uri.parse('$baseUrl/settings'));
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      final settings = AppSettings.fromJson(data);
      _cachedAppSettings = settings;
      _cachedPlatformFee = settings.platformFee;
      _cachedPlatformFeeScopeKey = '';
      return settings;
    }
    _throwFromResponse(response);
  }

  static Future<double> getPlatformFee() async {
    final token = await SessionService.getToken();
    final societyId = await SessionService.getSocietyId();
    final scopeKey = token != null ? (societyId ?? '@logged-in') : '';
    if (_cachedPlatformFee != null && _cachedPlatformFeeScopeKey == scopeKey) {
      return _cachedPlatformFee!;
    }
    if (token != null) {
      final response = await http.get(
        Uri.parse('$baseUrl/settings/platform-fee'),
        headers: await _authHeaders(),
      );
      if (response.statusCode == 200) {
        final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
        final fee = (data['platformFee'] as num?)?.toDouble() ?? 0;
        _cachedPlatformFee = fee;
        _cachedPlatformFeeScopeKey = scopeKey;
        return fee;
      }
    }
    final settings = await getAppSettings();
    _cachedPlatformFee = settings.platformFee;
    _cachedPlatformFeeScopeKey = scopeKey;
    return settings.platformFee;
  }

  /// Warm checkout totals while the buyer is still browsing.
  static void prefetchPlatformFee() {
    getPlatformFee().catchError((_) => 0.0);
  }

  static Future<SellerFssaiRegistration> getMyFssai() async {
    final response = await http.get(
      Uri.parse('$baseUrl/fssai/me'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      return SellerFssaiRegistration.fromJson(
        Map<String, dynamic>.from(data['fssai'] as Map),
      );
    }
    _throwFromResponse(response);
  }

  static Future<String> uploadFssaiDocument({
    required List<int> bytes,
    String mimeType = 'image/jpeg',
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/fssai/me/document'),
      headers: await _authHeaders(),
      body: jsonEncode({
        'imageBase64': base64Encode(bytes),
        'mimeType': mimeType,
      }),
    );
    if (response.statusCode == 201) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      return data['storageReference'] as String;
    }
    _throwFromResponse(response);
  }

  static Future<SellerFssaiRegistration> saveFssaiDraft({
    String? registrationNumber,
    String? registeredName,
    String? licenceExpiry,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/fssai/me/draft'),
      headers: await _authHeaders(),
      body: jsonEncode({
        if (registrationNumber != null)
          'registrationNumber': registrationNumber,
        if (registeredName != null) 'registeredName': registeredName,
        if (licenceExpiry != null) 'licenceExpiry': licenceExpiry,
      }),
    );
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      return SellerFssaiRegistration.fromJson(
        Map<String, dynamic>.from(data['fssai'] as Map),
      );
    }
    _throwFromResponse(response);
  }

  static Future<SellerFssaiRegistration> deferFssaiDetails() async {
    final response = await http.post(
      Uri.parse('$baseUrl/fssai/me/defer'),
      headers: await _authHeaders(),
      body: jsonEncode({}),
    );
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      return SellerFssaiRegistration.fromJson(
        Map<String, dynamic>.from(data['fssai'] as Map),
      );
    }
    _throwFromResponse(response);
  }

  static Future<SellerFssaiRegistration> submitFssaiForReview({
    required String registrationNumber,
    required String registeredName,
    required String licenceExpiry,
    String? storageReference,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/fssai/me/submit'),
      headers: await _authHeaders(),
      body: jsonEncode({
        'registrationNumber': registrationNumber,
        'registeredName': registeredName,
        'licenceExpiry': licenceExpiry,
        if (storageReference != null && storageReference.isNotEmpty)
          'storageReference': storageReference,
      }),
    );
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      return SellerFssaiRegistration.fromJson(
        Map<String, dynamic>.from(data['fssai'] as Map),
      );
    }
    _throwFromResponse(response);
  }

  static Future<void> requestFssaiAssistance({String? notes}) async {
    final trimmed = notes?.trim();
    final response = await http.post(
      Uri.parse('$baseUrl/fssai/me/assistance'),
      headers: await _authHeaders(),
      body: jsonEncode({
        if (trimmed != null && trimmed.isNotEmpty) 'notes': trimmed,
      }),
    );
    if (response.statusCode == 201) return;
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> getAdminFssaiSummary() async {
    final response = await http.get(
      Uri.parse('$baseUrl/admin/fssai/summary'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  /// Public active Home festival banner. Returns null when none is scheduled.
  static Future<Map<String, dynamic>?> getActiveFestivalBanner() async {
    final response = await http_client.get(
      Uri.parse('$baseUrl/festival-banners/active'),
      headers: const {'Accept': 'application/json'},
    );
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      final banner = data['banner'];
      if (banner is Map) {
        return Map<String, dynamic>.from(banner);
      }
      return null;
    }
    _throwFromResponse(response);
  }

  static Future<List<Map<String, dynamic>>> getAdminFestivalBanners() async {
    final response = await http.get(
      Uri.parse('$baseUrl/admin/festival-banners'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      return (data['banners'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> createAdminFestivalBanner(
    Map<String, dynamic> body,
  ) async {
    final response = await http.post(
      Uri.parse('$baseUrl/admin/festival-banners'),
      headers: await _authHeaders(),
      body: jsonEncode(body),
    );
    if (response.statusCode == 201) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      return Map<String, dynamic>.from(data['banner'] as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> updateAdminFestivalBanner(
    String id,
    Map<String, dynamic> body,
  ) async {
    final response = await http.patch(
      Uri.parse('$baseUrl/admin/festival-banners/$id'),
      headers: await _authHeaders(),
      body: jsonEncode(body),
    );
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      return Map<String, dynamic>.from(data['banner'] as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> activateAdminFestivalBanner(
    String id,
  ) async {
    final response = await http.post(
      Uri.parse('$baseUrl/admin/festival-banners/$id/activate'),
      headers: await _authHeaders(),
      body: jsonEncode({}),
    );
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      return Map<String, dynamic>.from(data['banner'] as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> deactivateAdminFestivalBanner(
    String id,
  ) async {
    final response = await http.post(
      Uri.parse('$baseUrl/admin/festival-banners/$id/deactivate'),
      headers: await _authHeaders(),
      body: jsonEncode({}),
    );
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      return Map<String, dynamic>.from(data['banner'] as Map);
    }
    _throwFromResponse(response);
  }

  static Future<List<Map<String, dynamic>>> getAdminFssaiSubmissions({
    String? status,
  }) async {
    final uri = Uri.parse(
      '$baseUrl/admin/fssai/submissions',
    ).replace(queryParameters: status != null ? {'status': status} : null);
    final response = await http.get(uri, headers: await _authHeaders());
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      return (data['records'] as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    }
    _throwFromResponse(response);
  }

  static Future<List<Map<String, dynamic>>> getAdminAddressProofs({
    String status = 'PENDING',
  }) async {
    final uri = Uri.parse(
      '$baseUrl/admin/address-proofs',
    ).replace(queryParameters: {'status': status});
    final response = await http.get(uri, headers: await _authHeaders());
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      return (data['records'] as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> getAdminAddressProof(
    String userId,
  ) async {
    final response = await http.get(
      Uri.parse('$baseUrl/admin/address-proofs/$userId'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      return Map<String, dynamic>.from(data['record'] as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> reviewAdminAddressProof(
    String userId, {
    required String status,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/admin/address-proofs/$userId/review'),
      headers: await _authHeaders(),
      body: jsonEncode({'status': status}),
    );
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      return Map<String, dynamic>.from(data['record'] as Map);
    }
    _throwFromResponse(response);
  }

  static Map<String, dynamic> _moveFrom(dynamic decoded) {
    final data = Map<String, dynamic>.from(decoded as Map);
    return Map<String, dynamic>.from(data['move'] as Map);
  }

  static Future<Map<String, dynamic>> getMyKitchenMove() async {
    final response = await http.get(
      Uri.parse('$baseUrl/auth/me/kitchen-move'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> submitKitchenMove({
    String? societyId,
    String? googlePlaceId,
    String? block,
    String? flatNumber,
    required String addressProofUrl,
    Map<String, dynamic>? fssai,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/auth/me/kitchen-move'),
      headers: await _authHeaders(),
      body: jsonEncode({
        if (societyId != null) 'societyId': societyId,
        if (googlePlaceId != null) 'googlePlaceId': googlePlaceId,
        if (block != null && block.isNotEmpty) 'block': block,
        if (flatNumber != null && flatNumber.isNotEmpty) 'flatNumber': flatNumber,
        'addressProofUrl': addressProofUrl,
        if (fssai != null) 'fssai': fssai,
      }),
    );
    if (response.statusCode == 201) {
      return _moveFrom(_decodeResponse(response));
    }
    _throwFromResponse(response);
  }

  static Future<void> cancelMyKitchenMove() async {
    final response = await http.post(
      Uri.parse('$baseUrl/auth/me/kitchen-move/cancel'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) return;
    _throwFromResponse(response);
  }

  static Future<List<Map<String, dynamic>>> getAdminKitchenMoves({
    String status = 'PENDING',
  }) async {
    final uri = Uri.parse(
      '$baseUrl/admin/kitchen-moves',
    ).replace(queryParameters: {'status': status});
    final response = await http.get(uri, headers: await _authHeaders());
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      return (data['moves'] as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> getAdminKitchenMove(String id) async {
    final response = await http.get(
      Uri.parse('$baseUrl/admin/kitchen-moves/$id'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      return _moveFrom(_decodeResponse(response));
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> _postAdminKitchenMove(
    String path, {
    Map<String, dynamic>? body,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/admin/kitchen-moves/$path'),
      headers: await _authHeaders(),
      body: body == null ? null : jsonEncode(body),
    );
    if (response.statusCode == 200) {
      return _moveFrom(_decodeResponse(response));
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> reviewAdminKitchenMoveProof(
    String id, {
    required String status,
  }) {
    return _postAdminKitchenMove('$id/address-proof', body: {'status': status});
  }

  static Future<Map<String, dynamic>> sendAdminKitchenMoveFssaiToReview(String id) {
    return _postAdminKitchenMove('$id/fssai/needs-review');
  }

  static Future<Map<String, dynamic>> approveAdminKitchenMoveFssai(String id) {
    return _postAdminKitchenMove('$id/fssai/approve');
  }

  static Future<Map<String, dynamic>> rejectAdminKitchenMoveFssai(
    String id, {
    required String reason,
  }) {
    return _postAdminKitchenMove(
      '$id/fssai/reject',
      body: {'rejectionReason': reason},
    );
  }

  static Future<Map<String, dynamic>> approveAdminKitchenMove(String id) {
    return _postAdminKitchenMove('$id/approve');
  }

  static Future<Map<String, dynamic>> rejectAdminKitchenMove(
    String id, {
    String? reason,
  }) {
    return _postAdminKitchenMove(
      '$id/reject',
      body: {'rejectionReason': reason ?? ''},
    );
  }

  static Future<String> getAdminKitchenMoveFssaiDocumentUrl(String id) async {
    final response = await http.get(
      Uri.parse('$baseUrl/admin/kitchen-moves/$id/fssai-document-url'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      return data['url'] as String;
    }
    _throwFromResponse(response);
  }

  static Future<String> getAdminFssaiDocumentUrl(String sellerId) async {
    final response = await http.get(
      Uri.parse('$baseUrl/admin/fssai/submissions/$sellerId/document-url'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      return data['url'] as String;
    }
    _throwFromResponse(response);
  }

  static Future<void> approveAdminFssai(String sellerId) async {
    final response = await http.post(
      Uri.parse('$baseUrl/admin/fssai/submissions/$sellerId/approve'),
      headers: await _authHeaders(),
      body: jsonEncode({}),
    );
    if (response.statusCode == 200) return;
    _throwFromResponse(response);
  }

  static Future<void> rejectAdminFssai(
    String sellerId, {
    required String rejectionReason,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/admin/fssai/submissions/$sellerId/reject'),
      headers: await _authHeaders(),
      body: jsonEncode({'rejectionReason': rejectionReason}),
    );
    if (response.statusCode == 200) return;
    _throwFromResponse(response);
  }

  static Future<List<Map<String, dynamic>>> getAdminFssaiAssistance() async {
    final response = await http.get(
      Uri.parse('$baseUrl/admin/fssai/assistance'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      return (data['requests'] as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> getAdminFssaiAssistanceDetail(
    String id,
  ) async {
    final response = await http.get(
      Uri.parse('$baseUrl/admin/fssai/assistance/$id'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      return Map<String, dynamic>.from(data['request'] as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> updateAdminFssaiAssistance(
    String id, {
    required String status,
  }) async {
    final response = await http.patch(
      Uri.parse('$baseUrl/admin/fssai/assistance/$id'),
      headers: await _authHeaders(),
      body: jsonEncode({'status': status}),
    );
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      return Map<String, dynamic>.from(data['request'] as Map);
    }
    _throwFromResponse(response);
  }

  static Future<bool> updateAdminFssaiRequirement(bool enabled) async {
    final response = await http.patch(
      Uri.parse('$baseUrl/admin/settings'),
      headers: await _authHeaders(),
      body: jsonEncode({'fssaiSellingRequirement': enabled}),
    );
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      return data['fssaiSellingRequirement'] == true;
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> startPaymentCheckout(
    String orderId,
  ) async {
    final origin = kIsWeb ? Uri.base.origin : '';
    final response = await http.post(
      Uri.parse('$baseUrl/payments/$orderId/checkout'),
      headers: await _authHeaders(),
      body: jsonEncode({
        if (origin.isNotEmpty && origin != 'null') 'returnOrigin': origin,
      }),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> getSellerPayoutProfile() async {
    final response = await http.get(
      Uri.parse('$baseUrl/payments/payout-profile'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> saveSellerPayoutProfile(
    Map<String, dynamic> body,
  ) async {
    final response = await http.put(
      Uri.parse('$baseUrl/payments/payout-profile'),
      headers: await _authHeaders(),
      body: jsonEncode(body),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<List<Map<String, dynamic>>> getAdminPaymentSplits() async {
    final response = await http.get(
      Uri.parse('$baseUrl/admin/payment-splits'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      final rows = data['splits'] as List? ?? const [];
      return rows.map((row) => Map<String, dynamic>.from(row as Map)).toList();
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> updateAdminDeliverySettings({
    String? deliveryProvider,
    List<String>? deliveryAllowlist,
  }) async {
    final body = <String, dynamic>{};
    if (deliveryProvider != null) {
      body['deliveryProvider'] = deliveryProvider;
    }
    if (deliveryAllowlist != null) {
      body['deliveryAllowlist'] = deliveryAllowlist;
    }
    final response = await http.patch(
      Uri.parse('$baseUrl/admin/settings'),
      headers: await _authHeaders(),
      body: jsonEncode(body),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<String> updateAdminPaymentProvider(
    String paymentProvider,
  ) async {
    final response = await http.patch(
      Uri.parse('$baseUrl/admin/settings'),
      headers: await _authHeaders(),
      body: jsonEncode({'paymentProvider': paymentProvider}),
    );
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      return data['paymentProvider']?.toString() ?? 'direct_upi';
    }
    _throwFromResponse(response);
  }

  static Future<bool> updateAdminWhatsAppOrderNotifications(
    bool enabled,
  ) async {
    final response = await http.patch(
      Uri.parse('$baseUrl/admin/settings'),
      headers: await _authHeaders(),
      body: jsonEncode({'whatsappOrderNotifications': enabled}),
    );
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      return data['whatsappOrderNotifications'] == true;
    }
    _throwFromResponse(response);
  }

  static Future<double> getAdminPlatformFee() async {
    final data = await getAdminSettings();
    return (data['platformFee'] as num?)?.toDouble() ?? 0;
  }

  static Future<Map<String, dynamic>> getAdminSettings({String? cityKey}) async {
    final query = <String, String>{};
    if (cityKey != null && cityKey.isNotEmpty) {
      query['cityKey'] = cityKey;
    }
    final uri = Uri.parse('$baseUrl/admin/settings').replace(queryParameters: query);
    final response = await http.get(
      uri,
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> getAdminMarketingPushStatus() async {
    final response = await http.get(
      Uri.parse('$baseUrl/admin/marketing-push'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> sendAdminMarketingPush({
    required String title,
    required String body,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/admin/marketing-push'),
      headers: await _authHeaders(),
      body: jsonEncode({'title': title, 'body': body}),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> updateAdminPlatformFee(
    double platformFee, {
    String? cityKey,
  }) async {
    final query = <String, String>{};
    if (cityKey != null && cityKey.isNotEmpty) {
      query['cityKey'] = cityKey;
    }
    final uri = Uri.parse('$baseUrl/admin/settings').replace(queryParameters: query);
    final response = await http.patch(
      uri,
      headers: await _authHeaders(),
      body: jsonEncode({'platformFee': platformFee}),
    );
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      _cachedAppSettings = null;
      clearPlatformFeeCache();
      return data;
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> useGlobalAdminPlatformFee({
    required String cityKey,
  }) async {
    final uri = Uri.parse('$baseUrl/admin/settings').replace(
      queryParameters: {'cityKey': cityKey},
    );
    final response = await http.patch(
      uri,
      headers: await _authHeaders(),
      body: jsonEncode({'useGlobalPlatformFee': true}),
    );
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      _cachedAppSettings = null;
      clearPlatformFeeCache();
      return data;
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> updateAdminForceUpdateSettings({
    int? minIosBuild,
    int? minAndroidBuild,
    String? iosUpdateUrl,
    String? androidUpdateUrl,
  }) async {
    final response = await http.patch(
      Uri.parse('$baseUrl/admin/settings'),
      headers: await _authHeaders(),
      body: jsonEncode({
        if (minIosBuild != null) 'minIosBuild': minIosBuild,
        if (minAndroidBuild != null) 'minAndroidBuild': minAndroidBuild,
        if (iosUpdateUrl != null) 'iosUpdateUrl': iosUpdateUrl,
        if (androidUpdateUrl != null) 'androidUpdateUrl': androidUpdateUrl,
      }),
    );
    if (response.statusCode == 200) {
      _cachedAppSettings = null;
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<List<ServingCity>> getAdminServingCities() async {
    final response = await http.get(
      Uri.parse('$baseUrl/admin/serving-cities'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      final data = _decodeResponse(response);
      if (data is! List) return const [];
      return data
          .map(
            (row) =>
                ServingCity.fromJson(Map<String, dynamic>.from(row as Map)),
          )
          .toList();
    }
    _throwFromResponse(response);
  }

  static Future<List<ServingCity>> updateAdminServingCities(
    List<String> activeCityKeys,
  ) async {
    final response = await http.put(
      Uri.parse('$baseUrl/admin/serving-cities'),
      headers: await _authHeaders(),
      body: jsonEncode({'activeCityKeys': activeCityKeys}),
    );
    if (response.statusCode == 200) {
      _cachedAppSettings = null;
      final data = _decodeResponse(response);
      if (data is! List) return const [];
      return data
          .map(
            (row) =>
                ServingCity.fromJson(Map<String, dynamic>.from(row as Map)),
          )
          .toList();
    }
    _throwFromResponse(response);
  }

  static Future<List<CityReachConfig>> getAdminCityReachConfigs() async {
    final response = await http.get(
      Uri.parse('$baseUrl/admin/city-reach-configs'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      final data = _decodeResponse(response);
      if (data is! List) return const [];
      return data
          .map(
            (row) =>
                CityReachConfig.fromJson(Map<String, dynamic>.from(row as Map)),
          )
          .toList();
    }
    _throwFromResponse(response);
  }

  static Future<CityReachConfig> upsertAdminCityReachConfig({
    required String cityKey,
    required double maxSellerRadiusKm,
    double? nearbyRadiusKm,
    double? extendedRadiusKm,
    String? displayName,
  }) async {
    final encoded = Uri.encodeComponent(cityKey);
    final response = await http.put(
      Uri.parse('$baseUrl/admin/city-reach-configs/$encoded'),
      headers: await _authHeaders(),
      body: jsonEncode({
        'maxSellerRadiusKm': maxSellerRadiusKm,
        if (nearbyRadiusKm != null) 'nearbyRadiusKm': nearbyRadiusKm,
        if (extendedRadiusKm != null) 'extendedRadiusKm': extendedRadiusKm,
        if (displayName != null && displayName.trim().isNotEmpty)
          'displayName': displayName.trim(),
      }),
    );
    if (response.statusCode == 200) {
      return CityReachConfig.fromJson(
        Map<String, dynamic>.from(_decodeResponse(response) as Map),
      );
    }
    _throwFromResponse(response);
  }

  static Future<List<Map<String, dynamic>>> getAdminConsoleAdmins() async {
    final response = await http.get(
      Uri.parse('$baseUrl/admin/console-admins'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      final data = _decodeResponse(response);
      if (data is Map && data['admins'] is List) {
        return (data['admins'] as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
      }
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> grantAdminConsoleAccess(
    String phone,
  ) async {
    final response = await http.post(
      Uri.parse('$baseUrl/admin/console-admins'),
      headers: await _authHeaders(),
      body: jsonEncode({'phone': phone}),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<void> revokeAdminConsoleAccess(String userId) async {
    final response = await http.delete(
      Uri.parse('$baseUrl/admin/console-admins/$userId'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) return;
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> getAdminDashboard({
    String? cityKey,
  }) async {
    final query = <String, String>{};
    if (cityKey != null && cityKey.isNotEmpty) {
      query['cityKey'] = cityKey;
    }
    final uri = Uri.parse('$baseUrl/admin/dashboard').replace(
      queryParameters: query.isEmpty ? null : query,
    );
    final response = await http.get(uri, headers: await _authHeaders());
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> getAdminDashboardCities() async {
    final response = await http.get(
      Uri.parse('$baseUrl/admin/dashboard/cities'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Map<String, String> _adminCityQuery(String? cityKey) {
    if (cityKey == null || cityKey.isEmpty) return {};
    return {'cityKey': cityKey};
  }

  static Future<Map<String, dynamic>> getAdminGrowth({
    String range = 'week',
    String? cityKey,
  }) async {
    final uri = Uri.parse('$baseUrl/admin/growth').replace(
      queryParameters: {
        'range': range,
        ..._adminCityQuery(cityKey),
      },
    );
    final response = await http.get(uri, headers: await _authHeaders());
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> getAdminPerformanceSummary({
    String preset = 'last_7_days',
    String? from,
    String? to,
    String? societyId,
    String? cityKey,
  }) async {
    final query = <String, String>{'preset': preset};
    if (from != null && from.isNotEmpty) query['from'] = from;
    if (to != null && to.isNotEmpty) query['to'] = to;
    if (societyId != null && societyId.isNotEmpty) {
      query['societyId'] = societyId;
    }
    query.addAll(_adminCityQuery(cityKey));
    final uri = Uri.parse(
      '$baseUrl/admin/performance/summary',
    ).replace(queryParameters: query);
    final response = await http.get(uri, headers: await _authHeaders());
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> getAdminPerformanceSellers({
    String preset = 'last_7_days',
    String? from,
    String? to,
    String sort = 'netFoodSales',
    int page = 1,
    int limit = 25,
    String? cityKey,
  }) async {
    final query = <String, String>{
      'preset': preset,
      'sort': sort,
      'page': '$page',
      'limit': '$limit',
    };
    if (from != null && from.isNotEmpty) query['from'] = from;
    if (to != null && to.isNotEmpty) query['to'] = to;
    query.addAll(_adminCityQuery(cityKey));
    final uri = Uri.parse(
      '$baseUrl/admin/performance/sellers',
    ).replace(queryParameters: query);
    final response = await http.get(uri, headers: await _authHeaders());
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> getAdminPerformanceSellerDetail(
    String sellerId, {
    String preset = 'last_7_days',
    String? from,
    String? to,
  }) async {
    final query = <String, String>{'preset': preset};
    if (from != null && from.isNotEmpty) query['from'] = from;
    if (to != null && to.isNotEmpty) query['to'] = to;
    final uri = Uri.parse(
      '$baseUrl/admin/performance/sellers/$sellerId',
    ).replace(queryParameters: query);
    final response = await http.get(uri, headers: await _authHeaders());
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> getAdminPerformanceCampaigns({
    String preset = 'last_30_days',
    String? from,
    String? to,
    String? cityKey,
  }) async {
    final query = <String, String>{'preset': preset};
    if (from != null && from.isNotEmpty) query['from'] = from;
    if (to != null && to.isNotEmpty) query['to'] = to;
    query.addAll(_adminCityQuery(cityKey));
    final uri = Uri.parse(
      '$baseUrl/admin/performance/campaigns',
    ).replace(queryParameters: query);
    final response = await http.get(uri, headers: await _authHeaders());
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> getAdminPerformanceSellerOrders(
    String sellerId, {
    String preset = 'last_7_days',
    String? from,
    String? to,
    int page = 1,
    int limit = 25,
  }) async {
    final query = <String, String>{
      'preset': preset,
      'page': '$page',
      'limit': '$limit',
    };
    if (from != null && from.isNotEmpty) query['from'] = from;
    if (to != null && to.isNotEmpty) query['to'] = to;
    final uri = Uri.parse(
      '$baseUrl/admin/performance/sellers/$sellerId/orders',
    ).replace(queryParameters: query);
    final response = await http.get(uri, headers: await _authHeaders());
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<String> getAdminPerformanceExportCsv({
    String preset = 'last_7_days',
    String sort = 'netFoodSales',
    String? from,
    String? to,
    String? cityKey,
  }) async {
    final query = <String, String>{'preset': preset, 'sort': sort};
    if (from != null && from.isNotEmpty) query['from'] = from;
    if (to != null && to.isNotEmpty) query['to'] = to;
    query.addAll(_adminCityQuery(cityKey));
    final uri = Uri.parse(
      '$baseUrl/admin/performance/export',
    ).replace(queryParameters: query);
    final response = await http.get(uri, headers: await _authHeaders());
    if (response.statusCode == 200) {
      return response.body;
    }
    _throwFromResponse(response);
  }

  static Future<List<Map<String, dynamic>>> getAdminGrowthMembers({
    required String metric,
    required String start,
    required String end,
    String? cityKey,
  }) async {
    final uri = Uri.parse('$baseUrl/admin/growth/members').replace(
      queryParameters: {
        'metric': metric,
        'start': start,
        'end': end,
        ..._adminCityQuery(cityKey),
      },
    );
    final response = await http.get(uri, headers: await _authHeaders());
    if (response.statusCode == 200) {
      final body = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      final members = body['members'] as List<dynamic>? ?? [];
      return members.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
    _throwFromResponse(response);
  }

  static Future<List<Map<String, dynamic>>> getAdminUsers({
    String? search,
    String? role,
    int page = 1,
  }) async {
    final query = <String, String>{'page': '$page'};
    if (search != null && search.isNotEmpty) query['search'] = search;
    if (role != null && role.isNotEmpty) query['role'] = role;
    final uri = Uri.parse(
      '$baseUrl/admin/users',
    ).replace(queryParameters: query);
    final response = await http.get(uri, headers: await _authHeaders());
    if (response.statusCode == 200) {
      final data = _decodeResponse(response);
      if (data is Map && data['users'] != null) {
        return (data['users'] as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
      }
      return (data as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> updateAdminUser(
    String userId, {
    String? role,
    bool? suspended,
    String? storefrontSlug,
    bool clearStorefrontSlug = false,
  }) async {
    final response = await http.patch(
      Uri.parse('$baseUrl/admin/users/$userId'),
      headers: await _authHeaders(),
      body: jsonEncode({
        if (role != null) 'role': role,
        if (suspended != null) 'suspended': suspended,
        if (clearStorefrontSlug)
          'storefrontSlug': null
        else if (storefrontSlug != null)
          'storefrontSlug': storefrontSlug,
      }),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<List<Map<String, dynamic>>> getAdminSocieties({
    String? cityKey,
  }) async {
    final uri = Uri.parse('$baseUrl/admin/societies').replace(
      queryParameters: _adminCityQuery(cityKey).isEmpty
          ? null
          : _adminCityQuery(cityKey),
    );
    final response = await http.get(uri, headers: await _authHeaders());
    if (response.statusCode == 200) {
      final data = _decodeResponse(response) as List;
      return data.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> createAdminSociety({
    required String name,
    required String city,
    required String inviteCode,
    String? address,
    String? state,
    String? pincode,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/admin/societies'),
      headers: await _authHeaders(),
      body: jsonEncode({
        'name': name,
        'city': city,
        'inviteCode': inviteCode,
        if (address != null) 'address': address,
        if (state != null) 'state': state,
        if (pincode != null) 'pincode': pincode,
      }),
    );
    if (response.statusCode == 201 || response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> updateAdminSociety(
    String societyId, {
    String? name,
    String? city,
    String? address,
    String? state,
    String? pincode,
  }) async {
    final response = await http.patch(
      Uri.parse('$baseUrl/admin/societies/$societyId'),
      headers: await _authHeaders(),
      body: jsonEncode({
        if (name != null) 'name': name,
        if (city != null) 'city': city,
        if (address != null) 'address': address,
        if (state != null) 'state': state,
        if (pincode != null) 'pincode': pincode,
      }),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> regenerateInviteCode(
    String societyId,
  ) async {
    final response = await http.post(
      Uri.parse('$baseUrl/admin/societies/$societyId/regenerate-code'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<List<Map<String, dynamic>>> getAdminListings({
    String? search,
    int page = 1,
    String? cityKey,
  }) async {
    final query = <String, String>{'page': '$page'};
    if (search != null && search.isNotEmpty) query['search'] = search;
    query.addAll(_adminCityQuery(cityKey));
    final uri = Uri.parse(
      '$baseUrl/admin/listings',
    ).replace(queryParameters: query);
    final response = await http.get(uri, headers: await _authHeaders());
    if (response.statusCode == 200) {
      final data = _decodeResponse(response);
      if (data is Map && data['listings'] != null) {
        return (data['listings'] as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
      }
      return (data as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> updateAdminListing(
    String listingId, {
    String? status,
    bool? featured,
  }) async {
    final response = await http.patch(
      Uri.parse('$baseUrl/admin/listings/$listingId'),
      headers: await _authHeaders(),
      body: jsonEncode({
        if (status != null) 'status': status,
        if (featured != null) 'featured': featured,
      }),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<List<Map<String, dynamic>>> getAdminOrders({
    String? status,
    DateTime? dateFrom,
    DateTime? dateTo,
    int page = 1,
    String? cityKey,
  }) async {
    final query = <String, String>{'page': '$page'};
    if (status != null && status.isNotEmpty) query['status'] = status;
    if (dateFrom != null)
      query['dateFrom'] = dateFrom.toUtc().toIso8601String();
    if (dateTo != null) query['dateTo'] = dateTo.toUtc().toIso8601String();
    query.addAll(_adminCityQuery(cityKey));
    final uri = Uri.parse(
      '$baseUrl/admin/orders',
    ).replace(queryParameters: query);
    final response = await http.get(uri, headers: await _authHeaders());
    if (response.statusCode == 200) {
      final data = _decodeResponse(response);
      if (data is Map && data['orders'] != null) {
        return (data['orders'] as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
      }
      return (data as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> getAdminOrder(String orderId) async {
    final response = await http.get(
      Uri.parse('$baseUrl/admin/orders/$orderId'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<List<Map<String, dynamic>>> getAdminReviews({
    int page = 1,
    String? cityKey,
  }) async {
    final uri = Uri.parse('$baseUrl/admin/reviews').replace(
      queryParameters: {
        'page': '$page',
        ..._adminCityQuery(cityKey),
      },
    );
    final response = await http.get(uri, headers: await _authHeaders());
    if (response.statusCode == 200) {
      final data = _decodeResponse(response);
      if (data is Map && data['reviews'] != null) {
        return (data['reviews'] as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
      }
      return (data as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    }
    _throwFromResponse(response);
  }

  static Future<List<Map<String, dynamic>>> getAdminAuditLog({
    int page = 1,
  }) async {
    final uri = Uri.parse(
      '$baseUrl/admin/audit-log',
    ).replace(queryParameters: {'page': '$page'});
    final response = await http.get(uri, headers: await _authHeaders());
    if (response.statusCode == 200) {
      final data = _decodeResponse(response);
      if (data is Map && data['logs'] != null) {
        return (data['logs'] as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
      }
      return (data as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    }
    _throwFromResponse(response);
  }

  static Future<void> registerDeviceToken(
    String token, {
    String? platform,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/devices/register'),
      headers: await _authHeaders(),
      body: jsonEncode({
        'token': token,
        if (platform != null) 'platform': platform,
      }),
    );
    if (response.statusCode == 200 || response.statusCode == 201) return;
    _throwFromResponse(response);
  }

  static Future<void> unregisterDeviceToken({String? token}) async {
    final response = await http.delete(
      Uri.parse('$baseUrl/devices'),
      headers: await _authHeaders(),
      body: jsonEncode({if (token != null) 'token': token}),
    );
    if (response.statusCode == 200) return;
    _throwFromResponse(response);
  }

  static Future<IssueReport> createIssue({
    required String category,
    required String description,
    String? orderId,
    String? listingId,
    String? sellerId,
    String? platform,
    String? imageUrl,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/issues'),
      headers: await _authHeaders(),
      body: jsonEncode({
        'category': category,
        'description': description,
        if (orderId != null && orderId.isNotEmpty) 'orderId': orderId,
        if (listingId != null && listingId.isNotEmpty) 'listingId': listingId,
        if (sellerId != null && sellerId.isNotEmpty) 'sellerId': sellerId,
        if (platform != null) 'platform': platform,
        if (imageUrl != null && imageUrl.isNotEmpty) 'imageUrl': imageUrl,
      }),
    );
    if (response.statusCode == 201) {
      return IssueReport.fromJson(
        Map<String, dynamic>.from(_decodeResponse(response) as Map),
      );
    }
    _throwFromResponse(response);
  }

  static Future<IssueReport> replyToIssue(
    String id, {
    String? body,
    String? imageUrl,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/issues/$id/messages'),
      headers: await _authHeaders(),
      body: jsonEncode({
        'body': body ?? '',
        if (imageUrl != null && imageUrl.isNotEmpty) 'imageUrl': imageUrl,
      }),
    );
    if (response.statusCode == 201) {
      return IssueReport.fromJson(
        Map<String, dynamic>.from(_decodeResponse(response) as Map),
      );
    }
    _throwFromResponse(response);
  }

  static Future<List<IssueReport>> getMyIssues() async {
    final response = await http.get(
      Uri.parse('$baseUrl/issues/my'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      final data = _decodeResponse(response);
      final issues = data is Map ? data['issues'] : data;
      return (issues as List)
          .map(
            (row) =>
                IssueReport.fromJson(Map<String, dynamic>.from(row as Map)),
          )
          .toList();
    }
    _throwFromResponse(response);
  }

  static Future<IssueReport> getIssue(String id) async {
    final response = await http.get(
      Uri.parse('$baseUrl/issues/$id'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      return IssueReport.fromJson(
        Map<String, dynamic>.from(_decodeResponse(response) as Map),
      );
    }
    _throwFromResponse(response);
  }

  static Future<List<IssueReport>> getAdminIssues({
    String? status,
    String? cityKey,
  }) async {
    final query = <String, String>{..._adminCityQuery(cityKey)};
    if (status != null && status.isNotEmpty) query['status'] = status;
    final uri = Uri.parse('$baseUrl/admin/issues').replace(
      queryParameters: query.isEmpty ? null : query,
    );
    final response = await http.get(uri, headers: await _authHeaders());
    if (response.statusCode == 200) {
      final data = _decodeResponse(response);
      final issues = data is Map ? data['issues'] : data;
      return (issues as List)
          .map(
            (row) =>
                IssueReport.fromJson(Map<String, dynamic>.from(row as Map)),
          )
          .toList();
    }
    _throwFromResponse(response);
  }

  static Future<IssueReport> getAdminIssue(String id) async {
    final response = await http.get(
      Uri.parse('$baseUrl/admin/issues/$id'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      return IssueReport.fromJson(
        Map<String, dynamic>.from(_decodeResponse(response) as Map),
      );
    }
    _throwFromResponse(response);
  }

  static Future<IssueReport> updateAdminIssue(
    String id, {
    String? status,
    String? adminResponse,
  }) async {
    final response = await http.patch(
      Uri.parse('$baseUrl/admin/issues/$id'),
      headers: await _authHeaders(),
      body: jsonEncode({
        'status': ?status,
        if (adminResponse != null && adminResponse.trim().isNotEmpty)
          'adminResponse': adminResponse.trim(),
      }),
    );
    if (response.statusCode == 200) {
      return IssueReport.fromJson(
        Map<String, dynamic>.from(_decodeResponse(response) as Map),
      );
    }
    _throwFromResponse(response);
  }

  static Future<List<AdminCoupon>> getAdminCoupons({String? cityKey}) async {
    final uri = Uri.parse('$baseUrl/admin/coupons').replace(
      queryParameters: _adminCityQuery(cityKey).isEmpty
          ? null
          : _adminCityQuery(cityKey),
    );
    final response = await http.get(uri, headers: await _authHeaders());
    if (response.statusCode == 200) {
      final data = _decodeResponse(response);
      final coupons = data is Map ? data['coupons'] : data;
      return (coupons as List)
          .map(
            (row) =>
                AdminCoupon.fromJson(Map<String, dynamic>.from(row as Map)),
          )
          .toList();
    }
    _throwFromResponse(response);
  }

  static Future<AdminCoupon> getAdminCoupon(String id) async {
    final response = await http.get(
      Uri.parse('$baseUrl/admin/coupons/$id'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      return AdminCoupon.fromJson(
        Map<String, dynamic>.from(_decodeResponse(response) as Map),
      );
    }
    _throwFromResponse(response);
  }

  static Future<AdminCoupon> createAdminCoupon(
    Map<String, dynamic> body,
  ) async {
    final response = await http.post(
      Uri.parse('$baseUrl/admin/coupons'),
      headers: await _authHeaders(),
      body: jsonEncode(body),
    );
    if (response.statusCode == 201) {
      return AdminCoupon.fromJson(
        Map<String, dynamic>.from(_decodeResponse(response) as Map),
      );
    }
    _throwFromResponse(response);
  }

  static Future<AdminCoupon> updateAdminCoupon(
    String id,
    Map<String, dynamic> body,
  ) async {
    final response = await http.patch(
      Uri.parse('$baseUrl/admin/coupons/$id'),
      headers: await _authHeaders(),
      body: jsonEncode(body),
    );
    if (response.statusCode == 200) {
      return AdminCoupon.fromJson(
        Map<String, dynamic>.from(_decodeResponse(response) as Map),
      );
    }
    _throwFromResponse(response);
  }

  static Future<AdminCoupon> pauseAdminCoupon(String id) async {
    final response = await http.post(
      Uri.parse('$baseUrl/admin/coupons/$id/pause'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      return AdminCoupon.fromJson(
        Map<String, dynamic>.from(_decodeResponse(response) as Map),
      );
    }
    _throwFromResponse(response);
  }

  static Future<AdminCoupon> activateAdminCoupon(String id) async {
    final response = await http.post(
      Uri.parse('$baseUrl/admin/coupons/$id/activate'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      return AdminCoupon.fromJson(
        Map<String, dynamic>.from(_decodeResponse(response) as Map),
      );
    }
    _throwFromResponse(response);
  }

  static Future<AdminCoupon> setAdminCouponEligibleUsers(
    String id,
    List<String> userIds,
  ) async {
    final response = await http.put(
      Uri.parse('$baseUrl/admin/coupons/$id/eligible-users'),
      headers: await _authHeaders(),
      body: jsonEncode({'userIds': userIds}),
    );
    if (response.statusCode == 200) {
      return AdminCoupon.fromJson(
        Map<String, dynamic>.from(_decodeResponse(response) as Map),
      );
    }
    _throwFromResponse(response);
  }

  static Future<AdminCoupon> setAdminCouponEligibleSocieties(
    String id,
    List<String> societyIds,
  ) async {
    final response = await http.put(
      Uri.parse('$baseUrl/admin/coupons/$id/eligible-societies'),
      headers: await _authHeaders(),
      body: jsonEncode({'societyIds': societyIds}),
    );
    if (response.statusCode == 200) {
      return AdminCoupon.fromJson(
        Map<String, dynamic>.from(_decodeResponse(response) as Map),
      );
    }
    _throwFromResponse(response);
  }

  static Future<AdminCouponSellerPayoutReport> getAdminCouponSellerPayouts({
    DateTime? dateFrom,
    DateTime? dateTo,
    String? sellerId,
  }) async {
    final query = <String, String>{};
    if (dateFrom != null) {
      query['dateFrom'] = dateFrom.toUtc().toIso8601String();
    }
    if (dateTo != null) {
      query['dateTo'] = dateTo.toUtc().toIso8601String();
    }
    if (sellerId != null && sellerId.trim().isNotEmpty) {
      query['sellerId'] = sellerId.trim();
    }
    final uri = Uri.parse(
      '$baseUrl/admin/reports/coupon-seller-payouts',
    ).replace(queryParameters: query.isEmpty ? null : query);
    final response = await http.get(uri, headers: await _authHeaders());
    if (response.statusCode == 200) {
      return AdminCouponSellerPayoutReport.fromJson(
        Map<String, dynamic>.from(_decodeResponse(response) as Map),
      );
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> getMyMealPlans() async {
    final response = await http.get(
      Uri.parse('$baseUrl/meal-plans/mine'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(_decodeResponse(response) as Map);
      MealPlanAccess.remember(data);
      return data;
    }
    _throwFromResponse(response);
  }

  static Future<List<Map<String, dynamic>>> getMealPlans({
    String? sellerId,
  }) async {
    final uri = Uri.parse('$baseUrl/meal-plans').replace(
      queryParameters: sellerId == null ? null : {'sellerId': sellerId},
    );
    final response = await http.get(uri, headers: await _authHeaders());
    if (response.statusCode == 200) {
      final data = _decodeResponse(response);
      if (data is List) {
        return data.map((row) => Map<String, dynamic>.from(row as Map)).toList();
      }
      return const [];
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> getMealPlan(String id) async {
    final response = await http.get(
      Uri.parse('$baseUrl/meal-plans/$id'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> createMealPlan(
    Map<String, dynamic> body,
  ) async {
    final response = await http.post(
      Uri.parse('$baseUrl/meal-plans'),
      headers: await _authHeaders(),
      body: jsonEncode(body),
    );
    if (response.statusCode == 201) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> updateMealPlan({
    required String id,
    required Map<String, dynamic> body,
  }) async {
    final response = await http.patch(
      Uri.parse('$baseUrl/meal-plans/$id'),
      headers: await _authHeaders(),
      body: jsonEncode(body),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> setMealPlanStatus({
    required String id,
    required String status,
  }) async {
    final response = await http.patch(
      Uri.parse('$baseUrl/meal-plans/$id/status'),
      headers: await _authHeaders(),
      body: jsonEncode({'status': status}),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> quoteMealPlan({
    required String id,
    required Map<String, dynamic> body,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/meal-plans/$id/quote'),
      headers: await _authHeaders(),
      body: jsonEncode(body),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> subscribeMealPlan({
    required String id,
    required Map<String, dynamic> body,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/meal-plans/$id/subscribe'),
      headers: await _authHeaders(),
      body: jsonEncode(body),
    );
    if (response.statusCode == 201) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> startMealPlanHoliday({
    required String id,
    required String fromDate,
    required String toDate,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/meal-plans/$id/holiday'),
      headers: await _authHeaders(),
      body: jsonEncode({'fromDate': fromDate, 'toDate': toDate}),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<List<Map<String, dynamic>>> getMySubscriptions() async {
    final response = await http.get(
      Uri.parse('$baseUrl/subscriptions/mine'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      final data = _decodeResponse(response);
      if (data is List) {
        return data.map((row) => Map<String, dynamic>.from(row as Map)).toList();
      }
      return const [];
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> getSubscription(String id) async {
    final response = await http.get(
      Uri.parse('$baseUrl/subscriptions/$id'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> getSubscriptionStatement(String id) async {
    final response = await http.get(
      Uri.parse('$baseUrl/subscriptions/$id/statement'),
      headers: await _authHeaders(),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> skipSubscription({
    required String id,
    required Map<String, dynamic> body,
  }) async {
    return _postSubscription('/subscriptions/$id/skip', body);
  }

  static Future<Map<String, dynamic>> pauseSubscription({
    required String id,
    required Map<String, dynamic> body,
  }) async {
    return _postSubscription('/subscriptions/$id/pause', body);
  }

  static Future<Map<String, dynamic>> unskipSubscription({
    required String id,
    required Map<String, dynamic> body,
  }) async {
    return _postSubscription('/subscriptions/$id/unskip', body);
  }

  static Future<Map<String, dynamic>> cancelSubscription({
    required String id,
    Map<String, dynamic> body = const {},
  }) async {
    return _postSubscription('/subscriptions/$id/cancel', body);
  }

  static Future<Map<String, dynamic>> markSubscriptionDropDelivered({
    required String subscriptionId,
    required String dropId,
  }) async {
    return _postSubscription(
      '/subscriptions/$subscriptionId/drops/$dropId/delivered',
      const {},
    );
  }

  static Future<Map<String, dynamic>> markSubscriptionDropMissed({
    required String subscriptionId,
    required String dropId,
  }) async {
    return _postSubscription(
      '/subscriptions/$subscriptionId/drops/$dropId/missed',
      const {},
    );
  }

  static Future<Map<String, dynamic>> getSellerSubscriptionBoard({
    String? date,
    String? kitchenSellerId,
  }) async {
    final query = <String, String>{};
    if (date != null && date.isNotEmpty) query['date'] = date;
    if (kitchenSellerId != null && kitchenSellerId.isNotEmpty) {
      query['kitchenSellerId'] = kitchenSellerId;
    }
    final uri = Uri.parse('$baseUrl/seller/subscriptions/board').replace(
      queryParameters: query.isEmpty ? null : query,
    );
    final response = await http.get(uri, headers: await _authHeaders());
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> deliverTodaySubscriptions({
    String? planId,
  }) async {
    return _postSubscription(
      '/seller/subscriptions/deliver-today',
      {if (planId != null) 'planId': planId},
    );
  }

  static Future<Map<String, dynamic>> cancelSellerSubscription(String id) async {
    return _postSubscription('/seller/subscriptions/$id/cancel', const {});
  }

  static Future<Map<String, dynamic>> updateAdminMealPlanSettings({
    String? subscriptionsMode,
    List<String>? subscriptionsAllowlist,
  }) async {
    final body = <String, dynamic>{};
    if (subscriptionsMode != null) body['subscriptionsMode'] = subscriptionsMode;
    if (subscriptionsAllowlist != null) {
      body['subscriptionsAllowlist'] = subscriptionsAllowlist;
    }
    final response = await http.patch(
      Uri.parse('$baseUrl/admin/settings'),
      headers: await _authHeaders(),
      body: jsonEncode(body),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(_decodeResponse(response) as Map);
    }
    _throwFromResponse(response);
  }

  static Future<Map<String, dynamic>> _postSubscription(
    String path,
    Map<String, dynamic> body,
  ) async {
    final response = await http.post(
      Uri.parse('$baseUrl$path'),
      headers: await _authHeaders(),
      body: jsonEncode(body),
    );
    if (response.statusCode == 200 || response.statusCode == 201) {
      final data = _decodeResponse(response);
      if (data is Map) return Map<String, dynamic>.from(data);
      return const {};
    }
    _throwFromResponse(response);
  }
}
