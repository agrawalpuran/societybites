import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:societybites/models/data.dart';
import 'package:societybites/screens/add_listing_screen.dart';
import 'package:societybites/services/meal_plan_access.dart';
import 'package:societybites/screens/add_listing_type_screen.dart';
import 'package:societybites/screens/create_preorder_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('listing type illustrations are bundled as assets', () async {
    for (final path in const [
      'assets/images/available_now.jpg',
      'assets/images/made_to_order.jpg',
      'assets/images/pre_order.jpg',
    ]) {
      final data = await rootBundle.load(path);
      expect(data.lengthInBytes, greaterThan(0), reason: path);
    }
  });

  Future<void> pumpTypeScreen(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: AddListingTypeScreen(
          fetchPreorderCatalog: () async => [],
          fetchCanCreateMealPlan: () async => false,
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('Add Listing entry shows three order types', (tester) async {
    await pumpTypeScreen(tester);

    expect(find.text('Add Listing'), findsOneWidget);
    expect(find.text('What type of order is this?'), findsOneWidget);
    expect(find.text('Available Now'), findsWidgets);
    expect(find.text('Made to Order'), findsWidgets);
    expect(find.text('Pre-Order'), findsWidgets);
    expect(find.text('Continue'), findsOneWidget);
    expect(find.text('Not sure which to choose?'), findsOneWidget);
  });

  testWidgets('Available Now continue opens existing listing form', (
    tester,
  ) async {
    await pumpTypeScreen(tester);

    await tester.tap(find.byKey(const Key('listing-type-available-now')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('listing-type-continue')));
    await tester.pumpAndSettle();

    expect(find.byType(AddListingScreen), findsOneWidget);
    expect(find.text('Available now order'), findsOneWidget);
    expect(find.text('HOW WILL YOU FULFIL THIS?'), findsNothing);
    expect(find.text('PREPARATION TIME'), findsNothing);
  });

  testWidgets('Made to Order continue opens listing form with MTO selected', (
    tester,
  ) async {
    await pumpTypeScreen(tester);

    await tester.tap(find.byKey(const Key('listing-type-made-to-order')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('listing-type-continue')));
    await tester.pumpAndSettle();

    expect(find.byType(AddListingScreen), findsOneWidget);
    expect(find.text('Made to order'), findsOneWidget);
    expect(find.text('HOW WILL YOU FULFIL THIS?'), findsNothing);
    expect(find.text('PREPARATION TIME'), findsOneWidget);
    expect(find.text('30 minutes'), findsOneWidget);
    expect(find.textContaining('Only one Made to order'), findsNothing);
  });

  testWidgets('Pre-Order continue opens existing campaign flow', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: AddListingTypeScreen(
          fetchPreorderCatalog: () async => [
            {
              'id': 'ladoo',
              'name': 'Ladoo',
              'sellerId': 's1',
              'sellerName': 'Anita',
              'price': 80,
              'status': 'active',
              'catalogType': listingCatalogPreorder,
            },
          ],
          fetchCanCreateMealPlan: () async => false,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    await tester.tap(find.byKey(const Key('listing-type-pre-order')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('listing-type-continue')));
    await tester.pumpAndSettle();

    expect(find.byType(CreatePreOrderScreen), findsOneWidget);
    expect(find.text('Pre-order'), findsOneWidget);
    expect(find.byType(AddListingScreen), findsNothing);
  });

  testWidgets(
    'empty pre-order catalog asks to create catalog first',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: AddListingTypeScreen(
          fetchPreorderCatalog: () async => [],
          fetchCanCreateMealPlan: () async => false,
        ),
        ),
      );
      await tester.pump();
      await tester.pump();

      await tester.tap(find.byKey(const Key('listing-type-pre-order')));
      await tester.pump();

      expect(
        find.text('There is nothing in the pre-order catalog'),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('create-preorder-catalog-from-nudge')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('create-preorder-catalog-from-nudge')));
      await tester.pumpAndSettle();

      expect(find.byType(AddListingScreen), findsOneWidget);
      expect(find.text('Pre-order Catalog'), findsWidgets);
      expect(find.byType(CreatePreOrderScreen), findsNothing);
    },
  );

  testWidgets(
    'Pre-Order continue with empty catalog stays until catalog is created',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: AddListingTypeScreen(
          fetchPreorderCatalog: () async => [],
          fetchCanCreateMealPlan: () async => false,
        ),
        ),
      );
      await tester.pump();
      await tester.pump();

      await tester.tap(find.byKey(const Key('listing-type-pre-order')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('listing-type-continue')));
      await tester.pumpAndSettle();

      expect(find.byType(AddListingTypeScreen), findsOneWidget);
      expect(
        find.text('There is nothing in the pre-order catalog'),
        findsOneWidget,
      );
      expect(find.byType(AddListingScreen), findsNothing);
      expect(find.byType(CreatePreOrderScreen), findsNothing);
    },
  );

  testWidgets(
    'Pre-Order with existing catalog shows reuse note',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: AddListingTypeScreen(
            fetchPreorderCatalog: () async => [
              {
                'id': 'ladoo',
                'name': 'Ladoo',
                'sellerId': 's1',
                'sellerName': 'Anita',
                'price': 80,
                'status': 'active',
                'catalogType': listingCatalogPreorder,
              },
            ],
            fetchCanCreateMealPlan: () async => false,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      await tester.tap(find.byKey(const Key('listing-type-pre-order')));
      await tester.pump();

      expect(
        find.text(
          'You can create a pre-order from items already in your pre-order catalog.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('editing an existing listing skips the type screen', (
    tester,
  ) async {
    final listing = FoodItem(
      id: 'l1',
      name: 'Samosa',
      sellerId: 's1',
      sellerName: 'Anita',
      block: 'A',
      price: 25,
      rating: 5,
      pickupTime: '5 PM',
      description: '',
      icon: Icons.restaurant,
      bgColor: const Color(0xFFE8F5EE),
    );

    await tester.pumpWidget(
      MaterialApp(home: AddListingScreen(existingListing: listing)),
    );
    await tester.pump();

    expect(find.byType(AddListingTypeScreen), findsNothing);
    expect(find.text('Available now order'), findsOneWidget);
    expect(find.text('What type of order is this?'), findsNothing);
  });

  testWidgets('Meal Plan card appears only when the seller can create one',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: AddListingTypeScreen(
          fetchPreorderCatalog: () async => [],
          fetchCanCreateMealPlan: () async => false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Meal Plan', skipOffstage: false), findsNothing);

    await tester.pumpWidget(
      MaterialApp(
        home: AddListingTypeScreen(
          key: const Key('meal-plan-allowed'),
          fetchPreorderCatalog: () async => [],
          fetchCanCreateMealPlan: () async => true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Meal Plan', skipOffstage: false), findsOneWidget);
    expect(find.text('New', skipOffstage: false), findsOneWidget);
    expect(
      find.text('Repeat meals for the same families. Weekly or monthly packs.'),
      findsOneWidget,
    );
  });

  testWidgets('Meal Plan card is visible on the first frame when already allowed',
      (tester) async {
    MealPlanAccess.canCreate = true;
    addTearDown(() => MealPlanAccess.canCreate = false);
    final gate = Completer<bool>();
    addTearDown(() {
      if (!gate.isCompleted) gate.complete(true);
    });
    await tester.binding.setSurfaceSize(const Size(800, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: AddListingTypeScreen(
          fetchPreorderCatalog: () async => [],
          fetchCanCreateMealPlan: () => gate.future,
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Meal Plan'), findsOneWidget);
  });
}
