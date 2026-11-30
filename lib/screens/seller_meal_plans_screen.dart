import 'package:flutter/material.dart';

import '../models/meal_plan.dart';
import '../services/api_service.dart';
import '../web/web_breakpoints.dart';
import '../web/web_page_frame.dart';
import '../widgets/app_header.dart';
import '../widgets/meal_plan_widgets.dart';
import '../widgets/preorder_widgets.dart';
import 'create_meal_plan_screen.dart';
import 'seller_plan_board_screen.dart';

class SellerMealPlansScreen extends StatefulWidget {
  const SellerMealPlansScreen({super.key, this.fetchHome, this.savePayTiming});

  final Future<SellerMealPlansHome> Function()? fetchHome;
  final Future<void> Function(String timing)? savePayTiming;

  @override
  State<SellerMealPlansScreen> createState() => _SellerMealPlansScreenState();
}

class _SellerMealPlansScreenState extends State<SellerMealPlansScreen> {
  SellerMealPlansHome? _home;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = _home == null;
      _error = null;
    });
    try {
      final home = widget.fetchHome != null
          ? await widget.fetchHome!()
          : SellerMealPlansHome.fromJson(await ApiService.getMyMealPlans());
      if (!mounted) return;
      setState(() {
        _home = home;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = cleanApiError(error);
      });
    }
  }

  Future<void> _setTiming(String timing) async {
    final previous = _home;
    if (previous == null || previous.planPayTiming == timing) return;
    setState(() {
      _home = SellerMealPlansHome(
        canCreate: previous.canCreate,
        canCreateReason: previous.canCreateReason,
        planPayTiming: timing,
        plans: previous.plans,
      );
    });
    try {
      if (widget.savePayTiming != null) {
        await widget.savePayTiming!(timing);
      } else {
        await ApiService.updateMyProfile(planPayTiming: timing);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _home = previous);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(cleanApiError(error))),
      );
    }
  }

  Future<void> _status(MealPlan plan, String status) async {
    try {
      await ApiService.setMealPlanStatus(id: plan.id, status: status);
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(cleanApiError(error))),
      );
    }
  }

  Future<void> _edit(MealPlan plan) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => CreateMealPlanScreen(existing: plan)),
    );
    if (saved == true) await _load();
  }

  Future<void> _create() async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const CreateMealPlanScreen()),
    );
    if (saved == true) await _load();
  }

  Future<void> _holiday(MealPlan plan) async {
    final range = await showClearSheet<DateTimeRange>(
      context: context,
      builder: (context) => const _KitchenBreakSheet(),
    );
    if (range == null || !mounted) return;
    try {
      await ApiService.startMealPlanHoliday(
        id: plan.id,
        fromDate: istYmd(range.start),
        toDate: istYmd(range.end),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Kitchen break started')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(cleanApiError(error))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final home = _home;
    return centerOnWeb(
      context,
      Scaffold(
        backgroundColor: preorderBackground,
        body: SafeArea(
          child: Column(
            children: [
              AppHeader(
                padding: const EdgeInsets.fromLTRB(4, 10, 20, 0),
                leading: IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
                ),
              ),
              Expanded(
                child: RefreshIndicator(
                  color: preorderGreen,
                  onRefresh: _load,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                    children: [
                      const Text(
                        'Meal plans',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          color: preorderText,
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (_loading)
                        const Center(child: CircularProgressIndicator())
                      else if (_error != null)
                        PreOrderEmptyState(
                          title: 'Meal plans are unavailable',
                          message: _error!,
                          action: TextButton(
                            onPressed: _load,
                            child: const Text('Retry'),
                          ),
                        )
                      else if (home != null) ...[
                        _PayTimingCard(
                          timing: home.planPayTiming,
                          onChanged: _setTiming,
                        ),
                        const SizedBox(height: 12),
                        if (home.plans.isEmpty)
                          const PreOrderEmptyState(
                            title: 'No meal plans yet',
                            message: 'Publish a plan when you are ready to cook on a rhythm.',
                          )
                        else
                          for (final plan in home.plans) ...[
                            _PlanCard(
                              plan: plan,
                              onEdit: () => _edit(plan),
                              onOpen: () => _status(plan, 'open'),
                              onPause: () => _status(plan, 'paused'),
                              onClose: () => _status(plan, 'closed'),
                              onHoliday: () => _holiday(plan),
                            ),
                            const SizedBox(height: 12),
                          ],
                      ],
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const SellerPlanBoardScreen(),
                            ),
                          );
                        },
                        child: const Text("Today's meals"),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: home?.canCreate == false ? null : _create,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: preorderGreen,
                          foregroundColor: Colors.white,
                          elevation: 0,
                        ),
                        child: const Text('New meal plan'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      maxWidth: webSellerContentMaxWidth,
    );
  }
}

class _PayTimingCard extends StatelessWidget {
  const _PayTimingCard({required this.timing, required this.onChanged});

  final String timing;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: preorderBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'When can buyers pay?',
            style: TextStyle(fontWeight: FontWeight.w800, color: preorderText),
          ),
          RadioListTile<String>(
            value: 'ADVANCE_ONLY',
            groupValue: timing,
            onChanged: (value) => onChanged(value!),
            title: const Text('Always in advance'),
            contentPadding: EdgeInsets.zero,
          ),
          RadioListTile<String>(
            value: 'ALLOW_PAY_AFTER',
            groupValue: timing,
            onChanged: (value) => onChanged(value!),
            title: const Text('Allow repeat buyers to pay after the pack'),
            contentPadding: EdgeInsets.zero,
          ),
          const Padding(
            padding: EdgeInsets.only(left: 16, bottom: 8),
            child: Text(
              'New buyers always pay first.',
              style: TextStyle(color: preorderMuted, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.plan,
    required this.onEdit,
    required this.onOpen,
    required this.onPause,
    required this.onClose,
    required this.onHoliday,
  });

  final MealPlan plan;
  final VoidCallback onEdit;
  final VoidCallback onOpen;
  final VoidCallback onPause;
  final VoidCallback onClose;
  final VoidCallback onHoliday;

  @override
  Widget build(BuildContext context) {
    final items = <PopupMenuEntry<String>>[
      if (plan.status != 'closed')
        const PopupMenuItem(value: 'edit', child: Text('Edit')),
      if (plan.status == 'draft' || plan.status == 'paused')
        const PopupMenuItem(value: 'open', child: Text('Open')),
      if (plan.status == 'open')
        const PopupMenuItem(value: 'pause', child: Text('Pause')),
      if (plan.status != 'closed')
        const PopupMenuItem(value: 'close', child: Text('Close')),
      if (plan.status == 'open')
        const PopupMenuItem(value: 'holiday', child: Text('Kitchen break')),
    ];
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: preorderBorder),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  plan.name,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    color: preorderText,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${formatMoney(plan.pricePerMeal)} per meal · ${plan.activeSubscribers} subscribers',
                  style: const TextStyle(color: preorderMuted, fontSize: 13),
                ),
                const SizedBox(height: 8),
                PreOrderStatusBadge(status: plan.status),
              ],
            ),
          ),
          if (items.isNotEmpty)
            PopupMenuButton<String>(
              onSelected: (value) {
                switch (value) {
                  case 'edit':
                    onEdit();
                  case 'open':
                    onOpen();
                  case 'pause':
                    onPause();
                  case 'close':
                    onClose();
                  case 'holiday':
                    onHoliday();
                }
              },
              itemBuilder: (_) => items,
            ),
        ],
      ),
    );
  }
}

