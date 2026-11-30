import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../web/web_breakpoints.dart';
import '../web/web_page_frame.dart';
import '../widgets/app_header.dart';
import '../widgets/listing_image.dart';
import '../widgets/order_items_list.dart';
import '../widgets/order_fulfilment_banner.dart';
import '../widgets/partner_delivery_card.dart';
import '../models/data.dart';
import '../models/meal_plan.dart';
import '../models/kitchen_order_category.dart';
import '../models/order_lifecycle.dart';
import '../models/seller_order_history.dart';
import '../services/api_service.dart';
import '../services/deep_link_navigation.dart';
import '../services/deep_link_service.dart';
import '../services/order_push_coordinator.dart';
import '../services/push_notification_service.dart';
import '../widgets/order_lifecycle_dialogs.dart';
import '../services/my_listings_cache.dart';
import '../services/my_listings_prefetch.dart';
import '../services/seller_onboarding.dart';
import '../services/session_service.dart';
import '../widgets/preorder_widgets.dart';
import '../widgets/order_call_button.dart';
import '../widgets/seller_order_detail_sheet.dart';
import '../widgets/profile_menu_tile.dart';
import '../widgets/simple_time_picker.dart';
import '../widgets/requested_ready_summary.dart';
import '../widgets/meal_plan_widgets.dart';
import '../widgets/seller_insights_panel.dart';
import 'seller_meal_plans_screen.dart';
import 'seller_plan_board_screen.dart';
import '../widgets/content_skeleton.dart';
import '../widgets/pull_refresh_gate.dart';
import '../widgets/status_banner.dart';
import 'add_listing_screen.dart';
import 'add_listing_type_screen.dart';
import 'my_listings_screen.dart';
import 'preorder_detail_screen.dart';
import 'seller_preorders_screen.dart';
import 'seller_feedback_screen.dart';
import 'seller_older_orders_screen.dart';
import 'seller_enable_welcome_screen.dart';
import 'seller_payment_reconciliation_screen.dart';

class SellerDashboardScreen extends StatefulWidget {
  const SellerDashboardScreen({
    super.key,
    this.priorityOrderId,
    this.onInitialLoadSettled,
    this.onKitchenAttentionCount,
    this.onListingCreated,
    this.onStartSelling,
    this.fetchOrders,
    this.fetchCampaigns,
    this.fetchMealPlans,
    this.kitchenSellerId,
    this.readOnly = false,
    this.oversightStoreName,
  });

  /// From notification tap — fetch this order before the kitchen list returns.
  final String? priorityOrderId;

  /// Fired once when the first orders load finishes (success or failure).
  final VoidCallback? onInitialLoadSettled;

  /// Pending seller orders that still need accept/reject.
  final ValueChanged<int>? onKitchenAttentionCount;

  /// Returns the main shell to Home after a new regular listing is created.
  final VoidCallback? onListingCreated;

  /// First-time selling from My Kitchen. Production uses MainShell.
  final VoidCallback? onStartSelling;

  /// Test seam. Production uses [ApiService.getOrders].
  final Future<List<Map<String, dynamic>>> Function()? fetchOrders;

  /// Test seam. Production uses [ApiService.getPreOrderCampaigns].
  final Future<List<Map<String, dynamic>>> Function()? fetchCampaigns;

  /// Test seam. When order loading is already faked and this is null, the meal-plan card stays hidden.
  final Future<SellerMealPlansHome?> Function()? fetchMealPlans;

  /// When set, load this kitchen (owner oversight). Null = caller's own kitchen.
  final String? kitchenSellerId;

  /// Owner view-only: hide accept/reject and listing management.
  final bool readOnly;

  /// Shown in the view-only banner (store / manager name).
  final String? oversightStoreName;

  @override
  SellerDashboardScreenState createState() => SellerDashboardScreenState();
}

class SellerDashboardScreenState extends State<SellerDashboardScreen> {
  List<Order> _activeOrders = [];
  List<Order> _pastOrders = [];
  bool _hasOlderPast = false;
  bool _hasOlderActive = false;
  int _pendingAttentionCount = 0;
  bool _isLoading = true;
  bool _hasSuccessfullyLoaded = false;
  String? _error;
  Map<String, dynamic> _stats = {};
  List<PreOrderCampaign> _preOrderCampaigns = [];
  bool _preOrdersLoading = false;
  bool _preOrdersLoadRequested = false;
  bool _dashboardVisited = false;
  bool _statsLoadRequested = false;
  bool _ordersSlow = false;
  bool _preOrdersSlow = false;
  Timer? _ordersSlowTimer;
  Timer? _preOrdersSlowTimer;
  Timer? _ordersBackgroundRefreshTimer;
  Timer? _partnerStatusPoll;
  bool _didNotifyInitialSettle = false;
  int _ordersLoadGen = 0;
  final _pullRefresh = PullRefreshGate();
  bool _ordersRefreshInFlight = false;
  final Set<String> _incomingSeedIds = {};

  /// 0 = Orders, 1 = Dashboard. Orders is the default My Kitchen landing tab.
  int _areaTab = 0;

  /// 0 = Active, 1 = Past
  int _ordersTab = 0;

  KitchenOrderCategory _kitchenFilter = KitchenOrderCategory.orders;
  String? _role;
  bool _roleLoaded = false;
  bool _sellerWarmStarted = false;
  bool _listingAssetsPrecacheScheduled = false;
  bool _sellerWelcomePopupInFlight = false;

  bool get _isOversight {
    final kitchenId = widget.kitchenSellerId?.trim() ?? '';
    return widget.readOnly && kitchenId.isNotEmpty;
  }

  String? get _kitchenSellerId {
    final kitchenId = widget.kitchenSellerId?.trim() ?? '';
    return kitchenId.isEmpty ? null : kitchenId;
  }

  /// Own kitchen seller, or owner viewing another kitchen.
  bool get _canSell =>
      _isOversight || _role == 'seller' || _role == 'super_admin';

  /// Accept / reject / listing management — not for owner oversight.
  bool get _canOperate => !_isOversight && (_role == 'seller' || _role == 'super_admin');

  @override
  void initState() {
    super.initState();
    _loadRole();
    unawaited(_primeOrdersFromPush());
    _loadOrders();
  }

  @override
  void dispose() {
    _ordersSlowTimer?.cancel();
    _preOrdersSlowTimer?.cancel();
    _ordersBackgroundRefreshTimer?.cancel();
    _partnerStatusPoll?.cancel();
    super.dispose();
  }

  /// After messages, refresh badges without replacing the whole kitchen list.
  Future<void> _scheduleBackgroundOrdersRefresh() async {
    _ordersBackgroundRefreshTimer?.cancel();
    _ordersBackgroundRefreshTimer = Timer(const Duration(milliseconds: 500), () {
      if (mounted) unawaited(refreshUnread());
    });
  }

  void _armSlowTimer({
    required Timer? timer,
    required void Function(Timer?) store,
    required bool Function() stillWaiting,
    required void Function() markSlow,
  }) {
    timer?.cancel();
    final next = Timer(loadSlowThreshold, () {
      if (!mounted || !stillWaiting()) return;
      setState(markSlow);
    });
    store(next);
  }

  bool get isLoadInProgress => _isLoading || _ordersRefreshInFlight;
  bool get hasSuccessfullyLoaded => _hasSuccessfullyLoaded;

  /// Called by MainShell on failed first-load retry, app resume, and FCM.
  void refresh({bool lightweight = false}) {
    if (lightweight) {
      unawaited(refreshUnread());
      return;
    }
    _loadRole();
    _loadOrders();
    if (_statsLoadRequested) unawaited(_loadStats());
    if (_preOrdersLoadRequested) unawaited(_loadPreOrders());
  }

  /// Fast path when opening My Kitchen from a push — show the order before buckets load.
  Future<void> prefetchOrdersFromPush({String? focusOrderId}) async {
    await _primeOrdersFromPush(focusOrderId: focusOrderId);
  }

  /// Insert a new-order overlay fetch into Kitchen immediately (before buckets).
  void seedIncomingOrder(Order order) {
    if (!mounted) return;
    _incomingSeedIds.add(order.id);
    _mergeKitchenOrder(order);
    if (!_hasSuccessfullyLoaded) {
      setState(() {
        _isLoading = false;
        _hasSuccessfullyLoaded = true;
        _error = null;
      });
    }
    _ordersSlowTimer?.cancel();
    showKitchenOrders();
  }

  Future<void> _primeOrdersFromPush({String? focusOrderId}) async {
    if (widget.fetchOrders != null) return;
    await OrderPushCoordinator.hydrateFromStore();
    final sellerId = await SessionService.getUserId();
    final ids = <String>{};
    final focus = focusOrderId ?? widget.priorityOrderId;
    if (focus != null && focus.isNotEmpty) ids.add(focus);
    for (final hint in OrderPushCoordinator.pendingHints) {
      if (!orderPushHintTargetsSellerKitchen(hint)) continue;
      if (hint.orderId.isNotEmpty) ids.add(hint.orderId);
    }
    if (ids.isEmpty) return;

    final missing = ids.where(_orderIdMissing).toList();
    if (missing.isEmpty) {
      _applyPendingPushHints();
      return;
    }

    try {
      final fetched = await Future.wait(
        missing.map((id) async {
          try {
            return await ApiService.getOrderById(id);
          } catch (_) {
            return null;
          }
        }),
      );
      if (!mounted) return;

      var inserted = false;
      for (final json in fetched) {
        if (json == null) continue;
        final order = Order.fromJson(json);
        if (!order.isSellerKitchenOrderFor(sellerId)) continue;
        _incomingSeedIds.add(order.id);
        _mergeOrderFromPrefetch(order, sellerUserId: sellerId);
        inserted = true;
      }
      if (!inserted) return;

      setState(() {
        _isLoading = false;
        _hasSuccessfullyLoaded = true;
        _error = null;
      });
      _ordersSlowTimer?.cancel();
      _publishKitchenAttention();
      _applyPendingPushHints();
    } catch (_) {}
  }

  bool _orderIdMissing(String id) {
    return !_activeOrders.any((order) => order.id == id) &&
        !_pastOrders.any((order) => order.id == id);
  }

  void _mergeOrderFromPrefetch(Order updated, {String? sellerUserId}) {
    if (!updated.isSellerKitchenOrderFor(sellerUserId)) return;
    final staysActive = isSellerRecentOpenOrder(
      isTerminal: updated.isTerminal,
      createdAt: updated.createdAt,
      completedAt: updated.completedAt,
      cancelledAt: updated.cancelledAt,
      rejectedAt: updated.rejectedAt,
    );
    if (updated.isTerminal && !staysActive) {
      _pastOrders = [
        updated,
        ..._pastOrders.where((order) => order.id != updated.id),
      ];
      _activeOrders =
          _activeOrders.where((order) => order.id != updated.id).toList();
      return;
    }
    _pastOrders =
        _pastOrders.where((order) => order.id != updated.id).toList();
    final index = _activeOrders.indexWhere((order) => order.id == updated.id);
    if (index >= 0) {
      final next = [..._activeOrders];
      next[index] = updated;
      _activeOrders = next;
    } else {
      _activeOrders = [updated, ..._activeOrders];
    }
    _pendingAttentionCount = _activeOrders
        .where((order) => order.status == 'pending')
        .length;
  }

  void applyPushHints(List<OrderPushHint> hints) {
    if (hints.isEmpty || !mounted) return;
    final pending = OrderPushCoordinator.pendingHints;
    final toApply = pending.isNotEmpty ? pending : hints;
    setState(() {
      _activeOrders = applyOrderPushHints(_activeOrders, toApply);
      _pastOrders = applyOrderPushHints(_pastOrders, toApply);
      _isLoading = false;
      _hasSuccessfullyLoaded = true;
    });
    OrderPushCoordinator.clearHintsReconciled([
      ..._activeOrders,
      ..._pastOrders,
    ]);
    _publishKitchenAttention();
  }

  void _applyPendingPushHints() {
    final hints = OrderPushCoordinator.pendingHints;
    if (hints.isNotEmpty) applyPushHints(hints);
  }

