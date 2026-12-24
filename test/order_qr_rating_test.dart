import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'package:sudhamrtam_customer_app/features/orders/order_qr_and_rating.dart';
import 'package:sudhamrtam_customer_app/models/customer_order.dart';
import 'package:sudhamrtam_customer_app/models/order_item.dart';
import 'package:sudhamrtam_customer_app/services/feedback_api_client.dart';
import 'package:sudhamrtam_customer_app/services/order_api_client.dart';

const _orderId = '0123456789abcdef0123456789abcdef';

/// The order's QR, where it was placed from and "How was this order?"
/// (owner decisions 2026-12-24).
void main() {
  late List<Map<String, dynamic>> saved;
  late List<Map<String, dynamic>> sent;
  String? refuse;
  String? token;

  FeedbackApiClient api() => FeedbackApiClient(
    baseUrl: 'https://api.test',
    token: () => token,
    httpClient: MockClient((request) async {
      if (request.method == 'GET') {
        return http.Response(jsonEncode({'feedback': saved}), 200);
      }
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      sent.add(body);
      if (refuse != null) {
        return http.Response(
          jsonEncode({'error': refuse, 'message': 'No.'}),
          409,
        );
      }
      final row = {
        'id': request.url.pathSegments.last,
        ...body,
        'created_at': '2026-12-24T05:00:00.000Z',
        'handled_at': null,
        'handled_note': null,
      };
      saved.add(row);
      return http.Response(jsonEncode({'feedback': row}), 200);
    }),
  );

  setUp(() {
    saved = [];
    sent = [];
    refuse = null;
    token = 'tok';
  });

  Future<void> show(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('rate a delivered order: stars, a note, sent once', (
    tester,
  ) async {
    await show(tester, RateOrderCard(orderId: _orderId, api: api()));
    expect(find.text('How was this order?'), findsOneWidget);
    expect(find.byKey(const Key('rate-send')), findsNothing);
    await tester.tap(find.byKey(const Key('rate-star-4')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('rate-note')), 'Fresh curd');
    await tester.tap(find.byKey(const Key('rate-send')));
    await tester.pumpAndSettle();
    expect(sent.single, {
      'rating': 4,
      'topic': 'products',
      'message': 'Fresh curd',
      'order_id': _orderId,
    });
    expect(find.byKey(const Key('rate-order-done')), findsOneWidget);
  });

  testWidgets('already rated: says thank you, no stars to pick', (
    tester,
  ) async {
    saved.add({
      'id': 'f1f1f1f1f1',
      'rating': 5,
      'topic': 'products',
      'message': '',
      'created_at': '2026-12-24T05:00:00.000Z',
      'handled_at': null,
      'handled_note': null,
      'order_id': _orderId,
    });
    await show(tester, RateOrderCard(orderId: _orderId, api: api()));
    expect(find.byKey(const Key('rate-order-done')), findsOneWidget);
    expect(find.byKey(const Key('rate-star-1')), findsNothing);
  });

  testWidgets('the server says rated already (another phone): thank you', (
    tester,
  ) async {
    refuse = 'ALREADY_RATED';
    await show(tester, RateOrderCard(orderId: _orderId, api: api()));
    await tester.tap(find.byKey(const Key('rate-star-3')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('rate-send')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('rate-order-done')), findsOneWidget);
  });

  testWidgets('signed out: no card', (tester) async {
    token = null;
    await show(tester, RateOrderCard(orderId: _orderId, api: api()));
    expect(find.byKey(const Key('rate-order')), findsNothing);
  });

  testWidgets('the QR holds only the order number', (tester) async {
    await show(
      tester,
      const OrderQrButton(orderId: _orderId, orderRef: 'SUD0000012'),
    );
    await tester.tap(find.byKey(const Key('order-qr')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('order-qr-dialog')), findsOneWidget);
    expect(
      tester.widget<QrImageView>(find.byKey(const Key('order-qr-image'))),
      isA<QrImageView>(),
    );
    expect(find.text('Order SUD0000012'), findsOneWidget);
  });

  testWidgets('no number yet: no QR button', (tester) async {
    await show(tester, const OrderQrButton(orderId: _orderId));
    expect(find.byKey(const Key('order-qr')), findsNothing);
  });

  test('placing an order says which app placed it', () async {
    final headers = <String?>[];
    final client = OrderApiClient(
      baseUrl: 'http://api.test',
      token: () => 'tok',
      httpClient: MockClient((request) async {
        headers.add(request.headers['x-sudhamrtam-client']);
        return http.Response(
          jsonEncode({
            'order': {'id': _orderId, 'order_ref': 'SUD0000001'},
          }),
          201,
        );
      }),
    );
    await client.placeOrder(
      CustomerOrder(
        id: _orderId,
        createdAt: DateTime.utc(2026, 12, 24, 10),
        items: const [
          OrderItem(
            productId: 'curd',
            productName: 'Curd',
            unit: '1 kg',
            quantity: 2,
            unitPrice: 120,
          ),
        ],
        fulfillmentMethod: FulfillmentMethod.delivery,
        paymentMethod: OrderPaymentMethod.cashOnDelivery,
        deliveryAddress: 'Flat 1, Hyderabad',
        recipientName: 'Asha',
        recipientPhone: '9876543210',
        addressId: 'home_1',
      ),
    );
    // Tests run as Android.
    expect(headers, ['android']);
  });
}