class _KitchenBreakSheet extends StatefulWidget {
  const _KitchenBreakSheet();

  @override
  State<_KitchenBreakSheet> createState() => _KitchenBreakSheetState();
}

class _KitchenBreakSheetState extends State<_KitchenBreakSheet> {
  DateTime? _from;
  DateTime? _to;

  Future<void> _pick(bool from) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 60)),
      initialDate: from ? (_from ?? now) : (_to ?? _from ?? now),
    );
    if (picked == null) return;
    setState(() {
      if (from) {
        _from = picked;
        if (_to != null && _to!.isBefore(picked)) _to = picked;
      } else {
        _to = picked;
      }
    });
  }

  String _label(DateTime? date) {
    if (date == null) return 'Choose';
    return '${date.day}/${date.month}/${date.year}';
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Kitchen break',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: preorderText,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Meals in this range are skipped for every subscriber and added to the end of their packs. Buyers get a message.',
            style: TextStyle(color: preorderMuted, fontSize: 13),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => _pick(true),
                  child: Text('From ${_label(_from)}'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton(
                  onPressed: () => _pick(false),
                  child: Text('To ${_label(_to)}'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ElevatedButton(
                  onPressed: _from == null || _to == null
                      ? null
                      : () => Navigator.pop(
                            context,
                            DateTimeRange(start: _from!, end: _to!),
                          ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: preorderGreen,
                    foregroundColor: Colors.white,
                    elevation: 0,
                  ),
                  child: const Text('Start break'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
