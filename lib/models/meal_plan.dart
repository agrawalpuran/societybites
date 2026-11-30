int _asInt(Object? value, {int fallback = 0}) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? fallback;
}

double _asDouble(Object? value, {double fallback = 0}) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '') ?? fallback;
}

String _asString(Object? value, {String fallback = ''}) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? fallback : text;
}

List<int> _asInts(Object? value) {
  if (value is! List) return const [];
  return value.map((item) => _asInt(item)).where((item) => item > 0).toList();
}

List<String> _asStrings(Object? value) {
  if (value is! List) return const [];
  return value.map((item) => item.toString()).toList();
}

Map<String, String> _asDayMenu(Object? value) {
  if (value is! Map) return const {};
  final menu = <String, String>{};
  value.forEach((key, raw) {
    final label = raw?.toString().trim() ?? '';
    if (label.isNotEmpty) menu[key.toString()] = label;
  });
  return menu;
}

/// Seller or buyer meal plan. Unknown statuses stay as the server sent them.
class MealPlan {
  const MealPlan({
    required this.id,
    required this.status,
    required this.name,
    required this.pricePerMeal,
    required this.cookDays,
    required this.deliveryMinute,
    required this.noticeHours,
    required this.durationsDays,
    required this.cadences,
    required this.fulfilmentMethod,
    required this.dayMenu,
    this.description,
    this.imageUrl,
    this.foodType,
    this.maxSubscribers,
    this.sellerId = '',
    this.sellerName = '',
    this.sellerKitchenName = '',
    this.seatsLeft,
    this.payAfterAllowedForSeller = false,
    this.activeSubscribers = 0,
    this.pendingSubscribers = 0,
  });

  final String id;
  final String status;
  final String name;
  final String? description;
  final String? imageUrl;
  final String? foodType;
  final double pricePerMeal;
  final List<int> cookDays;
  final int deliveryMinute;
  final int noticeHours;
  final List<int> durationsDays;
  final List<String> cadences;
  final String fulfilmentMethod;
  final int? maxSubscribers;
  final Map<String, String> dayMenu;
  final String sellerId;
  final String sellerName;
  final String sellerKitchenName;
  final int? seatsLeft;
  final bool payAfterAllowedForSeller;
  final int activeSubscribers;
  final int pendingSubscribers;

  factory MealPlan.fromJson(Map<String, dynamic> json) {
    return MealPlan(
      id: _asString(json['id']),
      status: _asString(json['status'], fallback: 'draft'),
      name: _asString(json['name'], fallback: 'Meal plan'),
      description: json['description']?.toString(),
      imageUrl: json['imageUrl']?.toString(),
      foodType: json['foodType']?.toString(),
      pricePerMeal: _asDouble(json['pricePerMeal']),
      cookDays: _asInts(json['cookDays']),
      deliveryMinute: _asInt(json['deliveryMinute']),
      noticeHours: _asInt(json['noticeHours'], fallback: 24),
      durationsDays: _asInts(json['durationsDays']),
      cadences: _asStrings(json['cadences']),
      fulfilmentMethod: _asString(json['fulfilmentMethod'], fallback: 'pickup'),
      maxSubscribers: json['maxSubscribers'] == null
          ? null
          : _asInt(json['maxSubscribers']),
      dayMenu: _asDayMenu(json['dayMenu']),
      sellerId: _asString(json['sellerId']),
      sellerName: _asString(json['sellerName']),
      sellerKitchenName: _asString(json['sellerKitchenName']),
      seatsLeft: json['seatsLeft'] == null ? null : _asInt(json['seatsLeft']),
      payAfterAllowedForSeller: json['payAfterAllowedForSeller'] == true,
      activeSubscribers: _asInt(json['activeSubscribers']),
      pendingSubscribers: _asInt(json['pendingSubscribers']),
    );
  }
}

class SellerMealPlansHome {
  const SellerMealPlansHome({
    required this.canCreate,
    required this.planPayTiming,
    required this.plans,
    this.canCreateReason,
  });

  final bool canCreate;
  final String? canCreateReason;
  final String planPayTiming;
  final List<MealPlan> plans;

  factory SellerMealPlansHome.fromJson(Map<String, dynamic> json) {
    final raw = json['plans'];
    final plans = raw is List
        ? raw
            .whereType<Map>()
            .map((row) => MealPlan.fromJson(Map<String, dynamic>.from(row)))
            .toList()
        : <MealPlan>[];
    final timing = _asString(json['planPayTiming'], fallback: 'ADVANCE_ONLY');
    return SellerMealPlansHome(
      canCreate: json['canCreate'] == true,
      canCreateReason: json['canCreateReason']?.toString(),
      planPayTiming: timing == 'ALLOW_PAY_AFTER' ? timing : 'ADVANCE_ONLY',
      plans: plans,
    );
  }
}

