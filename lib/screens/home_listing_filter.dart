import '../models/data.dart';
import '../models/food_type.dart';
import '../models/listing_categories.dart';
import '../models/selling_reach.dart';
import '../services/listing_variants_cache.dart';
import '../utils/listing_portion_label.dart';

/// Restricts listings to an exact VEG / NON_VEG match.
/// `null` foodType (All) returns the input unchanged, including unclassified items.
List<FoodItem> listingsMatchingFoodType(
  Iterable<FoodItem> listings, {
  String? foodType,
}) {
  final selectedType = parseFoodType(foodType);
  if (selectedType == null) return List<FoodItem>.from(listings);
  return listings.where((food) => food.foodType == selectedType).toList();
}

/// Client-side Home listing filter. Does not fetch; uses already-loaded data.
List<FoodItem> applyHomeListingFilters(
  Iterable<FoodItem> listings, {
  String? category,
  String searchQuery = '',
  String? foodType,
  HomeListingType listingType = HomeListingType.all,
  String? buyerSocietyId,
  bool includeNotSelling = false,
  bool excludeFssaiBlockedFromBuyerFeed = false,
  bool justAdded = false,
  DateTime? now,
}) {
  final clock = now ?? DateTime.now();
  var results = listings
      .where(
        (food) =>
            (food.isEligibleForHomeFeed ||
                (includeNotSelling && (food.isExpired || food.isSoldOut))) &&
            !food.isPreOrder &&
            !food.isPreOrderCatalog,
      )
      .toList();
  results = listingsMatchingFoodType(results, foodType: foodType);
  results = listingsMatchingHomeType(results, listingType);
  if (justAdded) {
    results = results.where((food) => food.isNewListing(clock)).toList();
  }

  if (category != null && category != 'All' && searchQuery.trim().isEmpty) {
    results = results
        .where(
          (food) => listingMatchesHomeCategory(
            food.listingCategories,
            selectedCategory: category,
            legacyCategory: food.category,
          ),
        )
        .toList();
  }

  if (searchQuery.isNotEmpty) {
    final q = searchQuery.toLowerCase();
    results = results.where((food) {
      return food.name.toLowerCase().contains(q) ||
          food.sellerName.toLowerCase().contains(q) ||
          food.block.toLowerCase().contains(q) ||
          food.tags.any((tag) => tag.toLowerCase().contains(q));
    }).toList();
  }

  final indexed = results.asMap().entries.toList();
  indexed.sort((a, b) {
    if (justAdded) {
      final byCreated = _homeCreatedAt(
        b.value,
      ).compareTo(_homeCreatedAt(a.value));
      if (byCreated != 0) return byCreated;
      return a.key.compareTo(b.key);
    }
    final rank = compareHomeFeedListings(
      a.value,
      b.value,
      buyerSocietyId: buyerSocietyId,
      now: clock,
    );
    if (rank != 0) return rank;
    if (searchQuery.isNotEmpty) {
      final search = homeSearchMatchScore(
        a.value,
        searchQuery,
      ).compareTo(homeSearchMatchScore(b.value, searchQuery));
      if (search != 0) return search;
    }
    return a.key.compareTo(b.key);
  });
  results = indexed.map((entry) => entry.value).toList();
  if (!justAdded) {
    // Cap per seller so one kitchen cannot crowd out others on Home.
    results = limitListingsPerSeller(results);
  }

  if (excludeFssaiBlockedFromBuyerFeed) {
    results = results.where((food) => !food.blockedBySellerFssai).toList();
  }

  return collapseListingVariants(results);
}

