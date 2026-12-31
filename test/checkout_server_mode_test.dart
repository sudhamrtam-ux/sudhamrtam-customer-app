import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:sudhamrtam_customer_app/app/sudhamrtam_app.dart';
import 'package:sudhamrtam_customer_app/database/customer_address_database_service.dart';
import 'package:sudhamrtam_customer_app/database/customer_profile_database_service.dart';
import 'package:sudhamrtam_customer_app/database/milk_database_service.dart';
import 'package:sudhamrtam_customer_app/features/checkout/checkout_order_session.dart';
import 'package:sudhamrtam_customer_app/features/checkout/checkout_screen.dart';
import 'package:sudhamrtam_customer_app/features/checkout/durable_checkout_coordinator.dart';
import 'package:sudhamrtam_customer_app/models/cart_manager.dart';
import 'package:sudhamrtam_customer_app/models/customer_address.dart';
import 'package:sudhamrtam_customer_app/models/customer_order.dart';
import 'package:sudhamrtam_customer_app/models/order_cutoff.dart';
import 'package:sudhamrtam_customer_app/models/product.dart';
import 'package:sudhamrtam_customer_app/services/account_sync_service.dart';
import 'package:sudhamrtam_customer_app/services/order_api_client.dart';
import 'package:sudhamrtam_customer_app/services/phone_auth_service.dart';

const testProduct = Product(
  id: 'test_milk',
  name: 'Test Milk',
  category: 'Fresh Dairy',
  description: 'Widget test product.',
  price: 50,
  unit: '1 L',
  icon: Icons.local_drink_outlined,
);

const rules = OrderRules(
  minimumOrderPaise: 20000,
  deliveryFeePaise: 0,
  cutoffHourIst: 21,
);

class FakeAuth implements PhoneAuthGateway {
  AuthUser? user;

  @override
  AuthUser? get currentUser => user;

  @override
  Stream<AuthUser?> authStateChanges() => const Stream.empty();

  @override
  Future<PhoneCodeRequest> requestCode(String p, {int? resendToken}) =>
      throw UnimplementedError();

  @override
  Future<AuthUser> confirmCode(String v, String c) =>
      throw UnimplementedError();

  @override
  Future<void> signOut() async => user = null;
}

/// Records orders; can refuse the next one like the server would.
class FakeCoordinator extends DurableCheckoutCoordinator {
  final List<CustomerOrder> received = [];
  Object? failNext;

