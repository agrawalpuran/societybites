import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import '../models/coupon.dart';
import '../models/data.dart';
import '../models/order_lifecycle.dart';
import '../services/api_service.dart';
import '../services/upi_payment_service.dart';
import '../widgets/upi_app_brand_icon.dart';
import '../web/web_breakpoints.dart';
import '../web/web_page_frame.dart';
import '../widgets/screen_loading_note.dart';

typedef PaymentApiCall = Future<Map<String, dynamic>> Function(String orderId);
typedef UpiLauncher = Future<bool> Function(Uri uri);
typedef UpiAvailabilityChecker = Future<bool> Function(Uri uri);

/// Navigator pop payload after the buyer marks UPI paid and the short
/// awaiting-seller pause completes.
class PaymentScreenPopResult {
  const PaymentScreenPopResult({required this.order});

  final Order order;

  static PaymentScreenPopResult? tryParse(Object? result) {
    if (result is PaymentScreenPopResult) return result;
    return null;
  }

  static bool shouldRefreshOrdersList(Object? result) {
    if (result == true) return true;
    if (result is PaymentScreenPopResult) return true;
    if (result == PaymentScreen.returnToOrdersTop) return true;
    return false;
  }

  static bool shouldReturnToOrdersTop(Object? result) {
    if (result is PaymentScreenPopResult) return true;
    if (result == PaymentScreen.returnToOrdersTop) return true;
    return false;
  }
}

class PaymentScreen extends StatefulWidget {
  const PaymentScreen({
    super.key,
    required this.order,
    this.fetchOrder,
    this.fetchPaymentInfo,
    this.markPaid,
    this.startCheckout,
    this.launchUpi,
    this.canLaunchUpi,
    this.pollInterval = const Duration(seconds: 8),
    this.awaitingSellerPause = const Duration(milliseconds: 300),
    this.packAlreadyActive = false,
    this.onBackToMealPlan,
  });

  /// Pop result after the buyer has marked a UPI payment and seen the
  /// awaiting-seller screen. Orders uses this to reload and sit at the top.
  static const returnToOrdersTop = 'return-to-orders-top';

  final Order order;
  final PaymentApiCall? fetchOrder;
  final PaymentApiCall? fetchPaymentInfo;
  final PaymentApiCall? markPaid;
  final PaymentApiCall? startCheckout;
  final UpiLauncher? launchUpi;
  final UpiAvailabilityChecker? canLaunchUpi;
  final Duration pollInterval;
  final Duration awaitingSellerPause;
  final bool packAlreadyActive;
  final VoidCallback? onBackToMealPlan;

  @override
  State<PaymentScreen> createState() => _PaymentScreenState();
}

