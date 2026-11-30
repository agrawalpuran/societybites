import 'package:flutter/material.dart';

import 'food_type.dart';
import 'kitchen_hours.dart';
import 'listing_availability.dart';
import 'listing_categories.dart';
import 'listing_discount.dart';
import 'order_lifecycle.dart';
import 'recurring_availability.dart';
import 'partner_delivery.dart';
import 'seller_fulfilment.dart';
import 'seller_payment_preference.dart';
import 'selling_reach.dart';

const listingCatalogRegular = 'REGULAR';
const listingCatalogPreorder = 'PREORDER';

String listingSoldCaption(int quantitySold) {
  if (quantitySold <= 0) return '';
  return quantitySold == 1 ? '1 sold' : '$quantitySold sold';
}

String parseListingCatalogType(dynamic value) {
  final raw = value?.toString().trim().toUpperCase();
  return raw == listingCatalogPreorder
      ? listingCatalogPreorder
      : listingCatalogRegular;
}

enum HomeSellerSort { rating, distance }

class Seller {
  final String id;
  final String name;
  final String block;
  final double rating;
  final int reviewCount;
  final IconData avatarIcon;
  final Color avatarColor;
  final bool hasOrderableItems;
  final String? profilePhotoUrl;
  /// Society-to-society km for beyond-society Home chips. Null in-society.
  final double? distanceKm;

  const Seller({
    required this.id,
    required this.name,
    required this.block,
    required this.rating,
    this.reviewCount = 0,
    required this.avatarIcon,
    required this.avatarColor,
    this.hasOrderableItems = true,
    this.profilePhotoUrl,
    this.distanceKm,
  });

  /// Short chip/list label. Hidden at 0 km (own society).
  String? get distanceChipLabel {
    final km = distanceKm;
    if (km == null || km <= 0) return null;
    if (km < 1) return '${(km * 1000).round()} m';
    final text = km == km.roundToDouble()
        ? km.toInt().toString()
        : km.toStringAsFixed(1);
    return '$text km';
  }
}

class FoodItem {
  final String id;
  final String name;
  final String sellerId;
  final String sellerName;
  final String block;
  final String? flatNumber;
  final String? pickupLocation;
  final double price;
  /// Seller-configured sale. Regular `price` is never replaced by this layer.
  final bool discountEnabled;
  final double? discountPercent;
  final DateTime? discountStartsAt;
  final DateTime? discountEndsAt;
  final double? effectivePrice;
  final bool discountActive;
  final double rating;
  final String pickupTime;
  final String description;
  final String? imageUrl;
  final String? imageCacheKey;
  final int quantity;
  final String? weightUnit;
  final String? weightValue;
  /// Shared across sibling size SKUs. Null for single-SKU listings.
  final String? variantGroupId;
  /// Buyer-facing size label (e.g. "250 g").
  final String? variantLabel;
  /// Sibling size count for collapsed Home cards (Blinkit-style "N options").
  final int? variantOptionCount;
  final List<String> tags;
  final String? foodType;
  final String? category;
  final List<String> categories;
  final String status;
  final DateTime? availableAt;
  final DateTime? createdAt;
  final int reviewCount;
  final int quantitySold;
  final int likeCount;
  final bool likedByMe;
  /// Buyer-specific: this viewer completed a purchase of this product in 12 months.
  final bool purchasedBefore;
  final IconData icon;
  final Color bgColor;
  final String? sellerUpiId;
  final String? campaignId;
  final String? societyId;
  final String catalogType;
  final String availabilityMode;
  final int? preparationTimeMinutes;
  final int? maxDailyOrders;
  final bool madeToOrderUnavailableToday;
  final bool recurringEnabled;
  final List<int> recurringWeekdays;
  final int? recurringStartMinute;
  final int? recurringEndMinute;
  final int? recurringDailyLimit;
  final bool recurringUnavailable;
  final String recurringBuyerLabel;
  final String recurringNextLabel;
  final String recurringScheduleSummary;
  final String recurringHoursSummary;
  final String recurringDailyLimitLabel;
  final String sellerPaymentPreference;
  final SellerFulfilment sellerFulfilment;
  final SellingReachLevel? sellerSellingReachLevel;

  /// Great-circle km from the buyer's society. Set from nearby-sellers cards.
  final double? distanceKm;

  /// Apartment name for a nearby or extended seller. Absent for same-society dishes.
  final String? sellerSocietyName;
  final String? sellerProfilePhotoUrl;
  final String? kitchenOpensAt;
  final String? kitchenClosesAt;
  final bool sellerAcceptingOrders;
  final String? sellerOrderBlockReason;

  /// When true, buyer-facing UI must not show flat/block until order disclosure rules apply.
  final bool sellerHideFlatNumber;

  /// Set when a confirmed pickup order may show the seller flat to this buyer.
  final bool sellerFlatDisclosed;

  /// Seller storefront sort position. Null uses legacy created-at ordering.
  final int? displayOrder;

  const FoodItem({
    required this.id,
    required this.name,
    required this.sellerId,
    required this.sellerName,
    required this.block,
    this.flatNumber,
    this.pickupLocation,
    required this.price,
    this.discountEnabled = false,
    this.discountPercent,
    this.discountStartsAt,
    this.discountEndsAt,
    this.effectivePrice,
    this.discountActive = false,
    required this.rating,
    required this.pickupTime,
    required this.description,
    this.imageUrl,
    this.imageCacheKey,
    this.quantity = 1,
    this.weightUnit,
    this.weightValue,
    this.variantGroupId,
    this.variantLabel,
    this.variantOptionCount,
    this.tags = const [],
    this.foodType,
    this.category,
    this.categories = const [],
    this.status = 'active',
    this.availableAt,
    this.createdAt,
    this.reviewCount = 0,
    this.quantitySold = 0,
    this.likeCount = 0,
    this.likedByMe = false,
    this.purchasedBefore = false,
    required this.icon,
    required this.bgColor,
    this.sellerUpiId,
    this.campaignId,
    this.societyId,
    this.catalogType = listingCatalogRegular,
    this.availabilityMode = listingAvailabilityReadyNow,
    this.preparationTimeMinutes,
    this.maxDailyOrders,
    this.madeToOrderUnavailableToday = false,
    this.recurringEnabled = false,
    this.recurringWeekdays = const [],
    this.recurringStartMinute,
    this.recurringEndMinute,
    this.recurringDailyLimit,
    this.recurringUnavailable = false,
    this.recurringBuyerLabel = '',
    this.recurringNextLabel = '',
    this.recurringScheduleSummary = '',
    this.recurringHoursSummary = '',
    this.recurringDailyLimitLabel = '',
    this.sellerPaymentPreference = 'COD_IN_SOCIETY_UPI_OUTSIDE',
    this.sellerFulfilment = const SellerFulfilment(),
    this.sellerSellingReachLevel,
    this.distanceKm,
    this.sellerSocietyName,
    this.sellerProfilePhotoUrl,
    this.kitchenOpensAt,
    this.kitchenClosesAt,
    this.sellerAcceptingOrders = true,
    this.sellerOrderBlockReason,
    this.sellerHideFlatNumber = false,
    this.sellerFlatDisclosed = false,
    this.displayOrder,
  });

  List<String> get listingCategories {
    if (categories.isNotEmpty) return categories;
    final single = category?.trim();
    if (single == null || single.isEmpty) return const [];
    return [single];
  }

  bool get isPreOrderCatalog => catalogType == listingCatalogPreorder;

  bool get isMadeToOrder =>
      !isPreOrderCatalog &&
      !isPreOrder &&
      availabilityMode == listingAvailabilityMadeToOrder;

  bool get showsBuyerPortionStock => !isPreOrderCatalog;

  int get buyerMaxCartQuantity => quantity;

  String? get buyerPortionStockShortLabel {
    if (!showsBuyerPortionStock) return null;
    if (quantity <= 0 || isExpired) return null;
    return '$quantity left';
  }

  bool get isPreOrder {
    final id = campaignId?.trim();
    return id != null && id.isNotEmpty;
  }

  bool get isPaused => status == 'paused';
  bool get isActive => status == 'active';
  bool get isDraft => status == 'draft';
  bool get isExpired => status == 'expired';
  bool get isSoldOut => status == 'sold_out';

  /// Normal Home feed. Seller management still shows draft, paused, sold-out, and expired.
  bool get isEligibleForHomeFeed => isActive;

  static const newListingWindow = Duration(hours: 48);

  /// Listed within the last 48 hours. Review count does not affect this.
  bool isNewListing([DateTime? now]) {
    final created = createdAt;
    if (created == null) return false;
    final cutoff = (now ?? DateTime.now()).subtract(newListingWindow);
    return !created.isBefore(cutoff);
  }

  bool get isRecurringReadyNow =>
      !isPreOrderCatalog && !isPreOrder && !isMadeToOrder && recurringEnabled;

  bool get showsBuyerAvailabilityHint {
    if (isPreOrderCatalog || isPreOrder || isMadeToOrder) return false;
    return isRecurringReadyNow ||
        recurringUnavailable ||
        recurringHoursSummary.isNotEmpty ||
        recurringScheduleSummary.isNotEmpty ||
        recurringBuyerLabel.isNotEmpty;
  }

  String get recurringWindowLabel => formatRecurringWindowLabel(
    weekdays: recurringWeekdays,
    startMinute: recurringStartMinute,
    endMinute: recurringEndMinute,
    scheduleSummary: recurringScheduleSummary,
    hoursSummary: recurringHoursSummary,
  );

  bool get isKitchenClosed =>
      !isKitchenOpen(opensAt: kitchenOpensAt, closesAt: kitchenClosesAt);

  bool get canAddToCart {
    if (!sellerAcceptingOrders) return false;
    if (!isActive || madeToOrderUnavailableToday || recurringUnavailable) {
      return false;
    }
    if (isRecurringReadyNow) return true;
    return quantity > 0;
  }

  bool get blockedBySellerFssai {
    if (sellerAcceptingOrders) return false;
    final reason = sellerOrderBlockReason?.toLowerCase() ?? '';
    return reason.contains('fssai');
  }

