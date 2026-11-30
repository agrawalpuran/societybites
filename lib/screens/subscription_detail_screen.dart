import 'package:flutter/material.dart';

import '../models/meal_plan.dart';
import '../services/api_service.dart';
import '../web/web_breakpoints.dart';
import '../web/web_page_frame.dart';
import '../widgets/meal_plan_widgets.dart';
import '../widgets/preorder_widgets.dart';
import '../widgets/screen_loading_note.dart';
import '../widgets/subscription_day_grid.dart';
import 'meal_plan_payment.dart';
import 'order_conversation_screen.dart';

class SubscriptionDetailScreen extends StatefulWidget {
  const SubscriptionDetailScreen({super.key, required this.subscriptionId});

  final String subscriptionId;

  @override
  State<SubscriptionDetailScreen> createState() =>
      _SubscriptionDetailScreenState();
}

class _SubscriptionDetailScreenState extends State<SubscriptionDetailScreen> {
  MealSubscription? _pack;
  PackStatement? _statement;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final pack = MealSubscription.fromJson(
        await ApiService.getSubscription(widget.subscriptionId),
      );
      PackStatement? statement;
      try {
        statement = PackStatement.fromJson(
          await ApiService.getSubscriptionStatement(widget.subscriptionId),
        );
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _pack = pack;
        _statement = statement;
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

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<bool> _confirmLate(List<String> dates) async {
    final hours = _pack?.noticeHours ?? 24;
    final shown = dates.map(formatMealDay).join(', ');
    final answer = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Skip anyway?'),
        content: Text(
          'These meals are past the $hours-hour notice: $shown. You will still be charged for them.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep meals'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Skip anyway'),
          ),
        ],
      ),
    );
    return answer == true;
  }

  Future<void> _skipDate(String date, {bool confirmLate = false}) async {
    try {
      await ApiService.skipSubscription(
        id: widget.subscriptionId,
        body: {'dropDate': date, if (confirmLate) 'confirmLate': true},
      );
      _snack('Meal skipped');
      await _load();
    } on ApiException catch (error) {
      if (error.code == 'LATE_SKIP_NEEDS_CONFIRM' && !confirmLate) {
        final dates = error.lateDates.isEmpty ? [date] : error.lateDates;
        if (await _confirmLate(dates) && mounted) {
          await _skipDate(date, confirmLate: true);
        }
        return;
      }
      _snack(cleanApiError(error));
    } catch (error) {
      _snack(cleanApiError(error));
    }
  }

  Future<void> _pause(String from, String to, {bool confirmLate = false}) async {
    try {
      await ApiService.pauseSubscription(
        id: widget.subscriptionId,
        body: {
          'fromDate': from,
          'toDate': to,
          if (confirmLate) 'confirmLate': true,
        },
      );
      _snack('Meals paused');
      await _load();
    } on ApiException catch (error) {
      if (error.code == 'LATE_SKIP_NEEDS_CONFIRM' && !confirmLate) {
        if (await _confirmLate(error.lateDates) && mounted) {
          await _pause(from, to, confirmLate: true);
        }
        return;
      }
      _snack(cleanApiError(error));
    } catch (error) {
      _snack(cleanApiError(error));
    }
  }

  Future<void> _freeSkip(SubscriptionDrop drop) async {
    final answer = await showClearSheet<bool>(
      context: context,
      builder: (context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Skip this meal',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Text(
              '${formatMealDay(drop.dropDate)}. No charge. A meal is added at the end of your pack.',
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Skip'),
              ),
            ),
          ],
        ),
      ),
    );
    if (answer == true) await _skipDate(drop.dropDate);
  }

  Future<void> _undo(SubscriptionDrop drop) async {
    final moved = _pack?.drops
        .where((row) => row.replacementForDropId == drop.id)
        .map((row) => row.dropDate)
        .toList();
    final movedTo = moved == null || moved.isEmpty
        ? 'the end of your pack'
        : formatMealDay(moved.first);
    final answer = await showClearSheet<bool>(
      context: context,
      builder: (context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Undo skip',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Text(
              '${formatMealDay(drop.dropDate)} was moved to $movedTo. You can undo until the notice time.',
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Undo skip'),
              ),
            ),
          ],
        ),
      ),
    );
    if (answer != true) return;
    try {
      await ApiService.unskipSubscription(
        id: widget.subscriptionId,
        body: {'dropDate': drop.dropDate},
      );
      _snack('Skip undone');
      await _load();
    } catch (error) {
      _snack(cleanApiError(error));
    }
  }

  Future<void> _onDrop(SubscriptionDrop drop) async {
    if (drop.status == 'scheduled' && drop.classification == 'FREE') {
      await _freeSkip(drop);
      return;
    }
    if (drop.status == 'scheduled' && drop.classification == 'LATE') {
      await _skipDate(drop.dropDate);
      return;
    }
    if (drop.status == 'skipped' && drop.canUndo) {
      await _undo(drop);
    }
  }

  Future<void> _pauseSheet() async {
    var from = istYmd();
    var to = addYmd(from, 1);
    final answer = await showClearSheet<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheet) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Pause meals',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              const Text(
                'Skipped meals are added to the end of your pack.',
                style: TextStyle(color: preorderMuted),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('From'),
                subtitle: Text(formatMealDay(from)),
                onTap: () async {
                  final picked = await _pickDate(from);
                  if (picked != null) setSheet(() => from = picked);
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('To'),
                subtitle: Text(formatMealDay(to)),
                onTap: () async {
                  final picked = await _pickDate(to);
                  if (picked != null) setSheet(() => to = picked);
                },
              ),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Pause'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (answer == true) await _pause(from, to);
  }

  Future<String?> _pickDate(String current) async {
    final today = _dateOnly(istYmd());
    final picked = await showDatePicker(
      context: context,
      initialDate: _dateOnly(current),
      firstDate: today,
      lastDate: today.add(const Duration(days: 60)),
    );
    if (picked == null) return null;
    return '${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
  }

  Future<void> _cancel() async {
    final answer = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Cancel pack'),
        content: const Text('This stops the remaining meals in this pack.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep pack'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Cancel pack'),
          ),
        ],
      ),
    );
    if (answer != true) return;
    try {
      await ApiService.cancelSubscription(id: widget.subscriptionId);
      _snack('Pack cancelled');
      await _load();
    } catch (error) {
      _snack(cleanApiError(error));
    }
  }

  Future<void> _chat() async {
    final billId = _pack?.billOrderId;
    if (billId == null || billId.isEmpty) return;
    try {
      final data = await ApiService.getOrderById(billId);
      if (!mounted) return;
      final orderId = data['id']?.toString() ?? billId;
      final number = data['orderNumber']?.toString() ??
          data['orderId']?.toString() ??
          orderId;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => OrderConversationScreen(
            orderId: orderId,
            orderNumber: number,
            viewerIsSeller: false,
          ),
        ),
      );
    } catch (error) {
      _snack(cleanApiError(error));
    }
  }

  Future<void> _pay() async {
    final pack = _pack;
    if (pack == null) return;
    await openPackBill(context: context, subscription: pack);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final pack = _pack;
    return centerOnWeb(
      context,
      Scaffold(
      backgroundColor: preorderBackground,
      appBar: AppBar(
        backgroundColor: preorderBackground,
        elevation: 0,
        title: Text(
          pack?.planName ?? 'Meal plan',
          style: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: preorderText,
          ),
        ),
      ),
      body: _loading
          ? const ScreenLoadingNote(message: 'Loading your meal plan…')
          : pack == null
          ? Center(child: Text(_error ?? 'This meal plan is unavailable.'))
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
              children: [
                Text(
                  pack.planName,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: preorderText,
                  ),
                ),
                if (pack.sellerName.isNotEmpty)
                  Text(
                    pack.sellerName,
                    style: const TextStyle(fontSize: 14, color: preorderMuted),
                  ),
                const SizedBox(height: 6),
                _StatusChip(label: pack.statusLabel, status: pack.status),
                if (pack.nextDrop != null && pack.nextDrop!.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Next meal: ${formatMealDay(pack.nextDrop!)}, ${mealMinuteLabel(pack.deliveryMinute)}',
                    style: const TextStyle(fontSize: 14, color: preorderText),
                  ),
                ],
                if (_payAfterUnpaid(pack)) ...[
                  const SizedBox(height: 12),
                  _PayAfterBanner(
                    amount: pack.totalAmount,
                    onPay: _pay,
                  ),
                ] else if (pack.needsPayment) ...[
                  const SizedBox(height: 12),
                  _UnpaidBanner(onPay: _pay),
                ],
                const SizedBox(height: 16),
                SubscriptionDayGrid(drops: pack.drops, onDropTap: _onDrop),
                const SizedBox(height: 16),
                if (pack.canSkipTomorrow)
                  _ActionButton(
                    label: 'Skip tomorrow',
                    onPressed: () => _skipDate(addYmd(istYmd(), 1)),
                  ),
                if (pack.status == 'active')
                  _ActionButton(label: 'Pause…', onPressed: _pauseSheet),
                if ((pack.billOrderId ?? '').isNotEmpty)
                  _ActionButton(label: 'Chat with seller', onPressed: _chat),
                if (pack.status == 'active' || pack.status == 'pending_payment')
                  _ActionButton(label: 'Cancel pack', onPressed: _cancel),
                if (_statement != null) ...[
                  const SizedBox(height: 16),
                  _StatementCard(statement: _statement!),
                ],
              ],
            ),
      ),
      maxWidth: webSellerContentMaxWidth,
    );
  }
}

