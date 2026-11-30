import 'package:flutter/material.dart';

import '../models/meal_plan.dart';
import '../services/api_service.dart';
import '../web/web_breakpoints.dart';
import '../web/web_page_frame.dart';
import '../widgets/meal_plan_widgets.dart';
import '../widgets/preorder_widgets.dart';
import '../widgets/screen_loading_note.dart';
import 'meal_plan_detail_screen.dart';
import 'meal_plan_payment.dart';
import 'subscription_detail_screen.dart';

class MySubscriptionsScreen extends StatefulWidget {
  const MySubscriptionsScreen({super.key});

  @override
  State<MySubscriptionsScreen> createState() => _MySubscriptionsScreenState();
}

class _MySubscriptionsScreenState extends State<MySubscriptionsScreen> {
  List<MealSubscription> _packs = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final raw = await ApiService.getMySubscriptions();
      if (!mounted) return;
      setState(() {
        _packs = raw.map(MealSubscription.fromJson).toList();
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = cleanApiError(error);
      });
    }
  }

  Future<void> _open(MealSubscription pack) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SubscriptionDetailScreen(subscriptionId: pack.id),
      ),
    );
    await _load();
  }

  Future<void> _pay(MealSubscription pack) async {
    await openPackBill(context: context, subscription: pack);
    if (!mounted) return;
    await _open(pack);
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
          'My meal plans',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: preorderText,
          ),
        ),
      ),
      body: _loading
          ? const ScreenLoadingNote(message: 'Loading your meal plans…')
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  if (_error != null)
                    Text(_error!, style: const TextStyle(color: Color(0xFFD94F4F))),
                  if (_packs.isEmpty)
                    const PreOrderEmptyState(
                      title: 'No meal plans yet',
                      message: 'A pack you subscribe to will show up here.',
                    )
                  else
                    for (final pack in _packs) ...[
                      _PackCard(
                        pack: pack,
                        onOpen: () => _open(pack),
                        onPay: () => _pay(pack),
                        onBuyAgain: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) =>
                                  MealPlanDetailScreen(planId: pack.planId),
                            ),
                          );
                        },
                      ),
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

class _PackCard extends StatelessWidget {
  const _PackCard({
    required this.pack,
    required this.onOpen,
    required this.onPay,
    required this.onBuyAgain,
  });

  final MealSubscription pack;
  final VoidCallback onOpen;
  final VoidCallback onPay;
  final VoidCallback onBuyAgain;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onOpen,
        borderRadius: BorderRadius.circular(16),
        child: Ink(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: preorderBorder),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      pack.planName,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: preorderText,
                      ),
                    ),
                  ),
                  _StatusChip(label: pack.statusLabel, status: pack.status),
                ],
              ),
              if (pack.sellerName.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  pack.sellerName,
                  style: const TextStyle(fontSize: 13, color: preorderMuted),
                ),
              ],
              const SizedBox(height: 6),
              Text(
                '${pack.deliveredCount} of ${pack.mealsTotal} meals',
                style: const TextStyle(fontSize: 13, color: preorderText),
              ),
              if (pack.nextDrop != null && pack.nextDrop!.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  'Next meal: ${formatMealDay(pack.nextDrop!)}, ${mealMinuteLabel(pack.deliveryMinute)}',
                  style: const TextStyle(fontSize: 13, color: preorderMuted),
                ),
              ],
              if (pack.needsPayment || pack.status == 'ended') ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: [
                    if (pack.needsPayment)
                      OutlinedButton(onPressed: onPay, child: const Text('Pay now')),
                    if (pack.status == 'ended')
                      OutlinedButton(
                        onPressed: onBuyAgain,
                        child: const Text('Buy again'),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.label, required this.status});

  final String label;
  final String status;

  @override
  Widget build(BuildContext context) {
    final (background, foreground) = switch (status) {
      'active' => (const Color(0xFFE8F5EE), preorderGreen),
      'pending_payment' => (const Color(0xFFFFF8E8), const Color(0xFF9A6B00)),
      'cancelled' => (const Color(0xFFFFF0F0), const Color(0xFFD94F4F)),
      _ => (const Color(0xFFF4F6F5), preorderMuted),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: foreground,
        ),
      ),
    );
  }
}
