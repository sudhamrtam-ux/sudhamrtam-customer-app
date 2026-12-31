import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:sudhamrtam_customer_app/app/sudhamrtam_app.dart';
import 'package:sudhamrtam_customer_app/database/milk_database_service.dart';
import 'package:sudhamrtam_customer_app/database/order_database_service.dart';
import 'package:sudhamrtam_customer_app/database/order_ref_service.dart';
import 'package:sudhamrtam_customer_app/features/orders/ask_to_cancel.dart';
import 'package:sudhamrtam_customer_app/features/orders/order_history_screen.dart';
import 'package:sudhamrtam_customer_app/features/orders/returns_list.dart';
import 'package:sudhamrtam_customer_app/models/customer_order.dart';
import 'package:sudhamrtam_customer_app/models/order_item.dart';
import 'package:sudhamrtam_customer_app/models/product.dart';
import 'package:sudhamrtam_customer_app/services/order_api_client.dart';
import 'package:sudhamrtam_customer_app/services/returns_api_client.dart';
import 'package:sudhamrtam_customer_app/services/support_api_client.dart';

/// My Orders as cards: a header (placed, total, number), where the order
/// is, the items with photos and "Buy it again". Prices are SAMPLE data.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final database = MilkDatabaseService.instance;
  late Directory directory;

  const milk = Product(
    id: 'buffalo_milk',
    name: 'Buffalo Milk',
    category: 'Fresh Dairy',
    description: 'SAMPLE',
    price: 90,
    unit: '1 L',
    icon: Icons.local_drink_outlined,
  );

  CustomerOrder order(
    String id,
    DateTime at,
    List<OrderItem> items, {
    String? deliveryDate,
  }) => CustomerOrder(
    id: id,
    createdAt: at,
    items: items,
    fulfillmentMethod: FulfillmentMethod.delivery,
    paymentMethod: OrderPaymentMethod.cashOnDelivery,
    deliveryAddress: 'SAMPLE address',
    deliveryDate: deliveryDate,
  );

  OrderItem item(String id, String name, {int quantity = 1}) => OrderItem(
    productId: id,
    productName: name,
    unit: '1 L',
    quantity: quantity,
    unitPrice: 90,
  );

  setUpAll(() async {
    sqfliteFfiInit();
    directory = await Directory.systemTemp.createTemp('sudhamrtam_orders_');
    database.configureForTesting(
      factory: databaseFactoryFfi,
      databasePath: '${directory.path}${Platform.pathSeparator}orders.db',
    );
    await sudhamrtamCart.initialize();
    final orders = OrderDatabaseService.instance;
    await orders.saveOrder(
      order('aaaa0000aaaa0000aaaa0000aaaa0001', DateTime(2026, 11, 18, 10), [
        item('buffalo_milk', 'Buffalo Milk', quantity: 2),
      ], deliveryDate: '2026-12-06'),
    );
    await orders.saveOrder(
      order('aaaa0000aaaa0000aaaa0000aaaa0002', DateTime(2026, 10, 26, 10), [
        item('cow_milk', 'Cow Milk'),
        item('curd', 'Curd'),
        item('paneer', 'Paneer'),
        item('cow_ghee', 'Cow Ghee'),
      ]),
    );
    await orders.updateOrderStatus(
      'aaaa0000aaaa0000aaaa0000aaaa0002',
      OrderStatus.delivered,
    );
  });

  // The cart saves finished in the tests (settle); waiting here would
  // wait on the test clock.
  tearDownAll(() async {
    await database.close();
    database.resetTestingConfiguration();
    await directory.delete(recursive: true);
  });

  /// Lets the database (real clock) and the screen (test clock) catch up.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
  }

  /// Opens My Orders and waits for it to load: the phone's orders
  /// (SQLite), then the server's statuses, which are saved back and may
  /// reload the list. Waits until the spinner is gone and [until] (what
  /// the test expects once loading is done) is shown, at most 5 s of
  /// real time, so a busy machine (the whole suite in parallel) cannot
  /// make the test look too early.
  Future<void> open(
    WidgetTester tester, {
    OrderApiClient? api,
    SupportApiClient? support,
    ReturnsApiClient? returns,
    Finder? until,
  }) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: OrderHistoryScreen(
          api: api,
          support: support,
          returns: returns,
          productLookup: (id) => id == milk.id ? milk : null,
          clock: () => DateTime(2026, 11, 26, 9),
        ),
      ),
    );
    bool loaded() =>
        find.byType(CircularProgressIndicator).evaluate().isEmpty &&
        (until == null || until.evaluate().isNotEmpty);
    for (var i = 0; i < 500 && (i < 20 || !loaded()); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
  }

  testWidgets('cards show date, total, status and the items', (tester) async {
    await open(tester);

    expect(find.text('2 orders placed'), findsOneWidget);
    expect(find.text('18 November 2026'), findsOneWidget);
    expect(find.text('₹180.00'), findsOneWidget);
    expect(find.text('Arriving 6 December'), findsOneWidget);
    expect(find.text('Delivered'), findsOneWidget);
    // Three items shown, the fourth in the details.
    expect(find.text('+ 1 more item'), findsOneWidget);
    expect(find.text('Cow Ghee'), findsNothing);
    final photo = tester.widget<Image>(
      find.descendant(
        of: find.byKey(const Key('order-photo-buffalo_milk')),
        matching: find.byType(Image),
      ),
    );
    expect(
      (photo.image as AssetImage).assetName,
      'assets/images/products/buffalo_milk.jpg',
    );
  });

  testWidgets('filter and search', (tester) async {
    await open(tester);

    await tester.tap(find.byKey(const Key('orders-open')));
    await tester.pump();
    expect(find.text('1 order of 2 shown'), findsOneWidget);
    expect(find.text('Delivered'), findsNothing);

    await tester.tap(find.byKey(const Key('orders-all')));
    await tester.enterText(find.byKey(const Key('order-search')), 'paneer');
    await tester.pump();
    expect(find.text('Paneer'), findsOneWidget);
    expect(find.text('Arriving 6 December'), findsNothing);
  });

  testWidgets('period filter: last 15 days, last 3 months', (tester) async {
    await open(tester);
    expect(find.text('2 orders placed'), findsOneWidget);

    // 26 Nov: the order of 18 Nov is in the last 15 days, 26 Oct is not.
    await tester.tap(find.byKey(const Key('period-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('period-days15')));
    await tester.pumpAndSettle();
    expect(find.text('1 order of 2 shown'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('period-label'))).data,
      'Last 15 days',
    );

    await tester.tap(find.byKey(const Key('period-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('period-months3')));
    await tester.pumpAndSettle();
    expect(find.text('2 orders placed'), findsOneWidget);

    await tester.tap(find.byKey(const Key('period-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('period-days7')));
    await tester.pumpAndSettle();
    expect(find.text('0 orders of 2 shown'), findsOneWidget);
    expect(find.textContaining('Try another period'), findsOneWidget);
  });

  testWidgets('on a tablet the buttons stand beside the items', (tester) async {
    await open(tester);
    // A tablet in portrait: 1200 px at 2 = 600 wide (the HONOR Pad).
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 2;
    await tester.pump();

    expect(find.text('DELIVER TO'), findsNWidgets(2));
    final help = find.byKey(const Key('help-aaaa0000aaaa0000aaaa0000aaaa0001'));
    final buy = find.byKey(const Key('buy-again-buffalo_milk'));
    expect(help, findsOneWidget);
    // Beside, not below: the help button is right of the item, at its
    // height.
    expect(tester.getTopLeft(help).dx, greaterThan(tester.getTopRight(buy).dx));
    expect(tester.getTopLeft(help).dy, lessThan(tester.getBottomLeft(buy).dy));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Buy it again puts one in the cart', (tester) async {
    await open(tester);

    await tester.tap(find.byKey(const Key('buy-again-buffalo_milk')));
    await tester.pump();
    // The cart's save, on the real clock.
    await settle(tester);
    expect(sudhamrtamCart.quantityFor('buffalo_milk'), 1);
    expect(find.text('Buffalo Milk (1 L) added to your cart.'), findsOneWidget);

    // A product no longer in the shop.
    await tester.tap(find.byKey(const Key('buy-again-curd')));
    await tester.pump();
    expect(find.text('Curd is not available right now.'), findsOneWidget);
    sudhamrtamCart.clearCart();
    await settle(tester);
  });

  testWidgets('says when the latest statuses cannot be read', (tester) async {
    await open(
      tester,
      api: OrderApiClient(
        baseUrl: 'http://api.test',
        token: () => 'tok',
        httpClient: MockClient(
          (_) async => throw const SocketException('offline'),
        ),
      ),
      until: find.byKey(const Key('orders-status-problem')),
    );
    expect(find.byKey(const Key('orders-status-problem')), findsOneWidget);
    expect(find.textContaining('No internet connection'), findsOneWidget);
    // The phone's statuses are still shown.
    expect(find.text('Arriving 6 December'), findsOneWidget);
  });

  testWidgets('an order in parts: each item\'s day and why (2026-12-09)', (
    tester,
  ) async {
    Map<String, dynamic> serverOrder(String id, String status, List items) => {
      'id': id,
      'payment_method': 'cash_on_delivery',
      'payment_status': 'due_on_delivery',
      'status': status,
      'items': items,
    };
    final api = OrderApiClient(
      baseUrl: 'http://api.test',
      token: () => 'tok',
      httpClient: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'orders': [
              serverOrder(
                'aaaa0000aaaa0000aaaa0000aaaa0001',
                'partly_delivered',
                [
                  {
                    'product_id': 'buffalo_milk',
                    'product_name': 'Buffalo Milk',
                    'unit_label': '1 L',
                    'quantity': 1,
                    'unit_price_paise': 9000,
                    'delivery_date': '2026-12-06',
                    'status': 'delivered',
                    'held_reason': null,
                  },
                  {
                    'product_id': 'cow_ghee',
                    'product_name': 'Cow Ghee',
                    'unit_label': '500 ml',
                    'quantity': 1,
                    'unit_price_paise': 60000,
                    'delivery_date': '2026-12-10',
                    'status': 'pending',
                    'held_reason': 'out_of_stock',
                  },
                ],
              ),
              serverOrder('aaaa0000aaaa0000aaaa0000aaaa0002', 'delivered', []),
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        ),
      ),
    );
    await open(
      tester,
      api: api,
      until: find.byKey(const Key('order-parts-note')),
    );
    expect(find.text('Partly delivered · rest 10 Dec'), findsOneWidget);
    expect(find.text('Buffalo Milk (1 L) × 1: delivered'), findsOneWidget);
    expect(
      find.text('Cow Ghee (500 ml) × 1: arriving 10 Dec (out of stock)'),
      findsOneWidget,
    );
    expect(
      find.text('Cash on Delivery: you pay for each part when it comes.'),
      findsOneWidget,
    );
    // The order not in parts shows as before.
    expect(find.text('Delivered'), findsOneWidget);
  });

  test('a refund for items cancelled after paying online', () {
    final status = OrderPaymentStatus.fromOrderJson({
      'payment_method': 'online',
      'payment_status': 'paid_online',
      'status': 'delivered',
      'refund_due_paise': 6000,
      'items': [
        {
          'product_name': 'Curd',
          'unit_label': '500 g',
          'quantity': 1,
          'delivery_date': '2026-12-06',
          'status': 'cancelled',
          'held_reason': 'supplier_delay',
        },
      ],
    });
    expect(status.isSplit, isTrue);
    expect(status.refundDuePaise, 6000);
    expect(status.parts.single.status, 'cancelled');
    // An order not in parts: no parts.
    expect(
      OrderPaymentStatus.fromOrderJson({
        'payment_method': 'online',
        'status': 'pending',
        'items': [
          {'product_name': 'Curd', 'unit_label': '500 g', 'quantity': 1},
        ],
      }).isSplit,
      isFalse,
    );
  });

  testWidgets('an order with a help conversation says so', (tester) async {
    final support = SupportApiClient(
      baseUrl: 'https://api.test',
      token: () => 'tok',
      httpClient: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'queries': [
              {
                'id': 'q_help_000001',
                'ref': 'Q-1009',
                'topic': 'order',
                'message': 'Late',
                'created_at': '2026-11-19T05:00:00.000Z',
                'handled_at': null,
                'reply': 'On its way',
                'order_id': 'aaaa0000aaaa0000aaaa0000aaaa0001',
                'order_ref': 'SUD0000001',
                'last_message_at': '2026-11-19T06:00:00.000Z',
                'last_from': 'staff',
                'unread': true,
              },
            ],
          }),
          200,
        ),
      ),
    );
    await open(
      tester,
      support: support,
      until: find.text('Open help conversation'),
    );
    await settle(tester);

    expect(
      find.text('Help request Q-1009  ·  New reply', findRichText: true),
      findsOneWidget,
    );
    expect(find.text('Open help conversation'), findsOneWidget);
    // The other order has none yet.
    expect(find.text('Get help with this order'), findsOneWidget);
  });

  testWidgets('orders placed elsewhere show too, not saved (2026-12-02)', (
    tester,
  ) async {
    // Placed on another phone: the server has it, this phone does not.
    const elsewhere = 'bbbb0000bbbb0000bbbb0000bbbb0036';
    final api = OrderApiClient(
      baseUrl: 'http://api.test',
      token: () => 'tok',
      httpClient: MockClient(
        (request) async => http.Response(
          jsonEncode({
            'orders': [
              {
                'id': elsewhere,
                'order_ref': 'SUD0000036',
                'status': 'pending',
                'fulfillment': 'delivery',
                'payment_method': 'cash_on_delivery',
                'payment_status': 'due_on_delivery',
                'recipient_name': 'Asha',
                'recipient_phone': '+919876543210',
                'delivery_address': 'Flat 309, Tower 4',
                'billing_same_as_delivery': true,
                'notes': null,
                'delivery_date': '2026-11-27',
                'client_created_at': '2026-11-26T08:00:00.000Z',
                'received_at': '2026-11-26T08:00:01.000Z',
                'address_id': 'home_1',
                'items': [
                  {
                    'product_id': 'raw_honey',
                    'product_name': 'Honey (Multi Flower)',
                    'unit_label': '1 kg',
                    'quantity': 1,
                    'unit_price_paise': 55000,
                  },
                ],
                'can_cancel': true,
                'can_pay_online': false,
              },
            ],
          }),
          200,
        ),
      ),
    );
    await open(tester, api: api, until: find.text('Honey (Multi Flower)'));
    expect(find.text('Order SUD0000036'), findsOneWidget);
    expect(find.byKey(const Key('cancel-order-$elsewhere')), findsOneWidget);
    // Shown only: the phone's orders table does not get it.
    final saved = await tester.runAsync(
      () => OrderDatabaseService.instance.getOrderById(elsewhere),
    );
    expect(saved, isNull);
  });

  testWidgets(
    'the server has none of the phone orders (fresh start 2026-12-04): none show',
    (tester) async {
      final api = OrderApiClient(
        baseUrl: 'http://api.test',
        token: () => 'tok',
        httpClient: MockClient(
          (request) async => http.Response(jsonEncode({'orders': []}), 200),
        ),
      );
      await open(tester, api: api, until: find.text('No Orders Yet'));
      expect(find.text('Buffalo Milk'), findsNothing);
      // Still on the phone: only not shown.
      final saved = await tester.runAsync(
        () => OrderDatabaseService.instance.getAllOrders(),
      );
      expect(saved, hasLength(2));
    },
  );

  testWidgets('offline: the phone orders still show', (tester) async {
    final api = OrderApiClient(
      baseUrl: 'http://api.test',
      token: () => 'tok',
      httpClient: MockClient(
        (request) async => throw const SocketException('offline'),
      ),
    );
    await open(tester, api: api, until: find.text('Buffalo Milk'));
    expect(find.text('No Orders Yet'), findsNothing);
  });

  // Last: it changes the saved statuses.
  testWidgets('Cancel order: unpaid orders the server allows (2026-11-25)', (
    tester,
  ) async {
    var status = 'pending';
    final calls = <String>[];
    Map<String, Object?> json(String n, {required bool cancellable}) => {
      'id': 'aaaa0000aaaa0000aaaa0000aaaa000$n',
      'order_ref': 'SUD000000$n',
      'status': n == '1' ? status : 'pending',
      'payment_method': 'cash_on_delivery',
      'payment_status': 'due_on_delivery',
      'can_cancel': cancellable && status == 'pending',
      'can_pay_online': cancellable && status == 'pending',
    };
    final api = OrderApiClient(
      baseUrl: 'http://api.test',
      token: () => 'tok',
      httpClient: MockClient((request) async {
        calls.add('${request.method} ${request.url.path}');
        if (request.method == 'POST') {
          status = 'cancelled';
          return http.Response(
            jsonEncode({'order': json('1', cancellable: true)}),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'orders': [
              json('1', cancellable: true),
              json('2', cancellable: false),
            ],
          }),
          200,
        );
      }),
    );
    const one = 'aaaa0000aaaa0000aaaa0000aaaa0001';
    await open(
      tester,
      api: api,
      until: find.byKey(const Key('cancel-order-$one')),
    );
    await settle(tester);
    // Only where the server says so.
    expect(
      find.byKey(const Key('cancel-order-aaaa0000aaaa0000aaaa0000aaaa0002')),
      findsNothing,
    );
    // Pay online now (2026-11-26), also only where the server says so.
    expect(find.byKey(const Key('pay-online-$one')), findsOneWidget);
    expect(
      find.byKey(const Key('pay-online-aaaa0000aaaa0000aaaa0000aaaa0002')),
      findsNothing,
    );

    await tester.ensureVisible(find.byKey(const Key('cancel-order-$one')));
    await tester.tap(find.byKey(const Key('cancel-order-$one')));
    await tester.pumpAndSettle();
    expect(find.text('Cancel this order?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('cancel-order-yes')));
    for (var i = 0; i < 20 && find.text('Cancelled').evaluate().isEmpty; i++) {
      await settle(tester);
    }
    expect(calls, contains('POST /v1/orders/$one/cancel'));
    expect(find.text('Cancelled'), findsOneWidget);
    expect(find.byKey(const Key('cancel-order-$one')), findsNothing);
    expect(find.byKey(const Key('pay-online-$one')), findsNothing);

    // The screen goes on saving the status and the order number on the
    // phone. Wait for that, or under the full run's load a database
    // timer is still pending when the test ends.
    Future<bool> savedOnPhone() async =>
        (await OrderDatabaseService.instance.getOrderById(one))?.status ==
            OrderStatus.cancelled &&
        await OrderRefService.instance.refFor(one) == 'SUD0000001';
    for (var i = 0; i < 500; i++) {
      if (await tester.runAsync(savedOnPhone) ?? false) break;
      await settle(tester);
    }
    expect(await tester.runAsync(savedOnPhone), isTrue);
    await settle(tester);
  });

  testWidgets('Ask to cancel: a phone order Sudhamrtam placed (2026-12-31)', (
    tester,
  ) async {
    const one = 'aaaa0000aaaa0000aaaa0000aaaa0001';
    final api = OrderApiClient(
      baseUrl: 'http://api.test',
      token: () => 'tok',
      httpClient: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'orders': [
              {
                'id': one,
                'order_ref': 'SUD0000001',
                'status': 'pending',
                'payment_method': 'monthly_bill',
                'payment_status': 'on_bill',
                'phone_order': true,
                'can_cancel': false,
                'can_ask_to_cancel': true,
              },
            ],
          }),
          200,
        ),
      ),
    );
    final sent = <Map<String, dynamic>>[];
    final support = SupportApiClient(
      baseUrl: 'https://api.test',
      token: () => 'tok',
      httpClient: MockClient((request) async {
        if (request.method == 'PUT') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          sent.add(body);
          return http.Response(
            jsonEncode({
              'query': {
                'id': request.url.pathSegments.last,
                'ref': 'Q-1010',
                'topic': 'order',
                'message': body['message'],
                'created_at': '2026-11-26T03:30:00.000Z',
                'handled_at': null,
                'reply': null,
                'order_id': one,
                'order_ref': 'SUD0000001',
              },
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'queries': []}), 200);
      }),
    );
    await open(
      tester,
      api: api,
      support: support,
      until: find.byKey(const Key('ask-cancel-$one')),
    );
    await settle(tester);
    expect(find.byKey(const Key('cancel-order-$one')), findsNothing);

    await tester.ensureVisible(find.byKey(const Key('ask-cancel-$one')));
    await tester.tap(find.byKey(const Key('ask-cancel-$one')));
    await tester.pumpAndSettle();
    expect(find.text('Ask to cancel this order?'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('ask-cancel-reason')),
      'Ordered twice',
    );
    await tester.tap(find.byKey(const Key('ask-cancel-send')));
    for (var i = 0; i < 20 && sent.isEmpty; i++) {
      await settle(tester);
    }
    expect(sent, [
      {
        'topic': 'order',
        'message': 'Please cancel SUD0000001.\nReason: Ordered twice',
        'order_id': one,
      },
    ]);
    final done = find.text('Request sent. We will review it and reply here.');
    for (var i = 0; i < 20 && done.evaluate().isEmpty; i++) {
      await settle(tester);
    }
    expect(done, findsOneWidget);

    // Let the phone finish saving the order number.
    for (var i = 0; i < 500; i++) {
      if (await tester.runAsync(() => OrderRefService.instance.refFor(one)) ==
          'SUD0000001') {
        break;
      }
      await settle(tester);
    }
    await settle(tester);
  });

  test('the request says which order, and why when given', () {
    expect(
      cancelRequestMessage('SUD0000007', '  '),
      'Please cancel SUD0000007.',
    );
    expect(
      cancelRequestMessage(null, 'Wrong item'),
      'Please cancel this order.\nReason: Wrong item',
    );
  });

  testWidgets("the server's Cancelled and Not delivered are shown and kept", (
    tester,
  ) async {
    Map<String, Object?> json(String id, String ref, String status) => {
      'id': id,
      'order_ref': ref,
      'status': status,
      'payment_method': 'cash_on_delivery',
      'payment_status': 'due_on_delivery',
    };
    final api = OrderApiClient(
      baseUrl: 'http://api.test',
      token: () => 'tok',
      httpClient: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'orders': [
              json(
                'aaaa0000aaaa0000aaaa0000aaaa0001',
                'SUD0000001',
                'cancelled',
              ),
              json(
                'aaaa0000aaaa0000aaaa0000aaaa0002',
                'SUD0000002',
                'not_delivered',
              ),
            ],
          }),
          200,
        ),
      ),
    );
    await open(tester, api: api, until: find.text('Not delivered'));
    await settle(tester);

    expect(find.text('Cancelled'), findsOneWidget);
    expect(find.text('Not delivered'), findsOneWidget);
    expect(find.text('Arriving 6 December'), findsNothing);
    expect(find.byKey(const Key('orders-status-problem')), findsNothing);
    // Neither is waiting for delivery any more.
    await tester.tap(find.byKey(const Key('orders-open')));
    await tester.pump();
    expect(find.text('0 orders of 2 shown'), findsOneWidget);

    // Cancelled is kept on the phone, for the details page and the home
    // card; Not delivered only comes from the server.
    Future<Map<String, OrderStatus>> saved() async => {
      for (final o in (await tester.runAsync(
        () => OrderDatabaseService.instance.getAllOrders(),
      ))!)
        o.id.substring(31): o.status,
    };
    // The save runs in the background: wait for it (slow when every
    // test file runs at once).
    for (
      var i = 0;
      i < 20 && (await saved())['1'] != OrderStatus.cancelled;
      i++
    ) {
      await settle(tester);
    }
    expect(await saved(), {
      '1': OrderStatus.cancelled,
      '2': OrderStatus.delivered,
    });
  });

  group('Returns & Orders cards (owner request 2026-12-26)', () {
    const one = 'aaaa0000aaaa0000aaaa0000aaaa0001';
    OrderApiClient server({String? returnUntil}) => OrderApiClient(
      baseUrl: 'http://api.test',
      token: () => 'tok',
      httpClient: MockClient(
        (request) async => http.Response(
          jsonEncode({
            'orders': [
              {
                'id': one,
                'order_ref': 'SUD0000001',
                'status': 'pending',
                'payment_method': 'cash_on_delivery',
                'payment_status': 'due_on_delivery',
                'items': <Object>[],
                'return_until': ?returnUntil,
              },
            ],
          }),
          200,
        ),
      ),
    );

    testWidgets('Track order: what happened, then what is still to come', (
      tester,
    ) async {
      final asked = <String>[];
      final returns = ReturnsApiClient(
        baseUrl: 'http://api.test',
        token: () => 'tok',
        httpClient: MockClient((request) async {
          asked.add(request.url.path);
          return http.Response(
            jsonEncode({
              'order_ref': 'SUD0000001',
              'steps': [
                {'step': 'placed', 'at': '2026-11-18T04:30:00.000Z'},
              ],
            }),
            200,
          );
        }),
      );
      await open(
        tester,
        api: server(),
        returns: returns,
        until: find.byKey(const Key('track-$one')),
      );
      // Only for orders the server knows.
      expect(
        find.byKey(const Key('track-aaaa0000aaaa0000aaaa0000aaaa0002')),
        findsNothing,
      );
      await tester.ensureVisible(find.byKey(const Key('track-$one')));
      await tester.tap(find.byKey(const Key('track-$one')));
      for (var i = 0; i < 50; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
        if (find.text('Order placed').evaluate().isNotEmpty) break;
      }
      expect(asked, ['/v1/orders/$one/track']);
      final sheet = find.byKey(const Key('track-order'));
      expect(
        find.descendant(of: sheet, matching: find.text('Track SUD0000001')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sheet, matching: find.text('Order placed')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sheet, matching: find.text('Out for delivery')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sheet, matching: find.text('Arriving Sun 6 Dec')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sheet, matching: find.text('Delivered')),
        findsOneWidget,
      );
    });

    testWidgets('Return or replace items: only while the server allows it', (
      tester,
    ) async {
      final returns = ReturnsApiClient(
        baseUrl: 'http://api.test',
        token: () => 'tok',
        httpClient: MockClient((_) async => http.Response('{}', 500)),
      );
      await open(
        tester,
        api: server(returnUntil: '2026-11-27T01:00:00.000Z'),
        returns: returns,
        until: find.byKey(const Key('return-$one')),
      );
      expect(find.text('Return or replace items'), findsOneWidget);
      // The phone-only order has no return button.
      expect(
        find.byKey(const Key('return-aaaa0000aaaa0000aaaa0000aaaa0002')),
        findsNothing,
      );
    });

    testWidgets(
      'DELIVER TO shows the whole address; Receipt beside the details',
      (tester) async {
        await open(tester, api: server(), until: find.text('SUD0000001'));
        final tip = tester.widget<Tooltip>(
          find.byKey(const Key('deliver-to-$one')),
        );
        expect(tip.richMessage!.toPlainText(), contains('SAMPLE address'));
        expect(tip.triggerMode, TooltipTriggerMode.tap);
        expect(find.byKey(const Key('receipt_$one')), findsOneWidget);
        // Called Receipt, as the PDF and the details page (2026-12-27).
        expect(
          find.descendant(
            of: find.byKey(const Key('receipt_$one')),
            matching: find.text('Receipt'),
          ),
          findsOneWidget,
        );
        expect(find.byKey(const Key('details_$one')), findsOneWidget);
        // No server for returns in this build: no Track order.
        expect(find.byKey(const Key('track-$one')), findsNothing);
      },
    );
  });

  group('Returns tab and replacements (owner decisions 2026-12-26)', () {
    const one = 'aaaa0000aaaa0000aaaa0000aaaa0001';
    final photo = File('assets/images/products/groundnut_oil.jpg')
        .readAsBytesSync();
    Map<String, Object?> returnJson({
      String status = 'approved',
      String? decision = 'refund',
      String? refundWay = 'bill',
      String? creditedMonth = '2026-12',
    }) => {
      'id': 'r1',
      'order_id': one,
      'order_ref': 'SUD0000001',
      'wants': 'refund',
      'problem': 'damaged',
      'note': 'The bottle was leaking',
      'items': [
        {
          'line_no': 1,
          'product_id': 'buffalo_milk',
          'product_name': 'Groundnut Oil',
          'unit_label': '1 L',
          'quantity': 1,
          'amount_paise': 32000,
        },
      ],
      'value_paise': 32000,
      'photos': 1,
      'status': status,
      'decision': decision,
      'amount_paise': 32000,
      'refund_way': refundWay,
      'credited_month': creditedMonth,
      'created_at': '2026-11-19T04:30:00.000Z',
    };

    OrderApiClient server({String? replacementFor, String? returnUntil}) =>
        OrderApiClient(
          baseUrl: 'http://api.test',
          token: () => 'tok',
          httpClient: MockClient(
            (request) async => http.Response(
              jsonEncode({
                'orders': [
                  {
                    'id': one,
                    'order_ref': 'SUD0000002',
                    'status': 'delivered',
                    'payment_method': 'cash_on_delivery',
                    'payment_status': 'paid_cash',
                    'items': <Object>[],
                    'replacement_for_ref': ?replacementFor,
                    'return_until': ?returnUntil,
                  },
                ],
              }),
              200,
            ),
          ),
        );

    ReturnsApiClient returns(List<Map<String, Object?>> list) =>
        ReturnsApiClient(
          baseUrl: 'http://api.test',
          token: () => 'tok',
          httpClient: MockClient((request) async {
            if (request.url.path.contains('/photos/')) {
              return http.Response.bytes(photo, 200);
            }
            return http.Response(jsonEncode({'returns': list}), 200);
          }),
        );

    Future<void> waitFor(WidgetTester tester, Finder finder) async {
      for (var i = 0; i < 300 && finder.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
    }

    test('what happened to a request, in plain words', () {
      CustomerReturn r(Map<String, Object?> extra) =>
          CustomerReturn.fromJson({...returnJson(), ...extra});
      expect(
        returnOutcome(r({'status': 'pending'})).title,
        'Waiting for our reply',
      );
      expect(returnOutcome(r({'status': 'pending'})).lines, [
        "We'll reply within 24–48 hours.",
      ]);
      final no = returnOutcome(
        r({'status': 'rejected', 'decision_note': 'The seal was open'}),
      );
      expect(no.title, 'Not approved');
      expect(no.lines, ['The seal was open']);
      final bill = returnOutcome(r({}));
      expect(bill.title, 'Refund of ₹320 approved');
      expect(bill.lines, ['Taken off your December 2026 milk bill.']);
      expect(returnOutcome(r({'credited_month': null})).lines, [
        'It comes off your next milk bill.',
      ]);
      expect(
        returnOutcome(r({'refund_way': 'cashfree', 'credited_month': null}))
            .lines,
        ['It goes back to the way you paid.'],
      );
      expect(
        returnOutcome(r({'refund_way': 'cash_upi', 'credited_month': null}))
            .lines,
        ['We will give it back in cash or by UPI.'],
      );
      final swap = returnOutcome(
        r({
          'decision': 'replacement',
          'amount_paise': null,
          'refund_way': null,
          'replacement_order_ref': 'SUD0000009',
          'replacement_date': '2026-11-22',
          'collect_back': true,
        }),
      );
      expect(swap.title, 'Replacement approved');
      expect(swap.lines, [
        'Free order SUD0000009, coming Sun 22 Nov. Nothing to pay.',
        'Our delivery partner will collect the item back.',
      ]);
      expect(
        returnOutcome(r({'collect_back': true, 'collected': 'collected'}))
            .lines
            .last,
        'The item was collected back.',
      );
    });

    testWidgets('two tabs: the Returns tab lists the requests', (tester) async {
      await open(
        tester,
        api: server(),
        returns: returns([returnJson()]),
        until: find.byKey(const Key('tab-returns')),
      );
      expect(find.text('Returns & Orders'), findsOneWidget);
      await tester.tap(find.byKey(const Key('tab-returns')));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
      await waitFor(tester, find.byKey(const Key('return-card-r1')));
      await tester.pumpAndSettle();
      expect(find.text('Refund of ₹320 approved'), findsOneWidget);
      expect(
        find.text('Taken off your December 2026 milk bill.'),
        findsOneWidget,
      );
      expect(
        find.text('You asked for: Refund · Damaged or leaking'),
        findsOneWidget,
      );
      expect(find.text('"The bottle was leaking"'), findsOneWidget);
      await waitFor(tester, find.byType(Image));
      expect(
        find.descendant(
          of: find.byKey(const Key('return-card-photo-r1-1')),
          matching: find.byType(Image),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('no requests yet: says how to ask', (tester) async {
      await open(
        tester,
        api: server(),
        returns: returns(const []),
        until: find.byKey(const Key('tab-returns')),
      );
      await tester.tap(find.byKey(const Key('tab-returns')));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
      await waitFor(tester, find.byKey(const Key('returns-empty')));
      expect(find.byKey(const Key('returns-empty')), findsOneWidget);
    });

    testWidgets('without a server: no tabs, the old title', (tester) async {
      await open(tester, until: find.text('Buffalo Milk'));
      expect(find.text('My Orders'), findsOneWidget);
      expect(find.byKey(const Key('tab-returns')), findsNothing);
    });

    testWidgets('a free replacement order says which order it replaces', (
      tester,
    ) async {
      await open(
        tester,
        api: server(replacementFor: 'SUD0000001'),
        returns: returns(const []),
        until: find.byKey(const Key('replacement-for-$one')),
      );
      expect(
        find.text('Replacement for SUD0000001: free, nothing to pay.'),
        findsOneWidget,
      );
      await tester.ensureVisible(find.byKey(const Key('details_$one')));
      await tester.tap(find.byKey(const Key('details_$one')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('order-details-replacement-for')),
        findsOneWidget,
      );
      // Not returnable: no Return button on the details page.
      expect(find.byKey(const Key('order-details-return')), findsNothing);
    });

    testWidgets('the details page has Return or replace while allowed', (
      tester,
    ) async {
      await open(
        tester,
        api: server(returnUntil: '2026-11-27T01:00:00.000Z'),
        returns: returns(const []),
        until: find.byKey(const Key('return-$one')),
      );
      await tester.ensureVisible(find.byKey(const Key('details_$one')));
      await tester.tap(find.byKey(const Key('details_$one')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('order-details-return')), findsOneWidget);
    });
  });
}