  /// Snackbar / dialog when [canAddToCart] is false (not always stock-related).
  String addToCartBlockedMessage() {
    if (!sellerAcceptingOrders) {
      if (blockedBySellerFssai) {
        return '$sellerName is not taking orders until FSSAI registration is '
            'approved by SocietyBites.';
      }
      final reason = sellerOrderBlockReason?.trim();
      if (reason != null && reason.isNotEmpty) {
        return '$sellerName is not taking orders right now ($reason).';
      }
      return '$sellerName is not taking orders right now.';
    }
    if (isExpired) return '$name is out of stock.';
    if (recurringUnavailable) {
      if (recurringWindowLabel.isNotEmpty) {
        return '$name is not available now. Available ${recurringWindowLabel}.';
      }
      if (recurringNextLabel.isNotEmpty) {
        return '$name is not available now. $recurringNextLabel';
      }
      return '$name is not available now.';
    }
    if (madeToOrderUnavailableToday) {
      return '$name is currently unavailable.';
    }
    return '$name is sold out.';
  }

  /// Stock or item-level block shown beside price on listing cards.
  String? get listingStockUnavailableLabel {
    if (isExpired) return 'Out of stock';
    if (madeToOrderUnavailableToday) return 'Unavailable';
    if (!isRecurringReadyNow && quantity <= 0) return 'Sold out';
    return null;
  }

  bool get showFssaiPendingOnListing =>
      !sellerAcceptingOrders && blockedBySellerFssai;

  /// Primary action label on listing detail when ordering is blocked.
  String get orderActionLabel {
    if (isKitchenClosed) return 'Kitchen closed';
    final fssaiPending = showFssaiPendingOnListing;
    if (fssaiPending && recurringUnavailable) {
      return 'FSSAI approval pending';
    }
    if (recurringUnavailable) return 'Not available now';
    final stock = listingStockUnavailableLabel;
    if (fssaiPending && stock != null) {
      return '$stock · FSSAI pending';
    }
    if (!sellerAcceptingOrders) {
      return blockedBySellerFssai ? 'FSSAI approval pending' : 'Not taking orders';
    }
    if (stock != null) return stock;
    return 'Order now';
  }

  /// Human-readable pickup / seller location for cards and detail.
  String get locationLabel {
    if (sellerHideFlatNumber && !sellerFlatDisclosed) {
      return buyerSafeLocationLabel;
    }
    final parts = <String>[];
    if (flatNumber != null && flatNumber!.isNotEmpty) {
      parts.add('Flat $flatNumber');
    }
    if (block.isNotEmpty && block != 'Block ?') {
      parts.add(block);
    }
    if (parts.isEmpty && pickupLocation != null && pickupLocation!.isNotEmpty) {
      return pickupLocation!;
    }
    if (parts.isEmpty) return 'Pickup at seller home';
    return parts.join(', ');
  }

  String get buyerSafeLocationLabel {
    final society = sellerSocietyName?.trim();
    if (society != null && society.isNotEmpty) return society;
    final pickup = pickupLocation?.trim();
    if (pickup != null && pickup.isNotEmpty) return pickup;
    return 'Pickup at seller home';
  }

  /// Nearby and extended dishes show the apartment and a rough distance.
  /// Same-society dishes keep [locationLabel] (flat and block).
  String get buyerPlaceLabel {
    final society = sellerSocietyName?.trim();
    if (society == null || society.isEmpty) return locationLabel;
    final distance = homeDistanceLabel;
    if (distance == null) return society;
    return '$society · $distance';
  }

  /// Browse cards: nearby / extended show only `~x km`. Detail screens keep
  /// the apartment name via [buyerPlaceLabel].
  String get homePlaceLabel => homeDistanceLabel ?? locationLabel;

  String? get homeDistanceLabel {
    final km = distanceKm;
    if (km == null || km <= 0) return null;
    final text = km == km.roundToDouble()
        ? km.toInt().toString()
        : km.toStringAsFixed(1);
    return '~$text km';
  }

  static const _icons = [
    Icons.rice_bowl,
    Icons.dinner_dining,
    Icons.cake,
    Icons.lunch_dining,
    Icons.breakfast_dining,
    Icons.bakery_dining,
    Icons.restaurant,
    Icons.local_pizza,
  ];

  static const _colors = [
    Color(0xFFF5F0E8),
    Color(0xFF2A2A2A),
    Color(0xFFFFF0F0),
    Color(0xFFF5EEE0),
    Color(0xFFF0EDE5),
    Color(0xFFFFF5EE),
    Color(0xFFEEF5EE),
    Color(0xFFE8F5EE),
  ];

  factory FoodItem.fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString() ?? '';
    if (id.isEmpty) {
      throw const FormatException('Listing is missing an id');
    }
    final hash = id.hashCode.abs();
    final availableAtRaw = json['availableAt'];
    final availableAt = availableAtRaw == null
        ? null
        : DateTime.tryParse(availableAtRaw.toString());

    final parsedCategories = parseListingCategoriesFromJson(json);
    final hideFlat = json['sellerHideFlatNumber'] == true;
    final flatDisclosed = json['sellerFlatDisclosed'] == true;
    final redactAddress = hideFlat && !flatDisclosed;
    final rawFlat = json['flatNumber']?.toString();

    return FoodItem(
      id: id,
      name: json['name']?.toString() ?? 'Untitled',
      sellerId: json['sellerId']?.toString() ?? '',
      sellerName: json['sellerName']?.toString() ?? 'Neighbor',
      block: redactAddress ? '' : (json['block']?.toString() ?? 'Block ?'),
      flatNumber: redactAddress ? null : rawFlat,
      pickupLocation: json['pickupLocation']?.toString(),
      price: _asDouble(json['price']),
      discountEnabled: json['discountEnabled'] == true,
      discountPercent: optionalListingDiscountAmount(json['discountPercent']),
      discountStartsAt: optionalListingDiscountDate(json['discountStartsAt']),
      discountEndsAt: optionalListingDiscountDate(json['discountEndsAt']),
      effectivePrice: optionalListingDiscountAmount(json['effectivePrice']),
      discountActive: json['discountActive'] == true,
      rating: _asDouble(json['avgRating']),
      pickupTime: _formatPickupTime(availableAtRaw),
      description: json['description']?.toString() ?? '',
      imageUrl: () {
        final raw = json['imageUrl']?.toString().trim();
        if (raw == null || raw.isEmpty || raw == 'null') return null;
        return raw;
      }(),
      imageCacheKey: () {
        final url = json['imageUrl']?.toString().trim();
        if (url != null && url.isNotEmpty && url != 'null') {
          return url;
        }
        return json['updatedAt']?.toString() ??
            json['imageCacheKey']?.toString();
      }(),
      quantity: _asInt(json['quantity'], 1),
      weightUnit: json['weightUnit']?.toString(),
      weightValue: json['weightValue']?.toString(),
      variantGroupId: () {
        final value = json['variantGroupId']?.toString().trim();
        return (value == null || value.isEmpty) ? null : value;
      }(),
      variantLabel: () {
        final value = json['variantLabel']?.toString().trim();
        return (value == null || value.isEmpty) ? null : value;
      }(),
      variantOptionCount: () {
        final raw = json['variantOptionCount'];
        if (raw == null) return null;
        final n = raw is num ? raw.toInt() : int.tryParse(raw.toString());
        return (n == null || n < 1) ? null : n;
      }(),
      tags: (json['tags'] as List?)?.map((e) => e.toString()).toList() ?? [],
      foodType: parseFoodType(json['foodType']),
      category: parsedCategories.isNotEmpty
          ? parsedCategories.first
          : json['category']?.toString(),
      categories: parsedCategories,
      status: json['status']?.toString() ?? 'active',
      availableAt: availableAt,
      createdAt: DateTime.tryParse(json['createdAt']?.toString() ?? ''),
      reviewCount: _asInt(json['reviewCount'], 0),
      quantitySold: _asInt(json['quantitySold'], 0),
      likeCount: _asInt(json['likeCount'], 0),
      likedByMe: json['likedByMe'] == true,
      purchasedBefore: json['purchasedBefore'] == true,
      icon: _icons[hash % _icons.length],
      bgColor: _colors[hash % _colors.length],
      sellerUpiId: json['sellerUpiId']?.toString(),
      campaignId: () {
        final value = json['campaignId']?.toString().trim();
        return (value == null || value.isEmpty) ? null : value;
      }(),
      societyId: json['societyId']?.toString(),
      catalogType: parseListingCatalogType(json['catalogType']),
      availabilityMode: parseListingAvailabilityMode(json['availabilityMode']),
      preparationTimeMinutes: parsePreparationTimeMinutes(
        json['preparationTimeMinutes'],
      ),
      maxDailyOrders: parsePreparationTimeMinutes(json['maxDailyOrders']),
      madeToOrderUnavailableToday: json['madeToOrderUnavailableToday'] == true,
      recurringEnabled: parseRecurringEnabled(json['recurringEnabled']),
      recurringWeekdays: parseRecurringWeekdays(json['recurringWeekdays']),
      recurringStartMinute: parseOptionalInt(json['recurringStartMinute']),
      recurringEndMinute: parseOptionalInt(json['recurringEndMinute']),
      recurringDailyLimit: parseOptionalInt(json['recurringDailyLimit']),
      recurringUnavailable: json['recurringUnavailable'] == true,
      recurringBuyerLabel: json['recurringBuyerLabel']?.toString() ?? '',
      recurringNextLabel: json['recurringNextLabel']?.toString() ?? '',
      recurringScheduleSummary:
          json['recurringScheduleSummary']?.toString() ?? '',
      recurringHoursSummary: json['recurringHoursSummary']?.toString() ?? '',
      recurringDailyLimitLabel:
          json['recurringDailyLimitLabel']?.toString() ?? '',
      sellerPaymentPreference:
          json['sellerPaymentPreference']?.toString() ??
          defaultSellerPaymentPreference.apiValue,
      sellerFulfilment: SellerFulfilment.fromAuthMe(json),
      sellerSellingReachLevel: json['sellingReachLevel'] == null
          ? null
          : parseSellingReachLevel(json['sellingReachLevel']),
      distanceKm: json['distanceKm'] == null
          ? null
          : _asDouble(json['distanceKm']),
      sellerSocietyName: () {
        final raw = json['sellerSocietyName']?.toString().trim();
        if (raw == null || raw.isEmpty || raw == 'null') return null;
        return raw;
      }(),
      sellerProfilePhotoUrl: _photoUrl(
        json['sellerProfilePhotoUrl'] ?? json['profilePhotoUrl'],
      ),
      kitchenOpensAt: _clock(json['kitchenOpensAt']),
      kitchenClosesAt: _clock(json['kitchenClosesAt']),
      sellerAcceptingOrders: json['sellerAcceptingOrders'] != false,
      sellerOrderBlockReason: json['sellerOrderBlockReason']?.toString(),
      sellerHideFlatNumber: hideFlat,
      sellerFlatDisclosed: flatDisclosed,
      displayOrder: parseOptionalInt(json['displayOrder']),
    );
  }

  static String? _clock(dynamic value) {
    final raw = value?.toString().trim();
    if (raw == null || raw.isEmpty || raw == 'null') return null;
    return raw;
  }

  static String? _photoUrl(dynamic value) {
    final raw = value?.toString().trim();
    if (raw == null || raw.isEmpty || raw == 'null') return null;
    return raw;
  }

  static double _asDouble(dynamic value, [double fallback = 0]) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '') ?? fallback;
  }

  static int _asInt(dynamic value, int fallback) {
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? fallback;
  }

  static String _formatPickupTime(dynamic availableAt) {
    if (availableAt == null) return '15 min';
    final dt = DateTime.tryParse(availableAt.toString());
    if (dt == null) return '15 min';
    final hour = dt.hour > 12 ? dt.hour - 12 : dt.hour;
    final ampm = dt.hour >= 12 ? 'PM' : 'AM';
    return '${hour == 0 ? 12 : hour}:${dt.minute.toString().padLeft(2, '0')} $ampm';
  }

  FoodItem withVariantOptionCount(int count) {
    return FoodItem(
      id: id,
      name: name,
      sellerId: sellerId,
      sellerName: sellerName,
      block: block,
      flatNumber: flatNumber,
      pickupLocation: pickupLocation,
      price: price,
      discountEnabled: discountEnabled,
      discountPercent: discountPercent,
      discountStartsAt: discountStartsAt,
      discountEndsAt: discountEndsAt,
      effectivePrice: effectivePrice,
      discountActive: discountActive,
      rating: rating,
      pickupTime: pickupTime,
      description: description,
      imageUrl: imageUrl,
      imageCacheKey: imageCacheKey,
      quantity: quantity,
      weightUnit: weightUnit,
      weightValue: weightValue,
      variantGroupId: variantGroupId,
      variantLabel: variantLabel,
      variantOptionCount: count,
      tags: tags,
      foodType: foodType,
      category: category,
      categories: categories,
      status: status,
      availableAt: availableAt,
      createdAt: createdAt,
      reviewCount: reviewCount,
      quantitySold: quantitySold,
      likeCount: likeCount,
      likedByMe: likedByMe,
      purchasedBefore: purchasedBefore,
      icon: icon,
      bgColor: bgColor,
      sellerUpiId: sellerUpiId,
      campaignId: campaignId,
      societyId: societyId,
      catalogType: catalogType,
      availabilityMode: availabilityMode,
      preparationTimeMinutes: preparationTimeMinutes,
      maxDailyOrders: maxDailyOrders,
      madeToOrderUnavailableToday: madeToOrderUnavailableToday,
      recurringEnabled: recurringEnabled,
      recurringWeekdays: recurringWeekdays,
      recurringStartMinute: recurringStartMinute,
      recurringEndMinute: recurringEndMinute,
      recurringDailyLimit: recurringDailyLimit,
      recurringUnavailable: recurringUnavailable,
      recurringBuyerLabel: recurringBuyerLabel,
      recurringNextLabel: recurringNextLabel,
      recurringScheduleSummary: recurringScheduleSummary,
      recurringHoursSummary: recurringHoursSummary,
      recurringDailyLimitLabel: recurringDailyLimitLabel,
      sellerPaymentPreference: sellerPaymentPreference,
      sellerFulfilment: sellerFulfilment,
      sellerSellingReachLevel: sellerSellingReachLevel,
      distanceKm: distanceKm,
      sellerSocietyName: sellerSocietyName,
      sellerProfilePhotoUrl: sellerProfilePhotoUrl,
      kitchenOpensAt: kitchenOpensAt,
      kitchenClosesAt: kitchenClosesAt,
      sellerAcceptingOrders: sellerAcceptingOrders,
      sellerOrderBlockReason: sellerOrderBlockReason,
      sellerHideFlatNumber: sellerHideFlatNumber,
      sellerFlatDisclosed: sellerFlatDisclosed,
      displayOrder: displayOrder,
    );
  }
}

