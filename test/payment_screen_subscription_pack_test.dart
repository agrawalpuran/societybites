import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:societybites/models/data.dart';
import 'package:societybites/screens/payment_screen.dart';

Order _packOrder({String paymentStatus = 'pending', bool withUpi = true}) {
  return Order(
    id: 'bill-1',
    orderId: 'SE-PACK-1',
    items: [
      OrderLineItem(
        quantity: 6,
        unitPrice: 100,
        food: FoodItem(
          id: 'plan-1',
          name: 'Fake Thali',
          sellerId: 's1',
          sellerName: 'Chef',
          block: 'A',
          price: 100,
          rating: 4,
          pickupTime: '1:00 PM',
          description: '',
          icon: Icons.restaurant,
          bgColor: const Color(0xFFF0F2F1),
          sellerUpiId: withUpi ? 'seller@upi' : null,
        ),
      ),
    ],
    date: 'Today',
    status: 'accepted',
    statusStep: 1,
    orderTotal: 600,
    subtotal: 600,
    communityFee: 0,
    type: 'subscription_pack',
    paymentMethod: 'upi',
    paymentStatus: paymentStatus,
  );
}

Map<String, dynamic> _packJson({
  String paymentStatus = 'pending',
  bool withUpi = true,
}) {
  return {
    'id': 'bill-1',
    'orderId': 'SE-PACK-1',
    'orderNumber': 'SE-PACK-1',
    'type': 'subscription_pack',
    'items': [
      {
        'quantity': 6,
        'unitPrice': 100,
        'listing': {
          'id': 'plan-1',
          'name': 'Fake Thali',
          'sellerId': 's1',
          'sellerName': 'Chef',
          'price': 100,
          if (withUpi) 'sellerUpiId': 'seller@upi',
        },
      },
    ],
    'status': 'accepted',
    'statusStep': 1,
    'total': 600,
    'subtotal': 600,
    'communityFee': 0,
    'paymentMethod': 'upi',
    'paymentStatus': paymentStatus,
  };
}

Order _regularOrder() {
  return Order(
    id: 'order-1',
    orderId: 'SE-1001',
    items: [
      OrderLineItem(
        quantity: 1,
        unitPrice: 90,
        food: FoodItem(
          id: 'f1',
          name: 'Samosa',
          sellerId: 's1',
          sellerName: 'Chef',
          block: 'A',
          price: 90,
          rating: 4,
          pickupTime: '10m',
          description: '',
          icon: Icons.restaurant,
          bgColor: const Color(0xFFF0F2F1),
        ),
      ),
    ],
    date: 'Today',
    status: 'accepted',
    statusStep: 1,
    orderTotal: 100,
    subtotal: 90,
    communityFee: 10,
    paymentMethod: 'upi',
    paymentStatus: 'pending',
  );
}

Future<void> _pump(
  WidgetTester tester,
  PaymentScreen screen,
) async {
  tester.view.physicalSize = const Size(800, 2200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(home: screen));
  await tester.pump();
  await tester.pump();
}

void _expectNoPickupOrOrders(WidgetTester tester) {
  final text = tester
      .widgetList<Text>(find.byType(Text))
      .map((widget) => widget.data ?? '')
      .join('\n');
  expect(text.toLowerCase().contains('pickup'), isFalse);
  expect(text.contains('Orders'), isFalse);
}

