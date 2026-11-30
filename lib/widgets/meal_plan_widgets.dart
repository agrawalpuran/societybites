import 'package:flutter/material.dart';

import '../models/meal_plan.dart';
import '../services/api_service.dart';
import 'preorder_widgets.dart';

const mealPlanWeekdays = <int, String>{
  1: 'Monday',
  2: 'Tuesday',
  3: 'Wednesday',
  4: 'Thursday',
  5: 'Friday',
  6: 'Saturday',
  7: 'Sunday',
};

const mealPlanWeekdayShort = <int, String>{
  1: 'Mon',
  2: 'Tue',
  3: 'Wed',
  4: 'Thu',
  5: 'Fri',
  6: 'Sat',
  7: 'Sun',
};

String istYmd([DateTime? now]) {
  final utc = (now ?? DateTime.now()).toUtc();
  final ist = utc.add(const Duration(hours: 5, minutes: 30));
  final month = ist.month.toString().padLeft(2, '0');
  final day = ist.day.toString().padLeft(2, '0');
  return '${ist.year}-$month-$day';
}

String addYmd(String ymd, int days) {
  final parts = ymd.split('-').map(int.parse).toList();
  final date = DateTime.utc(parts[0], parts[1], parts[2]).add(Duration(days: days));
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '${date.year}-$month-$day';
}

String formatMealDay(String ymd) {
  final parts = ymd.split('-');
  if (parts.length != 3) return ymd;
  final year = int.tryParse(parts[0]);
  final month = int.tryParse(parts[1]);
  final day = int.tryParse(parts[2]);
  if (year == null || month == null || day == null) return ymd;
  final date = DateTime.utc(year, month, day);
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
  final weekday = mealPlanWeekdayShort[date.weekday] ?? '';
  return '$weekday $day ${months[date.month - 1]}';
}

String mealPlanCadenceLabel(String cadence) {
  return switch (cadence) {
    'EVERY_DAY' => 'Every cook day',
    'EVERY_2ND_DAY' => 'Every 2nd cook day',
    'EVERY_3RD_DAY' => 'Every 3rd cook day',
    _ => cadence,
  };
}

String mealMinuteLabel(int minute) {
  final hour24 = minute ~/ 60;
  final mins = minute % 60;
  final pm = hour24 >= 12;
  final hour12 = hour24 % 12 == 0 ? 12 : hour24 % 12;
  return '$hour12:${mins.toString().padLeft(2, '0')} ${pm ? 'PM' : 'AM'}';
}

class MealPlanSectionHeader extends StatelessWidget {
  const MealPlanSectionHeader({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Text(
      title,
      style: const TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w800,
        color: preorderText,
      ),
    );
  }
}

/// Compact kitchen card. Hidden unless the seller can create a plan or already has one.
class SellerMealPlansDashboardCard extends StatefulWidget {
  const SellerMealPlansDashboardCard({
    super.key,
    this.load,
    required this.onToday,
    required this.onManage,
  });

  /// When null, the card loads from the API. A loader that returns null hides the card.
  final Future<SellerMealPlansHome?> Function()? load;
  final VoidCallback onToday;
  final VoidCallback onManage;

  @override
  State<SellerMealPlansDashboardCard> createState() =>
      _SellerMealPlansDashboardCardState();
}

class _SellerMealPlansDashboardCardState
    extends State<SellerMealPlansDashboardCard> {
  SellerMealPlansHome? _home;
  int _toCook = 0;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      if (widget.load != null) {
        final home = await widget.load!();
        if (!mounted) return;
        if (home == null) return;
        setState(() {
          _home = home;
          _visible = home.canCreate || home.plans.isNotEmpty;
        });
        return;
      }
      final home = SellerMealPlansHome.fromJson(
        await ApiService.getMyMealPlans(),
      );
      var toCook = 0;
      if (home.canCreate || home.plans.isNotEmpty) {
        final board = SellerBoard.fromJson(
          await ApiService.getSellerSubscriptionBoard(date: istYmd()),
        );
        toCook = board.plans.fold<int>(0, (sum, plan) => sum + plan.toCook);
      }
      if (!mounted) return;
      setState(() {
        _home = home;
        _toCook = toCook;
        _visible = home.canCreate || home.plans.isNotEmpty;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _visible = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final home = _home;
    if (!_visible || home == null) return const SizedBox.shrink();
    final active = home.plans.fold<int>(
      0,
      (sum, plan) => sum + plan.activeSubscribers,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: preorderBorder),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Meal plans',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: preorderText,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '$active active packs - $_toCook meals to cook today',
              style: const TextStyle(
                fontSize: 13,
                color: preorderMuted,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                OutlinedButton(
                  onPressed: widget.onToday,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: preorderGreen,
                    side: const BorderSide(color: preorderBorder),
                  ),
                  child: const Text(
                    "Today's meals",
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
                const SizedBox(width: 10),
                ElevatedButton(
                  onPressed: widget.onManage,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: preorderGreen,
                    foregroundColor: Colors.white,
                    elevation: 0,
                  ),
                  child: const Text(
                    'Manage',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