class CartItem {
  final FoodItem food;
  int quantity;

  CartItem({required this.food, this.quantity = 1});

  double get total =>
      resolveListingDisplayPrice(
        regularPrice: food.price,
        discountActive: food.discountActive,
        effectivePrice: food.effectivePrice,
        discountPercent: food.discountPercent,
      ).chargedPrice *
      quantity;
}

class Review {
  final String name;
  final String? flatNumber;
  final String? block;
  final double rating;
  final String comment;
  final List<String> tags;
  final String? listingName;
  final DateTime? createdAt;

  const Review({
    required this.name,
    this.flatNumber,
    this.block,
    required this.rating,
    required this.comment,
    required this.tags,
    this.listingName,
    this.createdAt,
  });

  String get displayName {
    final parts = <String>[name];
    if (flatNumber != null && flatNumber!.isNotEmpty) {
      parts.add('Flat $flatNumber');
    }
    return parts.join(', ');
  }

  factory Review.fromJson(Map<String, dynamic> json) {
    return Review(
      name: (json['name'] as String?) ?? 'Neighbor',
      flatNumber: json['flatNumber'] as String?,
      block: json['block'] as String?,
      rating: (json['rating'] as num).toDouble(),
      comment: (json['comment'] as String?) ?? '',
      tags: (json['tags'] as List?)?.map((e) => e.toString()).toList() ?? [],
      listingName: json['listingName'] as String?,
      createdAt: json['createdAt'] != null
          ? DateTime.tryParse(json['createdAt'].toString())
          : null,
    );
  }
}

class OrderLineItem {
  final FoodItem food;
  final int quantity;
  final double unitPrice;
  final double? originalUnitPrice;
  final double? discountPercent;

  const OrderLineItem({
    required this.food,
    required this.quantity,
    required this.unitPrice,
    this.originalUnitPrice,
    this.discountPercent,
  });

  double get lineTotal => unitPrice * quantity;

  factory OrderLineItem.fromJson(Map<String, dynamic> json) {
    final listingJson = json['listing'] as Map?;
    final food = listingJson != null
        ? FoodItem.fromJson(Map<String, dynamic>.from(listingJson))
        : FoodItem.fromJson({
            'id': 'unknown',
            'name': 'Order item',
            'sellerId': '',
            'price': json['unitPrice'] ?? 0,
          });

    return OrderLineItem(
      food: food,
      quantity: (json['quantity'] as num?)?.toInt() ?? 1,
      unitPrice: (json['unitPrice'] as num?)?.toDouble() ?? food.price,
      originalUnitPrice: optionalListingDiscountAmount(json['originalUnitPrice']),
      discountPercent: optionalListingDiscountAmount(json['discountPercent']),
    );
  }
}

class Order {
  final String id;
  final String orderId;
  final List<OrderLineItem> items;
  final String date;
  final String status;
  final int statusStep;
  final double orderTotal;
  final double subtotal;
  final double communityFee;
  final double deliveryCharge;
  final bool deliveryChargePending;
  final double? upiPayableAmount;
  final bool upiFoodCashDeliverySplit;
  final String? deliveryCollectBy;
  final bool deliveryCashConfirmed;
  final bool isCrossSociety;
  final String? couponCode;
  final double? couponDiscount;
  final String type;
  final String? campaignId;
  final String? fulfilmentMethod;
  final String? fulfilmentNotes;
  final DateTime? fulfilmentAt;
  final String? campaignTitle;
  final DateTime? campaignOrderCutoffAt;
  final String? paymentMethod;
  final String paymentStatus;
  /// direct_upi | cashfree. Null until checkout locks a provider.
  final String? paymentProvider;
  final bool hasReview;
  final String? rejectReason;
  final DateTime? rejectedAt;
  final String? cancelReason;

  /// Seller owes the buyer this order's money back: UPI was marked paid but the
  /// order ended without food. The platform never holds funds, so settlement is
  /// between the two of them.
  final bool refundDue;

  /// Server decides when Can't fulfil is still open, since auto-accepted orders
  /// keep it past acceptance.
  final bool sellerCanDecline;
  final DateTime? completedAt;
  final DateTime? cancelledAt;
  final DateTime? expectedReadyAt;
  final DateTime? requestedReadyAt;
  final DateTime? createdAt;
  final String? buyerName;
  final String? buyerPhone;
  final String? buyerPhoneMasked;
  final bool canRevealBuyerPhone;
  final String? sellerPhone;
  final String? sellerPhoneMasked;
  final bool canRevealSellerPhone;
  final String? buyerFlatNumber;
  final String? buyerBlock;
  final String? buyerSocietyName;
  final String? buyerSocietyAddress;
  final String? buyerCity;
  final String? sellerSocietyName;
  final double? distanceKm;
  final int unreadMessageCount;
  /// Null unless this order was locked to partner delivery at create.
  final String? deliveryProvider;
  final PartnerDelivery? partnerDelivery;

  const Order({
    required this.id,
    required this.orderId,
    required this.items,
    required this.date,
    required this.status,
    required this.statusStep,
    required this.orderTotal,
    required this.subtotal,
    required this.communityFee,
    this.deliveryCharge = 0,
    this.deliveryChargePending = false,
    this.upiPayableAmount,
    this.upiFoodCashDeliverySplit = false,
    this.deliveryCollectBy,
    this.deliveryCashConfirmed = false,
    this.isCrossSociety = false,
    this.couponCode,
    this.couponDiscount,
    this.type = 'regular',
    this.campaignId,
    this.fulfilmentMethod,
    this.fulfilmentNotes,
    this.fulfilmentAt,
    this.campaignTitle,
    this.campaignOrderCutoffAt,
    this.paymentMethod,
    this.paymentStatus = 'pending',
    this.paymentProvider,
    this.hasReview = false,
    this.rejectReason,
    this.rejectedAt,
    this.cancelReason,
    this.refundDue = false,
    this.sellerCanDecline = false,
    this.completedAt,
    this.cancelledAt,
    this.expectedReadyAt,
    this.requestedReadyAt,
    this.createdAt,
    this.buyerName,
    this.buyerPhone,
    this.buyerPhoneMasked,
    this.canRevealBuyerPhone = false,
    this.sellerPhone,
    this.sellerPhoneMasked,
    this.canRevealSellerPhone = false,
    this.buyerFlatNumber,
    this.buyerBlock,
    this.buyerSocietyName,
    this.buyerSocietyAddress,
    this.buyerCity,
    this.sellerSocietyName,
    this.distanceKm,
    this.unreadMessageCount = 0,
    this.deliveryProvider,
    this.partnerDelivery,
  });

