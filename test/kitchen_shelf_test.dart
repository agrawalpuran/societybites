import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:societybites/models/data.dart';
import 'package:societybites/screens/home_listing_filter.dart';
import 'package:societybites/widgets/kitchen_showcase_card.dart';

FoodItem _dish({
  required String id,
  required String name,
  required String sellerId,
}) {
  return FoodItem.fromJson({
    'id': id,
    'name': name,
    'sellerId': sellerId,
    'sellerName': sellerId,
    'price': 100,
    'status': 'active',
  });
}

void main() {
  test('kitchens stay in first-seen order and search leads the match', () {
    final shelves = kitchensFromListings([
      _dish(id: 'a1', name: 'Dal', sellerId: 'a'),
      _dish(id: 'b1', name: 'Cake', sellerId: 'b'),
      _dish(id: 'a2', name: 'Pickle', sellerId: 'a'),
    ], searchQuery: 'pick');

    expect(shelves.map((shelf) => shelf.sellerId), ['a', 'b']);
    expect(shelves.first.lead.name, 'Pickle');
    expect(shelves.first.dishes.map((dish) => dish.name), ['Pickle', 'Dal']);
  });

  testWidgets('a sideways swipe shows the next dish and a tap opens it', (
    tester,
  ) async {
    FoodItem? opened;
    final shelf = kitchensFromListings([
      _dish(id: 'a1', name: 'Dal', sellerId: 'a'),
      _dish(id: 'a2', name: 'Pickle', sellerId: 'a'),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: 320,
              child: KitchenShowcaseCard(
                shelf: shelf.single,
                onOpenDish: (food) => opened = food,
                onOpenSeller: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Dal'), findsOneWidget);
    expect(find.text('Pickle'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('kitchen-photo-a1')));
    await tester.pump();
    expect(opened?.name, 'Dal');

    await tester.fling(
      find.byKey(const ValueKey('kitchen-photo-a1')),
      const Offset(-400, 0),
      1200,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Pickle'), findsOneWidget);
  });
}