  /// Silent kitchen sync: status, new orders, and unread — not just badges.
  /// iOS often misses foreground FCM, so this poll is the live-update path.
  Future<void> refreshUnread() async {
    if (!_hasSuccessfullyLoaded) return;
    final seen = <String>{
      ..._activeOrders.map((order) => order.id),
      ..._pastOrders.map((order) => order.id),
    };
    await _loadOrders();
    if (!mounted) return;
    _alertForNewlyArrivedKitchenOrders(seen);
  }

  void _alertForNewlyArrivedKitchenOrders(Set<String> previouslySeen) {
    final present = PushNotificationService.onIncomingSellerOrder;
    if (present == null) return;
    final now = DateTime.now();
    Order? newest;
    for (final order in _activeOrders) {
      if (previouslySeen.contains(order.id) || order.isTerminal) continue;
      if (order.status != 'pending' && order.status != 'accepted') continue;
      final created = order.createdAt;
      if (created != null &&
          now.difference(created) > const Duration(minutes: 8)) {
        continue;
      }
      if (newest == null ||
          (order.createdAt != null &&
              newest.createdAt != null &&
              order.createdAt!.isAfter(newest.createdAt!)) ||
          (order.createdAt != null && newest.createdAt == null)) {
        newest = order;
      }
    }
    if (newest == null) return;
    present(newest.id, newest.orderId);
  }

  /// Bottom-nav entry into My Kitchen always lands on seller orders.
  void showKitchenOrders() {
    _loadRole();
    if (!mounted || _areaTab == 0) return;
    setState(() => _areaTab = 0);
  }

  /// After first-time enable selling, shows a one-shot welcome on My Kitchen.
  void showNewSellerWelcomeIfPending() {
    if (!SellerOnboarding.peekPendingKitchenWelcome()) return;
    unawaited(_loadRole());
    _tryShowPendingKitchenWelcome();
  }