  bool get buyerHasPaid =>
      paymentStatus == 'buyer_marked_paid' ||
      paymentStatus == 'seller_confirmed' ||
      paymentStatus == 'paid';

  bool get foodUpiConfirmed =>
      paymentStatus == 'seller_confirmed' || paymentStatus == 'paid';

  /// Amount the buyer should pay via UPI (food-only when outside delivery is deferred).
  double get upiPaymentAmount {
    if (upiPayableAmount != null) {
      return upiPayableAmount!.clamp(0, double.infinity);
    }
    if (upiFoodCashDeliverySplit && !foodUpiConfirmed) {
      final discount = couponDiscount ?? 0;
      return (subtotal + communityFee - discount).clamp(0, double.infinity);
    }
    return orderTotal;
  }

  bool get needsDeliveryCashConfirm =>
      upiFoodCashDeliverySplit &&
      deliveryCharge > 0 &&
      !deliveryCashConfirmed &&
      (status == 'ready' || status == 'picked_up');
  bool get isRejected => status == 'rejected';
  bool get isCancelled => status == 'cancelled';
  bool get isPreOrder => type == 'pre_order';
  bool get isSubscriptionPack => type == 'subscription_pack';
  bool get canCancelPreOrder =>
      isPreOrder &&
      campaignOrderCutoffAt != null &&
      DateTime.now().isBefore(campaignOrderCutoffAt!) &&
      (status == 'pending' || status == 'accepted');

  bool get canBuyerCancel {
    if (isPreOrder) {
      if (campaignOrderCutoffAt == null ||
          !DateTime.now().isBefore(campaignOrderCutoffAt!)) {
        return false;
      }
    }
    return BuyerOrderLifecycle.canCancel(
      status: status,
      paymentStatus: paymentStatus,
      paymentMethod: paymentMethod,
      sellerCanDecline: sellerCanDecline,
    );
  }

  bool get isTerminal =>
      status == 'completed' || status == 'cancelled' || status == 'rejected';

  /// Placed date and time for order cards, e.g. "Today, 10:37 AM".
  String get placedAtLabel {
    final at = createdAt;
    if (at == null) return date;
    return formatPlacedAt(at);
  }

  bool isInBuyerActiveTab([DateTime? now]) =>
      BuyerOrderVisibility.isInBuyerActiveTab(
        status: status,
        completedAt: completedAt,
        rejectedAt: rejectedAt,
        cancelledAt: cancelledAt,
        now: now,
      );

  /// Show Ready-by estimate only before the order is actually marked ready.
  bool get showExpectedReadyAt =>
      expectedReadyAt != null &&
      (status == 'accepted' || status == 'preparing');

  bool get hasMadeToOrderItems => items.any((item) => item.food.isMadeToOrder);

  bool get hasReadyNowItems => items.any((item) {
    final food = item.food;
    return !food.isPreOrderCatalog && !food.isMadeToOrder;
  });

  int? get usualPreparationMinutes {
    final mins = items
        .where((item) => item.food.isMadeToOrder)
        .map((item) => item.food.preparationTimeMinutes ?? 0)
        .where((value) => value > 0);
    if (mins.isEmpty) return null;
    return mins.reduce((a, b) => a > b ? a : b);
  }

  String get usualLeadTimeLabel => formatUsualLeadTime(usualPreparationMinutes);

  bool get requestedEarlierThanUsualLead {
    final requested = requestedReadyAt;
    final placedAt = createdAt;
    final minutes = usualPreparationMinutes;
    if (requested == null || placedAt == null || minutes == null) {
      return false;
    }
    return requested.isBefore(placedAt.add(Duration(minutes: minutes)));
  }

  /// Seller-facing buyer label: name, apartment, then flat and block.
  String get buyerLabel {
    final parts = <String>[];
    final name = buyerName?.trim();
    if (name != null && name.isNotEmpty) parts.add(name);

    final society = buyerSocietyName?.trim();
    if (society != null && society.isNotEmpty) parts.add(society);

    final location = <String>[];
    if (buyerBlock != null && buyerBlock!.trim().isNotEmpty) {
      location.add('Block ${buyerBlock!.trim()}');
    }
    if (buyerFlatNumber != null && buyerFlatNumber!.trim().isNotEmpty) {
      location.add('Flat ${buyerFlatNumber!.trim()}');
    }
    if (location.isNotEmpty) parts.add(location.join(', '));

    if (parts.isEmpty) return 'Neighbor';
    return parts.join(' · ');
  }

  String get buyerNameLabel {
    final name = buyerName?.trim();
    if (name != null && name.isNotEmpty) return name;
    return 'Neighbor';
  }

  /// True when [userId] sells at least one line on this order.
  bool isSellerKitchenOrderFor(String? userId) {
    if (userId == null || userId.isEmpty) return false;
    return items.any((item) => item.food.sellerId == userId);
  }

  bool get isPartnerDelivery =>
      (deliveryProvider ?? '').toLowerCase() == 'prorouting' ||
      partnerDelivery != null;

  bool get isOutsideSellerDelivery =>
      !isPartnerDelivery &&
      isCrossSociety &&
      (fulfilmentMethod?.trim() == 'seller_delivery');

  bool get buyerShowsDeliveryCollectGuidance =>
      isOutsideSellerDelivery &&
      (deliveryChargePending || deliveryCharge > 0);

  bool get deliveryFeeCollectedByPartner =>
      deliveryCollectBy == 'delivery_person';

  String? get sellerUpiForOrder {
    for (final item in items) {
      final upi = item.food.sellerUpiId?.trim();
      if (upi != null && upi.isNotEmpty) return upi;
    }
    return null;
  }

  /// On seller kitchen cards, the fulfilment banner holds the address.
  String get sellerKitchenBuyerLine {
    final method = fulfilmentMethod?.trim() ?? '';
    final label = method.isNotEmpty ? buyerNameLabel : buyerLabel;
    return 'Buyer · $label';
  }

  String get buyerDoorLabel {
    final location = <String>[];
    final block = buyerBlock?.trim() ?? '';
    final flat = buyerFlatNumber?.trim() ?? '';
    if (block.isNotEmpty) location.add('Block $block');
    if (flat.isNotEmpty) location.add('Flat $flat');
    return location.join(', ');
  }

  /// Society, door, and street the seller needs for delivery or pickup ID.
  String get buyerAddressForSeller {
    final parts = <String>[];
    final society = buyerSocietyName?.trim() ?? '';
    if (society.isNotEmpty) parts.add(society);
    final door = buyerDoorLabel;
    if (door.isNotEmpty) parts.add(door);
    final street = buyerSocietyAddress?.trim() ?? '';
    if (street.isNotEmpty && street != society) parts.add(street);
    final city = buyerCity?.trim() ?? '';
    if (city.isNotEmpty && !parts.join(' ').toLowerCase().contains(city.toLowerCase())) {
      parts.add(city);
    }
    return parts.join('\n');
  }

  String get buyerMapsQuery =>
      buyerAddressForSeller.replaceAll('\n', ', ').trim();

  bool get isSellerDelivery =>
      fulfilmentMethod?.trim() == 'seller_delivery';

  bool get _orderCallWindowOpen {
    if (isRejected || isCancelled || status == 'pending') return false;
    if (status != 'accepted' && status != 'ready' && status != 'completed') {
      return false;
    }
    if (paymentMethod == 'cash') return true;
    return foodUpiConfirmed;
  }

  /// Client-side gate so a leaked phone in older API payloads is still hidden.
  bool get sellerMayAccessBuyerPhone {
    if (canRevealBuyerPhone) return true;
    if (!_orderCallWindowOpen) return false;
    return isSellerDelivery;
  }

  bool get buyerMayCallSeller {
    if (canRevealSellerPhone) return true;
    if (!_orderCallWindowOpen) return false;
    return (sellerPhone?.trim() ?? '').isNotEmpty;
  }

  /// Rough society-to-society distance. Empty for same-society orders.
  String get approxDistanceLabel {
    final km = distanceKm;
    if (km == null || km <= 0) return '';
    final text = km == km.roundToDouble()
        ? km.toInt().toString()
        : km.toStringAsFixed(1);
    return '~$text km';
  }

  FoodItem get food => items.isNotEmpty ? items.first.food : _placeholderFood;

  int get quantity => items.fold<int>(0, (sum, item) => sum + item.quantity);

  double get total => orderTotal;

  String get itemsSummary {
    if (items.isEmpty) return 'Order item';
    if (items.length == 1) {
      return items.first.quantity > 1
          ? '${items.first.food.name} ×${items.first.quantity}'
          : items.first.food.name;
    }
    return '${items.length} items ($quantity portions)';
  }

  String get cancelItemsLabel {
    if (items.isEmpty) return '';
    return items
        .map((item) {
          final name = item.food.name.trim().isEmpty
              ? 'Item'
              : item.food.name.trim();
          return item.quantity > 1 ? '$name ×${item.quantity}' : name;
        })
        .join(', ');
  }

  String get buyerCancelConfirmMessage {
    final itemsLabel = cancelItemsLabel;
    final heading = itemsLabel.isEmpty ? orderId : '$orderId · $itemsLabel';
    final reason = isPreOrder
        ? 'Pre-orders can only be cancelled before the campaign cutoff. The seller will be notified.'
        : 'The seller will be notified and inventory will be restored.';
    return '$heading\n\n$reason';
  }

  String get sellerLabel {
    if (items.isEmpty) return 'Neighbor';
    final sellers = items.map((item) => item.food.sellerName).toSet().toList();
    return sellers.join(', ');
  }