/// One Home card per size group. Keeps the cheapest sibling as the representative.
List<FoodItem> collapseListingVariants(List<FoodItem> listings) {
  final singles = <FoodItem>[];
  final groups = <String, List<FoodItem>>{};
  for (final food in listings) {
    final groupId = food.variantGroupId?.trim();
    if (groupId == null || groupId.isEmpty) {
      singles.add(food);
      continue;
    }
    groups.putIfAbsent(groupId, () => []).add(food);
  }
  if (groups.isEmpty) return listings;

  final representatives = <String, FoodItem>{};
  for (final entry in groups.entries) {
    final siblings = [...entry.value]
      ..sort((a, b) {
        final byCharged =
            listingBuyerUnitPrice(a).compareTo(listingBuyerUnitPrice(b));
        if (byCharged != 0) return byCharged;
        return a.price.compareTo(b.price);
      });
    // Prefer buyable sizes for the Blinkit-style "N options" label.
    final available = siblings
        .where((s) => s.canAddToCart && !s.isKitchenClosed)
        .length;
    final optionCount = available > 0 ? available : siblings.length;
    ListingVariantsCache.rememberFoods(siblings);
    representatives[entry.key] =
        siblings.first.withVariantOptionCount(optionCount);
  }

  final seen = <String>{};
  final out = <FoodItem>[];
  for (final food in listings) {
    final groupId = food.variantGroupId?.trim();
    if (groupId == null || groupId.isEmpty) {
      out.add(food);
      continue;
    }
    if (seen.contains(groupId)) continue;
    seen.add(groupId);
    out.add(representatives[groupId]!);
  }
  return out;
}

/// Buyer Home type filter. All keeps today's feed.
enum HomeListingType { all, regular, madeToOrder, preOrder }

/// Regular is a ready-now listing: not made to order, and not a pre-order
/// catalog item. [applyHomeListingFilters] already drops pre-order catalog
/// items before this runs.
List<FoodItem> listingsMatchingHomeType(
  Iterable<FoodItem> listings,
  HomeListingType type,
) {
  switch (type) {
    case HomeListingType.all:
      return List<FoodItem>.from(listings);
    case HomeListingType.regular:
      return listings.where((food) => !food.isMadeToOrder).toList();
    case HomeListingType.madeToOrder:
      return listings.where((food) => food.isMadeToOrder).toList();
    case HomeListingType.preOrder:
      return <FoodItem>[];
  }
}

/// Pre-order campaigns already loaded for Home. Category is not stored on
/// a campaign, so a category selection matches none of them.
List<PreOrderCampaign> campaignsMatchingHomeTypeFilters(
  Iterable<PreOrderCampaign> campaigns, {
  String? foodType,
  String searchQuery = '',
  String? category,
}) {
  if (category != null && category != 'All') return const [];
  final selectedType = parseFoodType(foodType);
  var results = campaigns.toList();
  if (selectedType != null) {
    results = results
        .where(
          (campaign) => campaign.products.any(
            (product) => product.foodType == selectedType,
          ),
        )
        .toList();
  }
  final query = searchQuery.trim().toLowerCase();
  if (query.isEmpty) return results;
  return results.where((campaign) {
    if (campaign.title.toLowerCase().contains(query)) return true;
    if ((campaign.description ?? '').toLowerCase().contains(query)) {
      return true;
    }
    if (campaign.sellerName.toLowerCase().contains(query)) return true;
    return campaign.products.any(
      (product) =>
          product.name.toLowerCase().contains(query) ||
          product.sellerName.toLowerCase().contains(query),
    );
  }).toList();
}

/// Orderable now, then own society, then closer, then discovery score,
/// then newer. Search relevance only breaks remaining ties.
int compareHomeFeedListings(
  FoodItem a,
  FoodItem b, {
  String? buyerSocietyId,
  DateTime? now,
}) {
  final orderable = (b.canAddToCart ? 1 : 0).compareTo(a.canAddToCart ? 1 : 0);
  if (orderable != 0) return orderable;

  final society = (_homeSameSociety(b, buyerSocietyId) ? 1 : 0).compareTo(
    _homeSameSociety(a, buyerSocietyId) ? 1 : 0,
  );
  if (society != 0) return society;

  final distance = _homeDistanceRank(
    a,
    buyerSocietyId,
  ).compareTo(_homeDistanceRank(b, buyerSocietyId));
  if (distance != 0) return distance;

  final clock = now ?? DateTime.now();
  final discovery = homeDiscoveryScore(
    b,
    clock,
  ).compareTo(homeDiscoveryScore(a, clock));
  if (discovery != 0) return discovery;

  return _homeCreatedAt(b).compareTo(_homeCreatedAt(a));
}

DateTime _homeCreatedAt(FoodItem food) {
  return food.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
}

/// Home chip for listings created within [FoodItem.newListingWindow].
const homeJustAddedFilter = 'Just Added';

