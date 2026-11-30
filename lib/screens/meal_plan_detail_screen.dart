import 'dart:async';

import 'package:flutter/material.dart';

import '../models/meal_plan.dart';
import '../services/api_service.dart';
import '../services/session_service.dart';
import '../web/web_breakpoints.dart';
import '../web/web_page_frame.dart';
import '../widgets/meal_plan_widgets.dart';
import '../widgets/preorder_widgets.dart';
import '../widgets/screen_loading_note.dart';
import 'meal_plan_payment.dart';
import 'subscription_detail_screen.dart';

class MealPlanDetailScreen extends StatefulWidget {
  const MealPlanDetailScreen({
    super.key,
    required this.planId,
    this.initialPlan,
  });

  final String planId;
  final MealPlan? initialPlan;

  @override
  State<MealPlanDetailScreen> createState() => _MealPlanDetailScreenState();
}

class _QuoteLine {
  const _QuoteLine({required this.date, required this.label});

  final String date;
  final String label;
}

class _Quote {
  const _Quote({
    required this.mealsTotal,
    required this.totalAmount,
    required this.endDate,
    required this.canPayAfter,
    required this.menu,
  });

  final int mealsTotal;
  final double totalAmount;
  final String endDate;
  final bool canPayAfter;
  final List<_QuoteLine> menu;
}

class _MealPlanDetailScreenState extends State<MealPlanDetailScreen> {
  MealPlan? _plan;
  _Quote? _quote;
  String? _error;
  String? _quoteError;
  bool _loading = true;
  bool _ownPlan = false;
  bool _quoting = false;
  bool _subscribing = false;
  bool _payAfter = false;
  int? _duration;
  String? _cadence;
  late String _startDate;
  Timer? _quoteTimer;

  @override
  void initState() {
    super.initState();
    _plan = widget.initialPlan;
    _loading = widget.initialPlan == null;
    _startDate = istYmd();
    _duration = _plan?.durationsDays.isNotEmpty == true
        ? _plan!.durationsDays.first
        : null;
    _cadence = _plan?.cadences.isNotEmpty == true ? _plan!.cadences.first : null;
    final opened = _plan;
    if (opened != null) unawaited(_applyOwner(opened));
    _load();
  }

  @override
  void dispose() {
    _quoteTimer?.cancel();
    super.dispose();
  }

  Future<bool> _isOwnPlan(MealPlan plan) async {
    final mine = await SessionService.getUserId();
    return mine != null && mine.isNotEmpty && mine == plan.sellerId;
  }

  Future<void> _applyOwner(MealPlan plan) async {
    final own = await _isOwnPlan(plan);
    if (!mounted || !own) return;
    _quoteTimer?.cancel();
    setState(() {
      _ownPlan = true;
      _quoting = false;
      _quote = null;
      _quoteError = null;
    });
  }