bool _payAfterUnpaid(MealSubscription pack) {
  return pack.status == 'active' &&
      pack.payTiming == 'PAY_AFTER' &&
      pack.needsPayment;
}

class _PayAfterBanner extends StatelessWidget {
  const _PayAfterBanner({required this.amount, required this.onPay});

  final double amount;
  final VoidCallback onPay;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF8E8),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE8DFC0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Pay after your pack',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 4),
          Text('${formatMoney(amount)} is due. You can pay any time.'),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: onPay, child: const Text('Pay any time')),
        ],
      ),
    );
  }
}

class _UnpaidBanner extends StatelessWidget {
  const _UnpaidBanner({required this.onPay});

  final VoidCallback onPay;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF8E8),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE8DFC0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Waiting for payment',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: onPay, child: const Text('Pay now')),
        ],
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SizedBox(
        width: double.infinity,
        child: OutlinedButton(onPressed: onPressed, child: Text(label)),
      ),
    );
  }
}

class _StatementCard extends StatelessWidget {
  const _StatementCard({required this.statement});

  final PackStatement statement;

  @override
  Widget build(BuildContext context) {
    final payment = switch (statement.paymentState) {
      'paid' => 'Paid',
      'marked' => 'Marked paid',
      _ => 'Due',
    };
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: preorderBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Pack statement',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          Text('Pack ${formatMoney(statement.totalAmount)}'),
          Text('Payment $payment'),
          Text('Used so far ${formatMoney(statement.consumedValue)}'),
          Text('Balance ${formatMoney(statement.balance)}'),
          if (statement.refundDue > 0) ...[
            const SizedBox(height: 8),
            Text(
              'Refund due ${formatMoney(statement.refundDue)}. Settle with your seller in chat.',
              style: const TextStyle(color: Color(0xFF9A6B00)),
            ),
          ],
          if (statement.entries.isNotEmpty) ...[
            const SizedBox(height: 10),
            const Row(
              children: [
                Expanded(child: Text('Date', style: TextStyle(fontWeight: FontWeight.w700))),
                Expanded(child: Text('What', style: TextStyle(fontWeight: FontWeight.w700))),
                Expanded(child: Text('Amt', style: TextStyle(fontWeight: FontWeight.w700))),
                Expanded(child: Text('Bal', style: TextStyle(fontWeight: FontWeight.w700))),
              ],
            ),
            for (final entry in statement.entries)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  children: [
                    Expanded(child: Text(formatMealDay(entry.date), style: const TextStyle(fontSize: 12))),
                    Expanded(child: Text(entry.note ?? entry.kind, style: const TextStyle(fontSize: 12))),
                    Expanded(child: Text(formatMoney(entry.amount), style: const TextStyle(fontSize: 12))),
                    Expanded(child: Text(formatMoney(entry.balanceAfter), style: const TextStyle(fontSize: 12))),
                  ],
                ),
              ),
          ],
        ],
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
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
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
      ),
    );
  }
}

DateTime _dateOnly(String ymd) {
  final parts = ymd.split('-').map(int.parse).toList();
  return DateTime(parts[0], parts[1], parts[2]);
}