  Order withCampaign(PreOrderCampaign campaign) {
    return Order(
      id: id,
      orderId: orderId,
      items: items,
      date: date,
      status: status,
      statusStep: statusStep,
      orderTotal: orderTotal,
      subtotal: subtotal,
      communityFee: communityFee,
      deliveryCharge: deliveryCharge,
      couponCode: couponCode,
      couponDiscount: couponDiscount,
      type: type,
      campaignId: campaignId,
      fulfilmentMethod: fulfilmentMethod,
      fulfilmentNotes: fulfilmentNotes,
      fulfilmentAt: fulfilmentAt,
      campaignTitle: campaign.title,
      campaignOrderCutoffAt: campaign.orderCutoffAt,
      paymentMethod: paymentMethod,
      paymentStatus: paymentStatus,
      paymentProvider: paymentProvider,
      hasReview: hasReview,
      rejectReason: rejectReason,
      rejectedAt: rejectedAt,
      cancelReason: cancelReason,
      refundDue: refundDue,
      sellerCanDecline: sellerCanDecline,
      completedAt: completedAt,
      cancelledAt: cancelledAt,
      expectedReadyAt: expectedReadyAt,
      requestedReadyAt: requestedReadyAt,
      createdAt: createdAt,
      buyerName: buyerName,
      buyerPhone: buyerPhone,
      buyerPhoneMasked: buyerPhoneMasked,
      canRevealBuyerPhone: canRevealBuyerPhone,
      sellerPhone: sellerPhone,
      sellerPhoneMasked: sellerPhoneMasked,
      canRevealSellerPhone: canRevealSellerPhone,
      buyerFlatNumber: buyerFlatNumber,
      buyerBlock: buyerBlock,
      buyerSocietyName: buyerSocietyName,
      buyerSocietyAddress: buyerSocietyAddress,
      buyerCity: buyerCity,
      sellerSocietyName: sellerSocietyName,
      distanceKm: distanceKm,
      unreadMessageCount: unreadMessageCount,
      deliveryProvider: deliveryProvider,
      partnerDelivery: partnerDelivery,
    );
  }

  Order withUnreadCount(int count) {
    if (count == unreadMessageCount) return this;
    return Order(
      id: id,
      orderId: orderId,
      items: items,
      date: date,
      status: status,
      statusStep: statusStep,
      orderTotal: orderTotal,
      subtotal: subtotal,
      communityFee: communityFee,
      deliveryCharge: deliveryCharge,
      couponCode: couponCode,
      couponDiscount: couponDiscount,
      type: type,
      campaignId: campaignId,
      fulfilmentMethod: fulfilmentMethod,
      fulfilmentNotes: fulfilmentNotes,
      fulfilmentAt: fulfilmentAt,
      campaignTitle: campaignTitle,
      campaignOrderCutoffAt: campaignOrderCutoffAt,
      paymentMethod: paymentMethod,
      paymentStatus: paymentStatus,
      paymentProvider: paymentProvider,
      hasReview: hasReview,
      rejectReason: rejectReason,
      rejectedAt: rejectedAt,
      cancelReason: cancelReason,
      refundDue: refundDue,
      sellerCanDecline: sellerCanDecline,
      completedAt: completedAt,
      cancelledAt: cancelledAt,
      expectedReadyAt: expectedReadyAt,
      requestedReadyAt: requestedReadyAt,
      createdAt: createdAt,
      buyerName: buyerName,
      buyerPhone: buyerPhone,
      buyerPhoneMasked: buyerPhoneMasked,
      canRevealBuyerPhone: canRevealBuyerPhone,
      sellerPhone: sellerPhone,
      sellerPhoneMasked: sellerPhoneMasked,
      canRevealSellerPhone: canRevealSellerPhone,
      buyerFlatNumber: buyerFlatNumber,
      buyerBlock: buyerBlock,
      buyerSocietyName: buyerSocietyName,
      buyerSocietyAddress: buyerSocietyAddress,
      buyerCity: buyerCity,
      sellerSocietyName: sellerSocietyName,
      distanceKm: distanceKm,
      unreadMessageCount: count,
      deliveryProvider: deliveryProvider,
      partnerDelivery: partnerDelivery,
    );
  }

  static const _placeholderFood = FoodItem(
    id: 'unknown',
    name: 'Order item',
    sellerId: '',
    sellerName: 'Neighbor',
    block: '',
    price: 0,
    rating: 0,
    pickupTime: '',
    description: '',
    icon: Icons.restaurant,
    bgColor: Color(0xFFF0F2F1),
  );

  factory Order.fromJson(Map<String, dynamic> json) {
    final rawItems = (json['items'] as List?) ?? [];
    final items = rawItems
        .map(
          (item) =>
              OrderLineItem.fromJson(Map<String, dynamic>.from(item as Map)),
        )
        .toList();

    final createdAt = DateTime.tryParse(json['createdAt']?.toString() ?? '');
    final date = createdAt != null ? _formatDate(createdAt) : 'Today';

    final apiTotal = (json['total'] as num?)?.toDouble();
    final computedSubtotal = items.fold<double>(
      0,
      (sum, item) => sum + item.lineTotal,
    );

    return Order(
      id:
          json['id']?.toString() ??
          json['orderId']?.toString() ??
          json['orderNumber']?.toString() ??
          '',
      orderId:
          (json['orderId'] as String?) ??
          (json['orderNumber'] as String?) ??
          json['id']?.toString() ??
          '',
      items: items,
      date: date,
      status: (json['status'] as String?) ?? 'pending',
      statusStep: (json['statusStep'] as num?)?.toInt() ?? 0,
      orderTotal: apiTotal ?? computedSubtotal,
      subtotal: (json['subtotal'] as num?)?.toDouble() ?? computedSubtotal,
      communityFee: (json['communityFee'] as num?)?.toDouble() ?? 0,
      deliveryCharge: (json['deliveryCharge'] as num?)?.toDouble() ?? 0,
      deliveryChargePending: json['deliveryChargePending'] == true,
      upiPayableAmount: (json['upiPayableAmount'] as num?)?.toDouble(),
      upiFoodCashDeliverySplit: json['upiFoodCashDeliverySplit'] == true,
      deliveryCollectBy: json['deliveryCollectBy'] as String?,
      deliveryCashConfirmed: json['deliveryCashConfirmed'] == true,
      isCrossSociety: json['isCrossSociety'] == true,
      couponCode: json['couponCode'] as String?,
      couponDiscount: (json['couponDiscount'] as num?)?.toDouble(),
      type: (json['type'] as String?) ?? 'regular',
      campaignId: json['campaignId'] as String?,
      fulfilmentMethod: json['fulfilmentMethod'] as String?,
      fulfilmentNotes: json['fulfilmentNotes'] as String?,
      fulfilmentAt: DateTime.tryParse(json['fulfilmentAt']?.toString() ?? ''),
      paymentMethod: json['paymentMethod'] as String?,
      paymentStatus: (json['paymentStatus'] as String?) ?? 'pending',
      paymentProvider: json['paymentProvider'] as String?,
      hasReview: json['hasReview'] == true,
      rejectReason: json['rejectReason'] as String?,
      rejectedAt: _jsonDate(json, 'rejectedAt'),
      cancelReason: json['cancelReason'] as String?,
      refundDue: json['refundDue'] == true,
      sellerCanDecline: json['sellerCanDecline'] == true,
      completedAt: _jsonDate(json, 'completedAt'),
      cancelledAt: _jsonDate(json, 'cancelledAt'),
      expectedReadyAt: _jsonDate(json, 'expectedReadyAt'),
      requestedReadyAt: _jsonDate(json, 'requestedReadyAt'),
      createdAt: createdAt,
      buyerName: json['buyerName'] as String?,
      buyerPhone: json['buyerPhone'] as String?,
      buyerPhoneMasked: json['buyerPhoneMasked'] as String?,
      canRevealBuyerPhone: json['canRevealBuyerPhone'] == true,
      sellerPhone: json['sellerPhone'] as String?,
      sellerPhoneMasked: json['sellerPhoneMasked'] as String?,
      canRevealSellerPhone: json['canRevealSellerPhone'] == true,
      buyerFlatNumber: json['buyerFlatNumber'] as String?,
      buyerBlock: json['buyerBlock'] as String?,
      buyerSocietyName: json['buyerSocietyName'] as String?,
      buyerSocietyAddress: json['buyerSocietyAddress'] as String?,
      buyerCity: json['buyerCity'] as String?,
      sellerSocietyName: json['sellerSocietyName'] as String?,
      distanceKm: (json['distanceKm'] as num?)?.toDouble(),
      unreadMessageCount: (json['unreadMessageCount'] as num?)?.toInt() ?? 0,
      deliveryProvider: json['deliveryProvider'] as String?,
      partnerDelivery: json['delivery'] is Map
          ? PartnerDelivery.fromJson(json['delivery'])
          : null,
    );
  }

  /// Fills line items from checkout cart when create-order JSON omits them.
  static Order withCartLineItemsIfMissing(
    Order order,
    List<CartItem> cart,
  ) {
    if (order.items.isNotEmpty || cart.isEmpty) return order;
    final items = cart
        .map(
          (item) {
            final quote = resolveListingDisplayPrice(
              regularPrice: item.food.price,
              discountActive: item.food.discountActive,
              effectivePrice: item.food.effectivePrice,
              discountPercent: item.food.discountPercent,
            );
            return OrderLineItem(
              food: item.food,
              quantity: item.quantity,
              unitPrice: quote.chargedPrice,
              originalUnitPrice:
                  quote.saleActive ? quote.regularPrice : null,
              discountPercent:
                  quote.saleActive ? quote.discountPercent : null,
            );
          },
        )
        .toList();
    return mergePreservingDetails(
      order,
      Order(
        id: order.id,
        orderId: order.orderId,
        items: items,
        date: order.date,
        status: order.status,
        statusStep: order.statusStep,
        orderTotal: order.orderTotal,
        subtotal: order.subtotal,
        communityFee: order.communityFee,
      ),
    );
  }

