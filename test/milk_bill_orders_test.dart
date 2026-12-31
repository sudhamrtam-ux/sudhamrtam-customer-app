import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:sudhamrtam_customer_app/database/milk_database_service.dart';
import 'package:sudhamrtam_customer_app/database/order_database_service.dart';
import 'package:sudhamrtam_customer_app/features/orders/order_status_labels.dart';
import 'package:sudhamrtam_customer_app/features/orders/server_orders.dart';
import 'package:sudhamrtam_customer_app/models/customer_order.dart';
import 'package:sudhamrtam_customer_app/models/order_item.dart';
import 'package:sudhamrtam_customer_app/services/order_api_client.dart';

/// Shop orders on the monthly milk bill (owner decisions 2026-12-31).
void main() {
  CustomerOrder order({
    String id = 'm',
    OrderPaymentMethod method = OrderPaymentMethod.cashOnDelivery,
  }) => CustomerOrder(
    id: id * 32,
    createdAt: DateTime.utc(2026, 12, 31, 9),
    items: const [
      OrderItem(
        productId: 'groundnut_oil',
        productName: 'Groundnut Oil',
        unit: '1 L',
        quantity: 2,
        unitPrice: 215,
      ),
    ],
    fulfillmentMethod: FulfillmentMethod.delivery,
    paymentMethod: method,
    deliveryAddress: 'Flat 1, Hyderabad',
    recipientName: 'Asha',
    recipientPhone: '9876543210',
    addressId: 'home_1',
  );

  test('sent to the server as monthly_bill; read back from it', () {
    final onBill = order(method: OrderPaymentMethod.monthlyBill);
    expect(
      OrderApiClient.requestBody(onBill)['payment_method'],
      'monthly_bill',
    );
    expect(
      CustomerOrder.fromMap(onBill.toMap(), items: onBill.items).paymentMethod,
      OrderPaymentMethod.monthlyBill,
    );

    final json = {
      'id': 'm' * 32,
      'client_created_at': '2026-12-31T09:00:00.000Z',
      'status': 'pending',
      'fulfillment': 'delivery',
      'delivery_address': 'Flat 1, Hyderabad',
      'payment_method': 'monthly_bill',
      'payment_status': 'on_bill',
      'can_move_to_milk_bill': false,
      'items': [
        {
          'product_id': 'groundnut_oil',
          'product_name': 'Groundnut Oil',
          'unit_label': '1 L',
          'quantity': 2,
          'unit_price_paise': 21500,
        },
      ],
      'combos': [],
      'subtotal_paise': 43000,
      'delivery_fee_paise': 0,
      'total_paise': 43000,
    };
    final fromServer = customerOrderFromServer(json)!;
    expect(fromServer.paymentMethod, OrderPaymentMethod.monthlyBill);
    final status = OrderPaymentStatus.fromOrderJson(json);
    expect(status.isOnMilkBill, isTrue);
    expect(paymentLabel(fromServer, status).text, 'On your milk bill');

    final cod = OrderPaymentStatus.fromOrderJson({
      ...json,
      'payment_method': 'cash_on_delivery',
      'payment_status': 'due_on_delivery',
      'can_move_to_milk_bill': true,
    });
    expect(cod.canMoveToMilkBill, isTrue);
    expect(cod.isOnMilkBill, isFalse);
  });

  group('phone database', () {
    late Directory directory;
    late String path;

    setUpAll(sqfliteFfiInit);

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('sudhamrtam_milkbill_');
      path = '${directory.path}${Platform.pathSeparator}milkbill.db';
      MilkDatabaseService.instance.configureForTesting(
        factory: databaseFactoryFfi,
        databasePath: path,
      );
    });

    tearDown(() async {
      await MilkDatabaseService.instance.close();
      MilkDatabaseService.instance.resetTestingConfiguration();
      await directory.delete(recursive: true);
    });

    test('saves an order on the milk bill, and moves one there', () async {
      final orders = OrderDatabaseService.instance;
      await orders.saveOrder(
        order(id: 'a', method: OrderPaymentMethod.monthlyBill),
      );
      expect(
        (await orders.getOrderById('a' * 32))!.paymentMethod,
        OrderPaymentMethod.monthlyBill,
      );

      await orders.saveOrder(order(id: 'b'));
      expect(
        await orders.updatePaymentMethod(
          'b' * 32,
          OrderPaymentMethod.monthlyBill,
        ),
        isTrue,
      );
      expect(
        (await orders.getOrderById('b' * 32))!.paymentMethod,
        OrderPaymentMethod.monthlyBill,
      );
    });

    test('v27 to v28 keeps every order and its items', () async {
      // A v28 database made into a v27 one (orders without the milk
      // bill), with an order in it.
      await MilkDatabaseService.instance.database;
      await MilkDatabaseService.instance.close();
      final old = await databaseFactoryFfi.openDatabase(path);
      final sql =
          (await old.rawQuery(
                "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'customer_orders'",
              )).single['sql']
              as String;
      expect(sql, contains("'monthlyBill'"));
      await old.execute(
        sql
            .replaceFirst('customer_orders', 'customer_orders_v27')
            .replaceFirst(RegExp(r",\s*'monthlyBill'"), ''),
      );
      await old.execute('DROP TABLE customer_orders');
      await old.execute(
        'ALTER TABLE customer_orders_v27 RENAME TO customer_orders',
      );
      await old.insert('customer_orders', order().toMap());
      await old.insert('customer_order_items', {
        'order_id': order().id,
        ...order().items.single.toMap(),
      });
      await expectLater(
        old.insert(
          'customer_orders',
          order(id: 'x', method: OrderPaymentMethod.monthlyBill).toMap(),
        ),
        throwsA(isA<DatabaseException>()),
      );
      await old.setVersion(27);
      await old.close();

      final db = await MilkDatabaseService.instance.database;
      expect(await db.getVersion(), MilkDatabaseService.databaseVersion);
      final kept = await OrderDatabaseService.instance.getOrderById(order().id);
      expect(kept!.recipientName, 'Asha');
      expect(kept.items.single.productName, 'Groundnut Oil');
      expect(kept.total, 430);
      expect(
        (await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE name LIKE '%_v28%'",
        )),
        isEmpty,
      );

      // The milk bill is now allowed; other methods still are not.
      await OrderDatabaseService.instance.saveOrder(
        order(id: 'n', method: OrderPaymentMethod.monthlyBill),
      );
      await expectLater(
        db.update(
          'customer_orders',
          {'payment_method': 'cheque'},
          where: 'id = ?',
          whereArgs: [order().id],
        ),
        throwsA(isA<DatabaseException>()),
      );
      // Its items still belong to it: deleting the order deletes them.
      await db.delete(
        'customer_orders',
        where: 'id = ?',
        whereArgs: [order().id],
      );
      expect(
        await db.query(
          'customer_order_items',
          where: 'order_id = ?',
          whereArgs: [order().id],
        ),
        isEmpty,
      );
    });
  });
}
