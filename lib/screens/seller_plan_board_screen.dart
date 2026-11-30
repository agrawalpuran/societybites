import 'package:flutter/material.dart';

import '../models/meal_plan.dart';
import '../services/api_service.dart';
import '../web/web_breakpoints.dart';
import '../web/web_page_frame.dart';
import '../widgets/app_header.dart';
import '../widgets/meal_plan_widgets.dart';
import '../widgets/preorder_widgets.dart';
import 'order_conversation_screen.dart';

class SellerPlanBoardScreen extends StatefulWidget {
  const SellerPlanBoardScreen({super.key, this.fetchBoard});

  final Future<SellerBoard> Function(String date)? fetchBoard;

  @override
  State<SellerPlanBoardScreen> createState() => _SellerPlanBoardScreenState();
}

class _SellerPlanBoardScreenState extends State<SellerPlanBoardScreen> {
  late String _date;
  SellerBoard? _board;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _date = istYmd();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = _board == null;
      _error = null;
    });
    try {
      final board = widget.fetchBoard != null
          ? await widget.fetchBoard!(_date)
          : SellerBoard.fromJson(
              await ApiService.getSellerSubscriptionBoard(date: _date),
            );
      if (!mounted) return;
      setState(() {
        _board = board;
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

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      firstDate: now.subtract(const Duration(days: 14)),
      lastDate: now.add(const Duration(days: 30)),
      initialDate: now,
    );
    if (picked == null) return;
    setState(() => _date = istYmd(picked));
    await _load();
  }

  Future<void> _act(Future<void> Function() call) async {
    try {
      await call();
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(cleanApiError(error))),
      );
    }
  }

  Future<void> _message(BoardPayment payment) async {
    try {
      final order = await ApiService.getOrderById(payment.orderId);
      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => OrderConversationScreen(
            orderId: payment.orderId,
            orderNumber: order['orderNumber']?.toString() ?? payment.orderId,
            viewerIsSeller: true,
          ),
        ),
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
    final board = _board;
    final today = istYmd();
    final finalAt = board?.finalAt?.toLocal();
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
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                    children: [
                      const Text(
                        "Today's meals",
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          color: preorderText,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        children: [
                          ChoiceChip(
                            label: const Text('Today'),
                            selected: _date == today,
                            onSelected: (_) {
                              setState(() => _date = today);
                              _load();
                            },
                          ),
                          ChoiceChip(
                            label: const Text('Tomorrow'),
                            selected: _date == addYmd(today, 1),
                            onSelected: (_) {
                              setState(() => _date = addYmd(today, 1));
                              _load();
                            },
                          ),
                          ActionChip(
                            label: Text(_date == today || _date == addYmd(today, 1)
                                ? 'Pick a date'
                                : _date),
                            onPressed: _pickDate,
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (_loading)
                        const Center(child: CircularProgressIndicator())
                      else if (_error != null)
                        PreOrderEmptyState(
                          title: 'Board unavailable',
                          message: _error!,
                          action: TextButton(
                            onPressed: _load,
                            child: const Text('Retry'),
                          ),
                        )
                      else if (board != null) ...[
                        if (_date == today)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: OutlinedButton(
                              onPressed: () => _act(
                                () => ApiService.deliverTodaySubscriptions(),
                              ),
                              child: const Text('Mark all today delivered'),
                            ),
                          ),
                        const SizedBox(height: 12),
                        for (final plan in board.plans) _BoardPlanSection(
                          plan: plan,
                          onDone: (drop) => _act(
                            () => ApiService.markSubscriptionDropDelivered(
                              subscriptionId: drop.subscriptionId,
                              dropId: drop.dropId,
                            ),
                          ),
                          onMissed: (drop) => _act(
                            () => ApiService.markSubscriptionDropMissed(
                              subscriptionId: drop.subscriptionId,
                              dropId: drop.dropId,
                            ),
                          ),
                        ),
                        if (board.plans.isEmpty)
                          const PreOrderEmptyState(
                            title: 'Nothing to cook',
                            message: 'No meals are booked for this date.',
                          ),
                        const SizedBox(height: 12),
                        _InfoCard(
                          title: 'Tomorrow: ${board.tomorrowCount} meals',
                          body: finalAt == null
                              ? 'No meals booked for the next day yet.'
                              : 'Final after ${formatTime(finalAt)} today',
                        ),
                        const SizedBox(height: 12),
                        _InfoCard(
                          title: 'Payments to confirm',
                          body: board.payments.isEmpty
                              ? 'No pack payments are waiting.'
                              : null,
                          child: Column(
                            children: [
                              for (final payment in board.payments)
                                ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(payment.buyerName ?? 'Neighbor'),
                                  subtitle: Text(formatMoney(payment.amount)),
                                  trailing: Wrap(
                                    spacing: 4,
                                    children: [
                                      TextButton(
                                        onPressed: () => _act(
                                          () => ApiService.confirmPayment(
                                            orderId: payment.orderId,
                                          ),
                                        ),
                                        child: const Text('Confirm payment'),
                                      ),
                                      TextButton(
                                        onPressed: () => _message(payment),
                                        child: const Text('Message'),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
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

class _BoardPlanSection extends StatelessWidget {
  const _BoardPlanSection({
    required this.plan,
    required this.onDone,
    required this.onMissed,
  });

  final BoardPlan plan;
  final ValueChanged<BoardDrop> onDone;
  final ValueChanged<BoardDrop> onMissed;

  @override
  Widget build(BuildContext context) {
    final scheduled = plan.drops.where((drop) => drop.status == 'scheduled');
    final delivered = plan.drops.where((drop) => drop.status == 'delivered');
    final other = plan.drops.where(
      (drop) => drop.status != 'scheduled' && drop.status != 'delivered',
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MealPlanSectionHeader(title: '${plan.name} - To cook: ${plan.toCook}'),
          const SizedBox(height: 8),
          for (final drop in scheduled) _DropRow(
            drop: drop,
            onDone: () => onDone(drop),
            onMissed: () => onMissed(drop),
          ),
          for (final drop in delivered)
            _DropRow(drop: drop, chip: 'Delivered'),
          for (final drop in other) _DropRow(drop: drop, chip: drop.status),
        ],
      ),
    );
  }
}

class _DropRow extends StatelessWidget {
  const _DropRow({
    required this.drop,
    this.onDone,
    this.onMissed,
    this.chip,
  });

  final BoardDrop drop;
  final VoidCallback? onDone;
  final VoidCallback? onMissed;
  final String? chip;

  @override
  Widget build(BuildContext context) {
    final place = [
      if (drop.tower != null && drop.tower!.isNotEmpty) drop.tower,
      if (drop.flat != null && drop.flat!.isNotEmpty) drop.flat,
    ].join(' ');
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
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
                  drop.buyerName ?? 'Neighbor',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                if (place.isNotEmpty)
                  Text(place, style: const TextStyle(color: preorderMuted)),
                if (drop.label != null && drop.label!.isNotEmpty)
                  Text(drop.label!, style: const TextStyle(color: preorderMuted)),
              ],
            ),
          ),
          if (chip != null) PreOrderStatusBadge(status: chip!),
          if (onDone != null)
            TextButton(onPressed: onDone, child: const Text('Done')),
          if (onMissed != null)
            PopupMenuButton<String>(
              onSelected: (_) => onMissed!(),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'missed', child: Text('Not delivered')),
              ],
            ),
        ],
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({required this.title, this.body, this.child});

  final String title;
  final String? body;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: preorderBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontWeight: FontWeight.w800,
              color: preorderText,
            ),
          ),
          if (body != null) ...[
            const SizedBox(height: 4),
            Text(body!, style: const TextStyle(color: preorderMuted)),
          ],
          ?child,
        ],
      ),
    );
  }
}
