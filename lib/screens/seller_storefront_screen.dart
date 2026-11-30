import 'dart:async';

import 'package:flutter/material.dart';

import '../web/web_page_frame.dart';

import '../models/data.dart';
import '../models/kitchen_hours.dart';
import '../models/meal_plan.dart';
import '../models/nearby_seller.dart';
import '../models/seller_fulfilment.dart';
import '../services/api_service.dart';
import '../services/cart_controller.dart';
import '../services/my_listings_prefetch.dart';
import '../services/session_service.dart';
import '../widgets/guest_order_auth.dart';
import '../widgets/listing_image.dart';
import '../widgets/made_to_order_hint.dart';
import '../widgets/recurring_availability_hint.dart';
import '../widgets/listing_buyer_price.dart';
import '../widgets/listing_purchase_slot.dart';
import '../widgets/one_seller_cart.dart';
import '../widgets/preorder_widgets.dart';
import '../widgets/seller_avatar.dart';
import 'buyer_preorder_detail_screen.dart';
import 'add_listing_screen.dart';
import 'checkout_screen.dart';
import 'food_detail_screen.dart';
import 'home_listing_filter.dart';
import 'meal_plan_detail_screen.dart';
import '../utils/listing_catalog_order.dart';
import 'login_screen.dart';

class _CachedStorefront {
  const _CachedStorefront({required this.products, required this.campaigns});

  final List<FoodItem> products;
  final List<PreOrderCampaign> campaigns;
}

/// Session-only in-memory storefront cache, keyed by seller ID.
class SellerStorefrontMemoryCache {
  SellerStorefrontMemoryCache._();

  static final Map<String, _CachedStorefront> _bySellerId = {};

  @visibleForTesting
  static void clear() => _bySellerId.clear();

  static _CachedStorefront? _read(String sellerId) {
    final cached = _bySellerId[sellerId];
    if (cached == null) return null;
    return _CachedStorefront(
      products: List<FoodItem>.from(cached.products),
      campaigns: List<PreOrderCampaign>.from(cached.campaigns),
    );
  }

  static void clearFor(String sellerId) => _bySellerId.remove(sellerId);

  static void _write({
    required String sellerId,
    required List<FoodItem> products,
    required List<PreOrderCampaign> campaigns,
  }) {
    _bySellerId[sellerId] = _CachedStorefront(
      products: List<FoodItem>.from(products),
      campaigns: List<PreOrderCampaign>.from(campaigns),
    );
  }
}

class SellerStorefrontScreen extends StatefulWidget {
  const SellerStorefrontScreen({
    super.key,
    required this.seller,
    this.cartItems,
    this.onCartChanged,
    this.fetchListings,
    this.fetchCampaigns,
    this.nearbyContext,
    this.guestBrowse = false,
    this.guestSocietyName,
    this.browseOnly = false,
    this.initialProducts,
    this.foodTypeFilter,
    this.showOnlyOrderable = false,
  });

  final Seller seller;
  final List<CartItem>? cartItems;
  final VoidCallback? onCartChanged;

  /// Test seams. Production uses listings and campaign APIs.
  final Future<List<Map<String, dynamic>>> Function()? fetchListings;
  final Future<List<Map<String, dynamic>>> Function()? fetchCampaigns;

  /// Nearby discovery context. Does not enable cross-society ordering.
  final NearbySellerCard? nearbyContext;

  /// Public guest kitchen browse. Add/order requires authentication.
  final bool guestBrowse;
  final String? guestSocietyName;
  final bool browseOnly;
  final List<FoodItem>? initialProducts;

  /// Optional VEG / NON_VEG filter inherited from Home. Null keeps all items.
  final String? foodTypeFilter;

  /// Hides expired and sold-out dishes. Used when a seller is not selling now.
  final bool showOnlyOrderable;

  @override
  SellerStorefrontScreenState createState() => SellerStorefrontScreenState();
}