  void _tryShowPendingKitchenWelcome() {
    if (_sellerWelcomePopupInFlight ||
        !_canSell ||
        !SellerOnboarding.peekPendingKitchenWelcome()) {
      return;
    }
    if (!SellerOnboarding.consumePendingKitchenWelcome()) return;
    _sellerWelcomePopupInFlight = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_presentSellerWelcomePopup());
    });
  }

  Future<void> _presentSellerWelcomePopup() async {
    if (!mounted) {
      _sellerWelcomePopupInFlight = false;
      return;
    }
    try {
      final openListing = await SellerEnableWelcomeScreen.show(context);
      if (!mounted) return;
      if (openListing) {
        await _openAddListing();
      }
    } finally {
      if (mounted) {
        _sellerWelcomePopupInFlight = false;
      }
    }
  }

  Future<void> _loadRole() async {
    final role = await SessionService.getRole();
    if (!mounted) return;
    if (_roleLoaded && role == _role) {
      _tryShowPendingKitchenWelcome();
      return;
    }
    setState(() {
      _role = role;
      _roleLoaded = true;
    });
    _warmSellerSurfaces(role);
    _tryShowPendingKitchenWelcome();
  }

  void _warmSellerSurfaces(String? role) {
    if (_isOversight) return;
    if (role != 'seller' && role != 'super_admin') return;
    if (!_sellerWarmStarted) {
      _sellerWarmStarted = true;
      unawaited(_warmListingsCacheWhenReady());
      unawaited(SellerOnboarding.refreshListingGateCache());
    }
    _scheduleListingAssetPrecacheOnce();
  }

  Future<void> _warmListingsCacheWhenReady() async {
    final societyId = await SessionService.getSocietyId();
    if (societyId == null || societyId.isEmpty) return;
    try {
      await MyListingsPrefetch.warm();
      if (mounted) setState(() {});
    } catch (_) {}
  }

  void _scheduleListingAssetPrecacheOnce() {
    if (_listingAssetsPrecacheScheduled) return;
    _listingAssetsPrecacheScheduled = true;
    // Web debug can serve assets slightly after the first frame (preload path).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_precacheAddListingAssetsSafely());
    });
  }

  Future<void> _precacheAddListingAssetsSafely() async {
    if (!mounted) return;
    if (kIsWeb && kDebugMode) return;

    const assets = [
      'assets/images/available_now.jpg',
      'assets/images/made_to_order.jpg',
      'assets/images/pre_order.jpg',
    ];
    for (final asset in assets) {
      if (!mounted) return;
      await precacheImage(AssetImage(asset), context).catchError((_) {});
    }
  }

  Future<void> _startSelling() async {
    if (widget.onStartSelling != null) {
      widget.onStartSelling!();
      return;
    }
    try {
      final enabled = await SellerOnboarding.startSelling(context);
      if (!enabled || !mounted) return;
      await _loadRole();
      await _refreshDashboard();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not enable selling: $error')),
      );
    }
  }

  List<KitchenOrderCategory> get _visibleKitchenCategories {
    final List<FoodItem> listings =
        MyListingsCache.hasSnapshot ? MyListingsCache.listings : const [];
    final cats = visibleKitchenCategories(
      orders: [..._activeOrders, ..._pastOrders],
      campaigns: _preOrderCampaigns,
      listings: listings,
    );
    // Pre-order campaigns API is principal-scoped; skip in owner oversight.
    if (_isOversight) {
      return cats
          .where((c) => c != KitchenOrderCategory.preorders)
          .toList(growable: false);
    }
    return cats;
  }

  KitchenOrderCategory? get _resolvedKitchenCategory => resolveKitchenCategory(
        visible: _visibleKitchenCategories,
        selected: _kitchenFilter,
      );

  List<Order> _ordersForCategory(List<Order> source) {
    return ordersForKitchenCategory(
      source: source,
      selected: _resolvedKitchenCategory,
      visible: _visibleKitchenCategories,
    );
  }

  int _actionCountForCategory(KitchenOrderCategory category) {
    return kitchenCategoryActionCount(
      category: category,
      orders: _activeOrders,
      visible: _visibleKitchenCategories,
      needsAction: (order) => orderNeedsSellerAction(
        status: order.status,
        paymentStatus: order.paymentStatus,
        paymentMethod: order.paymentMethod,
      ),
    );
  }

  int get _activeActionCount => _ordersForCategory(_activeOrders)
      .where(
        (order) => orderNeedsSellerAction(
          status: order.status,
          paymentStatus: order.paymentStatus,
          paymentMethod: order.paymentMethod,
        ),
      )
      .length;

  bool get _showPreOrdersSection {
    final visible = _visibleKitchenCategories;
    if (!visible.contains(KitchenOrderCategory.preorders)) return false;
    if (visible.length <= 1) return true;
    return _resolvedKitchenCategory == KitchenOrderCategory.preorders;
  }

  bool get _showKitchenOrderList {
    if (_resolvedKitchenCategory != KitchenOrderCategory.preorders) {
      return true;
    }
    if (_ordersForCategory(_activeOrders).isNotEmpty ||
        _ordersForCategory(_pastOrders).isNotEmpty) {
      return true;
    }
    if (_preOrdersLoading) return false;
    return _preOrderCampaigns.isEmpty;
  }

  Future<void> _loadPreOrders() async {
    if (_isOversight) {
      if (mounted) {
        setState(() {
          _preOrderCampaigns = [];
          _preOrdersLoading = false;
          _preOrdersSlow = false;
        });
      }
      return;
    }
    _preOrdersLoadRequested = true;
    _preOrdersSlow = false;
    _armSlowTimer(
      timer: _preOrdersSlowTimer,
      store: (timer) => _preOrdersSlowTimer = timer,
      stillWaiting: () => _preOrdersLoading,
      markSlow: () => _preOrdersSlow = true,
    );
    try {
      List<Map<String, dynamic>> raw;
      final injected = widget.fetchCampaigns;
      if (injected != null) {
        raw = await injected();
      } else {
        final societyId = await SessionService.getSocietyId();
        if (societyId == null || societyId.isEmpty) {
          _preOrdersSlowTimer?.cancel();
          if (mounted) {
            setState(() {
              _preOrderCampaigns = [];
              _preOrdersLoading = false;
              _preOrdersSlow = false;
            });
          }
          return;
        }
        final sellerId = await SessionService.getUserId();
        if (sellerId == null) {
          _preOrdersSlowTimer?.cancel();
          return;
        }
        raw = await ApiService.getPreOrderCampaigns(
          societyId: societyId,
          sellerId: sellerId,
        );
      }
      final campaigns = await Future.wait(
        raw.map((json) async {
          final campaign = PreOrderCampaign.fromJson(json);
          if (injected != null) return campaign;
          try {
            final summary = PreOrderSummary.fromJson(
              await ApiService.getPreOrderSummary(campaign.id),
            );
            return PreOrderCampaign(
              id: campaign.id,
              title: campaign.title,
              description: campaign.description,
              coverImageUrl: campaign.coverImageUrl,
              status: summary.status,
              orderOpenAt: campaign.orderOpenAt,
              orderCutoffAt: campaign.orderCutoffAt,
              fulfilmentAt: campaign.fulfilmentAt,
              offeredFulfilmentMethods: campaign.offeredFulfilmentMethods,
              defaultDeliveryCharge: campaign.defaultDeliveryCharge,
              products: campaign.products,
              totalOrders: summary.totalOrders,
              totalItems: summary.totalItems,
              foodSubtotal: summary.foodSubtotal,
            );
          } catch (_) {
            return campaign;
          }
        }),
      );
      _preOrdersSlowTimer?.cancel();
      campaigns.removeWhere((campaign) => !campaignShowsInKitchen(campaign));
      campaigns.sort((a, b) {
        const rank = {'open': 0, 'draft': 1, 'closed': 2};
        final statusCompare = (rank[campaignDisplayStatus(a)] ?? 3).compareTo(
          rank[campaignDisplayStatus(b)] ?? 3,
        );
        return statusCompare != 0
            ? statusCompare
            : a.fulfilmentAt.compareTo(b.fulfilmentAt);
      });
      if (!mounted) return;
      setState(() {
        _preOrderCampaigns = campaigns.take(2).toList();
        _preOrdersLoading = false;
        _preOrdersSlow = false;
      });
    } catch (_) {
      _preOrdersSlowTimer?.cancel();
      if (mounted) {
        setState(() {
          _preOrdersLoading = false;
          _preOrdersSlow = false;
        });
      }
    }
  }

  Future<void> _createPreOrderCatalog() async {
    final canList = await SellerOnboarding.ensureCanCreateListing(context);
    if (!canList || !mounted) return;
    final created = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => const AddListingScreen(
          catalogType: listingCatalogPreorder,
        ),
      ),
    );
    if (created == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Catalog item saved. Add it to a campaign when you are ready.',
          ),
        ),
      );
    }
  }

  void _selectAreaTab(int index) {
    setState(() {
      _areaTab = index;
      if (index == 1) _dashboardVisited = true;
    });
    if (index == 1) unawaited(_ensureStats());
  }

  void _selectKitchenCategory(KitchenOrderCategory category) {
    setState(() {
      _kitchenFilter = category;
      if (category == KitchenOrderCategory.preorders &&
          !_preOrdersLoadRequested) {
        _preOrdersLoading = true;
      }
    });
    if (category == KitchenOrderCategory.preorders) {
      unawaited(_ensurePreOrders());
    }
  }

  Future<void> _ensurePreOrders() async {
    if (_preOrdersLoadRequested) return;
    _preOrdersLoadRequested = true;
    await _loadPreOrders();
  }

  Future<void> _ensureStats() async {
    if (_statsLoadRequested) return;
    _statsLoadRequested = true;
    await _loadStats();
  }

  Future<void> _refreshDashboard() async {
    if (_areaTab == 1) {
      await _loadStats();
      return;
    }
    await _loadOrders();
    if (_preOrdersLoadRequested) await _loadPreOrders();
  }

  Future<void> _loadStats() async {
    try {
      final stats = await ApiService.getSellerStats(
        kitchenSellerId: _kitchenSellerId,
      );
      if (!mounted) return;
      setState(() => _stats = stats);
    } catch (_) {}
  }

  void _syncPartnerStatusPoll() {
    final waiting = _activeOrders.any(
      (order) => order.partnerDelivery?.isInFlight == true,
    );
    if (!waiting) {
      _partnerStatusPoll?.cancel();
      _partnerStatusPoll = null;
      return;
    }
    _partnerStatusPoll ??= Timer.periodic(const Duration(seconds: 12), (_) {
      if (!mounted || _ordersRefreshInFlight) return;
      unawaited(_loadOrders());
    });
  }

  Future<void> _loadOrders() async {
    final gen = ++_ordersLoadGen;
    final showSpinner = !_hasSuccessfullyLoaded;
    _ordersRefreshInFlight = true;
    _ordersSlow = false;
    _armSlowTimer(
      timer: _ordersSlowTimer,
      store: (timer) => _ordersSlowTimer = timer,
      stillWaiting: () => _isLoading || _ordersRefreshInFlight,
      markSlow: () => _ordersSlow = true,
    );
    if (showSpinner) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    } else if (mounted) {
      setState(() => _error = null);
    }

    try {
      late List<Order> active;
      late List<Order> past;
      var hasOlderPast = false;
      var hasOlderActive = false;
      var pendingAttention = 0;
      final injected = widget.fetchOrders;
      if (injected != null) {
        final parsed = (await injected()).map(Order.fromJson).toList();
        active = parsed
            .where(
              (order) => isSellerRecentOpenOrder(
                isTerminal: order.isTerminal,
                createdAt: order.createdAt,
                completedAt: order.completedAt,
                cancelledAt: order.cancelledAt,
                rejectedAt: order.rejectedAt,
              ),
            )
            .toList();
        past = parsed
            .where(
              (order) => isSellerRecentPastOrder(
                isTerminal: order.isTerminal,
                completedAt: order.completedAt,
                cancelledAt: order.cancelledAt,
                rejectedAt: order.rejectedAt,
                createdAt: order.createdAt,
              ),
            )
            .toList();
        hasOlderPast = parsed.any(
          (order) => isSellerOlderPastOrder(
            isTerminal: order.isTerminal,
            completedAt: order.completedAt,
            cancelledAt: order.cancelledAt,
            rejectedAt: order.rejectedAt,
            createdAt: order.createdAt,
          ),
        );
        hasOlderActive = parsed.any(
          (order) =>
              !order.isTerminal &&
              !isSellerRecentOpenOrder(
                isTerminal: order.isTerminal,
                createdAt: order.createdAt,
                completedAt: order.completedAt,
                cancelledAt: order.cancelledAt,
                rejectedAt: order.rejectedAt,
              ),
        );
        pendingAttention =
            parsed.where((order) => order.status == 'pending').length;
      } else {
        final pages = await Future.wait([
          ApiService.getSellerOrderBucket(
            scope: 'active',
            kitchenSellerId: _kitchenSellerId,
          ),
          ApiService.getSellerOrderBucket(
            scope: 'recent_past',
            kitchenSellerId: _kitchenSellerId,
          ),
        ]);
        active = pages[0].orders.map(Order.fromJson).toList();
        past = pages[1].orders.map(Order.fromJson).toList();
        hasOlderActive = pages[0].hasOlder;
        hasOlderPast = pages[1].hasOlder;
        pendingAttention = pages[0].pendingCount;
      }

      if (!mounted || gen != _ordersLoadGen) return;

      active = _mergeOrderListsPreservingDetails(_activeOrders, active);
      past = _mergeOrderListsPreservingDetails(_pastOrders, past);
      active = applyOrderPushHints(active, OrderPushCoordinator.pendingHints);
      past = applyOrderPushHints(past, OrderPushCoordinator.pendingHints);
      final retained = _retainIncomingSeeds(active, past);
      active = retained.active;
      past = retained.past;

      setState(() {
        _activeOrders = active;
        _pastOrders = past;
        _hasOlderPast = hasOlderPast;
        _hasOlderActive = hasOlderActive;
        _pendingAttentionCount = pendingAttention;
        _isLoading = false;
        _hasSuccessfullyLoaded = true;
        _ordersRefreshInFlight = false;
        _ordersSlow = false;
      });
      _ordersSlowTimer?.cancel();
      _publishKitchenAttention();
      OrderPushCoordinator.clearHintsReconciled([...active, ...past]);
      _applyPendingPushHints();
      unawaited(_retryMissingPushOrders());
      _syncPartnerStatusPoll();
    } catch (e) {
      if (!mounted || gen != _ordersLoadGen) return;

      _ordersSlowTimer?.cancel();
      setState(() {
        _error = ApiService.userFacingError(e);
        _isLoading = false;
        _ordersRefreshInFlight = false;
        _ordersSlow = false;
      });
    }
    _notifyInitialLoadSettled();
  }

  Set<String> _pushFocusOrderIds() {
    final ids = <String>{..._incomingSeedIds};
    final focus = widget.priorityOrderId?.trim() ?? '';
    if (focus.isNotEmpty) ids.add(focus);
    for (final hint in OrderPushCoordinator.pendingHints) {
      if (!orderPushHintTargetsSellerKitchen(hint)) continue;
      if (hint.orderId.isNotEmpty) ids.add(hint.orderId);
    }
    return ids;
  }

  Future<void> _retryMissingPushOrders() async {
    if (widget.fetchOrders != null) return;
    final sellerId = await SessionService.getUserId();
    for (var attempt = 0; attempt < 4; attempt++) {
      if (!mounted) return;
      if (attempt > 0) {
        await Future<void>.delayed(Duration(milliseconds: 350 * attempt));
        if (!mounted) return;
      }
      final missing = _pushFocusOrderIds().where(_orderIdMissing).toList();
      if (missing.isEmpty) return;
      var inserted = false;
      for (final id in missing) {
        if (!_orderIdMissing(id)) continue;
        try {
          final json = await ApiService.getOrderById(id);
          final order = Order.fromJson(json);
          if (!order.isSellerKitchenOrderFor(sellerId)) continue;
          _incomingSeedIds.add(order.id);
          _mergeOrderFromPrefetch(order, sellerUserId: sellerId);
          inserted = true;
        } catch (_) {}
      }
      if (!inserted || !mounted) continue;
      setState(() {
        _isLoading = false;
        _hasSuccessfullyLoaded = true;
        _error = null;
      });
      _publishKitchenAttention();
    }
  }

  ({List<Order> active, List<Order> past}) _retainIncomingSeeds(
    List<Order> active,
    List<Order> past,
  ) {
    if (_incomingSeedIds.isEmpty) return (active: active, past: past);
    final present = <String>{
      ...active.map((order) => order.id),
      ...past.map((order) => order.id),
    };
    var nextActive = active;
    for (final id in _incomingSeedIds) {
      if (present.contains(id)) continue;
      final seeded = _findOrder(id);
      if (seeded == null || seeded.isTerminal) continue;
      nextActive = [
        seeded,
        ...nextActive.where((order) => order.id != id),
      ];
    }
    _incomingSeedIds.removeWhere(present.contains);
    return (active: nextActive, past: past);
  }

  Order? _findOrder(String id) {
    for (final order in _activeOrders) {
      if (order.id == id) return order;
    }
    for (final order in _pastOrders) {
      if (order.id == id) return order;
    }
    return null;
  }

  void _mergeKitchenOrder(Order updated) {
    final prior = _findOrder(updated.id);
    if (prior != null) {
      updated = Order.mergePreservingDetails(prior, updated);
    }
    _upsertOrder(updated, bumpLoadGen: false);
  }

  List<Order> _mergeOrderListsPreservingDetails(
    List<Order> prior,
    List<Order> incoming,
  ) {
    final byId = {for (final order in prior) order.id: order};
    return incoming
        .map(
          (order) => byId.containsKey(order.id)
              ? OrderPushCoordinator.reconcileServerOrder(byId[order.id]!, order)
              : order,
        )
        .toList();
  }

  void _upsertOrder(Order updated, {bool bumpLoadGen = true}) {
    if (!mounted) return;
    if (bumpLoadGen) _ordersLoadGen++;
    setState(() {
      // A just-finished order keeps its place in Active for the grace period,
      // so the seller sees the outcome instead of it vanishing into Past.
      final staysActive = isSellerRecentOpenOrder(
        isTerminal: updated.isTerminal,
        createdAt: updated.createdAt,
        completedAt: updated.completedAt,
        cancelledAt: updated.cancelledAt,
        rejectedAt: updated.rejectedAt,
      );
      if (updated.isTerminal && !staysActive) {
        _activeOrders =
            _activeOrders.where((order) => order.id != updated.id).toList();
        _pastOrders = [
          updated,
          ..._pastOrders.where((order) => order.id != updated.id),
        ];
        if (updated.isRejected) _ordersTab = 1;
        return;
      }
      _pastOrders =
          _pastOrders.where((order) => order.id != updated.id).toList();
      final index =
          _activeOrders.indexWhere((order) => order.id == updated.id);
      if (index >= 0) {
        final next = [..._activeOrders];
        next[index] = updated;
        _activeOrders = next;
      } else {
        _activeOrders = [updated, ..._activeOrders];
      }
    });
    _publishKitchenAttention();
  }

  void _publishKitchenAttention() {
    widget.onKitchenAttentionCount?.call(_pendingAttentionCount);
  }

  void _notifyInitialLoadSettled() {
    if (_didNotifyInitialSettle) return;
    _didNotifyInitialSettle = true;
    final callback = widget.onInitialLoadSettled;
    if (callback == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) callback();
    });
  }

  Future<void> _updateStatus(
    Order order,
    String nextStatus, {
    double? deliveryCharge,
    String? deliveryCollectBy,
  }) async {
    debugPrint(
      'SELLER STATUS ${order.orderId} ${order.status} → $nextStatus via ${ApiService.baseUrl}',
    );
    final snapshot = _findOrder(order.id) ?? order;
    final hint = OrderPushHint(orderId: snapshot.id, status: nextStatus);
    OrderPushCoordinator.stageHint(hint);
    final optimistic = applyOrderPushHint(snapshot, hint);
    _mergeKitchenOrder(optimistic);

    try {
      final json = await ApiService.advanceOrderStatus(
        orderId: order.id,
        currentStatus: order.status,
        nextStatus: nextStatus,
        deliveryCharge: deliveryCharge,
        deliveryCollectBy: deliveryCollectBy,
      );
      if (!mounted) return;

      _mergeKitchenOrder(
        Order.mergeStatusPatch(_findOrder(order.id) ?? snapshot, json),
      );

      _showCompactSellerNotice(
        context,
        'Order updated to ${_statusLabel(nextStatus)}',
      );

      // The button spinner waits on this method. Open Ready-by after it
      // returns so Accept does not keep spinning behind the sheet.
      if (nextStatus == 'accepted') {
        final payment = SellerPaymentActions.fromOrder(
          status: nextStatus,
          paymentMethod: order.paymentMethod,
          paymentStatus: order.paymentStatus,
          allowReadyBy: kitchenOrderAllowsReadyBy(order),
        );
        if (payment.promptReadyByOnAccept) {
          unawaited(_promptReadyBy(order.id, order.orderId));
        }
      }
    } catch (e) {
      debugPrint('SELLER STATUS FAILED ${order.orderId}: $e');
      if (!mounted) return;

      OrderPushCoordinator.dropHint(snapshot.id);
      _mergeKitchenOrder(snapshot);

      _showCompactSellerNotice(
        context,
        'Could not update order',
        backgroundColor: const Color(0xFF3A4644),
      );
    }
  }

  Future<Object?> _showReadyBySheet({
    required String orderNumber,
    bool allowClear = false,
    DateTime? initial,
  }) {
    return showModalBottomSheet<Object?>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => _ReadyBySheet(
        orderId: orderNumber,
        allowClear: allowClear,
        initial: initial,
      ),
    );
  }

  Future<void> _promptReadyBy(String orderId, String orderNumber) async {
    final result = await _showReadyBySheet(orderNumber: orderNumber);

    if (!mounted || result == null || result == 'skip') return;

    await _applyReadyBy(orderId, result);
  }

  Future<void> _editReadyBy(Order order) async {
    final result = await _showReadyBySheet(
      orderNumber: order.orderId,
      allowClear: order.expectedReadyAt != null,
      initial: order.expectedReadyAt,
    );

    if (!mounted || result == null || result == 'skip') return;

    await _applyReadyBy(order.id, result);
  }

  Future<void> _applyReadyBy(String orderId, Object result) async {
    try {
      Map<String, dynamic> json;
      if (result == 'clear') {
        json = await ApiService.setOrderReadyTime(
          orderId: orderId,
          expectedReadyAt: null,
        );
      } else if (result is DateTime) {
        json = await ApiService.setOrderReadyTime(
          orderId: orderId,
          expectedReadyAt: result,
        );
      } else if (result is num) {
        json = await ApiService.setOrderReadyTime(
          orderId: orderId,
          readyInMinutes: result,
        );
      } else {
        return;
      }
      if (mounted) _upsertOrder(Order.fromJson(json));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result == 'clear'
                ? 'Ready by estimate removed'
                : 'Ready by updated',
          ),
          backgroundColor: const Color(0xFF0E5A47),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not update Ready by: $e')));
    }
  }

  bool _isRejecting = false;
  String? _rejectingOrderId;

  Future<void> _rejectOrder(Order order) async {
    if (_isRejecting) return;
    final result = await confirmRejectOrder(context, order: order);
    if (result == null || !mounted) return;

    _isRejecting = true;
    setState(() => _rejectingOrderId = order.id);
    final snapshot = _findOrder(order.id) ?? order;
    const rejectedStatus = 'rejected';
    final rejectHint = OrderPushHint(
      orderId: snapshot.id,
      status: rejectedStatus,
    );
    OrderPushCoordinator.stageHint(rejectHint);
    _mergeKitchenOrder(applyOrderPushHint(snapshot, rejectHint));
    try {
      final json = await ApiService.rejectOrder(
        orderId: order.id,
        reason: result.reason,
        otherText: result.note,
      );
      if (mounted) {
        _mergeKitchenOrder(
          Order.mergeStatusPatch(_findOrder(order.id) ?? snapshot, json),
        );
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Order rejected'),
          backgroundColor: Color(0xFFD94F4F),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      OrderPushCoordinator.dropHint(snapshot.id);
      _mergeKitchenOrder(snapshot);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not reject order: $e')));
    } finally {
      _isRejecting = false;
      if (mounted) setState(() => _rejectingOrderId = null);
    }
  }

  String _statusLabel(String status) {
    switch (status) {
      case 'pending':
        return 'Pending';
      case 'accepted':
        return 'Accepted';
      case 'preparing':
        return 'Accepted';
      case 'ready':
        return 'Ready for pickup';
      case 'picked_up':
        return 'Ready for pickup';
      case 'completed':
        return 'Completed';
      case 'cancelled':
        return 'Cancelled';
      case 'rejected':
        return 'Rejected';
      default:
        return status;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (useWebMarketplaceLayout(context)) return _buildWebKitchen();
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAF9),
      body: SafeArea(
        child: Column(
          children: [
            if (!useWebMarketplaceLayout(context))
              AppHeader(
                leading: _isOversight
                    ? IconButton(
                        onPressed: () => Navigator.maybePop(context),
                        icon: const Icon(
                          Icons.arrow_back_ios_new_rounded,
                          size: 20,
                        ),
                        color: const Color(0xFF3A4644),
                      )
                    : null,
              ),
            if (_isOversight) _buildOversightBanner(),
            if (_roleLoaded && !_canSell)
              Expanded(child: _buildBuyerStartSelling())
            else ...[
            _buildAreaTabs(),
            Expanded(
              child: IndexedStack(
                index: _areaTab,
                children: [
                  RefreshIndicator(
                    color: const Color(0xFF0E5A47),
                    onRefresh: () => _pullRefresh.run(_refreshDashboard),
                    child: CustomScrollView(
                      physics: const AlwaysScrollableScrollPhysics(
                        parent: BouncingScrollPhysics(),
                      ),
                      slivers: [
                        SliverToBoxAdapter(child: _buildOrdersHeader()),
                        SliverToBoxAdapter(child: _buildKitchenTypeSelector()),
                        if (_showPreOrdersSection)
                          SliverToBoxAdapter(child: _buildPreOrdersSection()),
                        SliverToBoxAdapter(child: _buildMealPlansCard()),
                        if (_error != null && _hasSuccessfullyLoaded)
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.all(20),
                              child: Text(
                                _error!,
                                style: const TextStyle(color: Color(0xFFD94F4F)),
                              ),
                            ),
                          ),
                        if (_isLoading && !_hasSuccessfullyLoaded)
                          const SliverToBoxAdapter(child: KitchenOrdersSkeleton())
                        else if (_error != null && !_hasSuccessfullyLoaded)
                          SliverToBoxAdapter(
                            child: InlineLoadStatus.failed(
                              id: 'kitchen-orders',
                              detail: _error,
                              onRetry: _loadOrders,
                            ),
                          )
                        else if (_showKitchenOrderList)
                          SliverToBoxAdapter(child: _buildOrdersSection(context)),
                        if (_ordersSlow &&
                            (_isLoading || _ordersRefreshInFlight))
                          SliverToBoxAdapter(
                            child: InlineLoadStatus.slow(
                              id: 'kitchen-orders',
                              onRetry: _loadOrders,
                            ),
                          ),
                        if (_canOperate) ...[
                          SliverToBoxAdapter(child: _buildExpandCard()),
                          SliverToBoxAdapter(child: _buildAddListingCta(context)),
                        ],
                        const SliverToBoxAdapter(child: SizedBox(height: 30)),
                      ],
                    ),
                  ),
                  _dashboardVisited
                      ? _buildDashboardPane()
                      : const SizedBox.shrink(),
                ],
              ),
            ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildBuyerStartSelling() {
    final web = useWebMarketplaceLayout(context);
    return ListView(
      padding: EdgeInsets.fromLTRB(20, web ? 8 : 18, 20, 32),
      children: [
        if (!web) ...[
          const Text(
            'My Kitchen',
            style: TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.w800,
              color: Color(0xFF101617),
            ),
          ),
          const SizedBox(height: 16),
        ],
        StatusBanner(
          padding: EdgeInsets.zero,
          title: 'Start selling homemade food',
          message:
              'List food for neighbors in your society. Next you will complete Seller Settings.',
          action: FilledButton(
            key: const Key('my-kitchen-start-selling'),
            onPressed: _startSelling,
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF0E5A47),
              visualDensity: VisualDensity.compact,
            ),
            child: const Text('Start Selling'),
          ),
        ),
      ],
    );
  }

  Widget _buildWebKitchen() {
    return Scaffold(
      backgroundColor: webPageBackground,
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: webSellerContentMaxWidth),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(28, 24, 28, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_isOversight)
                        IconButton(
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                          onPressed: () => Navigator.maybePop(context),
                          icon: const Icon(
                            Icons.arrow_back_ios_new_rounded,
                            size: 20,
                            color: webInk,
                          ),
                        ),
                      Text(
                        _isOversight ? 'Store oversight' : 'My Kitchen',
                        style: const TextStyle(
                          fontSize: 32,
                          fontWeight: FontWeight.w800,
                          color: webInk,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _isOversight
                            ? 'View-only kitchen activity for this store.'
                            : 'Orders, listings, and how your kitchen is doing.',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: webMuted,
                        ),
                      ),
                      if (!_isOversight) ...[
                        const SizedBox(height: 6),
                        _copyKitchenLinkButton(),
                      ],
                    ],
                  ),
                ),
              ),
              if (_isOversight) _buildOversightBanner(),
              if (_roleLoaded && !_canSell)
                Expanded(child: _buildBuyerStartSelling())
              else ...[
                _buildAreaTabs(),
                Expanded(
                  child: IndexedStack(
                    index: _areaTab,
                    children: [
                      RefreshIndicator(
                        color: const Color(0xFF0E5A47),
                        onRefresh: () => _pullRefresh.run(_refreshDashboard),
                        child: CustomScrollView(
                          physics: const AlwaysScrollableScrollPhysics(
                            parent: BouncingScrollPhysics(),
                          ),
                          slivers: [
                            SliverToBoxAdapter(child: _buildOrdersHeader()),
                            SliverToBoxAdapter(
                              child: _buildKitchenTypeSelector(),
                            ),
                            if (_showPreOrdersSection)
                              SliverToBoxAdapter(
                                child: _buildPreOrdersSection(),
                              ),
                            SliverToBoxAdapter(child: _buildMealPlansCard()),
                            if (_error != null && _hasSuccessfullyLoaded)
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding: const EdgeInsets.all(20),
                                  child: Text(
                                    _error!,
                                    style: const TextStyle(
                                      color: Color(0xFFD94F4F),
                                    ),
                                  ),
                                ),
                              ),
                            if (_isLoading && !_hasSuccessfullyLoaded)
                              const SliverToBoxAdapter(
                                child: KitchenOrdersSkeleton(),
                              )
                            else if (_error != null && !_hasSuccessfullyLoaded)
                              SliverToBoxAdapter(
                                child: InlineLoadStatus.failed(
                                  id: 'kitchen-orders',
                                  detail: _error,
                                  onRetry: _loadOrders,
                                ),
                              )
                            else if (_showKitchenOrderList)
                              SliverToBoxAdapter(
                                child: _buildOrdersSection(context),
                              ),
                            if (_ordersSlow &&
                                (_isLoading || _ordersRefreshInFlight))
                              SliverToBoxAdapter(
                                child: InlineLoadStatus.slow(
                                  id: 'kitchen-orders',
                                  onRetry: _loadOrders,
                                ),
                              ),
                            if (_canOperate)
                              SliverToBoxAdapter(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    _buildExpandCard(),
                                    _buildAddListingCta(context),
                                  ],
                                ),
                              ),
                            const SliverToBoxAdapter(
                              child: SizedBox(height: 30),
                            ),
                          ],
                        ),
                      ),
                      _dashboardVisited
                          ? _buildDashboardPane()
                          : const SizedBox.shrink(),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDashboardPane() {
    return RefreshIndicator(
      color: const Color(0xFF0E5A47),
      onRefresh: () => _pullRefresh.run(_refreshDashboard),
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        slivers: [
          SliverToBoxAdapter(child: _buildDashboardHeader()),
          SliverToBoxAdapter(child: _buildSatisfactionRow()),
          if (_canOperate || _isOversight) ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                child: ProfileMenuTile(
                  icon: Icons.account_balance_wallet_outlined,
                  title: 'Payments & Reconciliation',
                  subtitle: _isOversight
                      ? 'View sales and collections (read only)'
                      : 'Sales, collections, and payment reminders',
                  onTap: () {
                    Navigator.push<void>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => SellerPaymentReconciliationScreen(
                          kitchenSellerId: _kitchenSellerId,
                          readOnly: _isOversight,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: SellerInsightsPanel(
                showHeading: false,
                fetchInsights: _kitchenSellerId != null
                    ? ({
                        required String preset,
                        String? from,
                        String? to,
                      }) =>
                        ApiService.getSellerInsights(
                          preset: preset,
                          from: from,
                          to: to,
                          kitchenSellerId: _kitchenSellerId,
                        )
                    : null,
              ),
            ),
          ],
          const SliverToBoxAdapter(child: SizedBox(height: 30)),
        ],
      ),
    );
  }

  Widget _buildAreaTabs() {
    final tabs = Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: Container(
        height: 46,
        decoration: BoxDecoration(
          color: const Color(0xFFF0F2F1),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Expanded(
              child: _OrdersSegment(
                key: const Key('seller-area-orders-tab'),
                label: 'Orders',
                selected: _areaTab == 0,
                badgeCount: _pendingAttentionCount,
                badgeKey: const Key('seller-area-orders-badge'),
                onTap: () => _selectAreaTab(0),
              ),
            ),
            Expanded(
              child: _OrdersSegment(
                key: const Key('seller-area-dashboard-tab'),
                label: 'Dashboard',
                selected: _areaTab == 1,
                onTap: () => _selectAreaTab(1),
              ),
            ),
          ],
        ),
      ),
    );
    if (!useWebMarketplaceLayout(context)) return tabs;
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: tabs,
      ),
    );
  }

  Widget _buildOversightBanner() {
    final name = (widget.oversightStoreName ?? '').trim();
    final label = name.isEmpty ? 'this store' : name;
    return Material(
      color: const Color(0xFFFFF8E8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
        child: Row(
          children: [
            const Icon(Icons.visibility_outlined, color: Color(0xFF9A6B00), size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Viewing $label as owner · view only',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF9A6B00),
                  height: 1.3,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDashboardHeader() {
    return const Padding(
      padding: EdgeInsets.fromLTRB(20, 18, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Dashboard',
            style: TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.w800,
              color: Color(0xFF101617),
            ),
          ),
          SizedBox(height: 4),
          Text(
            'How your kitchen performed in this period.',
            style: TextStyle(
              fontSize: 13,
              color: Color(0xFF6A7774),
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _copyKitchenLink() async {
    final sellerId = await SessionService.getUserId();
    if (!mounted || sellerId == null || sellerId.isEmpty) return;
    await DeepLinkNavigation.copyLink(
      context,
      url: DeepLinkService.sellerShareUrl(sellerId),
      successMessage: 'Kitchen link copied. Share it with buyers.',
    );
  }

  Widget _copyKitchenLinkButton({Key? key}) {
    return TextButton.icon(
      key: key,
      onPressed: _copyKitchenLink,
      style: TextButton.styleFrom(
        padding: EdgeInsets.zero,
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        foregroundColor: const Color(0xFF0E5A47),
      ),
      icon: const Icon(Icons.link_rounded, size: 18),
      label: const Text(
        'Copy kitchen link',
        style: TextStyle(fontWeight: FontWeight.w800),
      ),
    );
  }

  Widget _buildOrdersHeader() {
    final showMobileKitchenLink =
        !_isOversight && !useWebMarketplaceLayout(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Orders',
                  style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF101617),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _isOversight
                      ? 'View-only · you cannot accept or update orders here.'
                      : 'Accept, prepare, and complete neighbor orders.',
                  style: const TextStyle(
                    fontSize: 13,
                    color: Color(0xFF6A7774),
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (showMobileKitchenLink) ...[
                  const SizedBox(height: 6),
                  _copyKitchenLinkButton(
                    key: const Key('my-kitchen-copy-link'),
                  ),
                ],
              ],
            ),
          ),
          if (_canOperate)
          Wrap(
            alignment: WrapAlignment.end,
            children: [
              TextButton(
                key: const Key('my-kitchen-add-listing'),
                onPressed: _openAddListing,
                child: const Text(
                  'Add listing',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              TextButton(
                key: const Key('my-kitchen-listings'),
                onPressed: _openMyListings,
                child: const Text(
                  'My Listings',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildKitchenTypeSelector() {
    final cats = _visibleKitchenCategories;
    if (cats.length <= 1) return const SizedBox.shrink();
    final selected = _resolvedKitchenCategory;
    final selector = Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      child: SizedBox(
        height: 44,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xFFF0F2F1),
            borderRadius: BorderRadius.circular(14),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final scroll = cats.length > 2 && constraints.maxWidth < 360;
              final itemWidth = scroll
                  ? 128.0
                  : constraints.maxWidth / cats.length;
              final row = Row(
                children: [
                  for (final category in cats)
                    SizedBox(
                      width: itemWidth,
                      child: _OrdersSegment(
                        key: ValueKey('kitchen-type-${category.name}'),
                        label: kitchenCategoryLabel(category),
                        selected: selected == category,
                        badgeCount: _actionCountForCategory(category),
                        badgeKey:
                            ValueKey('kitchen-type-badge-${category.name}'),
                        onTap: () => _selectKitchenCategory(category),
                      ),
                    ),
                ],
              );
              if (!scroll) return row;
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minWidth: constraints.maxWidth),
                  child: row,
                ),
              );
            },
          ),
        ),
      ),
    );
    if (!useWebMarketplaceLayout(context)) return selector;
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: selector,
      ),
    );
  }

  Widget _buildSatisfactionRow() {
    final card = Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
      child: _SatisfactionCard(
        rating: (_stats['avgRating'] as num?)?.toDouble() ?? 0,
        onTap: (_canOperate || _isOversight)
            ? () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => SellerFeedbackScreen(
                      fetchReviews: () => ApiService.getSellerReviews(
                        kitchenSellerId: _kitchenSellerId,
                      ),
                    ),
                  ),
                );
              }
            : null,
      ),
    );
    if (!useWebMarketplaceLayout(context)) return card;
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: card,
      ),
    );
  }

  Widget _buildMealPlansCard() {
    return SellerMealPlansDashboardCard(
      load: widget.fetchOrders != null && widget.fetchMealPlans == null
          ? () async => null
          : widget.fetchMealPlans,
      onToday: () {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const SellerPlanBoardScreen()),
        );
      },
      onManage: () {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const SellerMealPlansScreen()),
        );
      },
    );
  }

  Widget _buildPreOrdersSection() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Pre-orders',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: preorderText,
                      ),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'Plan ahead and track what to prepare.',
                      style: TextStyle(
                        fontSize: 13,
                        color: preorderMuted,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              if (_canOperate)
                TextButton(
                  onPressed: () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const SellerPreOrdersScreen(),
                      ),
                    );
                    _loadPreOrders();
                  },
                  child: const Text(
                    'View all',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
            ],
          ),
          if (_canOperate) ...[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                key: const Key('create-preorder-catalog'),
                onPressed: _createPreOrderCatalog,
                style: OutlinedButton.styleFrom(
                  foregroundColor: preorderGreen,
                  side: const BorderSide(color: Color(0xFFD4E8DF)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.menu_book_outlined, size: 18),
                label: const Text(
                  'Create catalog',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          if (_preOrdersLoading) ...[
            const KitchenPreOrdersSkeleton(),
            if (_preOrdersSlow)
              InlineLoadStatus.slow(
                id: 'kitchen-preorders',
                onRetry: _loadPreOrders,
              ),
          ] else if (_preOrderCampaigns.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFFF0F7F4),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: const Color(0xFFD4E8DF)),
              ),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'No pre-order campaigns yet.',
                      style: TextStyle(
                        color: preorderMuted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const SellerPreOrdersScreen(),
                        ),
                      );
                      _loadPreOrders();
                    },
                    child: const Text('Create'),
                  ),
                ],
              ),
            )
          else if (useWebMarketplaceLayout(context))
            WebCardRows(
              children: [
                for (final campaign in _preOrderCampaigns)
                  PreOrderCampaignCard(
                    campaign: campaign,
                    compact: true,
                    onTap: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) =>
                              PreOrderDetailScreen(campaignId: campaign.id),
                        ),
                      );
                      _loadPreOrders();
                    },
                  ),
              ],
            )
          else
            ..._preOrderCampaigns.map(
              (campaign) => PreOrderCampaignCard(
                campaign: campaign,
                compact: true,
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          PreOrderDetailScreen(campaignId: campaign.id),
                    ),
                  );
                  _loadPreOrders();
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildOrdersSection(BuildContext context) {
    final showingPast = _ordersTab == 1;
    final active = _ordersForCategory(_activeOrders);
    final past = _ordersForCategory(_pastOrders);
    final orders = showingPast ? past : active;
    final occupiedTypes = _visibleKitchenCategories;
    final typedEmpty = occupiedTypes.length > 1;
    final orderTabs = Container(
      height: 44,
      decoration: BoxDecoration(
        color: const Color(0xFFF0F2F1),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Expanded(
            child: _OrdersSegment(
              label: 'Active (${active.length})',
              selected: !showingPast,
              badgeCount: _activeActionCount,
              badgeKey: const Key('kitchen-active-badge'),
              onTap: () => setState(() => _ordersTab = 0),
            ),
          ),
          Expanded(
            child: _OrdersSegment(
              label: 'Past (${past.length})',
              selected: showingPast,
              onTap: () => setState(() => _ordersTab = 1),
            ),
          ),
        ],
      ),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (useWebMarketplaceLayout(context))
            Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: orderTabs,
              ),
            )
          else
            orderTabs,
          const SizedBox(height: 14),
          if ((showingPast && past.isNotEmpty) ||
              (!showingPast && active.isNotEmpty && _hasOlderActive))
            const Padding(
              padding: EdgeInsets.only(bottom: 10),
              child: Text(
                'RECENT ORDERS',
                key: Key('recent-orders-heading'),
                style: TextStyle(
                  fontSize: 12,
                  letterSpacing: 0.7,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF6A7774),
                ),
              ),
            ),
          if (orders.isEmpty)
            StatusBanner(
              padding: EdgeInsets.zero,
              message: showingPast
                  ? (typedEmpty
                      ? 'No orders yet. Orders for this type will appear here when buyers place them.'
                      : _hasOlderPast
                      ? 'No recent orders'
                      : 'No past orders yet. Completed, cancelled, and rejected sales will appear here.')
                  : (typedEmpty
                      ? 'No orders yet. Orders for this type will appear here when buyers place them.'
                      : _hasOlderActive
                      ? 'No recent orders'
                      : 'No active orders yet. When neighbors order your food, they show up here.'),
            )
          else if (useWebMarketplaceLayout(context))
            WebCardRows(
              children: [
                for (final order in orders)
                  if (showingPast)
                    SellerPastOrderCard(
                      order: order,
                      onRefresh: _loadOrders,
                    )
                  else
                    SellerActiveOrderCard(
                      key: ValueKey(order.id),
                      order: order,
                      onAction: _canOperate ? _updateStatus : null,
                      onOrderUpdated: _canOperate ? _mergeKitchenOrder : null,
                      onPaymentConfirmed: _canOperate
                          ? _scheduleBackgroundOrdersRefresh
                          : null,
                      onReject: _canOperate ? _rejectOrder : null,
                      onReadyBy: _canOperate ? _editReadyBy : null,
                      rejectBusy: _rejectingOrderId == order.id,
                    ),
              ],
            )
          else if (showingPast)
            ...orders.map(
              (order) => SellerPastOrderCard(
                order: order,
                onRefresh: _loadOrders,
              ),
            )
          else
            ...orders.map(
              (order) => SellerActiveOrderCard(
                key: ValueKey(order.id),
                order: order,
                onAction: _canOperate ? _updateStatus : null,
                onOrderUpdated: _canOperate ? _mergeKitchenOrder : null,
                onPaymentConfirmed: _canOperate
                    ? _scheduleBackgroundOrdersRefresh
                    : null,
                onReject: _canOperate ? _rejectOrder : null,
                onReadyBy: _canOperate ? _editReadyBy : null,
                rejectBusy: _rejectingOrderId == order.id,
              ),
            ),
          if (showingPast && _hasOlderPast) ...[
            const SizedBox(height: 8),
            KeyedSubtree(
              key: const Key('older-orders-row'),
              child: ProfileMenuTile(
                icon: Icons.history_rounded,
                title: 'Older Orders',
                subtitle: 'Orders older than 7 days',
                onTap: () => _openOlderOrders(openOrders: false),
              ),
            ),
          ],
          if (!showingPast && _hasOlderActive) ...[
            const SizedBox(height: 8),
            KeyedSubtree(
              key: const Key('older-open-orders-row'),
              child: ProfileMenuTile(
                icon: Icons.history_rounded,
                title: 'Older Orders',
                subtitle: 'Still in progress, older than 7 days',
                onTap: () => _openOlderOrders(openOrders: true),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _openOlderOrders({required bool openOrders}) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => SellerOlderOrdersScreen(
          openOrders: openOrders,
          fetchOrders: widget.fetchOrders,
          onOrderRefresh: _loadOrders,
          onAction: openOrders && _canOperate ? _updateStatus : null,
          onOrderUpdated: openOrders && _canOperate ? _mergeKitchenOrder : null,
          onPaymentConfirmed: openOrders && _canOperate
              ? _scheduleBackgroundOrdersRefresh
              : null,
          onReject: openOrders && _canOperate ? _rejectOrder : null,
          onReadyBy: openOrders && _canOperate ? _editReadyBy : null,
        ),
      ),
    );
    if (mounted) await _loadOrders();
  }

  Widget _buildExpandCard() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFE8F5EE), Color(0xFFD4EDDF)],
          ),
          borderRadius: BorderRadius.circular(24),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Want to expand?',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: Color(0xFF0A4638),
                height: 1.15,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              useWebMarketplaceLayout(context)
                  ? 'Join our "Pro Kitchen" program and reach 5x more neighbors with shared delivery logistics.'
                  : 'Join our "Pro Kitchen" program and\nreach 5x more neighbors with\nshared delivery logistics.',
              style: const TextStyle(
                fontSize: 13,
                color: Color(0xFF3A6B56),
                fontWeight: FontWeight.w500,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 44,
              child: OutlinedButton(
                onPressed: () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('This feature is coming soon'),
                    ),
                  );
                },
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: Color(0xFF0E5A47), width: 1.5),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 22),
                ),
                child: const Text(
                  'Upgrade Account',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                    color: Color(0xFF0E5A47),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openMyListings() async {
    if (!MyListingsCache.hasSnapshot) {
      try {
        await MyListingsPrefetch.warm();
      } catch (_) {
        // Screen shows error if fetch failed.
      }
    }
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const MyListingsScreen()),
    );
    if (!mounted) return;
    _loadOrders();
    try {
      await MyListingsPrefetch.warm();
      if (mounted) setState(() {});
    } catch (_) {}
  }

  Future<void> _openAddListing() async {
    final canList = await SellerOnboarding.ensureCanCreateListing(context);
    if (!canList || !mounted) return;

    final created = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const AddListingTypeScreen()),
    );
    if (created == true && mounted) {
      _loadOrders();
      _loadPreOrders();
      widget.onListingCreated?.call();
      try {
        await MyListingsPrefetch.warm();
        if (mounted) setState(() {});
      } catch (_) {}
    }
  }

  Widget _buildAddListingCta(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
      child: Column(
        children: [
          SizedBox(
            width: double.infinity,
            height: 52,
            child: OutlinedButton.icon(
              onPressed: _openMyListings,
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFF0E5A47),
                side: const BorderSide(color: Color(0xFF0E5A47)),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
              icon: const Icon(Icons.inventory_2_outlined, size: 20),
              label: const Text(
                'My Listings',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 58,
            child: ElevatedButton.icon(
              onPressed: _openAddListing,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0E5A47),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                elevation: 0,
              ),
              icon: const Icon(Icons.add_rounded, size: 22),
              label: const Text(
                'Add New Listing',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SatisfactionCard extends StatelessWidget {
  const _SatisfactionCard({this.rating = 0, this.onTap});

  final double rating;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(22),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFFEAEFED)),
          ),
          child: Row(
            children: [
              const Icon(Icons.star_rounded, color: Colors.amber, size: 22),
              const SizedBox(width: 8),
              Text(
                rating > 0 ? '${rating.toString()}/5' : '—/5',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF101617),
                ),
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Satisfaction Score',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    color: Color(0xFF6A7774),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const Text(
                'View feedback',
                style: TextStyle(
                  fontSize: 12,
                  color: Color(0xFF0E5A47),
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (onTap != null)
                const Icon(
                  Icons.chevron_right_rounded,
                  color: Color(0xFF0E5A47),
                  size: 20,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

void _showCompactSellerNotice(
  BuildContext context,
  String message, {
  Color backgroundColor = const Color(0xFF0E5A47),
  bool replaceExisting = true,
}) {
  final messenger = ScaffoldMessenger.of(context);
  if (replaceExisting) {
    messenger.clearSnackBars();
  }
  messenger.showSnackBar(
    SnackBar(
      content: Text(
        message,
        textAlign: TextAlign.center,
        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
      ),
      duration: const Duration(seconds: 2),
      behavior: SnackBarBehavior.floating,
      margin: const EdgeInsets.fromLTRB(24, 0, 24, 28),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      backgroundColor: backgroundColor,
    ),
  );
}

void _showCompactPaymentNotice(BuildContext context, String message) {
  _showCompactSellerNotice(context, message);
}

class SellerActiveOrderCard extends StatefulWidget {
  const SellerActiveOrderCard({
    super.key,
    required this.order,
    this.onAction,
    this.onOrderUpdated,
    this.onPaymentConfirmed,
    this.onReject,
    this.onReadyBy,
    this.rejectBusy = false,
  });

  final Order order;
  /// Null = view-only (owner oversight): hide accept / reject / payment actions.
  final Future<void> Function(
    Order order,
    String nextStatus, {
    double? deliveryCharge,
    String? deliveryCollectBy,
  })? onAction;
  final void Function(Order order)? onOrderUpdated;
  final Future<void> Function()? onPaymentConfirmed;
  final Future<void> Function(Order order)? onReject;
  final Future<void> Function(Order order)? onReadyBy;
  final bool rejectBusy;

  @override
  State<SellerActiveOrderCard> createState() => _SellerActiveOrderCardState();
}

class _PendingPaymentOverride {
  const _PendingPaymentOverride({
    required this.paymentStatus,
    this.expectedReadyAt,
  });

  final String paymentStatus;
  final DateTime? expectedReadyAt;
}

class _SellerActiveOrderCardState extends State<SellerActiveOrderCard> {
  bool _isUpdating = false;
  bool _isConfirmingPayment = false;
  /// Local status override until [widget.order] catches up (iOS frame timing).
  String? _pendingStatusOverride;
  /// Local payment override until [widget.order] catches up (same pattern).
  _PendingPaymentOverride? _pendingPaymentOverride;

  Order _orderForDisplay() {
    var order = widget.order;
    final statusPending = _pendingStatusOverride;
    if (statusPending != null) {
      order = applyOrderPushHint(
        order,
        OrderPushHint(orderId: order.id, status: statusPending),
      );
    }
    final paymentPending = _pendingPaymentOverride;
    if (paymentPending != null) {
      order = Order.mergeStatusPatch(
        order,
        _paymentOptimisticPatch(
          paymentStatus: paymentPending.paymentStatus,
          expectedReadyAt: paymentPending.expectedReadyAt,
        ),
      );
    }
    return order;
  }

  bool get _canOperate => widget.onAction != null;

  void _stageLocalStatus(String nextStatus) {
    final snapshot = widget.order;
    final hint = OrderPushHint(orderId: snapshot.id, status: nextStatus);
    OrderPushCoordinator.stageHint(hint);
    setState(() => _pendingStatusOverride = nextStatus);
    widget.onOrderUpdated?.call(applyOrderPushHint(snapshot, hint));
  }

  void _stageLocalPayment({
    required String paymentStatus,
    DateTime? expectedReadyAt,
  }) {
    final snapshot = widget.order;
    OrderPushCoordinator.stageHint(
      OrderPushHint(orderId: snapshot.id, paymentStatus: paymentStatus),
    );
    final patched = Order.mergeStatusPatch(
      snapshot,
      _paymentOptimisticPatch(
        paymentStatus: paymentStatus,
        expectedReadyAt: expectedReadyAt,
      ),
    );
    setState(
      () => _pendingPaymentOverride = _PendingPaymentOverride(
        paymentStatus: paymentStatus,
        expectedReadyAt: expectedReadyAt,
      ),
    );
    widget.onOrderUpdated?.call(patched);
  }

  bool _displayCaughtUp(String targetStatus) {
    return _orderStatusRank(widget.order.status) >= _orderStatusRank(targetStatus);
  }

  bool _paymentDisplayCaughtUp(String targetPaymentStatus) {
    return _paymentStatusRank(widget.order.paymentStatus) >=
        _paymentStatusRank(targetPaymentStatus);
  }

  int _paymentStatusRank(String status) {
    switch (status) {
      case 'pending':
        return 0;
      case 'buyer_marked_paid':
        return 1;
      case 'seller_confirmed':
        return 2;
      case 'paid':
        return 3;
      default:
        return 0;
    }
  }

  int _orderStatusRank(String status) {
    switch (status) {
      case 'pending':
        return 0;
      case 'accepted':
      case 'preparing':
        return 1;
      case 'ready':
      case 'picked_up':
        return 2;
      case 'completed':
        return 3;
      default:
        return -2;
    }
  }

  @override
  void didUpdateWidget(covariant SellerActiveOrderCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final pending = _pendingStatusOverride;
    if (pending != null) {
      if (_displayCaughtUp(pending)) {
        _pendingStatusOverride = null;
      } else if (_orderStatusRank(widget.order.status) <
          _orderStatusRank(pending)) {
        _pendingStatusOverride = null;
        _isUpdating = false;
      }
    }
    if (oldWidget.order.status != widget.order.status && _isUpdating) {
      _isUpdating = false;
    }
    final paymentPending = _pendingPaymentOverride;
    if (paymentPending != null) {
      if (_paymentDisplayCaughtUp(paymentPending.paymentStatus)) {
        _pendingPaymentOverride = null;
      } else if (_paymentStatusRank(widget.order.paymentStatus) <
          _paymentStatusRank(paymentPending.paymentStatus)) {
        _pendingPaymentOverride = null;
        _isConfirmingPayment = false;
      }
    }
    if (oldWidget.order.paymentStatus != widget.order.paymentStatus &&
        _isConfirmingPayment) {
      _isConfirmingPayment = false;
    }
  }

  Map<String, dynamic> _paymentOptimisticPatch({
    required String paymentStatus,
    DateTime? expectedReadyAt,
  }) {
    return {
      'statusPatch': true,
      'paymentStatus': paymentStatus,
      if (expectedReadyAt != null)
        'expectedReadyAt': expectedReadyAt.toUtc().toIso8601String(),
    };
  }

  Future<({double charge, String? collectBy})?> _showActualDeliveryChargeDialog() async {
    final controller = TextEditingController();
    final isUpiSplit = widget.order.upiFoodCashDeliverySplit;
    var collectBy = 'seller';
    const dialogMaxWidth = 420.0;
    final result = await showDialog<({double charge, String? collectBy})?>(
      context: context,
      builder: (ctx) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: dialogMaxWidth),
          child: StatefulBuilder(
            builder: (context, setState) => AlertDialog(
              insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
              title: const Text('Mark order ready'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      isUpiSplit
                          ? 'Confirm the delivery charge for this outside-society order. '
                              'The buyer already paid for food via UPI; delivery is collected in cash at handover. '
                              'Enter 0 if delivery is free.'
                          : 'Confirm the delivery charge for this outside-society order. '
                              'Enter 0 if delivery is free.',
                    ),
                    if (isUpiSplit) ...[
                      const SizedBox(height: 12),
                      const Text(
                        'Who collects the delivery fee?',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 8),
                      SegmentedButton<String>(
                        segments: const [
                          ButtonSegment(
                            value: 'seller',
                            label: Text('Me'),
                          ),
                          ButtonSegment(
                            value: 'delivery_person',
                            label: Text('Delivery partner'),
                          ),
                        ],
                        selected: {collectBy},
                        onSelectionChanged: (value) {
                          setState(() => collectBy = value.first);
                        },
                      ),
                    ],
                    const SizedBox(height: 12),
                    TextField(
                      controller: controller,
                      autofocus: true,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Actual delivery charge (₹)',
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel'),
                ),
                TextButton(
                  onPressed: () {
                    final raw = controller.text.trim();
                    final parsed = double.tryParse(raw);
                    if (parsed == null || !parsed.isFinite || parsed < 0) {
                      ScaffoldMessenger.of(ctx).showSnackBar(
                        const SnackBar(
                          content: Text('Enter a valid amount (0 or more).'),
                        ),
                      );
                      return;
                    }
                    Navigator.pop(ctx, (
                      charge: parsed,
                      collectBy: isUpiSplit && parsed > 0 ? collectBy : null,
                    ));
                  },
                  child: const Text('Mark ready'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    controller.dispose();
    return result;
  }

  Future<void> _markReady() async {
    if (_isUpdating) return;
    double? deliveryCharge;
    String? deliveryCollectBy;
    if (widget.order.deliveryChargePending &&
        !widget.order.isPartnerDelivery) {
      final readyDetails = await _showActualDeliveryChargeDialog();
      if (readyDetails == null || !mounted) return;
      deliveryCharge = readyDetails.charge;
      deliveryCollectBy = readyDetails.collectBy;
    }
    await _handleAction(
      'ready',
      deliveryCharge: deliveryCharge,
      deliveryCollectBy: deliveryCollectBy,
    );
  }

  Future<void> _handleAction(
    String nextStatus, {
    double? deliveryCharge,
    String? deliveryCollectBy,
  }) async {
    if (_isUpdating || !_canOperate) return;
    final onAction = widget.onAction;
    if (onAction == null) return;
    final order = widget.order;
    if (nextStatus == 'accepted' &&
        order.requestedEarlierThanUsualLead &&
        order.requestedReadyAt != null) {
      final confirmed = await confirmEarlierThanUsualLead(
        context,
        requestedReadyAt: order.requestedReadyAt!,
        usualLeadLabel: order.usualLeadTimeLabel.isEmpty
            ? 'your usual preparation time'
            : order.usualLeadTimeLabel,
      );
      if (!confirmed) return;
    }
    setState(() => _isUpdating = true);
    _stageLocalStatus(nextStatus);
    try {
      await onAction(
        order,
        nextStatus,
        deliveryCharge: deliveryCharge,
        deliveryCollectBy: deliveryCollectBy,
      );
    } finally {
      if (mounted) {
        setState(() {
          if (_pendingStatusOverride == null || _displayCaughtUp(nextStatus)) {
            _isUpdating = false;
          }
        });
      }
    }
  }

  Future<void> _confirmPayment() async {
    if (!_canOperate) return;
    final allowReadyBy = kitchenOrderAllowsReadyBy(widget.order);
    Object? result = 'skip';
    if (allowReadyBy) {
      result = await showModalBottomSheet<Object?>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        builder: (ctx) => _ReadyBySheet(
          orderId: widget.order.orderId,
          allowClear: false,
          initial: widget.order.expectedReadyAt,
        ),
      );
      if (!mounted || result == null) return;
    }

    final snapshot = widget.order;
    DateTime? expectedReadyAt;
    num? readyInMinutes;
    if (result is DateTime) {
      expectedReadyAt = result;
    } else if (result is num) {
      readyInMinutes = result;
      expectedReadyAt = DateTime.now().add(
        Duration(minutes: readyInMinutes.round()),
      );
    }

    setState(() => _isConfirmingPayment = true);
    _stageLocalPayment(
      paymentStatus: 'seller_confirmed',
      expectedReadyAt: expectedReadyAt,
    );
    Map<String, dynamic>? json;
    try {
      json = await ApiService.confirmPayment(
        orderId: snapshot.id,
        expectedReadyAt: result is DateTime ? expectedReadyAt : null,
        readyInMinutes: readyInMinutes,
      );
      widget.onOrderUpdated?.call(Order.mergeStatusPatch(snapshot, json));
    } catch (e) {
      if (!mounted) return;
      OrderPushCoordinator.dropHint(snapshot.id);
      setState(() => _pendingPaymentOverride = null);
      widget.onOrderUpdated?.call(snapshot);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Could not confirm payment: ${ApiService.userFacingError(e)}',
          ),
        ),
      );
      return;
    } finally {
      if (mounted) {
        setState(() {
          final pending = _pendingPaymentOverride;
          if (pending == null ||
              _paymentDisplayCaughtUp(pending.paymentStatus)) {
            _isConfirmingPayment = false;
          }
        });
      }
    }
    if (!mounted || json == null) return;
    _showCompactPaymentNotice(context, 'Payment confirmed');
  }

  Future<void> _confirmDeliveryCash() async {
    if (!_canOperate) return;
    final order = widget.order;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Confirm delivery fee received?'),
        content: Text(
          'Confirm that ₹${order.deliveryCharge.toStringAsFixed(0)} delivery fee was received in cash '
          '${order.deliveryCollectBy == 'delivery_person' ? 'by your delivery partner' : 'by you'}?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFF0E5A47),
            ),
            child: const Text('Confirm & complete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final snapshot = order;
    setState(() => _isConfirmingPayment = true);
    if (snapshot.status == 'ready' || snapshot.status == 'picked_up') {
      _stageLocalStatus('completed');
    }
    Map<String, dynamic>? json;
    try {
      json = await ApiService.confirmDeliveryCash(orderId: order.id);
      widget.onOrderUpdated?.call(Order.mergeStatusPatch(snapshot, json));
    } catch (e) {
      if (!mounted) return;
      OrderPushCoordinator.dropHint(snapshot.id);
      setState(() => _pendingStatusOverride = null);
      widget.onOrderUpdated?.call(snapshot);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Could not confirm delivery fee: ${ApiService.userFacingError(e)}',
          ),
        ),
      );
      return;
    } finally {
      if (mounted) setState(() => _isConfirmingPayment = false);
    }
    if (!mounted || json == null) return;
    final completed = (json['status'] as String?) == 'completed';
    _showCompactSellerNotice(
      context,
      completed ? 'Order completed' : 'Delivery fee confirmed',
    );
  }

  Future<void> _confirmCashPayment() async {
    if (!_canOperate) return;
    final order = widget.order;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Confirm cash received?'),
        content: Text(
          'Confirm that you have received ₹${order.total.toStringAsFixed(0)} in cash?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFF0E5A47),
            ),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final snapshot = order;
    setState(() => _isConfirmingPayment = true);
    _stageLocalPayment(paymentStatus: 'paid');
    Map<String, dynamic>? json;
    try {
      json = await ApiService.confirmCashPayment(orderId: order.id);
      widget.onOrderUpdated?.call(Order.mergeStatusPatch(snapshot, json));
    } catch (e) {
      if (!mounted) return;
      OrderPushCoordinator.dropHint(snapshot.id);
      setState(() => _pendingPaymentOverride = null);
      widget.onOrderUpdated?.call(snapshot);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Could not confirm cash payment: ${ApiService.userFacingError(e)}',
          ),
        ),
      );
      return;
    } finally {
      if (mounted) {
        setState(() {
          final pending = _pendingPaymentOverride;
          if (pending == null ||
              _paymentDisplayCaughtUp(pending.paymentStatus)) {
            _isConfirmingPayment = false;
          }
        });
      }
    }
    if (!mounted || json == null) return;
    _showCompactPaymentNotice(context, 'Payment received');
  }

  Future<void> _completeOrder() async {
    if (_isUpdating || !_canOperate) return;
    final onAction = widget.onAction;
    if (onAction == null) return;
    final confirmed = await confirmCompleteOrder(context);
    if (!confirmed || !mounted) return;

    setState(() => _isUpdating = true);
    _stageLocalStatus('completed');
    try {
      await onAction(widget.order, 'completed');
    } finally {
      if (mounted) {
        setState(() {
          if (_pendingStatusOverride == null || _displayCaughtUp('completed')) {
            _isUpdating = false;
          }
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final order = _orderForDisplay();
    final isRejected = order.isRejected;
    final lifecycle = SellerOrderLifecycle.forStatus(order.status);
    final allowReadyBy = kitchenOrderAllowsReadyBy(order);
    final payment = SellerPaymentActions.fromOrder(
      status: order.status,
      paymentMethod: order.paymentMethod,
      paymentStatus: order.paymentStatus,
      allowReadyBy: allowReadyBy,
    );
    final isCash = payment.isCash;
    final isUpiSplit = order.upiFoodCashDeliverySplit;
    final cashPaid = order.paymentStatus == 'paid';
    final canOperate = _canOperate;
    final needsCashConfirm = canOperate &&
        !isRejected &&
        isCash &&
        !isUpiSplit &&
        lifecycle.treatAsReady &&
        !cashPaid &&
        order.paymentStatus != 'failed';
    final needsDeliveryCashConfirm =
        canOperate && !isRejected && order.needsDeliveryCashConfirm;
    final deliveryCashOk =
        !isUpiSplit || order.deliveryCharge <= 0 || order.deliveryCashConfirmed;
    final foodUpiOk = !isUpiSplit || order.foodUpiConfirmed;
    final partnerInFlight = order.isPartnerDelivery &&
        order.partnerDelivery?.isInFlight == true;
    final canComplete = canOperate &&
        !isRejected &&
        lifecycle.showComplete &&
        (!isCash || cashPaid) &&
        foodUpiOk &&
        deliveryCashOk &&
        !partnerInFlight;
    final hasSellerAction = canOperate &&
        !isRejected &&
        (lifecycle.showAccept || payment.showMarkReady || canComplete);
    final rejectLocked = widget.rejectBusy || isRejected;
    final canReject = canOperate &&
        widget.onReject != null &&
        !isRejected &&
        (lifecycle.showReject || order.sellerCanDecline || widget.rejectBusy);
    final canSetReadyBy =
        canOperate && widget.onReadyBy != null && !isRejected && payment.canSetReadyBy;
    final showUpiConfirm =
        canOperate && !isRejected && payment.showConfirmOrderAndChooseTime;
    // Accepted and Buyer paid chips already say this. The extra headline
    // and "buyer marked paid" banner only repeat those chips.
    final showStatusCopy =
        !isRejected &&
        lifecycle.headline != null &&
        !lifecycle.showMarkReady &&
        !order.isPartnerDelivery;
    final showUpiPaymentPending = !isRejected &&
        payment.showPaymentPending &&
        order.paymentStatus != 'buyer_marked_paid';

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFEAEFED)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            key: const Key('seller-order-open-details'),
            onTap: () => showSellerOrderDetailSheet(context, order),
            borderRadius: BorderRadius.circular(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Multi-item orders list every dish below, so a hero
                    // thumbnail would just repeat the first one.
                    if (order.items.length == 1) ...[
                      ListingImage(
                        food: order.items.first.food,
                        width: 56,
                        height: 56,
                        borderRadius: 14,
                        iconSize: 26,
                      ),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            order.items.length == 1
                                ? order.items.first.food.name
                                : order.itemsSummary,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF101617),
                            ),
                          ),
                          if (order.items.length == 1) ...[
                            const SizedBox(height: 3),
                            Text(
                              'Qty ${order.items.first.quantity}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: Color(0xFF6A7774),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                          const SizedBox(height: 3),
                          Text(
                            '${order.orderId} • ${order.placedAtLabel}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: Color(0xFF8A9491),
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            order.sellerKitchenBuyerLine,
                            style: const TextStyle(
                              fontSize: 13,
                              color: Color(0xFF3A4644),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          '₹${order.total.toStringAsFixed(0)}',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0E5A47),
                          ),
                        ),
                        const Icon(
                          Icons.chevron_right_rounded,
                          color: Color(0xFF0E5A47),
                          size: 22,
                        ),
                      ],
                    ),
                  ],
                ),
                if (order.requestedReadyAt != null) ...[
                  const SizedBox(height: 8),
                  RequestedReadySummary(
                    order: order,
                    isSellerView: true,
                  ),
                ],
                if (order.partnerDelivery != null) ...[
                  const SizedBox(height: 8),
                  PartnerDeliveryCard.fromOrder(
                    order: order,
                    isSellerView: true,
                  ),
                ] else if (order.isPartnerDelivery ||
                    (order.fulfilmentMethod != null &&
                        order.fulfilmentMethod!.isNotEmpty)) ...[
                  const SizedBox(height: 8),
                  OrderFulfilmentBanner(
                    order: order,
                    isSellerView: true,
                  ),
                ],
                if (order.items.length > 1) ...[
                  const SizedBox(height: 10),
                  OrderItemsList(
                    items: order.items,
                    compact: true,
                    showSellerName: false,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: isRejected
                      ? const Color(0xFFFFF0F0)
                      : lifecycle.treatAsReady || lifecycle.showMarkReady
                          ? const Color(0xFFE8F5EE)
                          : const Color(0xFFEDE8F5),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  isRejected ? 'ORDER REJECTED' : lifecycle.badge,
                  style: TextStyle(
                    fontSize: 11,
                    letterSpacing: 0.6,
                    fontWeight: FontWeight.w700,
                    color: isRejected
                        ? const Color(0xFFD94F4F)
                        : lifecycle.treatAsReady || lifecycle.showMarkReady
                            ? const Color(0xFF0E5A47)
                            : const Color(0xFF5A3E8A),
                  ),
                ),
              ),
              _PaymentBadge(paymentStatus: order.paymentStatus),
              if (isCash)
                const Text(
                  'CASH',
                  style: TextStyle(
                    fontSize: 11,
                    letterSpacing: 0.6,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF8A9491),
                  ),
                ),
              OrderContactActions(
                order: order,
                isSellerView: true,
                inline: true,
                onClosed: widget.onPaymentConfirmed,
              ),
            ],
          ),
          if (isRejected) OrderRejectReasonBlock(order: order, isSellerView: true),
          if (order.status == 'cancelled')
            OrderCancelReasonBlock(order: order, isSellerView: true),
          if (showStatusCopy) ...[
            const SizedBox(height: 12),
            Text(
              lifecycle.headline!,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: Color(0xFF101617),
              ),
            ),
            if (lifecycle.detail != null) ...[
              const SizedBox(height: 2),
              Text(
                lifecycle.detail!,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: Color(0xFF6A7774),
                ),
              ),
            ],
          ],
          if (showUpiPaymentPending) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF8E8),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFFFE0A3)),
              ),
              child: const Text(
                'Payment Pending',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFFB8860B),
                ),
              ),
            ),
          ],
          if (showUpiConfirm) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 42,
              child: ElevatedButton.icon(
                onPressed: _isConfirmingPayment ? null : _confirmPayment,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFE85D04),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  elevation: 0,
                ),
                icon: _isConfirmingPayment
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.check_circle_rounded, size: 18),
                label: Text(
                  _isConfirmingPayment
                      ? 'Confirming...'
                      : allowReadyBy
                          ? 'Confirm Order & Choose Time'
                          : 'Confirm Order',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
              ),
            ),
          ],
          if (needsCashConfirm) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF0F0),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFFFD4D4)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Payment',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF8A9491),
                      letterSpacing: 0.4,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Cash on Delivery',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFFD94F4F),
                    ),
                  ),
                  const SizedBox(height: 2),
                  const Text(
                    'Payment Pending',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFFD94F4F),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    height: 42,
                    child: ElevatedButton.icon(
                      onPressed: _isConfirmingPayment
                          ? null
                          : _confirmCashPayment,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFE85D04),
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        elevation: 0,
                      ),
                      icon: _isConfirmingPayment
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.payments_rounded, size: 18),
                      label: Text(
                        _isConfirmingPayment
                            ? 'Confirming...'
                            : 'Confirm Payment Received',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (needsDeliveryCashConfirm) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 42,
              child: ElevatedButton.icon(
                onPressed: _isConfirmingPayment ? null : _confirmDeliveryCash,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFE85D04),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  elevation: 0,
                ),
                icon: _isConfirmingPayment
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.payments_rounded, size: 18),
                      label: Text(
                        _isConfirmingPayment
                            ? 'Confirming...'
                            : 'Confirm fee & complete',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
              ),
            ),
          ],
          if (isCash && cashPaid && canComplete) ...[
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: Container(
                key: const Key('payment-received-banner'),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: const Color(0xFFE8F5EE),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFD4E8DF)),
                ),
                child: const Text(
                  'Payment received',
                  style: TextStyle(
                    fontSize: 11,
                    letterSpacing: 0.4,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0E5A47),
                  ),
                ),
              ),
            ),
          ],
          if (hasSellerAction) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 42,
              child: ElevatedButton(
                onPressed: _isUpdating || rejectLocked
                    ? null
                    : () {
                        if (canComplete) {
                          _completeOrder();
                        } else if (lifecycle.showMarkReady) {
                          _markReady();
                        } else if (lifecycle.showAccept) {
                          _handleAction('accepted');
                        }
                      },
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF0E5A47),
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: const Color(0xFFE8EDEB),
                  disabledForegroundColor: const Color(0xFF6A7774),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  elevation: 0,
                ),
                child: _isUpdating
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Text(
                        lifecycle.primaryLabel,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
              ),
            ),
          ],
          if (canSetReadyBy) ...[
            const SizedBox(height: 8),
            if (order.showExpectedReadyAt) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFF0F7F4),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFD4E8DF)),
                ),
                child: Text(
                  'Ready by ${Order.formatReadyBy(order.expectedReadyAt!)}',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF0E5A47),
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
            SizedBox(
              width: double.infinity,
              height: 42,
              child: OutlinedButton.icon(
                onPressed: _isUpdating
                    ? null
                    : () => widget.onReadyBy?.call(order),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF0E5A47),
                  side: const BorderSide(color: Color(0xFFD4E8DF)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.schedule_rounded, size: 18),
                label: Text(
                  order.expectedReadyAt == null
                      ? 'Set Ready by'
                      : 'Update Ready by',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
              ),
            ),
          ],
          if (canReject) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              height: 42,
              child: OutlinedButton.icon(
                key: const Key('seller-reject-button'),
                onPressed: rejectLocked || _isUpdating || widget.rejectBusy
                    ? null
                    : () => widget.onReject?.call(order),
                style: OutlinedButton.styleFrom(
                  foregroundColor: rejectLocked
                      ? const Color(0xFF8A9491)
                      : const Color(0xFFD94F4F),
                  disabledForegroundColor: const Color(0xFF8A9491),
                  side: BorderSide(
                    color: rejectLocked
                        ? const Color(0xFFE0E5E3)
                        : const Color(0xFFFFD4D4),
                  ),
                  backgroundColor: rejectLocked
                      ? const Color(0xFFF0F2F1)
                      : Colors.transparent,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.cancel_outlined, size: 18),
                label: Text(
                  lifecycle.showAccept ? 'Reject' : "Can't fulfil",
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _PaymentBadge extends StatelessWidget {
  const _PaymentBadge({required this.paymentStatus});

  final String paymentStatus;

  @override
  Widget build(BuildContext context) {
    String label;
    Color textColor;
    Color bgColor;

    switch (paymentStatus) {
      case 'seller_confirmed':
      case 'paid':
        label = 'PAID ✓';
        textColor = const Color(0xFF0E5A47);
        bgColor = const Color(0xFFE8F5EE);
        break;
      case 'buyer_marked_paid':
        label = 'BUYER PAID';
        textColor = const Color(0xFFB8860B);
        bgColor = const Color(0xFFFFF8E8);
        break;
      default:
        label = 'UNPAID';
        textColor = const Color(0xFFD94F4F);
        bgColor = const Color(0xFFFFF0F0);
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          letterSpacing: 0.6,
          fontWeight: FontWeight.w700,
          color: textColor,
        ),
      ),
    );
  }
}

