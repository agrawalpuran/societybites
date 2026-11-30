import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:societybites/models/data.dart';
import 'package:societybites/screens/home_listing_filter.dart';
import 'package:societybites/web/web_breakpoints.dart';
import 'package:societybites/web/web_marketplace_home.dart';
import 'package:societybites/web/web_marketplace_states.dart';
import 'package:societybites/web/web_seller_card.dart';
import 'package:societybites/web/web_shell_header.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'society_name': 'Palm Grove',
      'user_name': 'Asha',
    });
  });

  test('web layout stays off unless the browser is wide enough', () {
    expect(webMarketplaceLayoutEnabled(isWeb: false, width: 1440), isFalse);
    expect(webMarketplaceLayoutEnabled(isWeb: true, width: 767), isFalse);
    expect(webMarketplaceLayoutEnabled(isWeb: true, width: 768), isTrue);
    // Counts use content width (≤ frame max ~1180), not viewport.
    expect(webFoodColumnCount(1180), 5);
    expect(webFoodColumnCount(1040), 5);
    expect(webFoodColumnCount(900), 4);
    expect(webFoodColumnCount(750), 3);
    expect(webFoodColumnCount(680), 2);
    expect(webReadyNowPreviewCount(1180), 10);
    expect(webReadyNowPreviewCount(900), 8);
    expect(webSellerColumnCount(1180), 4);
    expect(webSellerColumnCount(900), 3);
    expect(webSellerColumnCount(700), 2);
  });

  testWidgets('startup frame does not show a plain loading line', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: WebStartupFrame()));
    expect(find.text('SocietyEats'), findsOneWidget);
    expect(find.textContaining('Loading'), findsNothing);
  });

  testWidgets('desktop marketplace lays out real listing data', (tester) async {
    await _setWindow(tester, 1440, 1200);
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(MaterialApp(home: _sampleHome()));
    await tester.pump();

    expect(find.byKey(const Key('web-marketplace-home')), findsOneWidget);
    expect(
      find.text('Fresh flavors from\nyour Society and\nneighbourhood.'),
      findsOneWidget,
    );
    expect(find.textContaining('Prestige'), findsNothing);
    expect(find.text('Lemon rice'), findsWidgets);
    expect(find.text('Mina'), findsWidgets);
    expect(find.text('IN YOUR SOCIETY'), findsWidgets);
    expect(find.text("Today's kitchen highlights"), findsNothing);
    expect(find.text('Top resident kitchens'), findsOneWidget);
    expect(find.text('Ready right now'), findsOneWidget);
    expect(find.text('COOKS NEARBY'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ready now shows two rows of detail cards then See all', (
    tester,
  ) async {
    await _setWindow(tester, 1440, 1800);
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final ready = List<FoodItem>.generate(
      9,
      (index) => _food(
        'r$index',
        'Ready dish $index',
        sellerId: 'cook-$index',
        sellerName: 'Cook $index',
      ),
    );
    await tester.pumpWidget(MaterialApp(home: _sampleHome(readyNow: ready)));
    await tester.pump();

    expect(find.text('Ready dish 0'), findsOneWidget);
    expect(find.text('Ready dish 7'), findsOneWidget);
    expect(find.text('Ready dish 8'), findsNothing);
    expect(find.byKey(const Key('web-ready-see-all')), findsOneWidget);

    await tester.tap(find.byKey(const Key('web-ready-see-all')));
    await tester.pump();

    expect(find.text('Ready dish 8'), findsOneWidget);
    expect(find.byKey(const Key('web-ready-show-less')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('nearby listings keep two dishes per seller until See all', (
    tester,
  ) async {
    await _setWindow(tester, 1440, 2200);
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final nearby = [
      _food('m1', 'Dahi Vada', sellerId: 'micky', sellerName: 'Micky'),
      _food('k1', 'Paneer Veg Puff', sellerId: 'krunch', sellerName: 'Krunch'),
      _food('c1', 'Kachori khankra', sellerId: 'chaska', sellerName: 'Chaska'),
      _food('c2', 'Plain khankra', sellerId: 'chaska', sellerName: 'Chaska'),
      _food('c3', 'Saffron powder', sellerId: 'chaska', sellerName: 'Chaska'),
      _food('c4', 'Moong Dal', sellerId: 'chaska', sellerName: 'Chaska'),
      _food('c5', 'Namkin candy', sellerId: 'chaska', sellerName: 'Chaska'),
    ];
    HomeListingReach? expanded;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            return _sampleHome(
              nearbyListings: nearby,
              nearbySellers: [
                Seller(
                  id: 'micky',
                  name: 'Micky',
                  block: 'A',
                  rating: 4,
                  avatarIcon: Icons.person,
                  avatarColor: const Color(0xFFE7F2EA),
                ),
              ],
              expandedReach: expanded,
              onExpandReach: (reach) => setState(() => expanded = reach),
            );
          },
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Dahi Vada'), findsOneWidget);
    expect(find.text('Paneer Veg Puff'), findsOneWidget);
    expect(find.text('Kachori khankra'), findsOneWidget);
    expect(find.text('Chaska'), findsWidgets);
    expect(find.text('Saffron powder'), findsNothing);
    expect(find.text('Moong Dal'), findsNothing);
    expect(find.byKey(const ValueKey('kitchen-shelf-chaska')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tablet width keeps the web marketplace without overflow', (
    tester,
  ) async {
    await _setWindow(tester, 900, 1400);
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(MaterialApp(home: _sampleHome()));
    await tester.pump();

    expect(find.text('Lemon rice'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('web header stays on one line at desktop and tablet widths', (
    tester,
  ) async {
    for (final width in [1440.0, 820.0]) {
      await _setWindow(tester, width, 900);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WebShellHeader(
              selectedTab: 0,
              selectedFoodType: null,
              onSelectTab: (_) {},
              onFoodTypeChanged: (_) {},
              onSearchChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(const Key('web-shell-header')), findsOneWidget);
      expect(find.text('Home'), width >= 1080 ? findsOneWidget : findsNothing);
      expect(
        find.text('Explore'),
        width >= 1080 ? findsOneWidget : findsNothing,
      );
      expect(tester.takeException(), isNull);
    }
    await tester.binding.setSurfaceSize(null);
  });

  testWidgets('kitchen card blurs a cook who is not selling', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WebSellerCard(
            seller: const Seller(
              id: 'sirisha',
              name: 'Sirisha',
              block: 'Block C',
              rating: 4.2,
              reviewCount: 3,
              avatarIcon: Icons.person,
              avatarColor: Color(0xFFE7F2EA),
              hasOrderableItems: false,
            ),
            detail: 'Breakfast · Block C · 9 listings',
            onTap: () {},
          ),
        ),
      ),
    );

    expect(find.text('Sirisha'), findsOneWidget);
    expect(find.text(sellerNotAvailableLabel), findsOneWidget);
    expect(find.text('View menu'), findsNothing);
    expect(find.textContaining('9 listings'), findsNothing);
    expect(find.byType(ImageFiltered), findsOneWidget);
  });

  testWidgets('resident kitchens stay on one scrolling row', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 600,
              child: WebSellerGrid(
                sellers: [
                  for (var i = 0; i < 4; i++)
                    Seller(
                      id: 'cook-$i',
                      name: 'Cook $i',
                      block: 'A',
                      rating: 4,
                      avatarIcon: Icons.person,
                      avatarColor: const Color(0xFFE7F2EA),
                    ),
                ],
                detailFor: (seller) => '${seller.name} · 2 listings',
                onTap: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final list = tester.widget<ListView>(find.byType(ListView));
    expect(list.scrollDirection, Axis.horizontal);
    expect(
      tester.getSize(find.byType(WebSellerCard).first).width,
      webSellerCardWidth,
    );
    expect(find.text('Cook 0'), findsOneWidget);
    expect(find.text('Cook 3'), findsNothing);
    expect(find.byKey(const ValueKey('seller-row-next')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('seller-row-next')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Cook 3'), findsOneWidget);
    expect(find.byKey(const ValueKey('seller-row-prev')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _setWindow(
  WidgetTester tester,
  double width,
  double height,
) async {
  tester.view.devicePixelRatio = 1;
  await tester.binding.setSurfaceSize(Size(width, height));
}

FoodItem _food(
  String id,
  String name, {
  String sellerId = 's1',
  String sellerName = 'Mina',
}) {
  return FoodItem(
    id: id,
    name: name,
    sellerId: sellerId,
    sellerName: sellerName,
    block: 'A',
    price: 120,
    rating: 4.8,
    pickupTime: '1:00 PM',
    description: 'Home cooked',
    quantity: 4,
    foodType: 'VEG',
    category: 'Lunch',
    icon: Icons.rice_bowl,
    bgColor: const Color(0xFFF5F0E8),
    reviewCount: 6,
  );
}

WebMarketplaceHome _sampleHome({
  List<FoodItem>? readyNow,
  List<FoodItem>? nearbyListings,
  List<Seller>? nearbySellers,
  HomeListingReach? expandedReach,
  ValueChanged<HomeListingReach>? onExpandReach,
}) {
  final food = _food('l1', 'Lemon rice');
  final seller = Seller(
    id: 's1',
    name: 'Mina',
    block: 'A',
    rating: 4.8,
    reviewCount: 6,
    avatarIcon: Icons.person,
    avatarColor: const Color(0xFFE7F2EA),
  );
  return WebMarketplaceHome(
    isInitialLoading: false,
    isSlow: false,
    errorMessage: null,
    showEmptySociety: false,
    searching: false,
    searchQuery: '',
    selectedCategory: null,
    categories: const ['All', 'Lunch'],
    categoryCounts: const {'All': 1, 'Lunch': 1},
    heroFoods: [food],
    allFiltered: [food],
    highlightSellers: [seller],
    sellerListings: [food],
    readyNow: readyNow ?? [food],
    madeToOrder: const [],
    nearbyListings: nearbyListings ?? const [],
    nearbySellers: nearbySellers ?? const [],
    nearbySubtitle: null,
    extendedListings: const [],
    extendedSellers: const [],
    extendedSubtitle: null,
    otherListings: const [],
    inSocietyPreorders: const [],
    nearbyPreorders: const [],
    extendedPreorders: const [],
    preordersLoading: false,
    viewerUserId: null,
    expandedReach: expandedReach,
    cartQtyFor: (_) => 0,
    onAdd: (_) {},
    onRemove: (_) {},
    onOpenFood: (_) {},
    onOpenSeller: (_) {},
    onOpenCampaign: (_) {},
    onSeePreorders: () {},
    onCategorySelected: (_) {},
    onExpandReach: onExpandReach ?? (_) {},
    onCollapseReach: (_) {},
    onRetry: () {},
    onRefresh: () async {},
    onStartSelling: () {},
    onExploreNearby: () {},
    onSelectTab: (_) {},
  );
}