class SellerStorefrontScreenState extends State<SellerStorefrontScreen> {
  final List<CartItem> _localCart = [];
  List<FoodItem> _products = [];
  List<PreOrderCampaign> _campaigns = [];
  List<MealPlan> _mealPlans = [];
  bool _loading = true;
  bool _hasSuccessfullyLoaded = false;
  String? _error;
  bool _isOwnStorefront = false;

  List<CartItem> get _cart => widget.cartItems ?? _localCart;

  List<FoodItem> get _visibleProducts {
    final matched = listingsMatchingFoodType(
      _products,
      foodType: widget.foodTypeFilter,
    );
    if (!widget.showOnlyOrderable) return matched;
    return matched
        .where((item) => item.canAddToCart || item.blockedBySellerFssai)
        .toList();
  }

  bool get _storefrontBlockedByFssai =>
      _products.any((item) => item.blockedBySellerFssai);

  @override
  void initState() {
    super.initState();
    final cached = SellerStorefrontMemoryCache._read(widget.seller.id);
    final initial = widget.initialProducts;
    if (cached != null &&
        (cached.products.isNotEmpty || cached.campaigns.isNotEmpty)) {
      _products = cached.products;
      _campaigns = cached.campaigns;
      _hasSuccessfullyLoaded = true;
      _loading = false;
    } else if (initial != null && initial.isNotEmpty) {
      _products = List<FoodItem>.from(initial);
      _hasSuccessfullyLoaded = true;
      _loading = false;
    }
    unawaited(_resolveOwnStorefront());
    _load();
  }

  Future<void> _resolveOwnStorefront() async {
    if (widget.guestBrowse) return;
    final viewerId = await SessionService.getUserId();
    if (!mounted) return;
    setState(() {
      _isOwnStorefront =
          viewerId != null && viewerId == widget.seller.id;
    });
  }

