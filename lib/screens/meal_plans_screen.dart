import 'package:flutter/material.dart';

import '../models/meal_plan.dart';
import '../services/api_service.dart';
import '../web/web_breakpoints.dart';
import '../web/web_page_frame.dart';
import '../widgets/preorder_widgets.dart';
import '../widgets/screen_loading_note.dart';
import 'meal_plan_detail_screen.dart';

class MealPlansScreen extends StatefulWidget {
  const MealPlansScreen({super.key, this.initialPlans = const []});

  final List<MealPlan> initialPlans;

  @override
  State<MealPlansScreen> createState() => _MealPlansScreenState();
}

class _MealPlansScreenState extends State<MealPlansScreen> {
  late List<MealPlan> _plans;
  late bool _loading;
  bool _loaded = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _plans = widget.initialPlans;
    _loading = _plans.isEmpty;
    _load();
  }

  Future<void> _load() async {
    try {
      final raw = await ApiService.getMealPlans();
      if (!mounted) return;
      setState(() {
        _plans = raw.map(MealPlan.fromJson).toList();
        _loading = false;
        _loaded = true;
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        if (!_loaded) _error = cleanApiError(error);
      });
    }
  }

  Future<void> _open(MealPlan plan) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => MealPlanDetailScreen(planId: plan.id, initialPlan: plan),
      ),
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return centerOnWeb(
      context,
      Scaffold(
      backgroundColor: preorderBackground,
      appBar: AppBar(
        backgroundColor: preorderBackground,
        elevation: 0,
        title: const Text(
          'Meal plans',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: preorderText,
          ),
        ),
      ),
      body: _loading
          ? const ScreenLoadingNote(message: 'Loading meal plans…')
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(_error!, style: const TextStyle(color: Color(0xFFD94F4F))),
                    ),
                  if (_plans.isEmpty)
                    const PreOrderEmptyState(
                      title: 'No meal plans yet',
                      message: 'When a kitchen opens a meal plan, it will show up here.',
                    )
                  else
                    for (final plan in _plans) ...[
                      _PlanCard(plan: plan, onTap: () => _open(plan)),
                      const SizedBox(height: 12),
                    ],
                ],
              ),
            ),
      ),
      maxWidth: webSellerContentMaxWidth,
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({required this.plan, required this.onTap});

  final MealPlan plan;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final kitchen = plan.sellerKitchenName.isNotEmpty
        ? plan.sellerKitchenName
        : plan.sellerName;
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Ink(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: preorderBorder),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PreOrderCoverImage(imageUrl: plan.imageUrl, height: 120, borderRadius: 16),
              Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      plan.name,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: preorderText,
                      ),
                    ),
                    if (kitchen.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(kitchen, style: const TextStyle(fontSize: 13, color: preorderMuted)),
                    ],
                    const SizedBox(height: 6),
                    Text(
                      '${formatMoney(plan.pricePerMeal)} per meal',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: preorderGreen,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
