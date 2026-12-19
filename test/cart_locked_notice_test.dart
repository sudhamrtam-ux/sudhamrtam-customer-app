import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:sudhamrtam_customer_app/app/sudhamrtam_app.dart';
import 'package:sudhamrtam_customer_app/database/milk_database_service.dart';
import 'package:sudhamrtam_customer_app/database/pending_order_submission_service.dart';
import 'package:sudhamrtam_customer_app/features/cart/cart_screen.dart';
import 'package:sudhamrtam_customer_app/features/checkout/checkout_validator.dart';
import 'package:sudhamrtam_customer_app/features/checkout/durable_checkout_coordinator.dart';
import 'package:sudhamrtam_customer_app/features/checkout/order_destination.dart';
import 'package:sudhamrtam_customer_app/features/checkout/order_preparation_service.dart';
import 'package:sudhamrtam_customer_app/features/checkout/order_submission_service.dart';
import 'package:sudhamrtam_customer_app/models/cart_manager.dart';
import 'package:sudhamrtam_customer_app/models/customer_order.dart';
import 'package:sudhamrtam_customer_app/models/product.dart';
import 'package:sudhamrtam_customer_app/services/order_api_client.dart';

/// Owner report 2026-12-19: 3 packs of ghee left, 4 in the cart; the order
/// was refused, and then − and Delete in the cart did nothing.
Product ghee({int? left, bool available = true}) => Product(
  id: 'buffalo_ghee_250',
  name: 'Buffalo Ghee',
  category: 'Ghee',
  description: 'SAMPLE',
  price: 250,
  unit: '250 g',
  icon: Icons.local_drink_outlined,
  isAvailable: available,
  stockLeft: left,
  maxQuantity: left != null && left > 0 ? left : null,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final database = MilkDatabaseService.instance;
  late Directory directory;

  /// The server's answer to "do you have this order?".
  late int orderStatus;

  setUpAll(() async {
    sqfliteFfiInit();
    directory = await Directory.systemTemp.createTemp('sudhamrtam_locked_');
    database.configureForTesting(
      factory: databaseFactoryFfi,
      databasePath: '${directory.path}${Platform.pathSeparator}x.db',
    );
    await sudhamrtamCart.initialize();
  });

  tearDownAll(() async {
    await sudhamrtamCart.waitForPendingSaves();
    await database.close();
    database.resetTestingConfiguration();
    await directory.delete(recursive: true);
  });

  /// 4 in the cart, and the order refused as the server refuses it.
  setUp(() async {
    orderStatus = 404;
    OrderDestination.server = OrderApiClient(
      baseUrl: 'http://api.test',
      token: () => 'tok',
      httpClient: MockClient(
        (request) async => orderStatus == 0
            ? throw http.ClientException('offline')
            : http.Response('{}', orderStatus),
      ),
    );
    sudhamrtamCart.addProduct(ghee(left: 4), quantity: 4);
    final order = OrderPreparationService.prepare(
      cart: sudhamrtamCart,
      fulfillmentMethod: FulfillmentMethod.pickup,
      paymentMethod: OrderPaymentMethod.cashOnDelivery,
    );
    await expectLater(
      DurableCheckoutCoordinator(
        orderSubmissionService: OrderSubmissionService(
          saveOrder: (_) async => throw const OrderRejectedException(
            'NOT_ENOUGH_STOCK',
            'Only 3 left of Buffalo Ghee (250 g).',
          ),
        ),
      ).submitPreparedOrder(order: order, cart: sudhamrtamCart),
      throwsA(anything),
    );
    expect(sudhamrtamCart.isCheckoutRecoveryLocked, isTrue);
  });

  tearDown(() async {
    OrderDestination.server = null;
    final pending = await PendingOrderSubmissionService.instance
        .getPendingOrder();
    if (pending != null) {
      await PendingOrderSubmissionService.instance.cancelUnsavedSubmission(
        pending.id,
      );
    }
    sudhamrtamCart.endCheckoutRecoveryLock();
    sudhamrtamCart.clearCart();
    await sudhamrtamCart.waitForPendingSaves();
  });

  Future<void> pumpCart(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: CartScreen())),
    );
    await tester.pump();
  }

  /// Taps in real time: a database save started in the test's fake clock
  /// would never finish for the next test.
  Future<void> tapLive(WidgetTester tester, Finder finder) =>
      tester.runAsync(() => tester.tap(finder));

  Future<void> tapCancelUntil(WidgetTester tester, bool Function() done) async {
    await tapLive(tester, find.byKey(const Key('cart-locked-cancel')));
    for (var i = 0; i < 100 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    expect(done(), isTrue);
  }

  for (final (name, size) in [
    ('wide', const Size(1440, 900)),
    ('phone', const Size(420, 1400)),
  ]) {
    testWidgets('$name: a refused order says why the cart is locked; '
        'cancelling it makes the cart work again', (tester) async {
      await pumpCart(tester, size);
      expect(find.text('Your last order was not completed'), findsOneWidget);

      await tapCancelUntil(tester, () => !sudhamrtamCart.isCheckoutLocked);
      await tester.pump();
      expect(find.byKey(const Key('cart-locked-notice')), findsNothing);
      expect(sudhamrtamCart.quantityFor('buffalo_ghee_250'), 4);
      expect(
        await tester.runAsync(
          PendingOrderSubmissionService.instance.getPendingOrder,
        ),
        isNull,
      );

      await tapLive(tester, find.byTooltip('Decrease quantity'));
      await tester.pump();
      expect(sudhamrtamCart.quantityFor('buffalo_ghee_250'), 3);
      await tapLive(
        tester,
        size.width > 1000
            ? find.text('Delete')
            : find.byTooltip('Remove product'),
      );
      await tester.pump();
      expect(sudhamrtamCart.isEmpty, isTrue);
      await tester.runAsync(sudhamrtamCart.waitForPendingSaves);
    });
  }

  for (final (name, status) in [
    ('an order the server has', 200),
    ('offline: an order that cannot be checked', 0),
  ]) {
    testWidgets('$name is never cancelled', (tester) async {
      orderStatus = status;
      await pumpCart(tester, const Size(1440, 900));
      await tapCancelUntil(
        tester,
        () =>
            find.byKey(const Key('cart-locked-message')).evaluate().isNotEmpty,
      );
      expect(sudhamrtamCart.isCheckoutRecoveryLocked, isTrue);
      expect(sudhamrtamCart.isPlacingOrder, isFalse);
      expect(
        await tester.runAsync(
          PendingOrderSubmissionService.instance.getPendingOrder,
        ),
        isNotNull,
      );
    });
  }

  test('a cart item follows the stock left when the catalog is fetched '
      'again', () async {
    var current = ghee(left: 4);
    final cart = CartManager(productLookup: (_) => current);
    sudhamrtamCart.endCheckoutRecoveryLock();
    await cart.initialize();
    expect(cart.quantityFor(current.id), 4);

    List<String> errors() => CheckoutValidator.validate(
      cart: cart,
      fulfillmentMethod: FulfillmentMethod.pickup,
      paymentMethod: OrderPaymentMethod.cashOnDelivery,
    ).errors;
    expect(errors(), isEmpty);

    current = ghee(left: 3);
    cart.refreshProducts();
    expect(cart.increaseQuantity(current.id), isFalse);
    expect(errors().single, startsWith('Only 3 left of Buffalo Ghee (250 g)'));
    expect(cart.decreaseQuantity(current.id), isTrue);
    expect(errors(), isEmpty);
    expect(cart.increaseQuantity(current.id), isFalse);

    current = ghee(left: 0, available: false);
    cart.refreshProducts();
    expect(errors().single, contains('out of stock'));
    expect(cart.removeProduct(current.id), isTrue);
    await cart.waitForPendingSaves();
  });
}
