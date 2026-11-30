import 'package:flutter_test/flutter_test.dart';
import 'package:societybites/models/meal_plan.dart';

void main() {
  test('meal plan JSON keeps an unknown status', () {
    final plan = MealPlan.fromJson({
      'id': 'plan-1',
      'status': 'mystery',
      'name': 'Lunch thali',
      'pricePerMeal': 100,
      'cookDays': [1, '3'],
      'dayMenu': {'1': 'Rajma', '3': 12},
      'cadences': ['EVERY_DAY'],
      'durationsDays': [7],
    });
    expect(plan.status, 'mystery');
    expect(plan.cookDays, [1, 3]);
    expect(plan.dayMenu['1'], 'Rajma');
    expect(plan.dayMenu['3'], '12');
    expect(plan.fulfilmentMethod, 'pickup');
  });

  test('seller home treats an unknown pay timing as advance only', () {
    final home = SellerMealPlansHome.fromJson({
      'canCreate': true,
      'planPayTiming': 'LATER',
      'plans': [],
    });
    expect(home.planPayTiming, 'ADVANCE_ONLY');
    expect(home.canCreate, isTrue);
  });

  test('board and statement parse partial JSON', () {
    final board = SellerBoard.fromJson({
      'date': '2026-12-01',
      'plans': [
        {
          'planId': 'plan-1',
          'name': 'Lunch',
          'totals': {'toCook': 2},
          'drops': [
            {
              'dropId': 'd1',
              'subscriptionId': 's1',
              'status': 'scheduled',
              'buyerName': 'Asha',
            },
          ],
        },
      ],
      'tomorrow': {'toCook': 1, 'finalAt': '2026-12-01T12:30:00.000Z'},
      'paymentsToConfirm': [
        {'subscriptionId': 's1', 'orderId': 'o1', 'amount': 600},
      ],
    });
    expect(board.plans.single.toCook, 2);
    expect(board.payments.single.amount, 600);
    expect(board.finalAt, isNotNull);

    final statement = PackStatement.fromJson({
      'totalAmount': 600,
      'consumedValue': 100,
      'balance': 500,
      'refundDue': 0,
      'payment': {'state': 'marked'},
      'entries': [
        {'date': '2026-12-01', 'kind': 'delivered', 'amount': -100, 'balanceAfter': 500},
      ],
    });
    expect(statement.paymentState, 'marked');
    expect(statement.entries.single.kind, 'delivered');

    final pack = MealSubscription.fromJson({
      'id': 'sub-1',
      'status': 'active',
      'mealsTotal': 6,
      'plan': {'name': 'Lunch'},
      'drops': [
        {'id': 'd1', 'dropDate': '2026-12-01', 'status': 'weird'},
      ],
    });
    expect(pack.drops.single.status, 'weird');
    expect(pack.planName, 'Lunch');
  });
}
