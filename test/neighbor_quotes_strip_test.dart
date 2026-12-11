import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:societybites/models/neighbor_quotes.dart';
import 'package:societybites/services/api_service.dart';
import 'package:societybites/widgets/neighbor_quotes_strip.dart';

NeighborQuotes _quotes({int count = 3, bool visible = true}) {
  return NeighborQuotes(
    visible: visible,
    cityKey: 'bengaluru',
    cityLabel: 'Bengaluru',
    ratingAverage: 4.8,
    reviewCount: 25,
    quotedCount: count,
    quotes: List.generate(
      count,
      (index) => NeighborQuote(
        id: 'q$index',
        rating: index == 1 ? 4 : 5,
        comment: 'Quote number $index. Tastes like home.',
        name: ['Ananya', 'Rahul', 'Meera', 'Kavya'][index % 4],
        societyName: 'Prestige Notting Hill',
      ),
    ),
  );
}

void main() {
  test('neighbor quotes path does not end a session on 401', () {
    expect(
      ApiService.endpointRequiresAuth(Uri.parse('/reviews/neighbors')),
      isFalse,
    );
  });

  testWidgets('hides when there are no quotes', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NeighborQuotesStrip(
            data: _quotes(count: 0, visible: false),
            layout: NeighborQuotesLayout.web,
          ),
        ),
      ),
    );
    expect(find.byKey(const Key('neighbor-quotes-strip')), findsNothing);
    expect(find.text('Neighbors said'), findsNothing);
  });

  testWidgets('web strip shows scrolling quotes without a snapshot or dish', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(1200, 800),
          disableAnimations: true,
        ),
        child: MaterialApp(
          home: Scaffold(
            body: NeighborQuotesStrip(
              data: _quotes(),
              layout: NeighborQuotesLayout.web,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const Key('neighbor-quotes-strip')), findsOneWidget);
    expect(find.text('Neighbors said'), findsOneWidget);
    expect(find.text('Ananya'), findsWidgets);
    expect(find.text('Prestige Notting Hill'), findsWidgets);
    expect(find.text('City snapshot'), findsNothing);
    expect(find.textContaining('4–5★ comments'), findsNothing);
    expect(find.textContaining('Dal'), findsNothing);
    expect(find.text('From'), findsNothing);
    expect(find.text('To'), findsNothing);
  });
}
