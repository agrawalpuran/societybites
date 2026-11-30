import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:societybites/models/meal_plan.dart';
import 'package:societybites/screens/create_meal_plan_screen.dart';

void main() {
  testWidgets('publish asks for a cook day, a pack length, and a cadence',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      const MaterialApp(home: CreateMealPlanScreen()),
    );
    await tester.pump();

    await tester.enterText(find.byKey(const Key('meal-plan-name')), 'Lunch thali');
    await tester.enterText(find.byKey(const Key('meal-plan-price')), '100');
    await tester.tap(find.text('🥬 Vegetarian'));
    await tester.pump();

    await tester.ensureVisible(find.byKey(const Key('meal-plan-publish')));
    await tester.tap(find.byKey(const Key('meal-plan-publish')));
    await tester.pump();

    expect(find.text('Choose at least one cook day'), findsOneWidget);
  });

  testWidgets('publish blocks an empty dish on a selected cook day',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 2000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: CreateMealPlanScreen(
          savePlan: (body, {required publish}) async {
            return MealPlan.fromJson({
              'id': 'plan-1',
              'name': body['name'],
              'status': publish ? 'open' : 'draft',
              'pricePerMeal': body['pricePerMeal'],
            });
          },
        ),
      ),
    );
    await tester.pump();

    await tester.enterText(find.byKey(const Key('meal-plan-name')), 'Lunch thali');
    await tester.enterText(find.byKey(const Key('meal-plan-price')), '100');
    await tester.tap(find.text('🥬 Vegetarian'));
    await tester.tap(find.byKey(const Key('meal-plan-cook-1')));
    await tester.tap(find.byKey(const Key('meal-plan-duration-7')));
    await tester.tap(find.byKey(const Key('meal-plan-cadence-EVERY_DAY')));
    await tester.pump();

    expect(find.text("Monday's dish"), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('meal-plan-publish')));
    await tester.tap(find.byKey(const Key('meal-plan-publish')));
    await tester.pump();
    expect(find.text('Name this dish'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('meal-plan-dish-1')), 'Rajma');
    await tester.ensureVisible(find.byKey(const Key('meal-plan-publish')));
    await tester.tap(find.byKey(const Key('meal-plan-publish')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Name this dish'), findsNothing);
  });
}