  /// Keeps line items and display fields when [updated] is a partial API row.
  static Order mergePreservingDetails(Order prior, Order updated) {
    return Order(
      id: updated.id,
      orderId: updated.orderId,
      items: updated.items.isNotEmpty ? updated.items : prior.items,
      date: updated.date,
      status: updated.status,
      statusStep: updated.statusStep,
      orderTotal: updated.orderTotal > 0 ? updated.orderTotal : prior.orderTotal,
      subtotal: updated.subtotal > 0 ? updated.subtotal : prior.subtotal,
      communityFee: updated.communityFee,
      deliveryCharge: updated.deliveryCharge,
      deliveryChargePending: updated.deliveryChargePending,
      upiPayableAmount: updated.upiPayableAmount ?? prior.upiPayableAmount,
      upiFoodCashDeliverySplit: updated.upiFoodCashDeliverySplit ||
          prior.upiFoodCashDeliverySplit,
      deliveryCollectBy: updated.deliveryCollectBy ?? prior.deliveryCollectBy,
      deliveryCashConfirmed: updated.deliveryCashConfirmed,
      isCrossSociety: updated.isCrossSociety || prior.isCrossSociety,
      couponCode: updated.couponCode ?? prior.couponCode,
      couponDiscount: updated.couponDiscount ?? prior.couponDiscount,
      type: updated.type,
      campaignId: updated.campaignId ?? prior.campaignId,
      fulfilmentMethod: updated.fulfilmentMethod ?? prior.fulfilmentMethod,
      fulfilmentNotes: updated.fulfilmentNotes ?? prior.fulfilmentNotes,
      fulfilmentAt: updated.fulfilmentAt ?? prior.fulfilmentAt,
      campaignTitle: updated.campaignTitle ?? prior.campaignTitle,
      campaignOrderCutoffAt:
          updated.campaignOrderCutoffAt ?? prior.campaignOrderCutoffAt,
      paymentMethod: updated.paymentMethod ?? prior.paymentMethod,
      paymentStatus: updated.paymentStatus,
      paymentProvider: updated.paymentProvider ?? prior.paymentProvider,
      hasReview: updated.hasReview,
      rejectReason: updated.rejectReason ?? prior.rejectReason,
      rejectedAt: updated.rejectedAt ?? prior.rejectedAt,
      cancelReason: updated.cancelReason ?? prior.cancelReason,
      refundDue: updated.refundDue,
      sellerCanDecline: updated.sellerCanDecline,
      completedAt: updated.completedAt ?? prior.completedAt,
      cancelledAt: updated.cancelledAt ?? prior.cancelledAt,
      expectedReadyAt: updated.expectedReadyAt ?? prior.expectedReadyAt,
      requestedReadyAt: updated.requestedReadyAt ?? prior.requestedReadyAt,
      createdAt: updated.createdAt ?? prior.createdAt,
      buyerName: updated.buyerName ?? prior.buyerName,
      buyerPhone: updated.buyerPhone ?? prior.buyerPhone,
      buyerPhoneMasked: updated.buyerPhoneMasked ?? prior.buyerPhoneMasked,
      canRevealBuyerPhone:
          updated.canRevealBuyerPhone || prior.canRevealBuyerPhone,
      sellerPhone: updated.sellerPhone ?? prior.sellerPhone,
      sellerPhoneMasked: updated.sellerPhoneMasked ?? prior.sellerPhoneMasked,
      canRevealSellerPhone:
          updated.canRevealSellerPhone || prior.canRevealSellerPhone,
      buyerFlatNumber: updated.buyerFlatNumber ?? prior.buyerFlatNumber,
      buyerBlock: updated.buyerBlock ?? prior.buyerBlock,
      buyerSocietyName: updated.buyerSocietyName ?? prior.buyerSocietyName,
      buyerSocietyAddress:
          updated.buyerSocietyAddress ?? prior.buyerSocietyAddress,
      buyerCity: updated.buyerCity ?? prior.buyerCity,
      sellerSocietyName: updated.sellerSocietyName ?? prior.sellerSocietyName,
      distanceKm: updated.distanceKm ?? prior.distanceKm,
      unreadMessageCount: updated.unreadMessageCount,
      deliveryProvider: updated.deliveryProvider ?? prior.deliveryProvider,
      partnerDelivery: updated.partnerDelivery ?? prior.partnerDelivery,
    );
  }

  /// Merges lightweight PATCH /orders/:id/status JSON onto a cached order.
  static Order mergeStatusPatch(Order prior, Map<String, dynamic> json) {
    if (json['statusPatch'] != true) {
      final full = Order.fromJson(json);
      if (full.items.isNotEmpty) return full;
    }

    DateTime? at(String key) {
      if (!json.containsKey(key)) return null;
      return _jsonDate(json, key);
    }

    final patched = Order(
      id: prior.id,
      orderId: prior.orderId,
      items: prior.items,
      date: prior.date,
      status: json['status'] as String? ?? prior.status,
      statusStep: (json['statusStep'] as num?)?.toInt() ?? prior.statusStep,
      orderTotal: (json['total'] as num?)?.toDouble() ??
          (json['orderTotal'] as num?)?.toDouble() ??
          prior.orderTotal,
      subtotal: (json['subtotal'] as num?)?.toDouble() ?? prior.subtotal,
      communityFee:
          (json['communityFee'] as num?)?.toDouble() ?? prior.communityFee,
      deliveryCharge:
          (json['deliveryCharge'] as num?)?.toDouble() ?? prior.deliveryCharge,
      deliveryChargePending: json.containsKey('deliveryChargePending')
          ? json['deliveryChargePending'] == true
          : prior.deliveryChargePending,
      upiPayableAmount: json.containsKey('upiPayableAmount')
          ? (json['upiPayableAmount'] as num?)?.toDouble()
          : prior.upiPayableAmount,
      upiFoodCashDeliverySplit: json.containsKey('upiFoodCashDeliverySplit')
          ? json['upiFoodCashDeliverySplit'] == true
          : prior.upiFoodCashDeliverySplit,
      deliveryCollectBy: json.containsKey('deliveryCollectBy')
          ? json['deliveryCollectBy'] as String?
          : prior.deliveryCollectBy,
      deliveryCashConfirmed: json.containsKey('deliveryCashConfirmed')
          ? json['deliveryCashConfirmed'] == true
          : prior.deliveryCashConfirmed,
      isCrossSociety: json.containsKey('isCrossSociety')
          ? json['isCrossSociety'] == true
          : prior.isCrossSociety,
      couponCode: json['couponCode'] as String? ?? prior.couponCode,
      couponDiscount: json.containsKey('couponDiscount')
          ? (json['couponDiscount'] as num?)?.toDouble()
          : prior.couponDiscount,
      type: prior.type,
      campaignId: prior.campaignId,
      fulfilmentMethod: prior.fulfilmentMethod,
      fulfilmentNotes: prior.fulfilmentNotes,
      fulfilmentAt: prior.fulfilmentAt,
      campaignTitle: prior.campaignTitle,
      campaignOrderCutoffAt: prior.campaignOrderCutoffAt,
      paymentMethod: prior.paymentMethod,
      paymentStatus: json['paymentStatus'] as String? ?? prior.paymentStatus,
      paymentProvider: prior.paymentProvider,
      hasReview: prior.hasReview,
      rejectReason: prior.rejectReason,
      rejectedAt: at('rejectedAt') ?? prior.rejectedAt,
      cancelReason: json['cancelReason'] as String? ?? prior.cancelReason,
      refundDue: json.containsKey('refundDue')
          ? json['refundDue'] == true
          : prior.refundDue,
      sellerCanDecline: json.containsKey('sellerCanDecline')
          ? json['sellerCanDecline'] == true
          : prior.sellerCanDecline,
      completedAt: at('completedAt') ?? prior.completedAt,
      cancelledAt: at('cancelledAt') ?? prior.cancelledAt,
      expectedReadyAt: json.containsKey('expectedReadyAt')
          ? at('expectedReadyAt')
          : prior.expectedReadyAt,
      requestedReadyAt: prior.requestedReadyAt,
      createdAt: prior.createdAt,
      buyerName: prior.buyerName,
      buyerPhone: prior.buyerPhone,
      buyerPhoneMasked: prior.buyerPhoneMasked,
      canRevealBuyerPhone: prior.canRevealBuyerPhone,
      sellerPhone: prior.sellerPhone,
      sellerPhoneMasked: prior.sellerPhoneMasked,
      canRevealSellerPhone: prior.canRevealSellerPhone,
      buyerFlatNumber: prior.buyerFlatNumber,
      buyerBlock: prior.buyerBlock,
      buyerSocietyName: prior.buyerSocietyName,
      buyerSocietyAddress: prior.buyerSocietyAddress,
      buyerCity: prior.buyerCity,
      sellerSocietyName: prior.sellerSocietyName,
      distanceKm: prior.distanceKm,
      unreadMessageCount: prior.unreadMessageCount,
      deliveryProvider: json['deliveryProvider'] as String? ?? prior.deliveryProvider,
      partnerDelivery: json['delivery'] is Map
          ? PartnerDelivery.fromJson(json['delivery'])
          : prior.partnerDelivery,
    );
    return mergePreservingDetails(prior, patched);
  }

  /// Order placed stamp, e.g. "Today, 10:37 AM" or "12 Sep, 3:30 PM".
  static String formatPlacedAt(DateTime dt, [DateTime? now]) {
    final local = dt.toLocal();
    final current = (now ?? DateTime.now()).toLocal();
    final hour = local.hour > 12
        ? local.hour - 12
        : (local.hour == 0 ? 12 : local.hour);
    final ampm = local.hour >= 12 ? 'PM' : 'AM';
    final time = '$hour:${local.minute.toString().padLeft(2, '0')} $ampm';
    final sameDay =
        local.year == current.year &&
        local.month == current.month &&
        local.day == current.day;
    if (sameDay) return 'Today, $time';
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${local.day} ${months[local.month - 1]}, $time';
  }