/// Added to a new listing's discovery score. Large enough to pass a
/// one-review 5-star score, and smaller than a full rating from 10+ reviews.
const homeFreshnessBoost = 2.0;

/// Preferred max dishes from one seller before Home shows another kitchen.
/// If the fair pass leaves the first screen under [homeAllItemsPreviewCount],
/// extras are pulled back in so a sparse catalog still looks full.
const homeMaxListingsPerSeller = 2;

/// Review-confidence score plus a temporary boost for listings under 48 hours.
double homeDiscoveryScore(FoodItem food, DateTime now) {
  final fresh = food.isNewListing(now) ? homeFreshnessBoost : 0.0;
  return homeConfidenceRating(food) + fresh;
}

/// Full rating once a listing has 10 reviews. Fewer reviews count less,
/// so one 5-star review stays weak evidence.
double homeConfidenceRating(FoodItem food) {
  if (food.reviewCount <= 0 || food.rating <= 0) return 0;
  final trust = food.reviewCount >= 10 ? 1.0 : food.reviewCount / 10;
  return food.rating * trust;
}

bool _homeSameSociety(FoodItem food, String? buyerSocietyId) {
  final buyer = buyerSocietyId?.trim();
  final seller = food.societyId?.trim();
  if (buyer == null || buyer.isEmpty || seller == null || seller.isEmpty) {
    return false;
  }
  return buyer == seller;
}

double _homeDistanceRank(FoodItem food, String? buyerSocietyId) {
  if (_homeSameSociety(food, buyerSocietyId)) return 0;
  final km = food.distanceKm;
  if (km == null) return double.infinity;
  return km;
}

/// Prefers at most [maxPerSeller] dishes per seller so more kitchens appear,
/// then backfills from deferred dishes until [fillTarget] (Home preview size)
/// when the catalog is too sparse. Leftovers stay after the fair/filled head
/// for See all.
List<FoodItem> limitListingsPerSeller(
  List<FoodItem> ranked, {
  int maxPerSeller = homeMaxListingsPerSeller,
  int fillTarget = homeAllItemsPreviewCount,
  bool includeDeferred = true,
}) {
  if (ranked.length <= 1 || maxPerSeller < 1) return ranked;
  final head = <FoodItem>[];
  final deferred = <FoodItem>[];
  final counts = <String, int>{};
  for (final food in ranked) {
    final used = counts[food.sellerId] ?? 0;
    if (used >= maxPerSeller) {
      deferred.add(food);
      continue;
    }
    head.add(food);
    counts[food.sellerId] = used + 1;
  }

  // fillTarget <= 0: hard cap only (used for per-reach Home sections).
  if (fillTarget <= 0 || head.length >= fillTarget || deferred.isEmpty) {
    return includeDeferred ? [...head, ...deferred] : head;
  }

  final stillDeferred = <FoodItem>[];
  for (final food in deferred) {
    if (head.length < fillTarget) {
      head.add(food);
    } else {
      stillDeferred.add(food);
    }
  }
  return [...head, ...stillDeferred];
}

/// One shelf per kitchen, in the order the dishes were already ranked.
/// A search puts that kitchen's best name match on the first photo.
class KitchenShelf {
  const KitchenShelf({required this.sellerId, required this.dishes});

  final String sellerId;
  final List<FoodItem> dishes;

  FoodItem get lead => dishes.first;

  int get reviewCount =>
      dishes.fold<int>(0, (sum, dish) => sum + dish.reviewCount);

  double get rating {
    final reviews = reviewCount;
    if (reviews == 0) return 0;
    final weighted = dishes.fold<double>(
      0,
      (sum, dish) => sum + dish.rating * dish.reviewCount,
    );
    return weighted / reviews;
  }
}

String _kitchenShelfId(FoodItem food) {
  final sellerId = food.sellerId.trim();
  if (sellerId.isNotEmpty) return sellerId;
  return 'dish:${food.id}';
}