class SubscriptionDrop {
  const SubscriptionDrop({
    required this.id,
    required this.dropDate,
    required this.status,
    this.classification = 'NONE',
    this.menuLabel,
    this.replacementForDropId,
    this.canUndo = false,
  });

  final String id;
  final String dropDate;
  final String status;
  final String classification;
  final String? menuLabel;
  final String? replacementForDropId;
  final bool canUndo;

  factory SubscriptionDrop.fromJson(Map<String, dynamic> json) {
    return SubscriptionDrop(
      id: _asString(json['id']),
      dropDate: _asString(json['dropDate']),
      status: _asString(json['status'], fallback: 'scheduled'),
      classification: _asString(json['classification'], fallback: 'NONE'),
      menuLabel: json['menuLabel']?.toString(),
      replacementForDropId: json['replacementForDropId']?.toString(),
      canUndo: json['canUndo'] == true,
    );
  }
}

class MealSubscription {
  const MealSubscription({
    required this.id,
    required this.status,
    required this.mealsTotal,
    required this.drops,
    this.planName = 'Meal plan',
    this.sellerName = '',
    this.billOrderId,
    this.paymentStatus,
    this.totalAmount = 0,
    this.nextDrop,
    this.deliveryMinute = 0,
    this.noticeHours = 24,
    this.planId = '',
    this.payTiming = 'ADVANCE',
    this.deliveredCount = 0,
    this.canSkipTomorrow = false,
  });

  final String id;
  final String status;
  final String planName;
  final String sellerName;
  final int mealsTotal;
  final String? billOrderId;
  final String? paymentStatus;
  final double totalAmount;
  final String? nextDrop;
  final int deliveryMinute;
  final int noticeHours;
  final String planId;
  final String payTiming;
  final int deliveredCount;
  final bool canSkipTomorrow;
  final List<SubscriptionDrop> drops;

  String get statusLabel {
    return switch (status) {
      'pending_payment' => 'Waiting for payment',
      'active' => 'Active',
      'ended' => 'Ended',
      'cancelled' => 'Cancelled',
      _ => status,
    };
  }

  bool get needsPayment {
    if (status == 'cancelled') return false;
    if (paymentStatus == null) return status == 'pending_payment';
    return paymentStatus != 'seller_confirmed' && paymentStatus != 'refunded';
  }

  factory MealSubscription.fromJson(Map<String, dynamic> json) {
    final plan = json['plan'];
    final bill = json['bill'];
    final counts = json['counts'];
    final rawDrops = json['drops'];
    final drops = rawDrops is List
        ? rawDrops
            .whereType<Map>()
            .map(
              (row) => SubscriptionDrop.fromJson(Map<String, dynamic>.from(row)),
            )
            .toList()
        : const <SubscriptionDrop>[];
    return MealSubscription(
      id: _asString(json['id']),
      status: _asString(json['status']),
      planName: plan is Map
          ? _asString(plan['name'], fallback: 'Meal plan')
          : 'Meal plan',
      sellerName: _asString(json['sellerName']),
      mealsTotal: _asInt(json['mealsTotal']),
      billOrderId: bill is Map
          ? bill['id']?.toString()
          : json['billOrderId']?.toString(),
      paymentStatus: bill is Map ? bill['paymentStatus']?.toString() : null,
      totalAmount: bill is Map
          ? _asDouble(bill['total'])
          : _asDouble(json['totalAmount']),
      nextDrop: json['nextDrop']?.toString(),
      deliveryMinute: _asInt(json['deliveryMinute']),
      noticeHours: _asInt(json['noticeHours'], fallback: 24),
      planId: plan is Map
          ? _asString(plan['id'], fallback: _asString(json['planId']))
          : _asString(json['planId']),
      payTiming: _asString(json['payTiming'], fallback: 'ADVANCE'),
      deliveredCount: counts is Map
          ? _asInt(counts['delivered'])
          : drops.where((drop) => drop.status == 'delivered').length,
      canSkipTomorrow: json['canSkipTomorrow'] == true,
      drops: drops,
    );
  }
}

class StatementEntry {
  const StatementEntry({
    required this.date,
    required this.kind,
    required this.amount,
    required this.balanceAfter,
    this.note,
  });

  final String date;
  final String kind;
  final double amount;
  final double balanceAfter;
  final String? note;