class _OrdersSegment extends StatelessWidget {
  const _OrdersSegment({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.badgeCount = 0,
    this.badgeKey,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int badgeCount;
  final Key? badgeKey;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(3),
      child: Material(
        color: selected ? const Color(0xFF0E5A47) : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                      color: selected
                          ? Colors.white
                          : const Color(0xFF6A7774),
                    ),
                  ),
                ),
                if (badgeCount > 0) ...[
                  const SizedBox(width: 6),
                  Container(
                    key: badgeKey,
                    constraints: const BoxConstraints(minWidth: 18),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: selected
                          ? Colors.white
                          : const Color(0xFFE85D04),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      badgeCount > 9 ? '9+' : '$badgeCount',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        height: 1.1,
                        color: selected
                            ? const Color(0xFFE85D04)
                            : Colors.white,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class SellerPastOrderCard extends StatelessWidget {
  const SellerPastOrderCard({super.key, required this.order, this.onRefresh});

  final Order order;
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) {
    final isCancelled = order.status == 'cancelled';
    final isRejected = order.status == 'rejected';
    final statusLabel = isRejected
        ? 'ORDER REJECTED'
        : isCancelled
        ? 'CANCELLED'
        : 'COMPLETED';
    final statusColor = isRejected || isCancelled
        ? const Color(0xFFD94F4F)
        : const Color(0xFF0E5A47);
    final statusBg = isRejected || isCancelled
        ? const Color(0xFFFFF0F0)
        : const Color(0xFFE8F5EE);

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFEAEFED)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            key: const Key('seller-order-open-details'),
            onTap: () => showSellerOrderDetailSheet(context, order),
            borderRadius: BorderRadius.circular(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Multi-item orders list every dish below, so a hero
                    // thumbnail would just repeat the first one.
                    if (order.items.length == 1) ...[
                      ListingImage(
                        food: order.items.first.food,
                        width: 56,
                        height: 56,
                        borderRadius: 14,
                        iconSize: 26,
                      ),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            order.items.length == 1
                                ? order.items.first.food.name
                                : order.itemsSummary,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF101617),
                            ),
                          ),
                          if (order.items.length == 1) ...[
                            const SizedBox(height: 3),
                            Text(
                              'Qty ${order.items.first.quantity}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: Color(0xFF6A7774),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                          const SizedBox(height: 3),
                          Text(
                            '${order.orderId} • ${order.placedAtLabel}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: Color(0xFF8A9491),
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            order.sellerKitchenBuyerLine,
                            style: const TextStyle(
                              fontSize: 13,
                              color: Color(0xFF3A4644),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          '₹${order.total.toStringAsFixed(0)}',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF101617),
                          ),
                        ),
                        const Icon(
                          Icons.chevron_right_rounded,
                          color: Color(0xFF0E5A47),
                          size: 22,
                        ),
                      ],
                    ),
                  ],
                ),
                if (order.requestedReadyAt != null) ...[
                  const SizedBox(height: 8),
                  RequestedReadySummary(
                    order: order,
                    isSellerView: true,
                  ),
                ],
                if (order.partnerDelivery != null) ...[
                  const SizedBox(height: 8),
                  PartnerDeliveryCard.fromOrder(
                    order: order,
                    isSellerView: true,
                  ),
                ] else if (order.isPartnerDelivery ||
                    (order.fulfilmentMethod != null &&
                        order.fulfilmentMethod!.isNotEmpty)) ...[
                  const SizedBox(height: 8),
                  OrderFulfilmentBanner(
                    order: order,
                    isSellerView: true,
                  ),
                ],
                if (order.items.length > 1) ...[
                  const SizedBox(height: 10),
                  OrderItemsList(
                    items: order.items,
                    compact: true,
                    showSellerName: false,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: statusBg,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  statusLabel,
                  style: TextStyle(
                    fontSize: 11,
                    letterSpacing: 0.6,
                    fontWeight: FontWeight.w700,
                    color: statusColor,
                  ),
                ),
              ),
              _PaymentBadge(paymentStatus: order.paymentStatus),
              OrderContactActions(
                order: order,
                isSellerView: true,
                inline: true,
                onClosed: onRefresh,
              ),
            ],
          ),
          if (isRejected) OrderRejectReasonBlock(order: order, isSellerView: true),
          if (isCancelled) OrderCancelReasonBlock(order: order, isSellerView: true),
        ],
      ),
    );
  }
}