List<FoodItem> _leadWithSearch(List<FoodItem> dishes, String query) {
  if (query.isEmpty || dishes.length < 2) {
    return List<FoodItem>.unmodifiable(dishes);
  }
  var bestIndex = 0;
  var bestScore = homeSearchMatchScore(dishes[0], query);
  for (var i = 1; i < dishes.length; i++) {
    final score = homeSearchMatchScore(dishes[i], query);
    if (score < bestScore) {
      bestScore = score;
      bestIndex = i;
    }
  }
  if (bestIndex == 0) return List<FoodItem>.unmodifiable(dishes);
  return List<FoodItem>.unmodifiable([
    dishes[bestIndex],
    for (var i = 0; i < dishes.length; i++)
      if (i != bestIndex) dishes[i],
  ]);
}

List<KitchenShelf> kitchensFromListings(
  List<FoodItem> ranked, {
  String searchQuery = '',
}) {
  if (ranked.isEmpty) return const [];
  final query = searchQuery.trim();
  final order = <String>[];
  final groups = <String, List<FoodItem>>{};
  for (final food in ranked) {
    final id = _kitchenShelfId(food);
    groups.putIfAbsent(id, () {
      order.add(id);
      return <FoodItem>[];
    }).add(food);
  }
  return [
    for (final id in order)
      KitchenShelf(
        sellerId: id,
        dishes: _leadWithSearch(groups[id]!, query),
      ),
  ];
}

/// Collapsed web/Home grids: two dishes per kitchen. If only one kitchen
/// listed anything, keep that kitchen's dishes so the section is not empty.
List<FoodItem> previewListingsPerSeller(List<FoodItem> ranked) {
  if (ranked.length <= 1) return ranked;
  final sellers = <String>{};
  for (final food in ranked) {
    sellers.add(food.sellerId);
  }
  if (sellers.length <= 1) return ranked;
  return limitListingsPerSeller(
    ranked,
    fillTarget: 0,
    includeDeferred: false,
  );
}

int homeSearchMatchScore(FoodItem food, String searchQuery) {
  final q = searchQuery.trim().toLowerCase();
  if (q.isEmpty) return 0;
  final name = food.name.toLowerCase();
  final seller = food.sellerName.toLowerCase();
  if (name.startsWith(q)) return 0;
  if (name.split(RegExp(r'\s+')).any((word) => word.startsWith(q))) return 1;
  if (name.contains(q)) return 2;
  if (seller.startsWith(q)) return 3;
  return 4;
}

/// Home "All Items" first-screen cap used by the fair ranking fill.
/// Remaining listings open via See all.
const homeAllItemsPreviewCount = 12;

/// Collapsed All Items row. A random subset, then See all for the rest.
const homeAllItemsRandomPreviewCount = 5;

/// Horizontal reach-section preview on Home.
const homeReachPreviewCount = 6;

enum HomeListingReach { inSociety, beyondSociety, nearby, extended }

extension HomeListingReachBuckets on HomeListingReach {
  bool get isBeyondSociety =>
      this == HomeListingReach.beyondSociety ||
      this == HomeListingReach.nearby ||
      this == HomeListingReach.extended;
}

/// Buyer-side Home distance. A null selection means the widest option,
/// which is today's full feed.
class BuyerDistanceChoice {
  const BuyerDistanceChoice.mySociety() : maxKm = null, societyOnly = true;

  const BuyerDistanceChoice.within(this.maxKm) : societyOnly = false;

  const BuyerDistanceChoice.extended() : maxKm = null, societyOnly = false;

  final double? maxKm;
  final bool societyOnly;

  bool get isExtended => !societyOnly && maxKm == null;

  String get optionKey {
    if (societyOnly) return 'mySociety';
    if (maxKm == null) return 'extended';
    return maxKm.toString();
  }

  @override
  bool operator ==(Object other) {
    return other is BuyerDistanceChoice &&
        other.societyOnly == societyOnly &&
        other.maxKm == maxKm;
  }

  @override
  int get hashCode => Object.hash(societyOnly, maxKm);
}

const _buyerDistanceStepsKm = <double>[0.5, 1, 2, 3, 5, 7, 10];

/// Compact Home distance menu. The widest step is the city's configured reach.
const homeDistanceMenuStepsKm = <double>[1, 2, 3, 5, 7];

double? homeDistanceCapKm(SellingReach reach) {
  final maxSeller = reach.maxSellerRadiusKm;
  if (maxSeller != null && maxSeller > 0) return maxSeller;
  return reach.extendedRadiusKm ?? reach.nearbyRadiusKm;
}