class _PaymentScreenState extends State<PaymentScreen>
    with WidgetsBindingObserver {
  late Order _order;
  Timer? _pollTimer;
  Timer? _returnToOrdersTimer;
  bool _isMarking = false;
  bool _isLoadingUpi = true;
  bool _isRefreshingOrder = false;
  bool _isLeavingForProgress = false;
  String? _sellerUpiId;
  String? _sellerUpiDisplayName;
  String? _loadError;
  String? _upiLaunchError;
  String? _upiHandoffHint;
  String? _gatewayProvider;
  String? _gatewayUpiLink;
  String? _gatewayQrPayload;
  String? _gatewayError;
  bool _checkoutFailed = false;
  List<UpiAppOption> _availableApps = const [];

  bool get _checkoutRequired =>
      widget.startCheckout != null ||
      (widget.fetchPaymentInfo == null && widget.fetchOrder == null);

  bool get _isGateway => _gatewayProvider == 'cashfree';

  bool get _hasUpi => _sellerUpiId != null && isValidUpiId(_sellerUpiId!);

  bool get _showUpiAppShortcuts => shouldOfferUpiAppShortcuts(
    isWeb: kIsWeb,
    platform: defaultTargetPlatform,
  );

  bool get _isCashOrder =>
      (_order.paymentMethod ?? 'upi').toLowerCase() == 'cash';

  bool get _isPack => _order.isSubscriptionPack;

  String get _offlinePaidLabel => _isPack
      ? "I've paid the seller"
      : (_isCashOrder
            ? "I've arranged cash payment"
            : "I've paid / will pay at pickup");

  String get _awaitingBody {
    if (!_isPack) {
      return 'The seller will confirm this payment. Taking you back to Orders.';
    }
    if (widget.packAlreadyActive) {
      return 'The seller will confirm this payment.';
    }
    return 'The seller will confirm this payment. Your meal plan starts once they confirm.';
  }

  String get _packMealName {
    if (_order.items.isEmpty) return 'Meal plan';
    final name = _order.items.first.food.name.trim();
    return name.isEmpty ? 'Meal plan' : name;
  }

  String get _packMealsLine {
    if (_order.items.isEmpty) return '';
    final item = _order.items.first;
    return '${item.quantity} × ${formatRupee(item.unitPrice)}';
  }

  bool get _isAwaitingSeller =>
      _order.paymentStatus == 'buyer_marked_paid' &&
      isOpenPaymentStatus(_order.status);

  bool get _showUpiIntentButton => shouldOfferUpiIntent(
        isWeb: kIsWeb,
        platform: defaultTargetPlatform,
      );

  bool get _useUpiHandoff => shouldHandoffUpiCollect(
        platform: defaultTargetPlatform,
      );

  String get _sellerName {
    if (_sellerUpiDisplayName != null && _sellerUpiDisplayName!.isNotEmpty) {
      return _sellerUpiDisplayName!;
    }
    return _order.sellerLabel;
  }

  String get _amount => _order.upiPaymentAmount.toStringAsFixed(2);

  Widget _summaryLine(String label, String value, {bool emphasized = false}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: emphasized ? 16 : 13,
            color: emphasized
                ? const Color(0xFF101617)
                : const Color(0xFF6A7774),
            fontWeight: emphasized ? FontWeight.w700 : FontWeight.w600,
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: emphasized ? 22 : 15,
            color: emphasized
                ? const Color(0xFF0E5A47)
                : const Color(0xFF101617),
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }

  /// QR contents. App buttons do not launch this link; scanning it is a
  /// QR payment (mode 01), while opening it from the app would be an intent.
  Uri get _upiPaymentUri => buildUpiPaymentUri(
    upiId: _sellerUpiId ?? '',
    payeeName: _sellerName.trim().isEmpty ? 'SocietyEats seller' : _sellerName,
    amount: _order.upiPaymentAmount,
    transactionNote: _isPack
        ? 'SocietyEats Meal plan ${_order.orderId}'
        : 'SocietyEats Order ${_order.orderId}',
  );

  @override
  void initState() {
    super.initState();
    _order = widget.order;
    WidgetsBinding.instance.addObserver(this);
    _seedSellerUpiFromOrder();
    if (_hasUpi && !_checkoutRequired) {
      _isLoadingUpi = false;
      _scheduleUpiAppProbe();
    }
    unawaited(_bootstrapPaymentScreen());
    _pollTimer = Timer.periodic(widget.pollInterval, (_) => _refreshOrder());
  }

  void _seedSellerUpiFromOrder() {
    final embedded = _order.sellerUpiForOrder;
    if (embedded != null &&
        embedded.isNotEmpty &&
        isValidUpiId(embedded)) {
      _sellerUpiId = embedded;
    }
  }

  Future<void> _bootstrapPaymentScreen() async {
    final blockingLoad = !_hasUpi;
    if (blockingLoad && mounted) {
      setState(() {
        _isLoadingUpi = true;
        _loadError = null;
      });
    }
    try {
      final checkoutFuture = _startCheckout(_order.id);
      final results = await Future.wait<dynamic>([
        _fetchPaymentInfo(_order.id),
        _fetchOrder(_order.id),
        if (checkoutFuture != null) checkoutFuture,
      ]);
      if (!mounted) return;

      final paymentData = Map<String, dynamic>.from(results[0] as Map);
      final latest = Order.fromJson(results[1] as Map<String, dynamic>);
      final apiUpi = paymentData['sellerUpiId'] as String?;
      final session = checkoutFuture == null
          ? null
          : Map<String, dynamic>.from(results[2] as Map);

      setState(() {
        _order = latest;
        _checkoutFailed = false;
        _applyCheckout(session);
        _seedSellerUpiFromOrder();
        if (!_isGateway && apiUpi != null && apiUpi.trim().isNotEmpty) {
          _sellerUpiId = apiUpi.trim();
        }
        _sellerUpiDisplayName = paymentData['sellerUpiDisplayName'] as String?;
        _isLoadingUpi = false;
        _gatewayError = null;
      });

      if (!isOpenPaymentStatus(latest.status) ||
          isTerminalPaymentLeaveStatus(latest.status) ||
          (isPaymentFinished(latest.paymentStatus) &&
              !(session != null &&
                  session['paymentProvider'] == 'cashfree' &&
                  latest.paymentStatus == 'failed'))) {
        _leavePayment(true);
        return;
      }

      if (!_isGateway) _scheduleUpiAppProbe();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoadingUpi = false;
        if (_checkoutRequired) {
          _checkoutFailed = true;
          _loadError = 'Payment could not be started. Try again.';
        } else if (!_hasUpi) {
          _loadError = e.toString();
        }
      });
      if (!_checkoutRequired) _scheduleUpiAppProbe();
    }
  }

  void _scheduleUpiAppProbe() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_refreshAvailableApps());
    });
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _returnToOrdersTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshOrder();
    }
  }

  Future<Map<String, dynamic>> _fetchOrder(String orderId) {
    final fetch = widget.fetchOrder;
    return fetch != null ? fetch(orderId) : ApiService.getOrderById(orderId);
  }

  Future<Map<String, dynamic>> _fetchPaymentInfo(String orderId) {
    final fetch = widget.fetchPaymentInfo;
    return fetch != null
        ? fetch(orderId)
        : ApiService.getPaymentStatus(orderId: orderId);
  }

  Future<Map<String, dynamic>> _markOrderPaid(String orderId) {
    final mark = widget.markPaid;
    return mark != null
        ? mark(orderId)
        : ApiService.markOrderPaid(orderId: orderId);
  }

  Future<void> _refreshOrder() async {
    if (_isRefreshingOrder || _isLeavingForProgress) return;
    _isRefreshingOrder = true;
    try {
      final data = await _fetchOrder(_order.id);
      if (!mounted) return;

      final latest = Order.fromJson(data);
      final latestUpi = latest.sellerUpiForOrder;
      if (!isOpenPaymentStatus(latest.status) ||
          isTerminalPaymentLeaveStatus(latest.status)) {
        _order = latest;
        if (latestUpi != null && latestUpi.isNotEmpty) {
          _sellerUpiId = latestUpi;
        }
        _leavePayment(true);
        return;
      }
      if (isPaymentFinished(latest.paymentStatus)) {
        if (_isGateway && latest.paymentStatus == 'failed') {
          setState(() {
            _order = latest;
            _gatewayError = 'Payment was not completed. Try again.';
          });
          return;
        }
        _order = latest;
        if (latestUpi != null && latestUpi.isNotEmpty) {
          _sellerUpiId = latestUpi;
        }
        _leavePayment(true);
        return;
      }

      final nextUpi =
          latestUpi != null && latestUpi.isNotEmpty ? latestUpi : _sellerUpiId;
      final unchanged = latest.status == _order.status &&
          latest.paymentStatus == _order.paymentStatus &&
          latest.upiPaymentAmount == _order.upiPaymentAmount &&
          latest.orderId == _order.orderId &&
          nextUpi == _sellerUpiId;
      if (unchanged) {
        _order = latest;
        return;
      }

      setState(() {
        _order = latest;
        if (latestUpi != null && latestUpi.isNotEmpty) {
          _sellerUpiId = latestUpi;
        }
      });
    } catch (_) {
      // Keep the last server snapshot and retry on the next poll/resume.
    } finally {
      _isRefreshingOrder = false;
    }
  }

  Future<Map<String, dynamic>>? _startCheckout(String orderId) {
    if (widget.startCheckout != null) return widget.startCheckout!(orderId);
    if (widget.fetchPaymentInfo == null && widget.fetchOrder == null) {
      return ApiService.startPaymentCheckout(orderId);
    }
    return null;
  }

  void _applyCheckout(Map<String, dynamic>? session) {
    if (session == null) return;
    _gatewayProvider = session['paymentProvider'] as String?;
    _gatewayUpiLink = session['gatewayUpiLink'] as String?;
    _gatewayQrPayload = session['gatewayQrPayload'] as String?;
    if (session['paymentStatus'] == 'failed') {
      _gatewayError = 'Payment was not completed. Try again.';
    }
  }

  Future<void> _retryGatewayCheckout() async {
    setState(() {
      _checkoutFailed = false;
      _isLoadingUpi = true;
      _loadError = null;
      _gatewayError = null;
    });
    await _bootstrapPaymentScreen();
  }

  Future<void> _launchGatewayLink() async {
    final link = _gatewayUpiLink?.trim();
    if (link == null || link.isEmpty) return;
    try {
      setState(() => _upiLaunchError = null);
      final uri = Uri.parse(link);
      final launch = widget.launchUpi;
      final launched = launch != null
          ? await launch(uri)
          : await _launchUpiUri(uri);
      if (!launched && mounted) {
        setState(() => _upiLaunchError = _noUpiAppMessage);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _upiLaunchError = _noUpiAppMessage);
    }
  }

  Future<void> _loadPaymentInfo() async {
    setState(() {
      _isLoadingUpi = true;
      _loadError = null;
    });

    try {
      final data = await _fetchPaymentInfo(_order.id);
      if (!mounted) return;

      final apiUpi = data['sellerUpiId'] as String?;
      setState(() {
        if (apiUpi != null && apiUpi.trim().isNotEmpty) {
          _sellerUpiId = apiUpi.trim();
        }
        _sellerUpiDisplayName = data['sellerUpiDisplayName'] as String?;
        _isLoadingUpi = false;
      });
      _scheduleUpiAppProbe();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoadingUpi = false;
        // Keep any UPI already known from the order; only surface error if none.
        if (!_hasUpi) {
          _loadError = e.toString();
        }
      });
      _scheduleUpiAppProbe();
    }
  }

  static const _noUpiAppMessage =
      'No UPI app found. You can scan the QR code or copy the UPI ID instead.';

  Future<void> _launchUpiApp() async {
    if (!_hasUpi || _order.upiPaymentAmount <= 0) return;

    try {
      setState(() => _upiLaunchError = null);
      final uri = _upiPaymentUri;
      final launch = widget.launchUpi;
      final launched = launch != null
          ? await launch(uri)
          : await _launchUpiUri(uri);
      if (!launched && mounted) {
        setState(() => _upiLaunchError = _noUpiAppMessage);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _upiLaunchError = _noUpiAppMessage);
    }
  }

  Future<bool> _launchUpiUri(Uri uri) async {
    try {
      // launchUrl(Uri) calls uri.toString(), which turns %20 into +. Pass the
      // NPCI string through so GPay iOS keeps spaces in pn/tn.
      return await UrlLauncherPlatform.instance.launchUrl(
        upiLaunchString(uri),
        const LaunchOptions(mode: PreferredLaunchMode.externalApplication),
      );
    } catch (_) {
      return false;
    }
  }

  Future<bool> _canLaunchUpiUri(Uri uri) async {
    final checker = widget.canLaunchUpi;
    if (checker != null) return checker(uri);
    try {
      return await canLaunchUrl(uri);
    } catch (_) {
      return false;
    }
  }

  Future<void> _refreshAvailableApps() async {
    if (!_hasUpi || !_showUpiAppShortcuts) {
      if (mounted) setState(() => _availableApps = const []);
      return;
    }
    final apps = await getAvailableUpiApps(
      _upiPaymentUri,
      canLaunch: _canLaunchUpiUri,
      isWeb: kIsWeb,
      platform: defaultTargetPlatform,
    );
    if (!mounted) return;
    setState(() => _availableApps = apps);
  }

  Future<void> _launchSelectedUpiApp(UpiAppOption app) async {
    final resolved = app.resolvedLaunchUri;
    if (resolved == null || _order.upiPaymentAmount <= 0) return;
    // Pay intent disabled. GPay, PhonePe, and Paytm block a pay screen
    // opened by SocietyEats. Open the app only; the buyer pastes the UPI ID.
    // final launchUri = buildUpiAppLaunchUri(
    //   upiPayUri: _upiPaymentUri,
    //   target: launchTargetFromUri(resolved),
    //   transactionNote: _order.orderId,
    // );
    final launchUri = resolved;
    try {
      setState(() {
        _upiLaunchError = null;
        _upiHandoffHint = null;
      });
      try {
        final upiId = _sellerUpiId?.trim();
        if (upiId != null && upiId.isNotEmpty) {
          await Clipboard.setData(ClipboardData(text: upiId));
        }
      } catch (_) {
        // Opening the UPI app still works if copy is blocked.
      }
      final launch = widget.launchUpi;
      final launched = launch != null
          ? await launch(launchUri)
          : await _launchUpiUri(launchUri);
      if (!mounted) return;
      if (!launched) {
        setState(() => _upiLaunchError = _noUpiAppMessage);
        return;
      }
      setState(() {
        _upiHandoffHint = upiHandoffCopyHint(
          appName: app.displayName,
          amount: _amount,
        );
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _upiLaunchError = _noUpiAppMessage);
    }
  }

  Future<void> _copyUpiId() async {
    final upiId = _sellerUpiId?.trim();
    if (upiId == null || upiId.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: upiId));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        const SnackBar(
          content: Text('UPI ID copied'),
          duration: Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  void _leavePayment(Object? result) {
    if (!mounted || _isLeavingForProgress) return;
    _isLeavingForProgress = true;
    _returnToOrdersTimer?.cancel();
    Navigator.pop(context, result);
  }

  void _scheduleReturnToOrders() {
    _returnToOrdersTimer?.cancel();
    _returnToOrdersTimer = Timer(widget.awaitingSellerPause, () {
      _leavePayment(PaymentScreenPopResult(order: _order));
    });
  }

  Future<void> _markPaid({bool returnToOrders = false}) async {
    setState(() => _isMarking = true);
    try {
      final data = await _markOrderPaid(_order.id);
      if (!mounted) return;
      setState(() => _order = Order.fromJson(data));
      if (returnToOrders && _isAwaitingSeller) {
        _scheduleReturnToOrders();
        return;
      }
      await _refreshOrder();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Failed to mark payment: $e')));
    } finally {
      if (mounted) setState(() => _isMarking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (useWebMarketplaceLayout(context)) return _buildWebPayment();
    return centerOnWeb(
      context,
      Scaffold(
      backgroundColor: const Color(0xFFF8FAF9),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF8FAF9),
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: Color(0xFF101617)),
          onPressed: () => Navigator.pop(context, true),
        ),
        title: Text(
          _isPack ? 'Pay for meal plan' : 'Payment',
          style: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: Color(0xFF101617),
          ),
        ),
        centerTitle: true,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildOrderSummary(),
            const SizedBox(height: 28),
            if (_isAwaitingSeller)
              _buildAwaitingSeller()
            else if (_isLoadingUpi)
              const ScreenLoadingNote(message: 'Loading payment details…')
            else if (_checkoutFailed)
              _buildCheckoutError()
            else if (_isGateway) ...[
              _buildGatewayPanel(),
            ] else if (_hasUpi) ...[
              _buildQrSection(),
              const SizedBox(height: 16),
              _buildMarkPaidButton(
                label: "I've Paid via UPI",
                returnToOrders: !_isPack,
              ),
            ] else ...[
              _buildNoUpiMessage(),
              if (_loadError != null) ...[
                const SizedBox(height: 10),
                Text(
                  'Could not refresh seller UPI: $_loadError',
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFFD94F4F),
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
              const SizedBox(height: 16),
              // Cash / offline fallback — still let buyer notify seller.
              _buildMarkPaidButton(
                label: _offlinePaidLabel,
              ),
            ],
            const SizedBox(height: 30),
          ],
        ),
      ),
    ),
      maxWidth: 720,
    );
  }

  Widget _buildWebPayment() {
    return Scaffold(
      backgroundColor: webPageBackground,
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: webFrameMaxWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 28, 4),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Back',
                      onPressed: () => Navigator.pop(context, true),
                      icon: const Icon(Icons.arrow_back_rounded, color: webInk),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        _isPack ? 'Pay for meal plan' : 'Payment',
                        style: const TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w800,
                          color: webInk,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(28, 8, 28, 32),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final summary = _buildOrderSummary();
                      final pay = _webPayPanel();
                      if (constraints.maxWidth < 860) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            summary,
                            const SizedBox(height: 20),
                            pay,
                          ],
                        );
                      }
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: summary),
                          const SizedBox(width: 24),
                          Expanded(child: pay),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _webPayPanel() {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: webLine),
      ),
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_isAwaitingSeller)
              _buildAwaitingSeller()
            else if (_isLoadingUpi)
              const ScreenLoadingNote(message: 'Loading payment details…')
            else if (_checkoutFailed)
              _buildCheckoutError()
            else if (_isGateway) ...[
              _buildGatewayPanel(),
            ] else if (_hasUpi) ...[
              _buildQrSection(),
              const SizedBox(height: 16),
              _buildMarkPaidButton(
                label: "I've Paid via UPI",
                returnToOrders: !_isPack,
              ),
            ] else ...[
              _buildNoUpiMessage(),
              if (_loadError != null) ...[
                const SizedBox(height: 10),
                Text(
                  'Could not refresh seller UPI: $_loadError',
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFFD94F4F),
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
              const SizedBox(height: 16),
              _buildMarkPaidButton(
                label: _offlinePaidLabel,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildOrderSummary() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFEAEFED)),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Order',
                style: TextStyle(
                  fontSize: 13,
                  color: Color(0xFF6A7774),
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                _order.orderId,
                style: const TextStyle(
                  fontSize: 13,
                  color: Color(0xFF101617),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Pay to',
                style: TextStyle(
                  fontSize: 13,
                  color: Color(0xFF6A7774),
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                _sellerName,
                style: const TextStyle(
                  fontSize: 13,
                  color: Color(0xFF101617),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const Divider(height: 28, color: Color(0xFFEAEFED)),
          if (!_isPack &&
              _order.isPartnerDelivery &&
              _order.deliveryCharge > 0) ...[
            _summaryLine('Food', formatRupee(_order.subtotal)),
            const SizedBox(height: 8),
            _summaryLine(
              'Platform fee',
              formatRupee(_order.communityFee),
            ),
            if ((_order.couponDiscount ?? 0) > 0) ...[
              const SizedBox(height: 8),
              _summaryLine(
                _order.couponCode == null
                    ? 'Coupon'
                    : 'Coupon (${_order.couponCode})',
                '-${formatRupee(_order.couponDiscount!)}',
              ),
            ],
            const SizedBox(height: 8),
            _summaryLine(
              'Partner delivery',
              formatRupee(_order.deliveryCharge),
            ),
            const SizedBox(height: 8),
            _summaryLine(
              'Pay to seller',
              '₹$_amount',
              emphasized: true,
            ),
          ] else ...[
            if (_isPack) ...[
              _summaryLine('Meal plan', _packMealName),
              const SizedBox(height: 8),
              _summaryLine('Meals', _packMealsLine),
              const SizedBox(height: 8),
            ],
            Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Amount',
                style: TextStyle(
                  fontSize: 16,
                  color: Color(0xFF101617),
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                '₹$_amount',
                style: const TextStyle(
                  fontSize: 22,
                  color: Color(0xFF0E5A47),
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          ],
        ],
      ),
    );
  }

  Widget _buildAwaitingSeller() {
    return Container(
      key: const ValueKey('awaiting-seller-confirmation'),
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF8E8),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE8DFC0)),
      ),
      child: Column(
        children: [
          const Icon(
            Icons.hourglass_top_rounded,
            color: Color(0xFFB8860B),
            size: 30,
          ),
          const SizedBox(height: 10),
          const Text(
            'Awaiting seller confirmation',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: Color(0xFF7A5A20),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            _awaitingBody,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: Color(0xFF7A5A20),
              height: 1.4,
            ),
          ),
          if (_isPack && widget.onBackToMealPlan != null) ...[
            const SizedBox(height: 14),
            OutlinedButton(
              onPressed: widget.onBackToMealPlan,
              child: const Text('Back to my meal plan'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildCheckoutError() {
    return Column(
      children: [
        Text(
          _loadError ?? 'Payment could not be started. Try again.',
          textAlign: TextAlign.center,
          style: const TextStyle(color: Color(0xFFD94F4F)),
        ),
        const SizedBox(height: 8),
        TextButton(
          onPressed: _retryGatewayCheckout,
          child: const Text('Try again'),
        ),
      ],
    );
  }

  Widget _buildGatewayPanel() {
    final qr = _gatewayQrPayload?.trim();
    Widget? code;
    if (qr != null && qr.isNotEmpty) {
      if (qr.startsWith('upi://')) {
        code = QrImageView(
          key: ValueKey<String>(qr),
          data: qr,
          size: 220,
          backgroundColor: Colors.white,
        );
      } else if (qr.startsWith('data:image')) {
        final encoded = qr.split(',').last;
        code = Image.memory(
          base64Decode(encoded),
          width: 220,
          height: 220,
          errorBuilder: (context, error, stackTrace) => const SizedBox.shrink(),
        );
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Pay with Cashfree',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: Color(0xFF101617),
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'The amount is filled in. SocietyEats confirms the payment automatically.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: Color(0xFF6A7774),
            height: 1.4,
          ),
        ),
        if (code != null) ...[
          const SizedBox(height: 16),
          Center(child: code),
        ],
        const SizedBox(height: 16),
        if (_gatewayUpiLink != null && _gatewayUpiLink!.isNotEmpty)
          ElevatedButton(
            onPressed: _launchGatewayLink,
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF0E5A47),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            child: const Text('Open UPI app'),
          ),
        if (_upiLaunchError != null) ...[
          const SizedBox(height: 8),
          Text(
            _upiLaunchError!,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, color: Color(0xFFD94F4F)),
          ),
        ],
        const SizedBox(height: 12),
        Text(
          _gatewayError ?? 'Waiting for payment confirmation.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: _gatewayError == null
                ? const Color(0xFF6A7774)
                : const Color(0xFFD94F4F),
          ),
        ),
        if (_gatewayError != null) ...[
          const SizedBox(height: 8),
          TextButton(
            onPressed: _retryGatewayCheckout,
            child: const Text('Try again'),
          ),
        ],
      ],
    );
  }

  Widget _buildQrSection() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFEAEFED)),
      ),
      child: Column(
        children: [
          const Text(
            'Scan QR code to pay',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: Color(0xFF101617),
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Scan with any UPI app, including from another phone.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: Color(0xFF6A7774),
              height: 1.35,
            ),
          ),
          const SizedBox(height: 16),
          _UpiQrImage(
            data: upiLaunchString(_upiPaymentUri),
            onTap: _showUpiIntentButton ? _launchUpiApp : null,
          ),
          const SizedBox(height: 16),
          _buildOrDivider(),
          const SizedBox(height: 12),
          Text(
            _useUpiHandoff
                ? 'Copy the UPI ID and pay'
                : 'Pay using your UPI app',
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: Color(0xFF101617),
            ),
          ),
          const SizedBox(height: 10),
          _buildCopyUpiIdRow(),
          if (_availableApps.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final app in _availableApps) _buildUpiAppShortcut(app),
              ],
            ),
          ],
          if (_upiHandoffHint != null) ...[
            const SizedBox(height: 12),
            _buildUpiHandoffHint(),
          ],
          if (_upiLaunchError != null) ...[
            const SizedBox(height: 12),
            _buildUpiLaunchError(),
          ],
        ],
      ),
    );
  }

  Widget _buildUpiAppShortcut(UpiAppOption app) {
    return SizedBox(
      width: 72,
      child: Material(
        color: const Color(0xFFF5F7F6),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          key: ValueKey('upi-app-${app.id}'),
          onTap: () => _launchSelectedUpiApp(app),
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                UpiAppBrandIcon(appId: app.id, size: 32),
                const SizedBox(height: 4),
                Text(
                  app.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF101617),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCopyUpiIdRow() {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: const ValueKey('copy-upi-id'),
        onTap: _copyUpiId,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'UPI ID',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF6A7774),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _sellerUpiId ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        color: Color(0xFF101617),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Tooltip(
                message: 'Copy UPI ID',
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEEF4F2),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.copy_rounded,
                    size: 18,
                    color: Color(0xFF0E5A47),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildOrDivider() {
    return const Row(
      children: [
        Expanded(child: Divider(color: Color(0xFFE0E5E3))),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            'or',
            style: TextStyle(
              color: Color(0xFF8A9491),
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Expanded(child: Divider(color: Color(0xFFE0E5E3))),
      ],
    );
  }

  Widget _buildUpiHandoffHint() {
    return Container(
      key: const ValueKey('upi-handoff-hint'),
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFEEF4F2),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFC5D9D2)),
      ),
      child: Text(
        _upiHandoffHint!,
        style: const TextStyle(
          color: Color(0xFF0E5A47),
          fontSize: 13,
          fontWeight: FontWeight.w600,
          height: 1.35,
        ),
      ),
    );
  }

  Widget _buildUpiLaunchError() {
    return Container(
      key: const ValueKey('upi-launch-error'),
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF0F0),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFFFD4D4)),
      ),
      child: Text(
        _upiLaunchError!,
        style: const TextStyle(
          color: Color(0xFFD94F4F),
          fontSize: 13,
          fontWeight: FontWeight.w600,
          height: 1.35,
        ),
      ),
    );
  }

  Widget _buildNoUpiMessage() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF8E8),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE8DFC0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(
                Icons.warning_amber_rounded,
                color: Color(0xFFB8860B),
                size: 22,
              ),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'UPI not available yet',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF7A5A20),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            _isPack
                ? 'This seller has not added a UPI ID yet. Message the seller, pay them directly, then tap below once you have paid.'
                : _isCashOrder
                ? 'This order is set to cash. Pay the seller at pickup, then tap below so they can confirm.'
                : 'This seller has not added a UPI ID, so QR / UPI pay cannot be shown. '
                      'Contact them or pay at pickup, then tap below after you have paid.',
            style: const TextStyle(
              fontSize: 13,
              color: Color(0xFF7A5A20),
              fontWeight: FontWeight.w500,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMarkPaidButton({
    required String label,
    bool returnToOrders = false,
  }) {
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: OutlinedButton(
        onPressed: _isMarking
            ? null
            : () => _markPaid(returnToOrders: returnToOrders),
        style: OutlinedButton.styleFrom(
          side: const BorderSide(color: Color(0xFF0E5A47), width: 1.5),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        child: _isMarking
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Color(0xFF0E5A47),
                ),
              )
            : Text(
                label,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 16,
                  color: Color(0xFF0E5A47),
                ),
              ),
      ),
    );
  }
}

/// Rebuilds the QR painter only when the UPI payload string changes.
class _UpiQrImage extends StatefulWidget {
  const _UpiQrImage({required this.data, this.onTap});

  final String data;
  final VoidCallback? onTap;

  @override
  State<_UpiQrImage> createState() => _UpiQrImageState();
}

class _UpiQrImageState extends State<_UpiQrImage> {
  late Widget _qr;

  @override
  void initState() {
    super.initState();
    _qr = _buildQr(widget.data);
  }

  @override
  void didUpdateWidget(_UpiQrImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data != widget.data) {
      _qr = _buildQr(widget.data);
    }
  }

  Widget _buildQr(String data) {
    return RepaintBoundary(
      child: QrImageView(
        data: data,
        version: QrVersions.auto,
        size: 200,
        backgroundColor: Colors.white,
        eyeStyle: const QrEyeStyle(
          eyeShape: QrEyeShape.square,
          color: Color(0xFF0E5A47),
        ),
        dataModuleStyle: const QrDataModuleStyle(
          dataModuleShape: QrDataModuleShape.square,
          color: Color(0xFF101617),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: const ValueKey('upi-qr'),
      onTap: widget.onTap,
      child: _qr,
    );
  }
}
