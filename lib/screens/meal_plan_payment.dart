import 'package:flutter/material.dart';

import '../models/data.dart';
import '../models/meal_plan.dart';
import '../services/api_service.dart';
import 'payment_screen.dart';

Future<void> openPackBill({
  required BuildContext context,
  required MealSubscription subscription,
}) async {
  final billId = subscription.billOrderId;
  if (billId == null || billId.isEmpty) return;
  final data = await ApiService.getOrderById(billId);
  if (!context.mounted) return;
  final order = Order.fromJson(data);
  await Navigator.of(context).push(
    MaterialPageRoute(
      builder: (routeContext) => PaymentScreen(
        order: order,
        packAlreadyActive: subscription.status == 'active',
        onBackToMealPlan: () => Navigator.of(routeContext).pop(),
      ),
    ),
  );
}