List<BuyerDistanceChoice> homeDistanceMenuChoices(SellingReach reach) {
  final cap = homeDistanceCapKm(reach);
  if (cap == null || cap <= 0) {
    return const [BuyerDistanceChoice.extended()];
  }
  final narrower = <double>[
    for (final km in homeDistanceMenuStepsKm)
      if (km < cap - 0.001) km,
  ]..sort((a, b) => b.compareTo(a));
  return [
    BuyerDistanceChoice.within(cap),
    for (final km in narrower) BuyerDistanceChoice.within(km),
  ];
}

String homeDistanceMenuLabel(BuyerDistanceChoice choice, SellingReach reach) {
  if (choice.societyOnly) return 'My Society';
  final km = choice.isExtended ? homeDistanceCapKm(reach) : choice.maxKm;
  if (km == null) return 'Nearby';
  return 'Up to ${formatBuyerDistanceKm(km)}';
}

String homeDishCountLabel(
  int count,
  BuyerDistanceChoice choice,
  SellingReach reach,
) {
  final noun = count == 1 ? 'dish' : 'dishes';
  if (choice.societyOnly) return '$count $noun in your society';
  final km = choice.isExtended ? homeDistanceCapKm(reach) : choice.maxKm;
  if (km == null) return '$count $noun nearby';
  return '$count $noun within ${formatBuyerDistanceKm(km)}';
}

String homeListingTypeLabel(HomeListingType type) {
  switch (type) {
    case HomeListingType.all:
      return 'All';
    case HomeListingType.regular:
      return 'Regular';
    case HomeListingType.madeToOrder:
      return 'Made to Order';
    case HomeListingType.preOrder:
      return 'Pre-order';
  }
}

BuyerDistanceChoice effectiveBuyerDistance(
  BuyerDistanceChoice? selected,
  SellingReach reach,
) {
  final choices = buyerDistanceChoices(reach);
  if (selected != null && choices.contains(selected)) return selected;
  return choices.last;
}

List<BuyerDistanceChoice> buyerDistanceChoices(SellingReach reach) {
  final cap = homeDistanceCapKm(reach);
  final steps = <double>{};
  if (cap != null && cap > 0) {
    for (final km in _buyerDistanceStepsKm) {
      if (km < cap) steps.add(km);
    }
    final nearby = reach.nearbyRadiusKm;
    if (nearby != null && nearby > 0 && nearby < cap) steps.add(nearby);
  }
  final sorted = steps.toList()..sort();
  return [
    const BuyerDistanceChoice.mySociety(),
    for (final km in sorted) BuyerDistanceChoice.within(km),
    if (cap != null) BuyerDistanceChoice.within(cap),
  ];
}

String formatBuyerDistanceKm(double km) {
  if (km > 0 && km < 1) {
    return '${(km * 1000).round()} m';
  }
  final text = km == km.roundToDouble()
      ? km.toInt().toString()
      : km.toStringAsFixed(1);
  return '$text km';
}

String buyerDistanceLabel(BuyerDistanceChoice choice, SellingReach _) {
  if (choice.societyOnly) return 'My Society';
  if (choice.isExtended) return 'Extended';
  return 'Within ${formatBuyerDistanceKm(choice.maxKm!)}';
}

String buyerDistanceSubtitle(BuyerDistanceChoice choice, SellingReach reach) {
  if (choice.societyOnly) return 'Listings from your own society';
  if (choice.isExtended) {
    final km = homeDistanceCapKm(reach);
    if (km == null) return 'The widest range available';
    return 'Up to ${formatBuyerDistanceKm(km)}';
  }
  return 'Up to ${formatBuyerDistanceKm(choice.maxKm!)}';
}

/// Hides dishes already outside the chosen radius. Extended keeps the feed
/// the server already returned, including dishes with no distance.
bool foodMatchesBuyerDistance(
  FoodItem food, {
  required BuyerDistanceChoice choice,
  required String? buyerSocietyId,
  double? nearbyRadiusKm,
}) {
  if (choice.isExtended) return true;
  final band = homeListingReachFor(
    food,
    buyerSocietyId: buyerSocietyId,
    nearbyRadiusKm: nearbyRadiusKm,
  );
  if (band == HomeListingReach.inSociety) return true;
  final km = food.distanceKm;
  if (choice.societyOnly) {
    return band == null && (km == null || km <= 0);
  }
  if (km == null) return band != HomeListingReach.extended;
  return km <= choice.maxKm!;
}