/// Returns: preset minutes | custom DateTime | 'skip' | 'clear' | null.
class _ReadyBySheet extends StatefulWidget {
  const _ReadyBySheet({
    required this.orderId,
    this.allowClear = false,
    this.initial,
  });

  final String orderId;
  final bool allowClear;
  final DateTime? initial;

  @override
  State<_ReadyBySheet> createState() => _ReadyBySheetState();
}

class _ReadyBySheetState extends State<_ReadyBySheet> {
  static const _presets = [
    (15, '15 min'),
    (30, '30 min'),
    (45, '45 min'),
    (60, '1 hour'),
  ];

  Future<void> _pickCustom() async {
    final now = DateTime.now();
    final currentEstimate = widget.initial?.toLocal();
    final initial = currentEstimate?.isAfter(now) == true
        ? currentEstimate!
        : now.add(const Duration(minutes: 30));
    final picked = await pickDateAndSimpleTime(
      context,
      initial: initial,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 2)),
    );
    if (picked == null || !mounted) return;
    if (!picked.isAfter(DateTime.now())) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Ready by must be in the future')),
      );
      return;
    }
    Navigator.pop(context, picked);
  }

  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    // Modal routes often zero MediaQuery.padding; read the view inset so
    // Skip/Choose time sit above the Android navigation bar.
    final navBottom = MediaQueryData.fromView(View.of(context)).padding.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 20, 20, 16 + keyboard + navBottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Ready by',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              color: Color(0xFF101617),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Optional estimate for ${widget.orderId}. You can skip this.',
            style: const TextStyle(
              fontSize: 13,
              color: Color(0xFF6A7774),
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _presets.map((p) {
              return ActionChip(
                label: Text(p.$2),
                onPressed: () {
                  Navigator.pop(context, p.$1);
                },
                backgroundColor: const Color(0xFFF0F7F4),
                labelStyle: const TextStyle(
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF0E5A47),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _pickCustom,
              icon: const Icon(Icons.schedule_rounded, size: 18),
              label: const Text('Choose time'),
            ),
          ),
          if (widget.allowClear) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: TextButton(
                onPressed: () => Navigator.pop(context, 'clear'),
                child: const Text('Remove estimate'),
              ),
            ),
          ],
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: ElevatedButton(
              onPressed: () => Navigator.pop(context, 'skip'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0E5A47),
                foregroundColor: Colors.white,
              ),
              child: const Text('Skip'),
            ),
          ),
        ],
      ),
    );
  }
}
