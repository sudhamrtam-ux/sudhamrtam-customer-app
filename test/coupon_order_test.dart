import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:sudhamrtam_customer_app/database/milk_database_service.dart';
import 'package:sudhamrtam_customer_app/database/order_database_service.dart';
import 'package:sudhamrtam_customer_app/features/checkout/order_snapshot_equivalence.dart';
import 'package:sudhamrtam_customer_app/features/orders/order_details_screen.dart';
import 'package:sudhamrtam_customer_app/features/orders/server_orders.dart';
import 'package:sudhamrtam_customer_app/models/customer_order.dart';
import 'package:sudhamrtam_customer_app/models/order_item.dart';
import 'package:sudhamrtam_customer_app/services/order_api_client.dart';

/// Discount coupons on shop orders (owner request 2026-12-03).
void main() {
  CustomerOrder order({String? coupon, int? off}) => CustomerOrder(
    id: 'c' * 32,
    createdAt: DateTime.utc(2026, 12, 3, 9),
    items: const [
      OrderItem(
        productId: 'cow_ghee',
        productName: 'Cow Ghee',
        unit: '500 ml',
        quantity: 2,
        unitPrice: 450,
      ),
    ],
    fulfillmentMethod: FulfillmentMethod.delivery,
    paymentMethod: OrderPaymentMethod.cashOnDelivery,
    deliveryAddress: 'Flat 1, Hyderabad',
    recipientName: 'Asha',
    recipientPhone: '9876543210',
    addressId: 'home_1',
    couponCode: coupon,
    couponTitle: coupon == null ? null : '10% off your first order',
    couponDiscountPaise: off,
  );

  test('without a coupon: saved and sent exactly as before', () {
    final plain = order();
    expect(plain.toMap().keys.where((k) => k.startsWith('coupon')), isEmpty);
    final body = OrderApiClient.requestBody(plain);
    expect(body.containsKey('coupon_code'), isFalse);
    expect(body.containsKey('coupon_discount_paise'), isFalse);
    expect(plain.total, 900);
    expect(plain.hasCoupon, isFalse);
  });

  test('with a coupon: kept with the order, sent, and the total is less', () {
    final withCoupon = order(coupon: 'WELCOME10', off: 9000);
    expect(withCoupon.total, 810);
    expect(withCoupon.couponDiscount, 90);
    final body = OrderApiClient.requestBody(withCoupon);
    expect(body['coupon_code'], 'WELCOME10');
    expect(body['coupon_discount_paise'], 9000);

    final again = CustomerOrder.fromMap(
      withCoupon.toMap(),
      items: withCoupon.items,
    );
    expect(again.couponCode, 'WELCOME10');
    expect(again.couponTitle, '10% off your first order');
    expect(again.couponDiscountPaise, 9000);
    expect(OrderSnapshotEquivalence.matches(withCoupon, again), isTrue);

    // A saved order with another coupon is not the same order.
    expect(OrderSnapshotEquivalence.matches(withCoupon, order()), isFalse);
    expect(
      OrderSnapshotEquivalence.matches(
        withCoupon,
        order(coupon: 'WELCOME10', off: 8000),
      ),
      isFalse,
    );
  });

  test('a refused coupon is an order to review, not to retry', () {
    expect(
      const OrderRejectedException('COUPON_CHANGED', 'x').isCouponChange,
      isTrue,
    );
    expect(
      const OrderRejectedException('PRICE_CHANGED', 'x').isCouponChange,
      isFalse,
    );
  });

  test('an order from the server keeps its coupon (My Orders)', () {
    final json = {
      'id': 'd' * 32,
      'client_created_at': '2026-12-03T09:00:00.000Z',
      'status': 'pending',
      'fulfillment': 'delivery',
      'payment_method': 'cash_on_delivery',
      'delivery_address': 'Flat 1',
      'items': [
        {
          'product_id': 'cow_ghee',
          'product_name': 'Cow Ghee',
          'unit_label': '500 ml',
          'quantity': 2,
          'unit_price_paise': 45000,
        },
      ],
      'combos': [],
      'discount_paise': 9000,
      'coupon_code': 'WELCOME10',
      'coupon_title': '10% off your first order',
    };
    final mapped = customerOrderFromServer(json)!;
    expect(mapped.couponCode, 'WELCOME10');
    expect(mapped.total, 810);
    // A combo's saving is not a coupon.
    final combo = customerOrderFromServer({
      ...json,
      'coupon_code': null,
      'coupon_title': null,
    })!;
    expect(combo.hasCoupon, isFalse);
    expect(combo.total, 900);
  });

  testWidgets('Order Details: the coupon and the total paid', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: OrderDetailsScreen(order: order(coupon: 'WELCOME10', off: 9000)),
      ),
    );
    expect(find.text('Coupon WELCOME10'), findsOneWidget);
    expect(find.text('−₹90.00'), findsOneWidget);
    expect(find.text('10% off your first order'), findsOneWidget);
    expect(find.text('₹810.00'), findsWidgets);
  });

  group('phone database', () {
    late Directory directory;

    setUpAll(sqfliteFfiInit);

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('sudhamrtam_coupon_');
      MilkDatabaseService.instance.configureForTesting(
        factory: databaseFactoryFfi,
        databasePath: '${directory.path}${Platform.pathSeparator}coupon.db',
      );
    });

    tearDown(() async {
      await MilkDatabaseService.instance.close();
      MilkDatabaseService.instance.resetTestingConfiguration();
      await directory.delete(recursive: true);
    });

    test('saves and reads the coupon', () async {
      await OrderDatabaseService.instance.saveOrder(
        order(coupon: 'WELCOME10', off: 9000),
      );
      final saved = await OrderDatabaseService.instance.getOrderById(
        order().id,
      );
      expect(saved!.couponCode, 'WELCOME10');
      expect(saved.couponDiscountPaise, 9000);
      expect(saved.total, 810);
    });

    test('v25 to v26 keeps orders and adds an empty coupon', () async {
      // A v26 database made into a v25 one with an order in it.
      await MilkDatabaseService.instance.database;
      await MilkDatabaseService.instance.close();
      final path = '${directory.path}${Platform.pathSeparator}coupon.db';
      final old = await databaseFactoryFfi.openDatabase(path);
      for (final column in [
        'coupon_code',
        'coupon_title',
        'coupon_discount_paise',
      ]) {
        await old.execute('ALTER TABLE customer_orders DROP COLUMN $column');
      }
      await old.insert('customer_orders', order().toMap());
      await old.insert('customer_order_items', {
        'order_id': order().id,
        ...order().items.single.toMap(),
      });
      await old.setVersion(25);
      await old.close();

      final db = await MilkDatabaseService.instance.database;
      expect(await db.getVersion(), MilkDatabaseService.databaseVersion);
      final kept = await OrderDatabaseService.instance.getOrderById(order().id);
      expect(kept!.recipientName, 'Asha');
      expect(kept.couponCode, isNull);
      expect(kept.total, 900);
    });
  });
}