bool campaignMatchesBuyerDistance(
  PreOrderCampaign campaign, {
  required BuyerDistanceChoice choice,
  required String? buyerSocietyId,
  String? viewerUserId,
  double? nearbyRadiusKm,
}) {
  if (choice.isExtended) return true;
  final band = homeCampaignReachFor(
    campaign,
    buyerSocietyId: buyerSocietyId,
    viewerUserId: viewerUserId,
    nearbyRadiusKm: nearbyRadiusKm,
  );
  if (band == HomeListingReach.inSociety) return true;
  final km = campaign.distanceKm;
  if (choice.societyOnly) {
    return band == null && (km == null || km <= 0);
  }
  if (km == null) return band != HomeListingReach.extended;
  return km <= choice.maxKm!;
}

List<FoodItem> listingsMatchingBuyerDistance(
  Iterable<FoodItem> listings, {
  required BuyerDistanceChoice choice,
  required String? buyerSocietyId,
  double? nearbyRadiusKm,
}) {
  return listings
      .where(
        (food) => foodMatchesBuyerDistance(
          food,
          choice: choice,
          buyerSocietyId: buyerSocietyId,
          nearbyRadiusKm: nearbyRadiusKm,
        ),
      )
      .toList();
}

List<PreOrderCampaign> campaignsMatchingBuyerDistance(
  Iterable<PreOrderCampaign> campaigns, {
  required BuyerDistanceChoice choice,
  required String? buyerSocietyId,
  String? viewerUserId,
  double? nearbyRadiusKm,
}) {
  return campaigns
      .where(
        (campaign) => campaignMatchesBuyerDistance(
          campaign,
          choice: choice,
          buyerSocietyId: buyerSocietyId,
          viewerUserId: viewerUserId,
          nearbyRadiusKm: nearbyRadiusKm,
        ),
      )
      .toList();
}

/// Own society first. Cross-society Home groups by distance vs the city
/// nearby radius (already returned on nearby-sellers), not by the seller's
/// opted-in level. Opted-in level only decides who is eligible to appear.
HomeListingReach? homeListingReachFor(
  FoodItem food, {
  required String? buyerSocietyId,
  double? nearbyRadiusKm,
}) {
  final listingSociety = food.societyId?.trim();
  final buyer = buyerSocietyId?.trim();
  if (buyer != null &&
      buyer.isNotEmpty &&
      listingSociety != null &&
      listingSociety.isNotEmpty &&
      listingSociety == buyer) {
    return HomeListingReach.inSociety;
  }
  if (food.sellerSellingReachLevel?.isBeyondSociety == true) {
    return HomeListingReach.beyondSociety;
  }
  final distance = food.distanceKm;
  if (distance != null && distance > 0) {
    return HomeListingReach.beyondSociety;
  }
  return null;
}

bool _homeReachMatches(HomeListingReach? band, HomeListingReach want) {
  if (band == null) return false;
  if (want.isBeyondSociety) return band.isBeyondSociety;
  return band == want;
}

List<FoodItem> listingsForHomeReach(
  Iterable<FoodItem> listings, {
  required HomeListingReach reach,
  required String? buyerSocietyId,
  double? nearbyRadiusKm,
}) {
  return listings
      .where(
        (food) => _homeReachMatches(
          homeListingReachFor(
            food,
            buyerSocietyId: buyerSocietyId,
            nearbyRadiusKm: nearbyRadiusKm,
          ),
          reach,
        ),
      )
      .toList();
}