  Future<void> _load() async {
    try {
      final plan = MealPlan.fromJson(await ApiService.getMealPlan(widget.planId));
      final own = await _isOwnPlan(plan);
      if (!mounted) return;
      if (own) _quoteTimer?.cancel();
      setState(() {
        _plan = plan;
        _ownPlan = own;
        _loading = false;
        _error = null;
        _duration = plan.durationsDays.contains(_duration)
            ? _duration
            : (plan.durationsDays.isEmpty ? null : plan.durationsDays.first);
        _cadence = plan.cadences.contains(_cadence)
            ? _cadence
            : (plan.cadences.isEmpty ? null : plan.cadences.first);
      });
      if (!own) _scheduleQuote();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = cleanApiError(error);
      });
    }
  }

  void _scheduleQuote() {
    if (_ownPlan) return;
    _quoteTimer?.cancel();
    _quoteTimer = Timer(const Duration(milliseconds: 300), _quoteNow);
  }

  Future<void> _quoteNow() async {
    final plan = _plan;
    if (plan == null || _duration == null || _cadence == null) return;
    setState(() {
      _quoting = true;
      _quoteError = null;
    });
    try {
      final raw = await ApiService.quoteMealPlan(
        id: plan.id,
        body: {
          'durationDays': _duration,
          'cadence': _cadence,
          'startDate': _startDate,
        },
      );
      if (!mounted) return;
      final menu = raw['menu'];
      final quote = _Quote(
        mealsTotal: (raw['mealsTotal'] as num?)?.toInt() ?? 0,
        totalAmount: (raw['totalAmount'] as num?)?.toDouble() ?? 0,
        endDate: raw['endDate']?.toString() ?? '',
        canPayAfter: raw['canPayAfter'] == true,
        menu: menu is List
            ? menu.whereType<Map>().map((row) {
                return _QuoteLine(
                  date: row['date']?.toString() ?? '',
                  label: row['label']?.toString() ?? '',
                );
              }).toList()
            : const [],
      );
      setState(() {
        _quote = quote;
        _quoting = false;
        if (!quote.canPayAfter) _payAfter = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _quote = null;
        _quoting = false;
        _quoteError = cleanApiError(error);
        _payAfter = false;
      });
    }
  }

  Future<void> _pickStart() async {
    final today = _dateOnly(istYmd());
    final picked = await showDatePicker(
      context: context,
      initialDate: _dateOnly(_startDate),
      firstDate: today,
      lastDate: today.add(const Duration(days: 30)),
    );
    if (picked == null) return;
    setState(() {
      _startDate =
          '${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
    });
    _scheduleQuote();
  }

  Future<void> _subscribe() async {
    final plan = _plan;
    if (plan == null || _duration == null || _cadence == null || _subscribing) {
      return;
    }
    setState(() => _subscribing = true);
    try {
      final created = MealSubscription.fromJson(
        await ApiService.subscribeMealPlan(
          id: plan.id,
          body: {
            'durationDays': _duration,
            'cadence': _cadence,
            'startDate': _startDate,
            'payTiming': _payAfter ? 'PAY_AFTER' : 'ADVANCE',
          },
        ),
      );
      if (!mounted) return;
      if (created.status != 'active') {
        await openPackBill(context: context, subscription: created);
      }
      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => SubscriptionDetailScreen(subscriptionId: created.id),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(cleanApiError(error))),
      );
    } finally {
      if (mounted) setState(() => _subscribing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    return centerOnWeb(
      context,
      Scaffold(
      backgroundColor: preorderBackground,
      appBar: AppBar(
        backgroundColor: preorderBackground,
        elevation: 0,
        title: Text(
          plan?.name ?? 'Meal plan',
          style: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: preorderText,
          ),
        ),
      ),
      body: _loading
          ? const ScreenLoadingNote(message: 'Loading meal plan…')
          : plan == null
          ? Center(child: Text(_error ?? 'This meal plan is unavailable.'))
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
              children: [
                PreOrderCoverImage(imageUrl: plan.imageUrl, height: 180),
                const SizedBox(height: 14),
                Text(
                  plan.name,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: preorderText,
                  ),
                ),
                if ((plan.description ?? '').isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    plan.description!,
                    style: const TextStyle(fontSize: 14, color: preorderText, height: 1.4),
                  ),
                ],
                const SizedBox(height: 12),
                for (final day in plan.cookDays)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      '${mealPlanWeekdays[day] ?? 'Day'} · ${plan.dayMenu['$day'] ?? ''}',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: preorderText,
                      ),
                    ),
                  ),
                const SizedBox(height: 10),
                Text(
                  _sellerLine(plan),
                  style: const TextStyle(fontSize: 14, color: preorderMuted),
                ),
                const SizedBox(height: 4),
                Text(
                  '${formatMoney(plan.pricePerMeal)} per meal',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: preorderGreen,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Cooks ${plan.cookDays.map((day) => mealPlanWeekdays[day] ?? '').where((name) => name.isNotEmpty).join(', ')}',
                  style: const TextStyle(fontSize: 13, color: preorderMuted),
                ),
                Text(
                  'Meal time ${mealMinuteLabel(plan.deliveryMinute)}',
                  style: const TextStyle(fontSize: 13, color: preorderMuted),
                ),
                const SizedBox(height: 8),
                Text(
                  'Skip free until ${plan.noticeHours} hours before. After that the meal is still charged.',
                  style: const TextStyle(fontSize: 13, color: preorderText, height: 1.4),
                ),
                const SizedBox(height: 16),
                if (_ownPlan)
                  const Text(
                    'This is your meal plan. Neighbors in your society can subscribe. You cannot subscribe to your own plan.',
                    style: TextStyle(fontSize: 14, color: preorderText, height: 1.4),
                  )
                else ...[
                const Text(
                  'Pack length',
                  style: TextStyle(fontWeight: FontWeight.w700, color: preorderText),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final days in plan.durationsDays)
                      ChoiceChip(
                        label: Text('$days days'),
                        selected: _duration == days,
                        onSelected: (_) {
                          setState(() => _duration = days);
                          _scheduleQuote();
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                const Text(
                  'How often you get a meal',
                  style: TextStyle(fontWeight: FontWeight.w700, color: preorderText),
                ),
                const SizedBox(height: 4),
                const Text(
                  'On the days this kitchen cooks. Every cook day means a meal each of those days. Every 2nd cook day skips one.',
                  style: TextStyle(fontSize: 13, color: preorderMuted, height: 1.4),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final cadence in plan.cadences)
                      ChoiceChip(
                        label: Text(mealPlanCadenceLabel(cadence)),
                        selected: _cadence == cadence,
                        onSelected: (_) {
                          setState(() => _cadence = cadence);
                          _scheduleQuote();
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                OutlinedButton(
                  onPressed: _pickStart,
                  child: Text('Starts ${formatMealDay(_startDate)}'),
                ),
                const SizedBox(height: 14),
                if (_quoting)
                  const ScreenLoadingNote(message: 'Checking this pack…')
                else if (_quoteError != null)
                  Text(_quoteError!, style: const TextStyle(color: Color(0xFFD94F4F)))
                else if (_quote != null) ...[
                  Text(
                    '${_quote!.mealsTotal} meals · ${formatMoney(_quote!.totalAmount)} · ends ${formatMealDay(_quote!.endDate)}',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: preorderText,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final line in _quote!.menu)
                    Text(
                      '${formatMealDay(line.date)} · ${line.label}',
                      style: const TextStyle(fontSize: 13, color: preorderMuted),
                    ),
                ],
                const SizedBox(height: 16),
                if (_quote?.canPayAfter == true) ...[
                  Wrap(
                    spacing: 8,
                    children: [
                      ChoiceChip(
                        label: const Text('Pay now'),
                        selected: !_payAfter,
                        onSelected: (_) => setState(() => _payAfter = false),
                      ),
                      ChoiceChip(
                        label: const Text('Pay after my pack'),
                        selected: _payAfter,
                        onSelected: (_) => setState(() => _payAfter = true),
                      ),
                    ],
                  ),
                ] else
                  const Text(
                    'Pay in advance by UPI',
                    style: TextStyle(fontSize: 13, color: preorderMuted),
                  ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 48,
                  child: FilledButton(
                    onPressed: _subscribing || _quote == null ? null : _subscribe,
                    child: Text(_subscribing ? 'Subscribing…' : 'Subscribe'),
                  ),
                ),
                ],
              ],
            ),
      ),
      maxWidth: webSellerContentMaxWidth,
    );
  }
}

String _sellerLine(MealPlan plan) {
  if (plan.sellerKitchenName.isNotEmpty) return plan.sellerKitchenName;
  if (plan.sellerName.isNotEmpty) return plan.sellerName;
  return 'Neighbor kitchen';
}

DateTime _dateOnly(String ymd) {
  final parts = ymd.split('-').map(int.parse).toList();
  return DateTime(parts[0], parts[1], parts[2]);
}