  Future<void> _openListingEditor(FoodItem listing) async {
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => AddListingScreen(
          existingListing: listing,
          catalogType: listing.catalogType,
        ),
      ),
    );
    if (changed != true || !mounted) return;
    try {
      await MyListingsPrefetch.warm();
    } catch (_) {}
    await _load();
  }

  Future<void> reload() => _load();

  Future<void> _load() async {
    if (!_hasSuccessfullyLoaded) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      late List<Map<String, dynamic>> listingRaw;
      late List<Map<String, dynamic>> campaignRaw;
      final fetchListings = widget.fetchListings;
      final fetchCampaigns = widget.fetchCampaigns;
      if (fetchListings != null && fetchCampaigns != null) {
        final responses = await Future.wait([
          fetchListings(),
          fetchCampaigns(),
        ]);
        listingRaw = responses[0];
        campaignRaw = responses[1];
      } else if (widget.guestBrowse) {
        final raw = await ApiService.getGuestKitchenStorefront(
          widget.seller.id,
        );
        final listings = raw['listings'];
        listingRaw = listings is List
            ? listings
                  .whereType<Map>()
                  .map((item) => Map<String, dynamic>.from(item))
                  .toList()
            : <Map<String, dynamic>>[];
        campaignRaw = const [];
      } else {
        if (widget.nearbyContext != null) {
          final raw = await ApiService.getNearbySellerStorefront(
            widget.seller.id,
          );
          final listings = raw['listings'];
          listingRaw = listings is List
              ? listings
                    .whereType<Map>()
                    .map((item) => Map<String, dynamic>.from(item))
                    .toList()
              : <Map<String, dynamic>>[];
          campaignRaw = const [];
        } else {
          final societyId = await SessionService.getSocietyId();
          if (societyId == null || societyId.isEmpty) {
            if (!mounted) return;
            if (!_hasSuccessfullyLoaded) {
              setState(() {
                _products = [];
                _campaigns = [];
                _loading = false;
                _error = 'Join your society to view this storefront.';
              });
            }
            return;
          }
          final responses = await Future.wait([
            ApiService.getListings(
              societyId: societyId,
              sellerId: widget.seller.id,
              catalogType: 'REGULAR',
              status: 'discoverable',
            ),
            ApiService.getPreOrderCampaigns(
              societyId: societyId,
              sellerId: widget.seller.id,
              status: 'open',
            ),
          ]);
          listingRaw = responses[0];
          campaignRaw = responses[1];
          if (listingRaw.isEmpty) {
            try {
              listingRaw = listingMapsFromNearbySellerCard(
                await ApiService.getNearbySellerStorefront(widget.seller.id),
              );
            } catch (_) {
              // Same-society catalog stays empty when nearby is unavailable.
            }
          }
        }
      }
      var products = sortFoodItemsByCatalogOrder(
        listingRaw
            .map(FoodItem.fromJson)
            .where(
              (item) => (item.isActive || item.isExpired) && !item.isPreOrder,
            )
            .toList(),
      );
      if (products.isEmpty) {
        final seeded = widget.initialProducts;
        if (seeded != null && seeded.isNotEmpty) {
          products = seeded
              .where(
                (item) => (item.isActive || item.isExpired) && !item.isPreOrder,
              )
              .toList();
        }
      }
      final now = DateTime.now();
      final campaigns =
          campaignRaw
              .map(PreOrderCampaign.fromJson)
              .where(
                (campaign) =>
                    campaign.status == 'open' &&
                    campaign.products.isNotEmpty &&
                    now.isBefore(campaign.orderCutoffAt),
              )
              .toList()
            ..sort((a, b) => a.orderCutoffAt.compareTo(b.orderCutoffAt));
      SellerStorefrontMemoryCache._write(
        sellerId: widget.seller.id,
        products: products,
        campaigns: campaigns,
      );
      var mealPlans = <MealPlan>[];
      if (fetchListings == null && !widget.guestBrowse) {
        try {
          final raw = await ApiService.getMealPlans(sellerId: widget.seller.id);
          mealPlans = raw
              .map(MealPlan.fromJson)
              .where((plan) => plan.id.isNotEmpty)
              .toList();
        } catch (_) {
          mealPlans = const [];
        }
      }
      if (!mounted) return;
      setState(() {
        _products = products;
        _campaigns = campaigns;
        _mealPlans = mealPlans;
        _loading = false;
        _hasSuccessfullyLoaded = true;
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      if (!_hasSuccessfullyLoaded) {
        setState(() {
          _error = cleanApiError(error);
          _loading = false;
        });
      }
    }
  }

  int _cartQuantity(FoodItem food) {
    final index = _cart.indexWhere((item) => item.food.id == food.id);
    return index == -1 ? 0 : _cart[index].quantity;
  }

  Future<void> _changeCart(FoodItem food, int delta) async {
    if (widget.guestBrowse && delta > 0) {
      final allowed = await handleGuestKitchenAddToCart(context);
      if (!allowed || !mounted) return;
    }
    if (delta > 0 && food.isKitchenClosed) {
      showKitchenClosedMessage(context);
      return;
    }
    if (delta > 0 && !food.canAddToCart) {
      _show(food.addToCartBlockedMessage());
      return;
    }
    if (delta > 0) {
      final allowed = await confirmCartSellerAllowed(
        context,
        cart: _cart,
        sellerId: food.sellerId,
        sellerName: food.sellerName,
        alsoBlockedBy: CartController.instance.items,
        onViewCart: () => CartController.instance.openCheckout(context),
      );
      if (!allowed || !context.mounted) return;
      final mixConflict = cartAvailabilityConflict(_cart, food);
      if (mixConflict != null) {
        _show(mixConflict);
        return;
      }
    }
    final current = _cartQuantity(food);
    if (delta > 0 && current >= food.buyerMaxCartQuantity) {
      _show(
        'Only ${food.buyerMaxCartQuantity} available for ${food.name}.',
      );
      return;
    }
    setState(() {
      final index = _cart.indexWhere((item) => item.food.id == food.id);
      if (index == -1 && delta > 0) {
        _cart.add(CartItem(food: food));
      } else if (index != -1) {
        final nextQty = _cart[index].quantity + delta;
        if (nextQty <= 0) {
          _cart.removeAt(index);
        } else {
          _cart[index] = CartItem(food: food, quantity: nextQty);
        }
      }
    });
    widget.onCartChanged?.call();
  }

  void _show(String message) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
      );
  }

  Future<void> _checkout() async {
    if (_cart.isEmpty) return;
    final allowed = await confirmCartSellerAllowed(
      context,
      cart: _cart,
      sellerId: _cart.first.food.sellerId,
      sellerName: _cart.first.food.sellerName,
      alsoBlockedBy: CartController.instance.items,
      onViewCart: () => CartController.instance.openCheckout(context),
    );
    if (!allowed || !mounted) return;
    ApiService.prefetchPlatformFee();
    final placed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => CheckoutScreen(
          cartItems: _cart
              .map((item) => CartItem(food: item.food, quantity: item.quantity))
              .toList(),
          isCrossSociety: widget.nearbyContext != null,
          sellerFulfilment: widget.nearbyContext?.fulfilment,
          sellerSocietyName: widget.nearbyContext?.societyName,
          deliveryReachBand: widget.nearbyContext == null
              ? null
              : DeliveryReachBand.nearby,
        ),
      ),
    );
    if (placed == true && mounted) {
      setState(_cart.clear);
      widget.onCartChanged?.call();
      await _load();
    }
  }

  double get _rating {
    final reviewCount = _reviewCount;
    if (reviewCount == 0) return widget.seller.rating;
    final productTotal = _products.fold<double>(
      0,
      (sum, item) => sum + item.rating * item.reviewCount,
    );
    final campaignTotal = _campaigns
        .expand((campaign) => campaign.products)
        .fold<double>(0, (sum, item) => sum + item.rating * item.reviewCount);
    return (productTotal + campaignTotal) / reviewCount;
  }

  int get _reviewCount {
    final regular = _products.fold<int>(
      0,
      (sum, item) => sum + item.reviewCount,
    );
    final campaign = _campaigns
        .expand((campaign) => campaign.products)
        .fold<int>(0, (sum, item) => sum + item.reviewCount);
    return regular + campaign;
  }

  String? get _location {
    if (_products.isNotEmpty) return _products.first.buyerPlaceLabel;
    final society = widget.guestSocietyName?.trim();
    if (society != null && society.isNotEmpty) return society;
    if (widget.nearbyContext != null) {
      final nearbySociety = widget.nearbyContext!.societyName.trim();
      if (nearbySociety.isNotEmpty) return nearbySociety;
    }
    final block = widget.seller.block.trim();
    return block.isEmpty || block == 'Block ?' ? null : block;
  }

  String _formatCharge(double? amount) {
    final value = amount ?? 0;
    return value == value.roundToDouble()
        ? value.toInt().toString()
        : value.toString();
  }

  int get _cartCount => _cart.fold<int>(0, (sum, item) => sum + item.quantity);

  double get _cartTotal =>
      _cart.fold<double>(0, (sum, item) => sum + item.total);

  @override
  Widget build(BuildContext context) {
    return centerOnWeb(
      context,
      Scaffold(
        backgroundColor: preorderBackground,
        appBar: AppBar(
          backgroundColor: preorderBackground,
          foregroundColor: preorderText,
          elevation: 0,
          title: const Text(
            'Seller Storefront',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
        ),
        body: RefreshIndicator(
          color: preorderGreen,
          onRefresh: _load,
          child: _content(),
        ),
        floatingActionButton: widget.browseOnly || _cart.isEmpty
            ? null
            : FloatingActionButton.extended(
                onPressed: _checkout,
                backgroundColor: preorderGreen,
                foregroundColor: Colors.white,
                icon: const Icon(Icons.shopping_bag_rounded),
                label: Text(
                  '$_cartCount items  •  ${formatMoney(_cartTotal)}',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
        floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      ),
    );
  }

  Widget _content() {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 100),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 920),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _header(),
                if (_error != null && !_hasSuccessfullyLoaded) ...[
                  const SizedBox(height: 18),
                  PreOrderEmptyState(
                    title: 'Unable to load this store',
                    message: _error!,
                    action: OutlinedButton(
                      onPressed: _load,
                      child: const Text('Try again'),
                    ),
                  ),
                ] else if (_loading && !_hasSuccessfullyLoaded) ...[
                  const SizedBox(height: 28),
                  _sectionTitle('PRODUCTS'),
                  const SizedBox(height: 12),
                  _productSkeletonGrid(),
                ] else if (_visibleProducts.isEmpty &&
                    _campaigns.isEmpty &&
                    _visibleMealPlans.isEmpty) ...[
                  const SizedBox(height: 24),
                  PreOrderEmptyState(
                    title: _storefrontBlockedByFssai
                        ? 'FSSAI approval pending'
                        : widget.showOnlyOrderable
                        ? 'Not selling right now'
                        : 'Nothing available right now',
                    message: _storefrontBlockedByFssai
                        ? '${widget.seller.name} is not taking orders until FSSAI registration is approved.'
                        : widget.showOnlyOrderable
                        ? '${widget.seller.name} is not selling right now.'
                        : 'This seller has no items available right now.',
                  ),
                ] else ...[
                  if (_visibleProducts.isNotEmpty) ...[
                    const SizedBox(height: 28),
                    _sectionTitle('PRODUCTS'),
                    const SizedBox(height: 12),
                    _productGrid(),
                  ] else ...[
                    const SizedBox(height: 28),
                    const Text(
                      'No products available',
                      style: TextStyle(
                        color: preorderMuted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  if (_campaigns.isNotEmpty && !widget.guestBrowse) ...[
                    const SizedBox(height: 30),
                    _sectionTitle('PRE-ORDERS'),
                    const SizedBox(height: 12),
                    ..._campaigns.map(_campaignCard),
                  ],
                  if (_visibleMealPlans.isNotEmpty && !widget.guestBrowse) ...[
                    const SizedBox(height: 30),
                    _sectionTitle('MEAL PLANS'),
                    const SizedBox(height: 12),
                    ..._visibleMealPlans.map(_mealPlanCard),
                  ],
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _header() {
    final location = _location;
    final reviews = _reviewCount > 0 ? _reviewCount : widget.seller.reviewCount;
    final photoUrl =
        widget.seller.profilePhotoUrl ??
        _products
            .map((item) => item.sellerProfilePhotoUrl)
            .firstWhere(
              (url) => url != null && url.isNotEmpty,
              orElse: () => null,
            );
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: preorderBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SellerAvatar(
            radius: 36,
            backgroundColor: widget.seller.avatarColor,
            photoUrl: photoUrl,
            fallback: Icon(
              widget.seller.avatarIcon,
              color: preorderGreen,
              size: 34,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.seller.name,
                  style: const TextStyle(
                    color: preorderText,
                    fontSize: 24,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                if (widget.guestBrowse &&
                    (widget.guestSocietyName ?? widget.seller.block)
                        .trim()
                        .isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    widget.guestSocietyName ?? widget.seller.block,
                    style: const TextStyle(color: preorderMuted),
                  ),
                ] else if (widget.nearbyContext != null) ...[
                  const SizedBox(height: 8),
                  const Text(
                    'Nearby seller',
                    style: TextStyle(
                      color: preorderGreen,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    [
                      widget.nearbyContext!.societyName,
                      if (widget.nearbyContext!.distanceLabel.isNotEmpty)
                        widget.nearbyContext!.distanceLabel,
                    ].join(' • '),
                    style: const TextStyle(color: preorderMuted),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      if (widget.nearbyContext!.offersDelivery)
                        const Text(
                          '🛵 Seller Delivery',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      if (widget.nearbyContext!.deliveryChargeLabel != null)
                        Text(
                          widget.nearbyContext!.deliveryChargeLabel ==
                                  'Free delivery'
                              ? 'Free delivery'
                              : 'Delivery charge ₹${_formatCharge(widget.nearbyContext!.fulfilment.deliveryCharge)}',
                          style: const TextStyle(color: preorderMuted),
                        ),
                      if (widget.nearbyContext!.offersPickup)
                        const Text(
                          '🏠 Pickup Available',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                    ],
                  ),
                ],
                if (_rating > 0 || reviews > 0) ...[
                  const SizedBox(height: 7),
                  Wrap(
                    spacing: 10,
                    runSpacing: 5,
                    children: [
                      if (_rating > 0)
                        Text(
                          '⭐ ${_rating.toStringAsFixed(1)}',
                          style: const TextStyle(
                            color: preorderText,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      if (reviews > 0)
                        Text(
                          '$reviews review${reviews == 1 ? '' : 's'}',
                          style: const TextStyle(color: preorderMuted),
                        ),
                    ],
                  ),
                ],
                if (location != null) ...[
                  const SizedBox(height: 7),
                  Row(
                    children: [
                      const Icon(
                        Icons.location_on_outlined,
                        color: preorderMuted,
                        size: 17,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          location,
                          style: const TextStyle(color: preorderMuted),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _productSkeletonGrid() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 720 ? 3 : 2;
        return GridView.builder(
          key: const Key('storefront-product-skeletons'),
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: 4,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
            childAspectRatio: constraints.maxWidth >= 720 ? .78 : .72,
          ),
          itemBuilder: (context, index) => const _StorefrontProductSkeleton(),
        );
      },
    );
  }

  Widget _productGrid() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 720 ? 3 : 2;
        return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: _visibleProducts.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
            childAspectRatio: constraints.maxWidth >= 720 ? .78 : .72,
          ),
          itemBuilder: (context, index) =>
              _productCard(_visibleProducts[index]),
        );
      },
    );
  }

  Widget _productCard(FoodItem food) {
    final quantity = _cartQuantity(food);
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => FoodDetailScreen(
                food: food,
                onSellerTap: () => Navigator.pop(context),
                requireAuthToOrder: widget.guestBrowse,
              ),
            ),
          );
        },
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: preorderBorder),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    ListingImage(
                      food: food,
                      width: double.infinity,
                      height: double.infinity,
                      borderRadius: 14,
                      showTypeBadge: true,
                      showTriedBadge: !_isOwnStorefront,
                    ),
                    if (_isOwnStorefront)
                      Positioned(
                        top: 6,
                        right: 6,
                        child: Material(
                          color: Colors.white.withValues(alpha: 0.94),
                          shape: const CircleBorder(),
                          elevation: 1,
                          child: InkWell(
                            key: Key('storefront-edit-listing-${food.id}'),
                            customBorder: const CircleBorder(),
                            onTap: () => _openListingEditor(food),
                            child: const Padding(
                              padding: EdgeInsets.all(7),
                              child: Icon(
                                Icons.edit_outlined,
                                size: 18,
                                color: Color(0xFF0E5A47),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Text(
                food.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: preorderText,
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (listingSoldCaption(food.quantitySold).isNotEmpty)
                Text(
                  listingSoldCaption(food.quantitySold),
                  style: const TextStyle(
                    color: preorderMuted,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              MadeToOrderHint(food: food, compact: true),
              RecurringAvailabilityHint(food: food, compact: true),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: ListingBuyerPriceText(
                      food: food,
                      useCardLabel: true,
                      chargedStyle: const TextStyle(
                        color: preorderGreen,
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (!widget.browseOnly)
                    MarketplacePurchaseSlot(
                      food: food,
                      cartQty: quantity,
                      compact: true,
                      soldOut: const Text(
                        'Sold out',
                        style: TextStyle(
                          color: Color(0xFFD94F4F),
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      addButton: _smallButton(
                        label: 'Add',
                        onTap: () => _changeCart(food, 1),
                      ),
                      qtyStepper: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _quantityButton(
                              Icons.remove,
                              () => _changeCart(food, -1),
                            ),
                            SizedBox(
                              width: 28,
                              child: Text(
                                '$quantity',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            _quantityButton(
                              Icons.add,
                              () => _changeCart(food, 1),
                              filled: true,
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
              if (food.buyerPortionStockShortLabel != null) ...[
                const SizedBox(height: 5),
                Text(
                  food.buyerPortionStockShortLabel!,
                  style: const TextStyle(color: preorderMuted, fontSize: 11),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  List<MealPlan> get _visibleMealPlans {
    final filter = widget.foodTypeFilter;
    if (filter == null || filter.isEmpty) return _mealPlans;
    return _mealPlans.where((plan) => plan.foodType == filter).toList();
  }

  Widget _mealPlanCard(MealPlan plan) {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: preorderBorder),
      ),
      child: InkWell(
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => MealPlanDetailScreen(
                planId: plan.id,
                initialPlan: plan,
              ),
            ),
          );
        },
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.all(15),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PreOrderCoverImage(
                imageUrl: plan.imageUrl,
                width: 128,
                height: 112,
                borderRadius: 15,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      plan.name,
                      style: const TextStyle(
                        color: preorderText,
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${formatMoney(plan.pricePerMeal)} per meal',
                      style: const TextStyle(
                        color: preorderGreen,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _campaignCard(PreOrderCampaign campaign) {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: preorderBorder),
      ),
      child: InkWell(
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => BuyerPreOrderDetailScreen(
                campaignId: campaign.id,
                initialCampaign: campaign,
                regularCartHasItems: _cart.isNotEmpty,
                cartItems: _cart,
                onCartChanged: widget.onCartChanged,
                onSellerTap: () => Navigator.pop(context),
              ),
            ),
          ).then((_) => _load());
        },
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.all(15),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PreOrderCoverImage(
                imageUrl: campaign.coverImageUrl,
                width: 128,
                height: 112,
                borderRadius: 15,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const PreOrderBadge(compact: true),
                    const SizedBox(height: 8),
                    Text(
                      campaign.title,
                      style: const TextStyle(
                        color: preorderText,
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    if (campaign.description?.trim().isNotEmpty == true) ...[
                      const SizedBox(height: 4),
                      Text(
                        campaign.description!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: preorderMuted,
                          fontSize: 12,
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Text(
                      'Ready ${formatCampaignDate(campaign.fulfilmentAt)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: preorderGreen,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      formatOrderByLabel(campaign.orderCutoffAt),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: preorderMuted,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: Color(0xFFADB5B2)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _smallButton({required String label, required VoidCallback onTap}) {
    return FilledButton(
      onPressed: onTap,
      style: FilledButton.styleFrom(
        backgroundColor: preorderGreen,
        visualDensity: VisualDensity.compact,
        minimumSize: const Size(52, 36),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 12),
      ),
      child: Text(
        label,
        softWrap: false,
        maxLines: 1,
      ),
    );
  }

  Widget _quantityButton(
    IconData icon,
    VoidCallback onTap, {
    bool filled = false,
  }) {
    return IconButton(
      onPressed: onTap,
      icon: Icon(icon, size: 17),
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints.tightFor(width: 31, height: 31),
      style: IconButton.styleFrom(
        backgroundColor: filled ? preorderGreen : Colors.white,
        foregroundColor: filled ? Colors.white : preorderText,
        side: filled ? null : const BorderSide(color: Color(0xFFD4DBD8)),
      ),
    );
  }

  Widget _sectionTitle(String title) {
    return Text(
      title,
      style: const TextStyle(
        color: preorderMuted,
        fontSize: 12,
        letterSpacing: 1.2,
        fontWeight: FontWeight.w900,
      ),
    );
  }
}

class _StorefrontProductSkeleton extends StatelessWidget {
  const _StorefrontProductSkeleton();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: preorderBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: const Color(0xFFEAEFED),
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Container(
            height: 14,
            width: double.infinity,
            decoration: BoxDecoration(
              color: const Color(0xFFEAEFED),
              borderRadius: BorderRadius.circular(6),
            ),
          ),
          const SizedBox(height: 8),
          Container(
            height: 14,
            width: 64,
            decoration: BoxDecoration(
              color: const Color(0xFFEAEFED),
              borderRadius: BorderRadius.circular(6),
            ),
          ),
        ],
      ),
    );
  }
}
