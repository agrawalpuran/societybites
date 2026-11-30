import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:societybites/models/data.dart';
import 'package:societybites/widgets/seller_insights_panel.dart';

void main() {
  test('quantitySold is independent of remaining inventory', () {
    final item = FoodItem.fromJson({
      'id': 'listing-1',
      'name': "Dad's Dhokla",
      'sellerId': 'seller-1',
      'sellerName': 'Puran Agrawal',
      'price': 120,
      'quantity': 4,
      'quantitySold': 28,
    });
    expect(item.quantity, 4);
    expect(item.quantitySold, 28);
    expect(listingSoldCaption(item.quantitySold), '28 sold');
    expect(listingSoldCaption(0), '');
    expect(listingSoldCaption(1), '1 sold');
  });

  testWidgets('shows KPI cards and cancelled status without treating it as sales',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SellerInsightsPanel(
              fetchInsights: ({required preset, from, to}) async {
                expect(preset, 'last_7_days');
                return {
                  'empty': null,
                  'summary': {
                    'orders': 3,
                    'sales': 200,
                    'itemsSold': 2,
                    'averageOrderValue': 200,
                    'completedOrders': 1,
                  },
                  'statusBreakdown': [
                    {'status': 'completed', 'count': 1},
                    {'status': 'pending', 'count': 1},
                    {'status': 'cancelled', 'count': 1},
                  ],
                  'dailyTrend': [
                    {'date': '2026-09-22', 'orders': 2, 'sales': 200},
                    {'date': '2026-09-23', 'orders': 1, 'sales': 0},
                  ],
                  'topItems': [
                    {
                      'listingId': 'dhokla',
                      'name': "Dad's Dhokla",
                      'quantitySold': 2,
                      'sales': 200,
                    },
                  ],
                  'recentOrders': [
                    {
                      'id': '1',
                      'orderNumber': 'SB-1',
                      'buyerName': 'Asha',
                      'amount': 200,
                      'status': 'completed',
                      'createdAt': '2026-09-22T04:30:00.000Z',
                    },
                  ],
                };
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Insights'), findsOneWidget);
    expect(find.text('Last 7 days'), findsOneWidget);
    expect(find.text('Orders'), findsWidgets);
    expect(find.text('Sales'), findsOneWidget);
    expect(find.text('Sales (₹)'), findsOneWidget);
    expect(find.text('Order status'), findsOneWidget);
    expect(find.text('₹200'), findsWidgets);
    expect(find.text("Dad's Dhokla"), findsOneWidget);
    expect(find.text('2 sold'), findsOneWidget);
    expect(find.text('Cancelled'), findsOneWidget);
    expect(find.text('SB-1'), findsOneWidget);
    expect(find.text('Asha'), findsOneWidget);
    expect(find.text('22'), findsWidgets);
    expect(find.text('23'), findsWidgets);
    expect(find.byKey(const Key('trend-x-axis-label')), findsOneWidget);
    expect(find.byKey(const Key('trend-left-y-axis-label')), findsOneWidget);
    expect(find.byKey(const Key('trend-right-y-axis-label')), findsOneWidget);
  });

  testWidgets('empty lifetime state is friendly', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SellerInsightsPanel(
            fetchInsights: ({required preset, from, to}) async => {
              'empty': 'none',
              'summary': {
                'orders': 0,
                'sales': 0,
                'itemsSold': 0,
                'averageOrderValue': 0,
              },
              'statusBreakdown': [],
              'dailyTrend': [],
              'topItems': [],
              'recentOrders': [],
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Meal plans'), findsNothing);
    expect(find.text('No orders yet'), findsOneWidget);
    expect(
      find.text(
        'Your sales insights will appear here once customers start ordering.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('analytics failure stays retryable', (tester) async {
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SellerInsightsPanel(
            fetchInsights: ({required preset, from, to}) async {
              calls += 1;
              throw Exception('network down');
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Insights are unavailable right now.'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(calls, 2);
  });

  testWidgets('meal plans section sits under the summary', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SellerInsightsPanel(
              fetchInsights: ({required preset, from, to}) async => {
                'empty': null,
                'summary': {
                  'orders': 1,
                  'sales': 200,
                  'itemsSold': 2,
                  'averageOrderValue': 200,
                },
                'statusBreakdown': [],
                'dailyTrend': [],
                'topItems': [],
                'recentOrders': [],
                'mealPlans': {
                  'packSalesPaid': 1200,
                  'packsPaidCount': 2,
                  'mealsDeliveredCount': 11,
                  'mealsDeliveredValue': 1100,
                  'outstandingPayAfterAmount': 600,
                  'outstandingPayAfterCount': 1,
                  'activePacks': 3,
                },
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Meal plans'), findsOneWidget);
    expect(find.text('Pack sales paid'), findsOneWidget);
    expect(find.text('₹1200'), findsOneWidget);
    expect(find.text('Meals delivered'), findsOneWidget);
    expect(find.text('11 · ₹1100'), findsOneWidget);
    expect(find.text('Outstanding pay-after'), findsOneWidget);
    expect(find.text('₹600'), findsOneWidget);
    expect(find.text('Sales'), findsOneWidget);
  });

  testWidgets('meal plans section stays hidden when the seller has none',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SellerInsightsPanel(
            fetchInsights: ({required preset, from, to}) async => {
              'empty': 'period',
              'summary': {
                'orders': 0,
                'sales': 0,
                'itemsSold': 0,
                'averageOrderValue': 0,
              },
              'mealPlans': {
                'packSalesPaid': 0,
                'packsPaidCount': 0,
                'mealsDeliveredCount': 0,
                'outstandingPayAfterCount': 0,
                'activePacks': 0,
              },
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('No sales in this period'), findsOneWidget);
    expect(find.text('Meal plans'), findsNothing);
  });
}