  @override
  Future<CustomerOrder> submitPreparedOrder({
    required CustomerOrder order,
    required CartManager cart,
  }) async {
    received.add(order);
    final failure = failNext;
    if (failure != null) {
      failNext = null;
      cart.beginCheckoutRecoveryLock();
      throw failure;
    }
    cart.endCheckoutRecoveryLock();
    return order;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final databaseService = MilkDatabaseService.instance;
  late Directory directory;
  late FakeCoordinator coordinator;
  late FakeAuth auth;

  setUpAll(() async {
    sqfliteFfiInit();
    directory = await Directory.systemTemp.createTemp('sudhamrtam_srv_ui_');
    databaseService.configureForTesting(
      factory: databaseFactoryFfi,
      databasePath: '${directory.path}${Platform.pathSeparator}ui.db',
    );
    await sudhamrtamCart.initialize();
  });

  tearDownAll(() async {
    await sudhamrtamCart.waitForPendingSaves();
    await databaseService.close();
    databaseService.resetTestingConfiguration();
    await directory.delete(recursive: true);
  });

  Future<void> setUpAddress({
    required String? areaId,
    bool onMap = true,
    bool withOffice = false,
    String? societyId,
  }) async {
    await CustomerProfileDatabaseService.instance.saveSyncedProfile(
      customerId: AccountSyncService.localCustomerId,
      fullName: 'Asha',
    );
    final now = DateTime(2026, 11, 7);
    await CustomerAddressDatabaseService.instance.replaceAllAddresses(
      AccountSyncService.localCustomerId,
      [
        CustomerAddress(
          id: 'home_1',
          customerId: AccountSyncService.localCustomerId,
          areaId: areaId,
          label: 'Home',
          recipientName: 'Asha',
          phoneNumber: '9876543210',
          addressLine1: 'Flat 1',
          societyId: societyId,
          block: societyId == null ? null : 'Tower 1',
          flat: societyId == null ? null : '101',
          landmark: '',
          city: 'Hyderabad',
          state: 'Telangana',
          postalCode: '500090',
          latitude: onMap ? 17.5 : null,
          longitude: onMap ? 78.4 : null,
          isDefault: true,
          createdAt: now,
          updatedAt: now,
        ),
        if (withOffice)
          CustomerAddress(
            id: 'office_1',
            customerId: AccountSyncService.localCustomerId,
            areaId: areaId,
            label: 'Office',
            recipientName: 'Asha Enterprises',
            phoneNumber: '9876543210',
            addressLine1: 'Plot 7, Industrial Estate',
            landmark: '',
            city: 'Hyderabad',
            state: 'Telangana',
            postalCode: '500090',
            latitude: 17.5,
            longitude: 78.4,
            createdAt: now,
            updatedAt: now,
          ),
      ],
    );
  }

  Future<void> setCart(int quantity) async {
    sudhamrtamCart.endCheckoutRecoveryLock();
    sudhamrtamCart.clearCart();
    expect(sudhamrtamCart.addProduct(testProduct, quantity: quantity), isTrue);
    await sudhamrtamCart.waitForPendingSaves();
  }

  setUp(() async {
    coordinator = FakeCoordinator();
    auth = FakeAuth()
      ..user = const AuthUser(uid: 'c1', phoneNumber: '+919999900001');
    await setCart(4); // ₹200
  });

  Future<void> pump(
    WidgetTester tester, {
    OrderRules serverRules = rules,
    CouponCheck? checkCoupon,
    List<String>? myPaymentMethods,
  }) async {
    tester.view.physicalSize = const Size(1200, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: CheckoutScreen(
          enableTestOrders: false, // like a release build
          sendsToServer: true,
          coordinator: coordinator,
          auth: auth,
          loadRules: () async => serverRules,
          checkCoupon: checkCoupon,
          loadMyPaymentMethods: myPaymentMethods == null
              ? null
              : () async => myPaymentMethods,
          orderSession: CheckoutOrderSession(
            loadPendingOrder: () async => null,
          ),
        ),
      ),
    );
    // Addresses load from SQLite on a real thread.
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
  }

  Finder button(String label) => find.ancestor(
    of: find.text(label),
    matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
  );

  bool isEnabled(WidgetTester tester, String label) =>
      tester.widget<ButtonStyleButton>(button(label)).onPressed != null;

  testWidgets('a signed-in customer can place a real order', (tester) async {
    await tester.runAsync(() => setUpAddress(areaId: 'nizampet'));
    await pump(tester);

    expect(find.text('Store Pickup'), findsNothing);
    expect(find.text('Online Payment'), findsNothing);
    expect(find.text('Cash on Delivery'), findsWidgets);
    expect(find.byKey(const Key('serverRequirements')), findsNothing);
    expect(isEnabled(tester, 'Place Order'), isTrue);

    await tester.tap(button('Place Order'));
    await tester.pump();

    final order = coordinator.received.single;
    expect(order.addressId, 'home_1');
    expect(order.fulfillmentMethod, FulfillmentMethod.delivery);
    expect(order.paymentMethod, OrderPaymentMethod.cashOnDelivery);
  });

  testWidgets('billing: same as delivery, or another saved address '
      '(2026-11-26)', (tester) async {
    await tester.runAsync(
      () => setUpAddress(areaId: 'nizampet', withOffice: true),
    );
    await pump(tester);

    final same = find.byKey(const Key('billing-same'));
    await tester.ensureVisible(same);
    expect(tester.widget<CheckboxListTile>(same).value, isTrue);
    expect(find.byKey(const Key('billing-address')), findsNothing);

    // Untick: the other saved address is offered and chosen.
    await tester.tap(same);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('billing-address')), findsOneWidget);
    expect(find.textContaining('Office: Asha Enterprises'), findsOneWidget);

