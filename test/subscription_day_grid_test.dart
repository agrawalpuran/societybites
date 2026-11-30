import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:societybites/models/meal_plan.dart';
import 'package:societybites/widgets/subscription_day_grid.dart';

void main() {
  testWidgets('renders every drop status, the plus badge, and blank days', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final drops = [
      const SubscriptionDrop(
        id: 'mon',
        dropDate: '2026-12-07',
        status: 'scheduled',
        classification: 'FREE',
        menuLabel: 'Rajma',
      ),
      const SubscriptionDrop(
        id: 'tue',
        dropDate: '2026-12-08',
        status: 'scheduled',
        classification: 'LATE',
        menuLabel: 'Khichdi',
      ),
      const SubscriptionDrop(
        id: 'wed',
        dropDate: '2026-12-09',
        status: 'scheduled',
        classification: 'LOCKED',
      ),
      const SubscriptionDrop(
        id: 'thu',
        dropDate: '2026-12-10',
        status: 'delivered',
        menuLabel: 'Dal',
      ),
      const SubscriptionDrop(
        id: 'fri',
        dropDate: '2026-12-11',
        status: 'skipped',
        canUndo: true,
        menuLabel: 'Poha',
      ),
      const SubscriptionDrop(
        id: 'sat',
        dropDate: '2026-12-12',
        status: 'skipped_late',
      ),
      const SubscriptionDrop(
        id: 'sun',
        dropDate: '2026-12-13',
        status: 'missed',
      ),
      const SubscriptionDrop(
        id: 'next',
        dropDate: '2026-12-14',
        status: 'cancelled',
        replacementForDropId: 'fri',
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SubscriptionDayGrid(drops: drops, today: '2026-12-07'),
        ),
      ),
    );

    expect(find.text('Open'), findsWidgets);
    expect(find.text('Late'), findsWidgets);
    expect(find.text('Done'), findsWidgets);
    expect(find.text('Skip'), findsWidgets);
    expect(find.text('Missed'), findsWidgets);
    expect(find.text('Rajma'), findsOneWidget);
    expect(find.text('Khichdi'), findsOneWidget);
    expect(find.text('+'), findsOneWidget);
    expect(find.byIcon(Icons.lock_outline), findsOneWidget);
    expect(find.byIcon(Icons.close), findsOneWidget);
    expect(find.byKey(const ValueKey('meal-grid-today')), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget.key is ValueKey<String> &&
            (widget.key! as ValueKey<String>).value.startsWith(
              'meal-grid-blank-',
            ),
      ),
      findsWidgets,
    );
  });
}