  factory StatementEntry.fromJson(Map<String, dynamic> json) {
    return StatementEntry(
      date: _asString(json['date']),
      kind: _asString(json['kind']),
      amount: _asDouble(json['amount']),
      balanceAfter: _asDouble(json['balanceAfter']),
      note: json['note']?.toString(),
    );
  }
}

class PackStatement {
  const PackStatement({
    required this.totalAmount,
    required this.consumedValue,
    required this.balance,
    required this.refundDue,
    required this.paymentState,
    required this.entries,
  });

  final double totalAmount;
  final double consumedValue;
  final double balance;
  final double refundDue;
  final String paymentState;
  final List<StatementEntry> entries;

  factory PackStatement.fromJson(Map<String, dynamic> json) {
    final payment = json['payment'];
    final raw = json['entries'];
    return PackStatement(
      totalAmount: _asDouble(json['totalAmount']),
      consumedValue: _asDouble(json['consumedValue']),
      balance: _asDouble(json['balance']),
      refundDue: _asDouble(json['refundDue']),
      paymentState: payment is Map
          ? _asString(payment['state'], fallback: 'due')
          : 'due',
      entries: raw is List
          ? raw
              .whereType<Map>()
              .map(
                (row) => StatementEntry.fromJson(Map<String, dynamic>.from(row)),
              )
              .toList()
          : const [],
    );
  }
}

class BoardDrop {
  const BoardDrop({
    required this.dropId,
    required this.subscriptionId,
    required this.status,
    this.buyerName,
    this.flat,
    this.tower,
    this.label,
  });

  final String dropId;
  final String subscriptionId;
  final String status;
  final String? buyerName;
  final String? flat;
  final String? tower;
  final String? label;

  factory BoardDrop.fromJson(Map<String, dynamic> json) {
    return BoardDrop(
      dropId: _asString(json['dropId']),
      subscriptionId: _asString(json['subscriptionId']),
      status: _asString(json['status']),
      buyerName: json['buyerName']?.toString(),
      flat: json['flat']?.toString(),
      tower: json['tower']?.toString(),
      label: json['label']?.toString(),
    );
  }
}

class BoardPlan {
  const BoardPlan({
    required this.planId,
    required this.name,
    required this.toCook,
    required this.drops,
  });

  final String planId;
  final String name;
  final int toCook;
  final List<BoardDrop> drops;

  factory BoardPlan.fromJson(Map<String, dynamic> json) {
    final totals = json['totals'];
    final raw = json['drops'];
    return BoardPlan(
      planId: _asString(json['planId']),
      name: _asString(json['name'], fallback: 'Meal plan'),
      toCook: totals is Map ? _asInt(totals['toCook']) : 0,
      drops: raw is List
          ? raw
              .whereType<Map>()
              .map((row) => BoardDrop.fromJson(Map<String, dynamic>.from(row)))
              .toList()
          : const [],
    );
  }
}

class BoardPayment {
  const BoardPayment({
    required this.subscriptionId,
    required this.orderId,
    required this.amount,
    this.buyerName,
  });

  final String subscriptionId;
  final String orderId;
  final double amount;
  final String? buyerName;

  factory BoardPayment.fromJson(Map<String, dynamic> json) {
    return BoardPayment(
      subscriptionId: _asString(json['subscriptionId']),
      orderId: _asString(json['orderId']),
      amount: _asDouble(json['amount']),
      buyerName: json['buyerName']?.toString(),
    );
  }
}

class SellerBoard {
  const SellerBoard({
    required this.date,
    required this.plans,
    required this.tomorrowCount,
    required this.payments,
    this.finalAt,
  });

  final String date;
  final List<BoardPlan> plans;
  final int tomorrowCount;
  final DateTime? finalAt;
  final List<BoardPayment> payments;

  factory SellerBoard.fromJson(Map<String, dynamic> json) {
    final tomorrow = json['tomorrow'];
    final rawPlans = json['plans'];
    final rawPay = json['paymentsToConfirm'];
    DateTime? finalAt;
    if (tomorrow is Map && tomorrow['finalAt'] != null) {
      finalAt = DateTime.tryParse(tomorrow['finalAt'].toString());
    }
    return SellerBoard(
      date: _asString(json['date']),
      plans: rawPlans is List
          ? rawPlans
              .whereType<Map>()
              .map((row) => BoardPlan.fromJson(Map<String, dynamic>.from(row)))
              .toList()
          : const [],
      tomorrowCount: tomorrow is Map ? _asInt(tomorrow['toCook']) : 0,
      finalAt: finalAt,
      payments: rawPay is List
          ? rawPay
              .whereType<Map>()
              .map(
                (row) => BoardPayment.fromJson(Map<String, dynamic>.from(row)),
              )
              .toList()
          : const [],
    );
  }
}
