import 'package:flutter_test/flutter_test.dart';

import 'package:sudhamrtam_customer_app/features/orders/server_orders.dart';
import 'package:sudhamrtam_customer_app/models/combo_offer.dart';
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

  group('once the server answered, its list wins (2026-12-04)', () {
    test('a phone order the server no longer has is not shown', () {
      final kept = order('a', DateTime(2026, 12, 1));
      final shown = serverOrdersWin(
        [kept, order('gone', DateTime(2026, 11, 20))],
        [order('a', DateTime(2026, 12, 1)), order('b', DateTime(2026, 12, 2))],
      );
      expect(shown.map((o) => o.id), ['b', 'a']);
      // The phone's copy of an order the server has.
      expect(identical(shown.last, kept), isTrue);
    });

    test('on the server but not readable there: the phone copy shows', () {
      final mine = order('a', DateTime(2026, 12, 1));
      final shown = serverOrdersWin([mine], [], serverIds: ['a']);
      expect(shown, [mine]);
    });

    test('the server cleared: nothing shows', () {
      expect(
        serverOrdersWin([order('old', DateTime(2026, 11, 1))], []),
        isEmpty,
      );
    });

    test('older than the server list reaches (50 newest): still shown', () {
      final server = [
        for (var i = 0; i < serverOrderLimit; i++)
          order('s$i', DateTime(2026, 11, 1).add(Duration(hours: i))),
      ];
      final shown = serverOrdersWin([
        order('older', DateTime(2026, 10, 1)),
        order('gone', DateTime(2026, 11, 2)),
      ], server);
      expect(shown.length, serverOrderLimit + 1);
      expect(shown.last.id, 'older');
      expect(shown.any((o) => o.id == 'gone'), isFalse);
    });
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

  test('a combo shows as one line at its price, as on the phone', () {
    final order = customerOrderFromServer({
      'id': 'd',
      'status': 'pending',
      'fulfillment': 'delivery',
      'payment_method': 'cash_on_delivery',
      'delivery_address': 'Flat 3',
      'billing_same_as_delivery': true,
      'client_created_at': '2026-12-02T08:00:00.000Z',
      'items': [
        {
          'product_id': 'curd',
          'product_name': 'Curd',
          'unit_label': '500 g',
          'quantity': 1,
          'unit_price_paise': 6000,
        },
        for (final id in ['sesame_oil', 'groundnut_oil'])
          {
            'product_id': id,
            'product_name': id,
            'unit_label': '1 L',
            'quantity': 2,
            'unit_price_paise': 53500,
            'combo_id': 'oils',
          },
      ],
      'combos': [
        {
          'combo_id': 'oils',
          'title': 'Oils combo',
          'quantity': 1,
          'full_paise': 214000,
          'price_paise': 196880,
        },
      ],
    })!;
    expect(order.items.map((i) => i.productName), ['Curd', 'Oils combo']);
    expect(order.items.last.productId, comboProductId('oils'));
    expect(order.items.last.unit, 'Combo, save ₹171.20 each');
    expect(order.subtotal, 60 + 1968.80);
  });
}