    await tester.tap(button('Place Order'));
    await tester.pump();
    final order = coordinator.received.single;
    expect(order.addressId, 'home_1');
    expect(order.billingAddressId, 'office_1');
    expect(order.billingName, 'Asha Enterprises');
  });

  testWidgets('the customer chooses the delivery date (morning)', (
    tester,
  ) async {
    await tester.runAsync(() => setUpAddress(areaId: 'nizampet'));
    const monthly = OrderRules(
      minimumOrderPaise: 20000,
      deliveryFeePaise: 0,
      cutoffHourIst: 21,
      maxDaysAhead: 30,
    );
    await pump(tester, serverRules: monthly);

    expect(find.text('Delivery Date'), findsOneWidget);
    final dates = monthly.deliveryDatesFor(DateTime.now());
    expect(find.text('Earliest delivery'), findsOneWidget);

    // A calendar pops up; typed here, as the month shown depends on
    // today.
    final pick = dates[20];
    await tester.ensureVisible(find.byKey(const Key('delivery-date-pick')));
    await tester.tap(find.byKey(const Key('delivery-date-pick')));
    await tester.pumpAndSettle();
    expect(find.text('Delivery date (morning)'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pumpAndSettle();
    String two(int n) => n.toString().padLeft(2, '0');
    await tester.enterText(
      find.byType(TextField).last,
      '${two(pick.month)}/${two(pick.day)}/${pick.year}',
    );
    await tester.tap(find.text('Choose'));
    await tester.pumpAndSettle();
    expect(find.text('Your chosen date'), findsOneWidget);

    await tester.tap(button('Place Order'));
    await tester.pump();
    final iso =
        '${pick.year}-${pick.month.toString().padLeft(2, '0')}-'
        '${pick.day.toString().padLeft(2, '0')}';
    expect(coordinator.received.single.deliveryDate, iso);
  });

  testWidgets('vegetables in the cart move the earliest date', (tester) async {
    await tester.runAsync(() => setUpAddress(areaId: 'nizampet'));
    // Hours that do not depend on the time of the test: the shop never
    // closes today, the vegetables already have.
    const open = OrderRules(
      minimumOrderPaise: 20000,
      deliveryFeePaise: 0,
      cutoffHourIst: 24,
      maxDaysAhead: 30,
    );
    const tomato = Product(
      id: 'tomato',
      name: 'Tomato',
      category: 'Vegetables',
      description: '',
      price: 20,
      unit: '500 g',
      icon: Icons.eco_outlined,
      cutoffHourIst: 0,
    );
    String shown(DateTime d) => shortDayText(d);
    String? date() =>
        tester.widget<Text>(find.byKey(const Key('delivery-date-shown'))).data;

    await pump(tester, serverRules: open);
    final dates = open.deliveryDatesFor(DateTime.now());
    expect(date(), shown(dates.first));
    expect(find.byKey(const Key('cart-cutoff-notice')), findsNothing);

    await tester.runAsync(() async {
      expect(sudhamrtamCart.addProduct(tomato), isTrue);
      await sudhamrtamCart.waitForPendingSaves();
    });
    await tester.pumpAndSettle();
    expect(date(), shown(dates[1]));
    expect(find.textContaining('the whole order comes on'), findsOneWidget);

    // The earliest date is left to the server, as without vegetables.
    await tester.tap(button('Place Order'));
    await tester.pump();
    expect(coordinator.received.single.deliveryDate, isNull);
  });

  testWidgets('without a choice the earliest date is used', (tester) async {
    await tester.runAsync(() => setUpAddress(areaId: 'nizampet'));
    await pump(tester);
    // An older server: no date to choose.
    expect(find.text('Delivery Date'), findsNothing);
    await tester.tap(button('Place Order'));
    await tester.pump();
    expect(coordinator.received.single.deliveryDate, isNull);
  });

  testWidgets('online payment is offered when the server takes it', (
    tester,
  ) async {
    await tester.runAsync(() => setUpAddress(areaId: 'nizampet'));
    await pump(
      tester,
      serverRules: const OrderRules(
        minimumOrderPaise: 20000,
        deliveryFeePaise: 0,
        cutoffHourIst: 21,
        paymentMethods: ['cash_on_delivery', 'online'],
      ),
    );

    expect(find.text('Pay Online'), findsOneWidget);
    await tester.tap(find.text('Pay Online'));
    await tester.pump();

    expect(isEnabled(tester, 'Place Order & Pay'), isTrue);
    await tester.tap(button('Place Order & Pay'));
    await tester.pump();

    final order = coordinator.received.single;
    expect(order.paymentMethod, OrderPaymentMethod.online);
    expect(order.addressId, 'home_1');
  });

  testWidgets('online payment is hidden when the server does not take it', (
    tester,
  ) async {
    await tester.runAsync(() => setUpAddress(areaId: 'nizampet'));
    await pump(tester);

    expect(find.text('Pay Online'), findsNothing);
  });

  testWidgets('subscribers may put the order on the milk bill (2026-12-31)', (
    tester,
  ) async {
    await tester.runAsync(() => setUpAddress(areaId: 'nizampet'));
    await pump(
      tester,
      myPaymentMethods: const ['cash_on_delivery', 'monthly_bill'],
    );

    expect(find.text('Add to my milk bill'), findsOneWidget);
    await tester.tap(find.text('Add to my milk bill'));
    await tester.pump();
    expect(
      find.text(
        'Your order is sent to Sudhamrtam. It goes on your monthly milk bill.',
      ),
      findsOneWidget,
    );

    await tester.tap(button('Place Order'));
    await tester.pump();
    expect(
      coordinator.received.single.paymentMethod,
      OrderPaymentMethod.monthlyBill,
    );
  });

  testWidgets('without a milk subscription there is no milk bill choice', (
    tester,
  ) async {
    await tester.runAsync(() => setUpAddress(areaId: 'nizampet'));
    await pump(tester, myPaymentMethods: const ['cash_on_delivery']);
    expect(find.text('Add to my milk bill'), findsNothing);
  });

  testWidgets('signing in is required', (tester) async {
    auth.user = null;
    await tester.runAsync(() => setUpAddress(areaId: 'nizampet'));
    await pump(tester);

    expect(
      find.text('Sign in with your mobile number to place your order.'),
      findsOneWidget,
    );
    expect(isEnabled(tester, 'Place Order'), isFalse);
  });

  testWidgets('the address needs a delivery area', (tester) async {
    await tester.runAsync(() => setUpAddress(areaId: null));
    await pump(tester);

    expect(find.text('Edit address'), findsOneWidget);
    expect(isEnabled(tester, 'Place Order'), isFalse);
  });

  testWidgets('the address must be marked on the map', (tester) async {
    // Owner decision 2026-11-16: the partner navigates to the spot.
    await tester.runAsync(() => setUpAddress(areaId: 'nizampet', onMap: false));
    await pump(tester);

    expect(
      find.text(
        'Mark this address on the map so our delivery partner '
        'can reach you.',
      ),
      findsOneWidget,
    );
    expect(find.text('Add location'), findsOneWidget);
    expect(isEnabled(tester, 'Place Order'), isFalse);
  });

  testWidgets('orders below ₹200 cannot be placed', (tester) async {
    await tester.runAsync(() async {
      await setUpAddress(areaId: 'nizampet');
      await setCart(3); // ₹150
    });
    await pump(tester);

    expect(
      find.textContaining('The minimum order for delivery is ₹200. Add ₹50.00'),
      findsOneWidget,
    );
    expect(isEnabled(tester, 'Place Order'), isFalse);
  });

  testWidgets('no minimum to a flat in one of our societies (2026-12-11)', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await setUpAddress(areaId: 'nizampet', societyId: 'flora');
      await setCart(3); // ₹150
    });
    await pump(
      tester,
      serverRules: const OrderRules(
        minimumOrderPaise: 20000,
        societyMinimumOrderPaise: 0,
        deliveryFeePaise: 0,
        cutoffHourIst: 21,
      ),
    );

    expect(find.textContaining('The minimum order'), findsNothing);
    expect(isEnabled(tester, 'Place Order'), isTrue);
  });

  testWidgets('a refused order can be cancelled, keeping the cart', (
    tester,
  ) async {
    await tester.runAsync(() => setUpAddress(areaId: 'nizampet'));
    coordinator.failNext = const OrderRejectedException(
      'PRODUCT_UNAVAILABLE',
      'Some products are not available right now.',
    );
    await pump(tester);

    await tester.tap(button('Place Order'));
    await tester.pump();

    expect(
      find.text('Some products are not available right now.'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('cancelRejectedOrder')), findsOneWidget);
    expect(sudhamrtamCart.isCheckoutRecoveryLocked, isTrue);
  });

  testWidgets('a connection problem offers a retry of the same order', (
    tester,
  ) async {
    await tester.runAsync(() => setUpAddress(areaId: 'nizampet'));
    coordinator.failNext = const OrderApiException(
      'No internet connection. Your order is kept; please try again.',
    );
    await pump(tester);

    await tester.tap(button('Place Order'));
    await tester.pump();

    expect(find.byKey(const Key('cancelRejectedOrder')), findsNothing);
    expect(isEnabled(tester, 'Retry Order'), isTrue);

    await tester.tap(button('Retry Order'));
    await tester.pump();

    expect(coordinator.received, hasLength(2));
    expect(coordinator.received[1].id, coordinator.received[0].id);
  });

  group('discount coupons (2026-12-03)', () {
    /// Like the server: WELCOME10 (10%) is automatic; SAVE30 is typed
    /// (₹30 off orders of ₹150 or more); others are not valid.
    late List<String?> asked;
    late List<String?> askedFor;
    late bool welcomeOffered;
    Future<CouponOffer?> fakeCheck({
      String? code,
      required int subtotalPaise,
      required bool hasCombos,
      String? addressId,
    }) async {
      asked.add(code);
      askedFor.add(addressId);
      if (code == null) {
        return welcomeOffered
            ? CouponOffer(
                code: 'WELCOME10',
                title: '10% off your first order',
                discountPaise: subtotalPaise ~/ 10,
                automatic: true,
              )
            : null;
      }
      if (code == 'SAVE30') {
        if (subtotalPaise < 15000) {
          throw const CouponRefusedException(
            'COUPON_MIN_ORDER',
            'Add ₹50 more to use this coupon (orders of ₹150 or more).',
          );
        }
        return const CouponOffer(
          code: 'SAVE30',
          title: '₹30 off',
          discountPaise: 3000,
        );
      }
      throw const CouponRefusedException(
        'COUPON_NOT_FOUND',
        'This coupon code is not valid.',
      );
    }

    setUp(() {
      asked = [];
      askedFor = [];
      welcomeOffered = true;
    });

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
    }

    testWidgets('an automatic coupon is applied and goes with the order', (
      tester,
    ) async {
      await tester.runAsync(() => setUpAddress(areaId: 'nizampet'));
      await pump(tester, checkCoupon: fakeCheck);
      await settle(tester);

      expect(asked, [null]);
      // Checked for the delivery address: coupons can be for some
      // routes or communities only (2026-12-08).
      expect(askedFor, ['home_1']);
      expect(find.text('WELCOME10 applied · you save ₹20.00'), findsOneWidget);
      expect(find.text('10% off your first order'), findsOneWidget);
      expect(find.text('Coupon WELCOME10'), findsOneWidget);
      expect(find.text('₹180.00'), findsOneWidget); // Total to pay

      await tester.tap(button('Place Order'));
      await tester.pump();
      final order = coordinator.received.single;
      expect(order.couponCode, 'WELCOME10');
      expect(order.couponTitle, '10% off your first order');
      expect(order.couponDiscountPaise, 2000);
      expect(OrderApiClient.requestBody(order)['coupon_discount_paise'], 2000);
    });

    testWidgets('another delivery address: the coupon is checked again', (
      tester,
    ) async {
      await tester.runAsync(
        () => setUpAddress(areaId: 'nizampet', withOffice: true),
      );
      await pump(tester, checkCoupon: fakeCheck);
      await settle(tester);
      expect(askedFor, ['home_1']);

      final office = find.textContaining('Plot 7, Industrial Estate');
      await tester.ensureVisible(office.first);
      await tester.tap(office.first);
      await settle(tester);
      expect(askedFor, ['home_1', 'office_1']);
    });

    testWidgets('removed: not offered again, the order has none', (
      tester,
    ) async {
      await tester.runAsync(() => setUpAddress(areaId: 'nizampet'));
      await pump(tester, checkCoupon: fakeCheck);
      await settle(tester);

      await tester.tap(find.byKey(const Key('coupon-remove')));
      await settle(tester);
      expect(find.byKey(const Key('coupon-applied')), findsNothing);
      expect(find.byKey(const Key('coupon-code-field')), findsOneWidget);

      // The cart changes: still not offered again.
      await tester.runAsync(() => setCart(5));
      await settle(tester);
      expect(find.byKey(const Key('coupon-applied')), findsNothing);
      expect(asked, [null]);

      await tester.tap(button('Place Order'));
      await tester.pump();
      expect(coordinator.received.single.couponCode, isNull);
      expect(
        OrderApiClient.requestBody(coordinator.received.single)
            .containsKey('coupon_code'),
        isFalse,
      );
    });

    testWidgets('a typed code: refused with the reason, then applied, and '
        'checked again when the cart changes', (tester) async {
      welcomeOffered = false;
      await tester.runAsync(() => setUpAddress(areaId: 'nizampet'));
      await pump(tester, checkCoupon: fakeCheck);
      await settle(tester);
      expect(find.byKey(const Key('coupon-applied')), findsNothing);

      await tester.enterText(
        find.byKey(const Key('coupon-code-field')),
        'nope',
      );
      await tester.tap(find.byKey(const Key('coupon-apply')));
      await settle(tester);
      expect(find.text('This coupon code is not valid.'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('coupon-code-field')),
        'save30',
      );
      await tester.tap(find.byKey(const Key('coupon-apply')));
      await settle(tester);
      expect(asked.last, 'SAVE30');
      expect(find.text('SAVE30 applied · you save ₹30.00'), findsOneWidget);
      expect(find.text('₹170.00'), findsOneWidget);

      // Fewer products: below its minimum, so it comes off with why.
      await tester.runAsync(() => setCart(2));
      await settle(tester);
      expect(find.byKey(const Key('coupon-applied')), findsNothing);
      expect(
        find.text('Add ₹50 more to use this coupon (orders of ₹150 or more).'),
        findsOneWidget,
      );
    });

    testWidgets('a retry sends the same order with its coupon', (tester) async {
      await tester.runAsync(() => setUpAddress(areaId: 'nizampet'));
      coordinator.failNext = const OrderApiException(
        'No internet connection. Your order is kept; please try again.',
      );
      await pump(tester, checkCoupon: fakeCheck);
      await settle(tester);

      await tester.tap(button('Place Order'));
      await tester.pump();
      // Locked to the prepared order: its coupon, which cannot be removed.
      expect(find.byKey(const Key('coupon-remove')), findsNothing);
      expect(find.text('WELCOME10 applied · you save ₹20.00'), findsOneWidget);

      await tester.tap(button('Retry Order'));
      await tester.pump();
      expect(coordinator.received, hasLength(2));
      expect(coordinator.received[1].id, coordinator.received[0].id);
      expect(coordinator.received[1].couponDiscountPaise, 2000);
    });
  });
}
