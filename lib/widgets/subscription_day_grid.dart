import 'package:flutter/material.dart';

import '../models/meal_plan.dart';
import 'meal_plan_widgets.dart';
import 'preorder_widgets.dart';

const _amber = Color(0xFF9A6B00);
const _red = Color(0xFFD94F4F);

class SubscriptionDayGrid extends StatelessWidget {
  const SubscriptionDayGrid({
    super.key,
    required this.drops,
    this.today,
    this.onDropTap,
  });

  final List<SubscriptionDrop> drops;
  final String? today;
  final ValueChanged<SubscriptionDrop>? onDropTap;

  @override
  Widget build(BuildContext context) {
    if (drops.isEmpty) return const SizedBox.shrink();
    final ordered = [...drops]
      ..sort((a, b) => a.dropDate.compareTo(b.dropDate));
    final start = _mondayOf(ordered.first.dropDate);
    final end = addYmd(_mondayOf(ordered.last.dropDate), 6);
    final byDate = {for (final drop in ordered) drop.dropDate: drop};
    final weeks = <List<String>>[];
    var cursor = start;
    while (cursor.compareTo(end) <= 0) {
      weeks.add([for (var i = 0; i < 7; i++) addYmd(cursor, i)]);
      cursor = addYmd(cursor, 7);
    }
    final todayYmd = today ?? istYmd();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final week in weeks) ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final date in week)
                Expanded(
                  child: _DayCell(
                    date: date,
                    drop: byDate[date],
                    isToday: date == todayYmd,
                    onTap: byDate[date] == null
                        ? null
                        : () => onDropTap?.call(byDate[date]!),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        const Wrap(
          spacing: 10,
          runSpacing: 4,
          children: [
            Text('Open', style: TextStyle(fontSize: 11, color: preorderMuted)),
            Text('Late', style: TextStyle(fontSize: 11, color: _amber)),
            Text('Done', style: TextStyle(fontSize: 11, color: preorderGreen)),
            Text('Skip', style: TextStyle(fontSize: 11, color: preorderMuted)),
            Text('Missed', style: TextStyle(fontSize: 11, color: _red)),
            Text('+ added meal', style: TextStyle(fontSize: 11, color: preorderGreen)),
          ],
        ),
      ],
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.date,
    required this.drop,
    required this.isToday,
    this.onTap,
  });

  final String date;
  final SubscriptionDrop? drop;
  final bool isToday;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final day = int.tryParse(date.split('-').last) ?? 0;
    final weekday = mealPlanWeekdayShort[_weekday(date)] ?? '';
    if (drop == null) {
      return Padding(
        key: ValueKey('meal-grid-blank-$date'),
        padding: const EdgeInsets.all(2),
        child: Column(
          children: [
            Text(weekday, style: const TextStyle(fontSize: 10, color: preorderBorder)),
            Text(
              '$day',
              style: const TextStyle(fontSize: 13, color: preorderBorder),
            ),
          ],
        ),
      );
    }

    final look = _look(drop!);
    return Padding(
      padding: const EdgeInsets.all(2),
      child: Material(
        color: look.fill,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          key: ValueKey(isToday ? 'meal-grid-today' : 'meal-grid-${drop!.id}'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isToday ? preorderGreen : look.border,
                width: isToday ? 2 : 1,
              ),
            ),
            child: Column(
              children: [
                Text(
                  weekday,
                  style: const TextStyle(fontSize: 10, color: preorderMuted),
                ),
                Text(
                  '$day',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: preorderText,
                  ),
                ),
                if (drop!.replacementForDropId != null)
                  const Text(
                    '+',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: preorderGreen,
                    ),
                  ),
                if (look.icon != null)
                  Icon(look.icon, size: 14, color: look.foreground),
                if (look.label != null)
                  Text(
                    look.label!,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: look.foreground,
                      decoration: look.strike
                          ? TextDecoration.lineThrough
                          : TextDecoration.none,
                    ),
                  ),
                if ((drop!.menuLabel ?? '').isNotEmpty)
                  Text(
                    drop!.menuLabel!,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10,
                      color: preorderMuted,
                      decoration: look.strike
                          ? TextDecoration.lineThrough
                          : TextDecoration.none,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CellLook {
  const _CellLook({
    required this.fill,
    required this.border,
    required this.foreground,
    this.label,
    this.icon,
    this.strike = false,
  });

  final Color fill;
  final Color border;
  final Color foreground;
  final String? label;
  final IconData? icon;
  final bool strike;
}

_CellLook _look(SubscriptionDrop drop) {
  if (drop.status == 'delivered') {
    return const _CellLook(
      fill: Color(0xFFE8F5EE),
      border: preorderGreen,
      foreground: preorderGreen,
      label: 'Done',
      icon: Icons.check,
      strike: true,
    );
  }
  if (drop.status == 'skipped') {
    return const _CellLook(
      fill: Color(0xFFF4F6F5),
      border: preorderBorder,
      foreground: preorderMuted,
      label: 'Skip',
    );
  }
  if (drop.status == 'skipped_late') {
    return const _CellLook(
      fill: Color(0xFFFFF8E8),
      border: _amber,
      foreground: _amber,
      label: 'Skip',
    );
  }
  if (drop.status == 'missed') {
    return const _CellLook(
      fill: Color(0xFFFFF0F0),
      border: _red,
      foreground: _red,
      label: 'Missed',
    );
  }
  if (drop.status == 'cancelled') {
    return const _CellLook(
      fill: Color(0xFFF4F6F5),
      border: preorderBorder,
      foreground: preorderMuted,
      icon: Icons.close,
    );
  }
  if (drop.classification == 'LATE') {
    return const _CellLook(
      fill: Colors.white,
      border: preorderBorder,
      foreground: _amber,
      label: 'Late',
      icon: Icons.schedule,
    );
  }
  if (drop.classification == 'LOCKED') {
    return const _CellLook(
      fill: Colors.white,
      border: preorderBorder,
      foreground: preorderMuted,
      icon: Icons.lock_outline,
    );
  }
  return const _CellLook(
    fill: Colors.white,
    border: preorderBorder,
    foreground: preorderText,
    label: 'Open',
  );
}

String _mondayOf(String ymd) {
  final parts = ymd.split('-').map(int.parse).toList();
  final date = DateTime.utc(parts[0], parts[1], parts[2]);
  return addYmd(ymd, 1 - date.weekday);
}

int _weekday(String ymd) {
  final parts = ymd.split('-').map(int.parse).toList();
  return DateTime.utc(parts[0], parts[1], parts[2]).weekday;
}