  static String formatReadyBy(DateTime dt) {
    final local = dt.toLocal();
    final now = DateTime.now();
    final sameDay =
        local.year == now.year &&
        local.month == now.month &&
        local.day == now.day;
    final hour = local.hour > 12
        ? local.hour - 12
        : (local.hour == 0 ? 12 : local.hour);
    final ampm = local.hour >= 12 ? 'PM' : 'AM';
    final time =
        '${hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')} $ampm';
    if (sameDay) return time;
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${local.day} ${months[local.month - 1]}, $time';
  }

  static String formatNeedBy(DateTime dt) {
    final local = dt.toLocal();
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final hour = local.hour > 12
        ? local.hour - 12
        : (local.hour == 0 ? 12 : local.hour);
    final ampm = local.hour >= 12 ? 'PM' : 'AM';
    final time = '$hour:${local.minute.toString().padLeft(2, '0')} $ampm';
    return '${local.day} ${months[local.month - 1]} · $time';
  }

  static DateTime? _jsonDate(Map<String, dynamic> json, String key) {
    final direct = DateTime.tryParse(json[key]?.toString() ?? '');
    if (direct != null) return direct;
    final timeline = json['timeline'];
    if (timeline is Map) {
      return DateTime.tryParse(timeline[key]?.toString() ?? '');
    }
    return null;
  }

  static String _formatDate(DateTime dt) {
    final now = DateTime.now();
    if (dt.year == now.year && dt.month == now.month && dt.day == now.day) {
      return 'Today';
    }
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${months[dt.month - 1]} ${dt.day}';
  }
}

class PreOrderProduct {
  final String listingId;
  final String name;
  final String sellerId;
  final String sellerName;
  final String block;
  final String? flatNumber;
  final String? sellerSocietyName;
  final double rating;
  final int reviewCount;
  final double price;
  final String inventoryMode;
  final int quantity;
  final String? description;
  final String? imageUrl;
  final String? foodType;
  final String? weightUnit;
  final String? weightValue;
  final String? variantLabel;
  final String? kitchenOpensAt;
  final String? kitchenClosesAt;

  const PreOrderProduct({
    required this.listingId,
    required this.name,
    required this.sellerId,
    required this.sellerName,
    this.block = '',
    this.flatNumber,
    this.sellerSocietyName,
    this.rating = 0,
    this.reviewCount = 0,
    required this.price,
    required this.inventoryMode,
    required this.quantity,
    this.description,
    this.imageUrl,
    this.foodType,
    this.weightUnit,
    this.weightValue,
    this.variantLabel,
    this.kitchenOpensAt,
    this.kitchenClosesAt,
  });

  factory PreOrderProduct.fromJson(Map<String, dynamic> json) {
    return PreOrderProduct(
      listingId: (json['id'] ?? json['listingId']).toString(),
      name: (json['name'] ?? json['productName'] ?? 'Product').toString(),
      sellerId: (json['sellerId'] as String?) ?? '',
      sellerName: (json['sellerName'] as String?) ?? 'Neighbor',
      block: (json['block'] as String?) ?? '',
      flatNumber: json['flatNumber'] as String?,
      sellerSocietyName: () {
        final raw = json['sellerSocietyName']?.toString().trim();
        if (raw == null || raw.isEmpty || raw == 'null') return null;
        return raw;
      }(),
      rating: (json['avgRating'] as num?)?.toDouble() ?? 0,
      reviewCount: (json['reviewCount'] as num?)?.toInt() ?? 0,
      price: (json['price'] as num?)?.toDouble() ?? 0,
      inventoryMode: (json['inventoryMode'] as String?) ?? 'demand',
      quantity: (json['quantity'] as num?)?.toInt() ?? 0,
      description: json['description'] as String?,
      imageUrl: json['imageUrl'] as String?,
      foodType: parseFoodType(json['foodType']),
      weightUnit: json['weightUnit']?.toString(),
      weightValue: json['weightValue']?.toString(),
      variantLabel: json['variantLabel']?.toString(),
      kitchenOpensAt: FoodItem._clock(json['kitchenOpensAt']),
      kitchenClosesAt: FoodItem._clock(json['kitchenClosesAt']),
    );
  }
}

class PreOrderCampaign {
  final String id;
  final String sellerId;
  final String title;
  final String? description;
  final String? coverImageUrl;
  final String? fulfilmentNotes;
  final String status;
  final DateTime orderOpenAt;
  final DateTime orderCutoffAt;
  final DateTime fulfilmentAt;
  final List<String> offeredFulfilmentMethods;
  final double defaultDeliveryCharge;
  final List<PreOrderProduct> products;
  final int totalOrders;
  final int totalItems;
  final double foodSubtotal;
  final String sellerPaymentPreference;
  final String? societyId;
  final String? societyName;
  final SellingReachLevel? sellingReachLevel;
  final double? distanceKm;

  /// `inSociety` | `nearby` | `extended` from seller reach + distance.
  final String? discoveryReach;
  final String? sellerProfilePhotoUrl;
  final String? kitchenOpensAt;
  final String? kitchenClosesAt;

  const PreOrderCampaign({
    required this.id,
    this.sellerId = '',
    required this.title,
    this.description,
    this.coverImageUrl,
    this.fulfilmentNotes,
    required this.status,
    required this.orderOpenAt,
    required this.orderCutoffAt,
    required this.fulfilmentAt,
    this.offeredFulfilmentMethods = const ['pickup'],
    this.defaultDeliveryCharge = 0,
    this.products = const [],
    this.totalOrders = 0,
    this.totalItems = 0,
    this.foodSubtotal = 0,
    this.sellerPaymentPreference = 'COD_IN_SOCIETY_UPI_OUTSIDE',
    this.societyId,
    this.societyName,
    this.sellingReachLevel,
    this.distanceKm,
    this.discoveryReach,
    this.sellerProfilePhotoUrl,
    this.kitchenOpensAt,
    this.kitchenClosesAt,
  });

  bool get isKitchenClosed {
    if (!isKitchenOpen(opensAt: kitchenOpensAt, closesAt: kitchenClosesAt)) {
      return true;
    }
    return products.any(
      (product) => !isKitchenOpen(
        opensAt: product.kitchenOpensAt,
        closesAt: product.kitchenClosesAt,
      ),
    );
  }

  bool get isOpen => acceptsNewOrders();

  /// There is no fulfilment-end field; [fulfilmentAt] is the completion instant.
  BuyerCampaignHomePhase homePhase([DateTime? now]) {
    if (status == 'draft' || status == 'cancelled') {
      return BuyerCampaignHomePhase.hidden;
    }
    if (status != 'open' && status != 'closed') {
      return BuyerCampaignHomePhase.hidden;
    }
    final n = now ?? DateTime.now();
    if (!n.isBefore(fulfilmentAt)) return BuyerCampaignHomePhase.hidden;
    if (n.isBefore(orderOpenAt)) return BuyerCampaignHomePhase.upcoming;
    if (!n.isBefore(orderCutoffAt) || status == 'closed') {
      return BuyerCampaignHomePhase.ordersClosed;
    }
    return BuyerCampaignHomePhase.open;
  }

  bool isVisibleOnBuyerHome([DateTime? now]) =>
      homePhase(now) != BuyerCampaignHomePhase.hidden;

  bool acceptsNewOrders([DateTime? now]) =>
      homePhase(now) == BuyerCampaignHomePhase.open;

  String get sellerName =>
      products.isNotEmpty ? products.first.sellerName : 'Neighbor';

  /// Society / place line for buyers (campaign society, else product society).
  String? get buyerLocationLabel {
    final fromCampaign = societyName?.trim();
    if (fromCampaign != null && fromCampaign.isNotEmpty) return fromCampaign;
    for (final product in products) {
      final society = product.sellerSocietyName?.trim();
      if (society != null && society.isNotEmpty) return society;
    }
    for (final product in products) {
      final block = product.block.trim();
      if (block.isNotEmpty && block != 'Block ?') return block;
    }
    return null;
  }

  /// Approx distance from the buyer, e.g. "~1.2 km". Null when unknown / same spot.
  String? get buyerDistanceLabel {
    final km = distanceKm;
    if (km == null || km <= 0) return null;
    final text = km == km.roundToDouble()
        ? km.toInt().toString()
        : km.toStringAsFixed(1);
    return '~$text km';
  }

  /// Society with optional distance for campaign detail / storefront.
  String? get buyerPlaceWithDistance {
    final place = buyerLocationLabel;
    final distance = buyerDistanceLabel;
    if (place == null || place.isEmpty) return distance;
    if (distance == null) return place;
    return '$place · $distance';
  }

  PreOrderCampaign copyWith({
    String? societyName,
    double? distanceKm,
    String? discoveryReach,
    List<PreOrderProduct>? products,
    String? status,
  }) {
    return PreOrderCampaign(
      id: id,
      sellerId: sellerId,
      title: title,
      description: description,
      coverImageUrl: coverImageUrl,
      fulfilmentNotes: fulfilmentNotes,
      status: status ?? this.status,
      orderOpenAt: orderOpenAt,
      orderCutoffAt: orderCutoffAt,
      fulfilmentAt: fulfilmentAt,
      offeredFulfilmentMethods: offeredFulfilmentMethods,
      defaultDeliveryCharge: defaultDeliveryCharge,
      products: products ?? this.products,
      totalOrders: totalOrders,
      totalItems: totalItems,
      foodSubtotal: foodSubtotal,
      sellerPaymentPreference: sellerPaymentPreference,
      societyId: societyId,
      societyName: societyName ?? this.societyName,
      sellingReachLevel: sellingReachLevel,
      distanceKm: distanceKm ?? this.distanceKm,
      discoveryReach: discoveryReach ?? this.discoveryReach,
      sellerProfilePhotoUrl: sellerProfilePhotoUrl,
      kitchenOpensAt: kitchenOpensAt,
      kitchenClosesAt: kitchenClosesAt,
    );
  }

  double get startingPrice => products.isEmpty
      ? 0
      : products
            .map((product) => product.price)
            .reduce((a, b) => a < b ? a : b);

