import 'package:flutter_test/flutter_test.dart';

import 'package:sudhamrtam_customer_app/features/orders/server_orders.dart';
import 'package:sudhamrtam_customer_app/models/customer_order.dart';
import 'package:sudhamrtam_customer_app/models/order_item.dart';

/// My Orders shows orders placed elsewhere too (2026-12-02).
void main() {
  CustomerOrder order(String id, DateTime at) => CustomerOrder(
    id: id,
    createdAt: at,
    items: const [
      OrderItem(
        productId: 'curd',
        productName: 'Curd',
        unit: '500 g',
        quantity: 1,
        unitPrice: 60,
      ),
    ],
    fulfillmentMethod: FulfillmentMethod.delivery,
    paymentMethod: OrderPaymentMethod.cashOnDelivery,
    deliveryAddress: 'Flat 1',
  );

  test("the phone's copy wins; newest first; no order twice", () {
    final phone = order('a', DateTime(2026, 12, 1));
    final merged = withServerOrders(
      [phone],
      [order('a', DateTime(2026, 12, 1)), order('b', DateTime(2026, 12, 2))],
    );
    expect(merged.map((o) => o.id), ['b', 'a']);
    expect(identical(merged.last, phone), isTrue);
  });

  test('an order the app cannot read is left out', () {
    expect(customerOrderFromServer({'id': 'x', 'status': 'pending'}), isNull);
    final staff = customerOrderFromServer({
      'id': 'c',
      'status': 'not_delivered',
      'fulfillment': 'delivery',
      'payment_method': 'monthly_bill',
      'delivery_address': 'Flat 2',
      'billing_same_as_delivery': true,
      'client_created_at': '2026-12-02T08:00:00.000Z',
      'items': [
        {
          'product_id': 'paneer',
          'product_name': 'Paneer',
          'unit_label': '200 g',
          'quantity': 2,
          'unit_price_paise': 16000,
        },
      ],
    })!;
    // Not delivered is shown from the server's status, as for others.
    expect(staff.status, OrderStatus.pending);
    expect(staff.subtotal, 320);
  });
}