void main() {
  testWidgets('pack bill UPI path uses meal plan copy', (tester) async {
    var marked = false;
    await _pump(
      tester,
      PaymentScreen(
        order: _packOrder(),
        fetchOrder: (_) async => _packJson(
          paymentStatus: marked ? 'buyer_marked_paid' : 'pending',
        ),
        fetchPaymentInfo: (_) async => {
          'sellerUpiId': 'seller@upi',
          'sellerUpiDisplayName': 'Chef',
        },
        markPaid: (_) async {
          marked = true;
          return _packJson(paymentStatus: 'buyer_marked_paid');
        },
        pollInterval: const Duration(hours: 1),
        awaitingSellerPause: const Duration(hours: 1),
      ),
    );

    expect(find.text('Pay for meal plan'), findsOneWidget);
    expect(find.text('Meal plan'), findsOneWidget);
    expect(find.text('Fake Thali'), findsOneWidget);
    expect(find.text('Meals'), findsOneWidget);
    expect(find.text('6 × ₹100'), findsOneWidget);
    _expectNoPickupOrOrders(tester);

    await tester.ensureVisible(find.text("I've Paid via UPI"));
    await tester.tap(find.text("I've Paid via UPI"));
    await tester.pump();
    await tester.pump();

    expect(
      find.text(
        'The seller will confirm this payment. Your meal plan starts once they confirm.',
      ),
      findsOneWidget,
    );
    _expectNoPickupOrOrders(tester);
  });

  testWidgets('pack bill without UPI does not mention pickup or Orders', (
    tester,
  ) async {
    await _pump(
      tester,
      PaymentScreen(
        order: _packOrder(withUpi: false),
        fetchOrder: (_) async => _packJson(withUpi: false),
        fetchPaymentInfo: (_) async => {'sellerUpiDisplayName': 'Chef'},
        pollInterval: const Duration(hours: 1),
      ),
    );

    expect(find.text('UPI not available yet'), findsOneWidget);
    expect(find.text("I've paid the seller"), findsOneWidget);
    expect(find.textContaining('Message the seller'), findsOneWidget);
    _expectNoPickupOrOrders(tester);
  });

  testWidgets('an already active pack omits the start sentence', (tester) async {
    await _pump(
      tester,
      PaymentScreen(
        order: _packOrder(paymentStatus: 'buyer_marked_paid'),
        fetchOrder: (_) async =>
            _packJson(paymentStatus: 'buyer_marked_paid'),
        fetchPaymentInfo: (_) async => {
          'sellerUpiId': 'seller@upi',
          'sellerUpiDisplayName': 'Chef',
        },
        packAlreadyActive: true,
        pollInterval: const Duration(hours: 1),
      ),
    );

    expect(find.text('The seller will confirm this payment.'), findsOneWidget);
    expect(
      find.textContaining('Your meal plan starts once they confirm.'),
      findsNothing,
    );
  });

  testWidgets('a regular order keeps the pickup payment copy', (tester) async {
    var marked = false;
    Map<String, dynamic> json(String paymentStatus) {
      return {
        'id': 'order-1',
        'orderId': 'SE-1001',
        'orderNumber': 'SE-1001',
        'type': 'regular',
        'items': [
          {
            'quantity': 1,
            'unitPrice': 90,
            'listing': {
              'id': 'f1',
              'name': 'Samosa',
              'sellerId': 's1',
              'price': 90,
            },
          },
        ],
        'status': 'accepted',
        'statusStep': 1,
        'total': 100,
        'subtotal': 90,
        'communityFee': 10,
        'paymentMethod': 'upi',
        'paymentStatus': paymentStatus,
      };
    }

    await _pump(
      tester,
      PaymentScreen(
        order: _regularOrder(),
        fetchOrder: (_) async => json(marked ? 'buyer_marked_paid' : 'pending'),
        fetchPaymentInfo: (_) async => {'sellerUpiDisplayName': 'Chef'},
        markPaid: (_) async {
          marked = true;
          return json('buyer_marked_paid');
        },
        pollInterval: const Duration(hours: 1),
        awaitingSellerPause: const Duration(hours: 1),
      ),
    );

    expect(find.text('Payment'), findsOneWidget);
    expect(find.text("I've paid / will pay at pickup"), findsOneWidget);

    await tester.ensureVisible(find.text("I've paid / will pay at pickup"));
    await tester.tap(find.text("I've paid / will pay at pickup"));
    await tester.pump();
    await tester.pump();

    expect(find.textContaining('Taking you back to Orders.'), findsOneWidget);
  });
}