  factory PreOrderCampaign.fromJson(Map<String, dynamic> json) {
    final rawProducts = json['products'] as List? ?? const [];
    return PreOrderCampaign(
      id: (json['id'] ?? json['campaignId']).toString(),
      sellerId: (json['sellerId'] as String?) ?? '',
      title: (json['title'] as String?) ?? 'Pre-order campaign',
      description: json['description'] as String?,
      coverImageUrl: json['coverImageUrl'] as String?,
      fulfilmentNotes: json['fulfilmentNotes'] as String?,
      status: (json['status'] as String?) ?? 'draft',
      orderOpenAt: DateTime.parse(json['orderOpenAt'].toString()).toLocal(),
      orderCutoffAt: DateTime.parse(json['orderCutoffAt'].toString()).toLocal(),
      fulfilmentAt: DateTime.parse(json['fulfilmentAt'].toString()).toLocal(),
      offeredFulfilmentMethods:
          (json['offeredFulfilmentMethods'] as List?)
              ?.map((e) => e.toString())
              .toList() ??
          const ['pickup'],
      defaultDeliveryCharge:
          (json['defaultDeliveryCharge'] as num?)?.toDouble() ?? 0,
      products: rawProducts
          .map(
            (e) =>
                PreOrderProduct.fromJson(Map<String, dynamic>.from(e as Map)),
          )
          .toList(),
      totalOrders: (json['totalOrders'] as num?)?.toInt() ?? 0,
      totalItems: (json['totalItems'] as num?)?.toInt() ?? 0,
      foodSubtotal: (json['foodSubtotal'] as num?)?.toDouble() ?? 0,
      sellerPaymentPreference:
          json['sellerPaymentPreference']?.toString() ??
          (rawProducts.isNotEmpty
              ? Map<String, dynamic>.from(
                  rawProducts.first as Map,
                )['sellerPaymentPreference']?.toString()
              : null) ??
          defaultSellerPaymentPreference.apiValue,
      societyId: json['societyId']?.toString(),
      societyName: () {
        final raw = json['societyName']?.toString().trim();
        if (raw == null || raw.isEmpty || raw == 'null') return null;
        return raw;
      }(),
      sellingReachLevel: json['sellingReachLevel'] == null
          ? null
          : parseSellingReachLevel(json['sellingReachLevel']),
      distanceKm: (json['distanceKm'] as num?)?.toDouble(),
      discoveryReach: json['discoveryReach']?.toString(),
      sellerProfilePhotoUrl: () {
        final raw = json['sellerProfilePhotoUrl']?.toString().trim();
        if (raw == null || raw.isEmpty || raw == 'null') return null;
        return raw;
      }(),
      kitchenOpensAt: FoodItem._clock(json['kitchenOpensAt']),
      kitchenClosesAt: FoodItem._clock(json['kitchenClosesAt']),
    );
  }
}

enum BuyerCampaignHomePhase { hidden, upcoming, open, ordersClosed }

List<PreOrderCampaign> filterBuyerDiscoverableCampaigns(
  Iterable<PreOrderCampaign> campaigns, {
  String? viewerUserId,
  DateTime? now,
}) {
  final reference = now ?? DateTime.now();
  return campaigns
      .where(
        (campaign) =>
            campaign.products.isNotEmpty &&
            campaign.isVisibleOnBuyerHome(reference),
      )
      .toList()
    ..sort((a, b) {
      final aOwn = viewerUserId != null && a.sellerId == viewerUserId;
      final bOwn = viewerUserId != null && b.sellerId == viewerUserId;
      if (aOwn != bOwn) return aOwn ? -1 : 1;
      return a.fulfilmentAt.compareTo(b.fulfilmentAt);
    });
}

class PreOrderProductionItem {
  final String listingId;
  final String productName;
  final int quantityToPrepare;

  const PreOrderProductionItem({
    required this.listingId,
    required this.productName,
    required this.quantityToPrepare,
  });

  factory PreOrderProductionItem.fromJson(Map<String, dynamic> json) {
    return PreOrderProductionItem(
      listingId: json['listingId'].toString(),
      productName: (json['productName'] as String?) ?? 'Product',
      quantityToPrepare: (json['quantityToPrepare'] as num?)?.toInt() ?? 0,
    );
  }
}

class PreOrderSummary {
  final String campaignId;
  final String title;
  final String? coverImageUrl;
  final String status;
  final DateTime orderOpenAt;
  final DateTime orderCutoffAt;
  final DateTime fulfilmentAt;
  final int totalOrders;
  final int totalItems;
  final double foodSubtotal;
  final int pickupOrders;
  final int sellerDeliveryOrders;
  final List<PreOrderProductionItem> products;

  const PreOrderSummary({
    required this.campaignId,
    required this.title,
    this.coverImageUrl,
    required this.status,
    required this.orderOpenAt,
    required this.orderCutoffAt,
    required this.fulfilmentAt,
    required this.totalOrders,
    required this.totalItems,
    required this.foodSubtotal,
    required this.pickupOrders,
    required this.sellerDeliveryOrders,
    required this.products,
  });

  factory PreOrderSummary.fromJson(Map<String, dynamic> json) {
    final fulfilment = Map<String, dynamic>.from(
      json['fulfilment'] as Map? ?? const {},
    );
    return PreOrderSummary(
      campaignId: json['campaignId'].toString(),
      title: (json['title'] as String?) ?? 'Pre-order campaign',
      coverImageUrl: json['coverImageUrl'] as String?,
      status: (json['status'] as String?) ?? 'draft',
      orderOpenAt: DateTime.parse(json['orderOpenAt'].toString()).toLocal(),
      orderCutoffAt: DateTime.parse(json['orderCutoffAt'].toString()).toLocal(),
      fulfilmentAt: DateTime.parse(json['fulfilmentAt'].toString()).toLocal(),
      totalOrders: (json['totalOrders'] as num?)?.toInt() ?? 0,
      totalItems: (json['totalItems'] as num?)?.toInt() ?? 0,
      foodSubtotal: (json['foodSubtotal'] as num?)?.toDouble() ?? 0,
      pickupOrders: (fulfilment['pickup'] as num?)?.toInt() ?? 0,
      sellerDeliveryOrders:
          (fulfilment['seller_delivery'] as num?)?.toInt() ?? 0,
      products: (json['products'] as List? ?? const [])
          .map(
            (e) => PreOrderProductionItem.fromJson(
              Map<String, dynamic>.from(e as Map),
            ),
          )
          .toList(),
    );
  }
}

Seller sellerFromListing(
  FoodItem food, {
  double? rating,
  int? reviewCount,
  bool? hasOrderableItems,
  double? distanceKm,
}) {
  final hash = food.sellerId.hashCode.abs();
  const avatarIcons = [
    Icons.person,
    Icons.restaurant,
    Icons.cake,
    Icons.lunch_dining,
    Icons.bakery_dining,
  ];
  const avatarColors = [
    Color(0xFFE8D5C4),
    Color(0xFFD5E8D4),
    Color(0xFFD4D5E8),
    Color(0xFFE8E4D4),
    Color(0xFFE8D4D8),
  ];

  return Seller(
    id: food.sellerId,
    name: food.sellerName,
    block: food.block,
    rating: rating ?? food.rating,
    reviewCount: reviewCount ?? food.reviewCount,
    avatarIcon: avatarIcons[hash % avatarIcons.length],
    avatarColor: avatarColors[hash % avatarColors.length],
    hasOrderableItems: hasOrderableItems ?? food.canAddToCart,
    profilePhotoUrl: food.sellerProfilePhotoUrl,
    distanceKm: distanceKm ?? food.distanceKm,
  );
}

const sellerSellingRingColor = Color(0xFF0E5A47);
const sellerOutOfStockRingColor = Color(0xFFD94F4F);
const sellerNotAvailableLabel = 'Not available';

Color sellerPresenceRingColor(bool hasOrderableItems) {
  return hasOrderableItems ? sellerSellingRingColor : sellerOutOfStockRingColor;
}

List<Seller> sellersFromListings(
  List<FoodItem> listings, {
  HomeSellerSort sort = HomeSellerSort.rating,
}) {
  final grouped = <String, List<FoodItem>>{};
  for (final food in listings) {
    grouped.putIfAbsent(food.sellerId, () => []).add(food);
  }
  final sellers = grouped.values.map((sellerListings) {
    final first = sellerListings.first;
    final reviews = sellerListings.fold<int>(
      0,
      (sum, item) => sum + item.reviewCount,
    );
    final weightedRating = reviews == 0
        ? 0.0
        : sellerListings.fold<double>(
                0,
                (sum, item) => sum + item.rating * item.reviewCount,
              ) /
              reviews;
    final hasOrderableItems = sellerListings.any((item) => item.canAddToCart);
    double? distanceKm;
    for (final item in sellerListings) {
      final km = item.distanceKm;
      if (km == null) continue;
      if (distanceKm == null || km < distanceKm) distanceKm = km;
    }
    return sellerFromListing(
      first,
      rating: weightedRating,
      reviewCount: reviews,
      hasOrderableItems: hasOrderableItems,
      distanceKm: distanceKm,
    );
  }).toList();
  sellers.sort((a, b) {
    if (a.hasOrderableItems != b.hasOrderableItems) {
      return a.hasOrderableItems ? -1 : 1;
    }
    if (sort == HomeSellerSort.distance) {
      final byKm = (a.distanceKm ?? double.infinity).compareTo(
        b.distanceKm ?? double.infinity,
      );
      if (byKm != 0) return byKm;
    }
    final byRating = b.rating.compareTo(a.rating);
    if (byRating != 0) return byRating;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
  return sellers;
}

Seller sellerFromPreOrderCampaign(PreOrderCampaign campaign) {
  final firstProduct = campaign.products.isEmpty
      ? null
      : campaign.products.first;
  final hash = campaign.sellerId.hashCode.abs();
  const avatarIcons = [
    Icons.person,
    Icons.restaurant,
    Icons.cake,
    Icons.lunch_dining,
    Icons.bakery_dining,
  ];
  const avatarColors = [
    Color(0xFFE8D5C4),
    Color(0xFFD5E8D4),
    Color(0xFFD4D5E8),
    Color(0xFFE8E4D4),
    Color(0xFFE8D4D8),
  ];
  final reviewCount = campaign.products.fold<int>(
    0,
    (sum, product) => sum + product.reviewCount,
  );
  final rating = reviewCount == 0
      ? 0.0
      : campaign.products.fold<double>(
              0,
              (sum, product) => sum + product.rating * product.reviewCount,
            ) /
            reviewCount;
  final location = campaign.buyerLocationLabel;
  final block = firstProduct?.block.trim() ?? '';
  return Seller(
    id: campaign.sellerId,
    name: campaign.sellerName,
    block: block.isNotEmpty && block != 'Block ?'
        ? block
        : (location ?? ''),
    rating: rating,
    reviewCount: reviewCount,
    avatarIcon: avatarIcons[hash % avatarIcons.length],
    avatarColor: avatarColors[hash % avatarColors.length],
    profilePhotoUrl: campaign.sellerProfilePhotoUrl,
  );
}