HomeListingReach? homeCampaignReachFor(
  PreOrderCampaign campaign, {
  required String? buyerSocietyId,
  String? viewerUserId,
  double? nearbyRadiusKm,
}) {
  if (viewerUserId != null &&
      viewerUserId.isNotEmpty &&
      campaign.sellerId == viewerUserId) {
    return HomeListingReach.inSociety;
  }
  switch (campaign.discoveryReach) {
    case 'inSociety':
      return HomeListingReach.inSociety;
    case 'beyondSociety':
    case 'nearby':
    case 'extended':
      return HomeListingReach.beyondSociety;
  }
  final campaignSociety = campaign.societyId?.trim();
  final buyer = buyerSocietyId?.trim();
  if (buyer != null &&
      buyer.isNotEmpty &&
      campaignSociety != null &&
      campaignSociety.isNotEmpty &&
      campaignSociety == buyer) {
    return HomeListingReach.inSociety;
  }
  final distance = campaign.distanceKm;
  if (distance != null && distance <= 0) {
    return HomeListingReach.inSociety;
  }
  if (distance != null && distance > 0) {
    return HomeListingReach.beyondSociety;
  }
  return null;
}

List<PreOrderCampaign> campaignsForHomeReach(
  Iterable<PreOrderCampaign> campaigns, {
  required HomeListingReach reach,
  required String? buyerSocietyId,
  String? viewerUserId,
  double? nearbyRadiusKm,
}) {
  return campaigns
      .where(
        (campaign) => _homeReachMatches(
          homeCampaignReachFor(
            campaign,
            buyerSocietyId: buyerSocietyId,
            viewerUserId: viewerUserId,
            nearbyRadiusKm: nearbyRadiusKm,
          ),
          reach,
        ),
      )
      .toList();
}

/// Flatten Explore Nearby seller cards into listing maps for the Home feed.
List<Map<String, dynamic>> listingMapsFromNearbyPayload(
  Map<String, dynamic> payload,
) {
  if (payload['available'] == false) return const [];
  final sellers = payload['sellers'];
  if (sellers is! List) return const [];
  final listings = <Map<String, dynamic>>[];
  for (final seller in sellers) {
    if (seller is! Map) continue;
    final sellerInfo = seller['seller'] is Map
        ? Map<String, dynamic>.from(seller['seller'] as Map)
        : const <String, dynamic>{};
    final reach = sellerInfo['sellingReachLevel'];
    final distanceKm = sellerInfo['distanceKm'] ?? seller['distanceKm'];
    final societyName = (sellerInfo['societyName'] ?? seller['societyName'])
        ?.toString();
    final items = seller['listings'];
    if (items is! List) continue;
    for (final item in items) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      if (reach != null && map['sellingReachLevel'] == null) {
        map['sellingReachLevel'] = reach;
      }
      if (distanceKm != null && map['distanceKm'] == null) {
        map['distanceKm'] = distanceKm;
      }
      final society = societyName?.trim();
      if (society != null &&
          society.isNotEmpty &&
          (map['sellerSocietyName'] == null ||
              map['sellerSocietyName'].toString().trim().isEmpty)) {
        map['sellerSocietyName'] = society;
      }
      listings.add(map);
    }
  }
  return listings;
}

/// Listing maps from GET /listings/nearby-sellers/:sellerId.
List<Map<String, dynamic>> listingMapsFromNearbySellerCard(
  Map<String, dynamic> payload,
) {
  final listings = payload['listings'];
  if (listings is! List) return const [];
  final seller = payload['seller'] is Map
      ? Map<String, dynamic>.from(payload['seller'] as Map)
      : const <String, dynamic>{};
  final distanceKm = seller['distanceKm'] ?? payload['distanceKm'];
  final societyName = seller['societyName']?.toString().trim();
  return listings.whereType<Map>().map((item) {
    final map = Map<String, dynamic>.from(item);
    if (distanceKm != null && map['distanceKm'] == null) {
      map['distanceKm'] = distanceKm;
    }
    if (societyName != null &&
        societyName.isNotEmpty &&
        (map['sellerSocietyName'] == null ||
            map['sellerSocietyName'].toString().trim().isEmpty)) {
      map['sellerSocietyName'] = societyName;
    }
    return map;
  }).toList();
}

/// Society listings first; nearby listings fill in without duplicating ids.
List<Map<String, dynamic>> mergeSocietyAndNearbyListingMaps(
  List<Map<String, dynamic>> societyListings,
  List<Map<String, dynamic>> nearbyListings,
) {
  final seen = <String>{};
  final merged = <Map<String, dynamic>>[];
  for (final item in [...societyListings, ...nearbyListings]) {
    final id = item['id']?.toString() ?? '';
    if (id.isEmpty || !seen.add(id)) continue;
    merged.add(item);
  }
  return merged;
}
