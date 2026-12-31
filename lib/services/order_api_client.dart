import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/combo_offer.dart';
import '../models/customer_address.dart';
import '../models/customer_order.dart';
import '../models/order_cutoff.dart';
import '../app/app_version.dart';
import 'payment_client.dart';

/// The order could not be sent or confirmed (no connection, a
/// server problem, or the customer must sign in again). Retrying
/// the same order later is safe.
class OrderApiException implements Exception {
  final String message;
  const OrderApiException(this.message);

  @override
  String toString() => message;
}

/// The server refused this order (for example a price changed or
/// the total is below the minimum). Sending the same order again
/// will not help: the customer must cancel it and check out again.
class OrderRejectedException implements Exception {
  /// Stable code from the server, e.g. `PRICE_CHANGED`.
  final String code;
  final String message;

  const OrderRejectedException(this.code, this.message);

  bool get isPriceChange => code == 'PRICE_CHANGED';

  /// The catalog on this phone is out of date: a price changed, a
  /// product is sold out, or fewer are left than ordered.
  bool get isCatalogChange =>
      isPriceChange ||
      code == 'NOT_ENOUGH_STOCK' ||
      code == 'PRODUCT_UNAVAILABLE';

  /// A combo offer ended, changed price or is over its limit.
  bool get isComboChange => code == 'COMBO_CHANGED' || code == 'COMBO_LIMIT';

  /// The coupon can no longer be used, or now takes off another amount.
  bool get isCouponChange => code.startsWith('COUPON_');

  @override
  String toString() => message;
}

/// A payment request the server refused, with its stable code:
/// ALREADY_PAID, PAYMENT_WINDOW_CLOSED, ORDER_CANCELLED,
/// NOT_ONLINE_PAYMENT, PAYMENT_IN_PROGRESS or PAYMENT_NOT_OFFERED.
class PaymentRejectedException implements Exception {
  final String code;
  final String message;

  const PaymentRejectedException(this.code, this.message);

  bool get isAlreadyPaid => code == 'ALREADY_PAID';

  @override
  String toString() => message;
}

/// A discount coupon the server accepted for a cart (2026-12-03).
class CouponOffer {
  const CouponOffer({
    required this.code,
    required this.title,
    required this.discountPaise,
    this.automatic = false,
  });

  /// e.g. WELCOME10.
  final String code;

  /// e.g. "10% off your first order".
  final String title;

  /// What it takes off this cart.
  final int discountPaise;

  /// Offered without typing (introductory, subscription...).
  final bool automatic;
}

/// The server will not take this coupon for this cart; [message] says
/// why, for the customer ("This coupon is only for your first order.").
class CouponRefusedException implements Exception {
  const CouponRefusedException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => message;
}

/// What the app needs to open Cashfree's payment screen.
class PaymentSession {
  final String orderId;
  final String paymentSessionId;

  /// "sandbox" (test payments) or "production".
  final String environment;

  const PaymentSession({
    required this.orderId,
    required this.paymentSessionId,
    required this.environment,
  });

  bool get isSandbox => environment != 'production';
}

/// An order's payment, as the server knows it.
class OrderPaymentStatus {
  /// "online" or "cash_on_delivery".
  final String paymentMethod;

  /// due_on_delivery, awaiting_online, paid_online or not_paid.
  final String paymentStatus;

  /// The order status, e.g. "pending" or "cancelled".
  final String orderStatus;

  /// Online orders are cancelled if not paid by this time.
  final DateTime? paymentDueAt;

  /// The short order number, e.g. "SUD0000001" (null from older servers).
  final String? orderRef;

  /// The customer may cancel it now: unpaid and before 9 PM the day
  /// before delivery (server's rule, 2026-11-25).
  final bool canCancel;

  /// A phone order Sudhamrtam placed for the customer: they may ask for
  /// it to be cancelled (Help & Support), not cancel it (2026-12-31).
  final bool canAskToCancel;

  /// A Cash on Delivery order the customer may still pay online, until
  /// its delivery list is fixed (server's rule, 2026-11-26).
  final bool canPayOnline;

  /// A Cash on Delivery order the customer may still put on their milk
  /// bill: subscribers, until its delivery list is fixed (2026-12-31).
  final bool canMoveToMilkBill;

  const OrderPaymentStatus({
    required this.paymentMethod,
    required this.paymentStatus,
    required this.orderStatus,
    this.paymentDueAt,
    this.orderRef,
    this.canCancel = false,
    this.canAskToCancel = false,
    this.canPayOnline = false,
    this.canMoveToMilkBill = false,
    this.parts = const [],
    this.refundDuePaise = 0,
    this.returnUntil,
    this.replacementForRef,
  });

  /// Until when items may be asked to be returned or replaced (24 hours
  /// after delivery, 2026-12-26); null when nothing can be asked now.
  final DateTime? returnUntil;

  /// A free replacement: the order it replaces ("SUD0000123").
  final String? replacementForRef;

  /// Delivered in parts (2026-12-09): each item's day and status; empty
  /// when the order comes all together.
  final List<OrderItemPart> parts;

  /// Paid online, items since cancelled: what is refunded for them.
  final int refundDuePaise;

  bool get isSplit => parts.isNotEmpty;

  bool get isPaid => paymentStatus == 'paid_online';

  /// Paid by UPI at the door (the partner's QR, 2026-11-24).
  bool get isPaidByUpi => paymentStatus == 'paid_upi';
  bool get isAwaitingPayment => paymentStatus == 'awaiting_online';
  bool get isCashOnDelivery => paymentStatus == 'due_on_delivery';
  bool get isCancelledUnpaid => paymentStatus == 'not_paid';

  /// On the monthly milk bill: nothing to pay at the door (2026-12-31).
  bool get isOnMilkBill => paymentStatus == 'on_bill';

  factory OrderPaymentStatus.fromOrderJson(Map<String, dynamic> order) {
    final due = order['payment_due_at'] as String?;
    return OrderPaymentStatus(
      paymentMethod: order['payment_method'] as String,
      paymentStatus: order['payment_status'] as String? ?? 'due_on_delivery',
      orderStatus: order['status'] as String,
      orderRef: order['order_ref'] as String?,
      paymentDueAt: due == null ? null : DateTime.parse(due),
      canCancel: order['can_cancel'] as bool? ?? false,
      canAskToCancel: order['can_ask_to_cancel'] as bool? ?? false,
      canPayOnline: order['can_pay_online'] as bool? ?? false,
      canMoveToMilkBill: order['can_move_to_milk_bill'] as bool? ?? false,
      refundDuePaise: (order['refund_due_paise'] as num?)?.toInt() ?? 0,
      returnUntil: order['return_until'] is String
          ? DateTime.tryParse(order['return_until'] as String)
          : null,
      replacementForRef: order['replacement_for_ref'] as String?,
      parts: [
        for (final i
            in (order['items'] as List? ?? const [])
                .cast<Map<String, dynamic>>())
          if (i['delivery_date'] is String)
            OrderItemPart(
              name: i['product_name'] as String? ?? '',
              unit: i['unit_label'] as String? ?? '',
              quantity: (i['quantity'] as num?)?.toInt() ?? 1,
              deliveryDate: i['delivery_date'] as String,
              status: i['status'] as String? ?? 'pending',
              heldReason: i['held_reason'] as String?,
            ),
      ],
    );
  }
}

/// One item of an order in parts: the day it comes and what happened.
class OrderItemPart {
  const OrderItemPart({
    required this.name,
    required this.unit,
    required this.quantity,
    required this.deliveryDate,
    required this.status,
    this.heldReason,
  });

  final String name;
  final String unit;
  final int quantity;

  /// YYYY-MM-DD.
  final String deliveryDate;

  /// pending, delivered, not_delivered or cancelled.
  final String status;

  /// out_of_stock, supplier_delay or other; null when not held back.
  final String? heldReason;
}

/// The owner's order rules, as published by the server.
class OrderRules {
  final int minimumOrderPaise;

  /// To a flat in a listed society (owner decision 2026-12-11: none,
  /// the milk round is there every day). Null from an older server:
  /// [minimumOrderPaise] everywhere.
  final int? societyMinimumOrderPaise;
  final int deliveryFeePaise;
  final int cutoffHourIst;

  /// The customer may choose a delivery date up to this many days
  /// after today (0: only the earliest).
  final int maxDaysAhead;

  /// e.g. ["cash_on_delivery", "online"].
  final List<String> paymentMethods;

  const OrderRules({
    required this.minimumOrderPaise,
    this.societyMinimumOrderPaise,
    required this.deliveryFeePaise,
    required this.cutoffHourIst,
    this.paymentMethods = const ['cash_on_delivery'],
    this.maxDaysAhead = 0,
  });

  double get minimumOrderRupees => minimumOrderPaise / 100;

  /// The minimum order for delivery to [address], in paise: a flat in
  /// one of Sudhamrtam's societies has its own (none); a typed society
  /// or a house has the usual one. As the server checks it.
  int minimumOrderPaiseFor(CustomerAddress? address) {
    final society = societyMinimumOrderPaise;
    return society != null &&
            address != null &&
            address.societyId != null &&
            !address.isHouse
        ? society
        : minimumOrderPaise;
  }

  /// True when flats in Sudhamrtam's societies have a lower minimum.
  bool get societiesOrderLess =>
      (societyMinimumOrderPaise ?? minimumOrderPaise) < minimumOrderPaise;

  /// Cashfree's checkout works on phones and the website, not in the
  /// Windows app (2026-11-25): there it is Cash on Delivery.
  bool get offersOnlinePayment =>
      paymentMethods.contains('online') && onlinePaymentWorksHere;

  /// The delivery date for an order placed at [now] (India time):
  /// tomorrow before the cut-off, otherwise the day after. With
  /// [cutoffHour] (vegetables) the earlier of the two closes it.
  DateTime deliveryDateFor(DateTime now, {int? cutoffHour}) => deliveryDateAt(
    now,
    cutoffHour != null && cutoffHour < cutoffHourIst
        ? cutoffHour
        : cutoffHourIst,
  );

  /// The dates a customer may choose at [now]: the earliest, then
  /// each day up to [maxDaysAhead] days after today (India time).
  List<DateTime> deliveryDatesFor(DateTime now, {int? cutoffHour}) {
    final earliest = deliveryDateFor(now, cutoffHour: cutoffHour);
    final ist = now.toUtc().add(const Duration(hours: 5, minutes: 30));
    final last = DateTime(ist.year, ist.month, ist.day + maxDaysAhead);
    // The earliest date is always offered.
    final latest = last.isBefore(earliest) ? earliest : last;
    return [
      for (
        var d = earliest;
        !d.isAfter(latest);
        d = DateTime(d.year, d.month, d.day + 1)
      )
        d,
    ];
  }
}

/// Sends orders to the Sudhamrtam server.
///
/// `PUT /v1/orders/{id}` is idempotent: sending the same order
/// (same ID, same content) again returns the order already
/// placed, so a retry can never create a second order.
class OrderApiClient {
  OrderApiClient({
    required String baseUrl,
    required this._token,
    http.Client? httpClient,
    this.timeout = const Duration(seconds: 20),
  }) : _baseUri = Uri.parse(baseUrl.endsWith('/') ? baseUrl : '$baseUrl/'),
       _http = httpClient ?? http.Client();

  final Uri _baseUri;
  final String? Function() _token;
  final http.Client _http;
  final Duration timeout;

  /// Rupees (as shown in the app) to whole paise.
  static int toPaise(double rupees) => (rupees * 100).round();

  /// The request body for [order]. Built only from the order
  /// snapshot, so a retry sends exactly the same request.
  static Map<String, Object?> requestBody(CustomerOrder order) => {
    'client_created_at': order.createdAt.toUtc().toIso8601String(),
    'fulfillment': switch (order.fulfillmentMethod) {
      FulfillmentMethod.delivery => 'delivery',
      FulfillmentMethod.pickup => 'pickup',
    },
    'payment_method': switch (order.paymentMethod) {
      OrderPaymentMethod.cashOnDelivery => 'cash_on_delivery',
      OrderPaymentMethod.online => 'online',
      OrderPaymentMethod.monthlyBill => 'monthly_bill',
    },
    'address_id': order.addressId,
    'recipient_name': order.recipientName,
    'recipient_phone': order.recipientPhone,
    'notes': order.notes,
    // Left out when not chosen, so earlier orders send the same body.
    if (order.deliveryDate != null) 'delivery_date': order.deliveryDate,
    // Left out when billed to the delivery address (2026-11-26).
    if (order.billingAddressId != null)
      'billing_address_id': order.billingAddressId,
    // A coupon and what it took off when the customer saw the total
    // (2026-12-03); left out without one, so earlier orders send the
    // same body.
    if (order.couponCode != null) ...{
      'coupon_code': order.couponCode,
      'coupon_discount_paise': order.couponDiscountPaise,
    },
    'items': [
      for (final item in order.items)
        if (!isComboProductId(item.productId))
          {
            'product_id': item.productId,
            'quantity': item.quantity,
            'unit_price_paise': toPaise(item.unitPrice),
          },
    ],
    // Combo offers: the server checks each one and its price again.
    // Left out without combos, so earlier orders send the same body.
    if (order.items.any((i) => isComboProductId(i.productId)))
      'combos': [
        for (final item in order.items)
          if (isComboProductId(item.productId))
            {
              'combo_id': comboIdOf(item.productId),
              'quantity': item.quantity,
              'price_paise': toPaise(item.unitPrice),
            },
      ],
  };

  /// The coupon for a cart of products worth [subtotalPaise]: the one
  /// with [code], or without a code the automatic one that saves most
  /// (null: none). Throws [CouponRefusedException] when the code cannot
  /// be used, [OrderApiException] when the server cannot be reached.
  /// [addressId]: the delivery address, for coupons limited to routes or
  /// communities (2026-12-08); null for pickup (the default address).
  Future<CouponOffer?> checkCoupon({
    String? code,
    required int subtotalPaise,
    required bool hasCombos,
    String? addressId,
  }) async {
    Future<http.Response> ask({required bool withAddress}) => _send(
      'POST',
      'v1/coupons/check',
      body: {
        'code': ?code,
        'subtotal_paise': subtotalPaise,
        'has_combos': hasCombos,
        if (withAddress) 'address_id': ?addressId,
      },
    );
    var response = await ask(withAddress: true);
    // A server before 2026-12-08 refuses the address (400): ask
    // without it; the order is checked for its address anyway.
    if (response.statusCode == 400 && addressId != null) {
      response = await ask(withAddress: false);
    }
    Map<String, dynamic>? json;
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map<String, dynamic>) json = decoded;
    } catch (_) {
      // Not JSON.
    }
    final status = response.statusCode;
    if (status == 200 && json != null) {
      final coupon = json['coupon'];
      if (coupon is! Map) return null;
      return CouponOffer(
        code: coupon['code'] as String,
        title: coupon['title'] as String,
        discountPaise: (json['discount_paise'] as num).toInt(),
        automatic: coupon['automatic'] as bool? ?? false,
      );
    }
    if (status == 422 && json?['error'] is String) {
      throw CouponRefusedException(
        json!['error'] as String,
        json['message'] as String? ?? 'This coupon cannot be used.',
      );
    }
    if (status == 401) {
      throw const OrderApiException('Please sign in again to use a coupon.');
    }
    // An older server without coupons, or a problem there.
    if (status == 404) {
      throw const CouponRefusedException(
        'COUPON_NOT_FOUND',
        'This coupon code is not valid.',
      );
    }
    throw OrderApiException(
      'Could not check the coupon right now (error $status). '
      'Please try again.',
    );
  }

  /// Places [order] (or confirms it was already placed); returns the
  /// server's short order number ("SUD0000001"), if it gave one.
  ///
  /// Throws [OrderRejectedException] if the server refuses it, and
  /// [OrderApiException] if it could not be confirmed.
  Future<String?> placeOrder(CustomerOrder order) async {
    if (order.addressId == null) {
      throw const OrderRejectedException(
        'ADDRESS_NOT_FOUND',
        'Please choose one of your saved delivery addresses.',
      );
    }

    final response = await _send(
      'PUT',
      'v1/orders/${order.id}',
      body: requestBody(order),
      // Which app placed it, for the staff's order life cycle
      // (2026-12-24); not part of the order, so retries match.
      headers: paymentClientHeaders(),
    );

    if (response.statusCode == 200 || response.statusCode == 201) {
      try {
        final json = jsonDecode(utf8.decode(response.bodyBytes));
        final placed = json is Map ? json['order'] : null;
        final ref = placed is Map ? placed['order_ref'] : null;
        return ref is String ? ref : null;
      } catch (_) {
        return null; // Placed; the number shows later.
      }
    }
    throw _failure(response);
  }

  /// Whether the server has this order. Throws
  /// [OrderApiException] when that cannot be checked.
  Future<bool> orderExists(String orderId) async {
    final response = await _send('GET', 'v1/orders/$orderId');

    if (response.statusCode == 200) return true;
    if (response.statusCode == 404) return false;

    final failure = _failure(response);
    throw failure is OrderApiException
        ? failure
        : OrderApiException('Could not check the order: $failure');
  }

  /// The owner's order rules (public, no sign-in needed).
  Future<OrderRules> fetchRules() async {
    final http.Response response;
    try {
      response = await _http
          .get(_baseUri.resolve('v1/order-rules'))
          .timeout(timeout);
    } catch (_) {
      throw const OrderApiException('Could not load the order rules.');
    }

    try {
      final json = jsonDecode(utf8.decode(response.bodyBytes)) as Map;
      return OrderRules(
        minimumOrderPaise: json['minimum_order_paise'] as int,
        societyMinimumOrderPaise: json['society_minimum_order_paise'] as int?,
        deliveryFeePaise: json['delivery_fee_paise'] as int,
        cutoffHourIst: json['cutoff_hour_ist'] as int,
        maxDaysAhead: json['max_days_ahead'] as int? ?? 0,
        paymentMethods: [
          for (final method in (json['payment_methods'] as List? ?? const []))
            method as String,
        ],
      );
    } catch (_) {
      throw const OrderApiException('Could not load the order rules.');
    }
  }

  /// Starts (or resumes) paying for an online order.
  Future<PaymentSession> startPayment(String orderId) async {
    final response = await _send(
      'POST',
      'v1/orders/$orderId/payment',
      headers: paymentClientHeaders(),
    );
    final json = _paymentJson(response);
    return PaymentSession(
      orderId: json['order_id'] as String,
      paymentSessionId: json['payment_session_id'] as String,
      environment: json['environment'] as String,
    );
  }

  /// Tells Sudhamrtam why a payment did not go through (owner request
  /// 2026-12-25: failures inside the payment screen never reached the
  /// server). Never fails: the customer is not bothered if it does.
  Future<void> reportPaymentFailure(String orderId, String message) async {
    try {
      await _send(
        'POST',
        'v1/orders/$orderId/payment/failure',
        body: {
          'message': failureReportText(message),
          'app_version': appVersion,
        },
        headers: paymentClientHeaders(),
      );
    } catch (_) {
      // Not told: the payment still shows as not paid.
    }
  }

  /// Asks the server to check the payment with Cashfree.
  Future<OrderPaymentStatus> checkPayment(String orderId) async {
    final response = await _send('POST', 'v1/orders/$orderId/payment/check');
    return OrderPaymentStatus.fromOrderJson(
      _paymentJson(response)['order'] as Map<String, dynamic>,
    );
  }

  /// The customer cancels an unpaid order (2026-11-25).
  Future<OrderPaymentStatus> cancelOrder(String orderId) async {
    final response = await _send('POST', 'v1/orders/$orderId/cancel');
    return OrderPaymentStatus.fromOrderJson(
      _paymentJson(response)['order'] as Map<String, dynamic>,
    );
  }

  /// Puts a Cash on Delivery order on the customer's monthly milk bill
  /// (`POST /v1/orders/{id}/milk-bill`, 2026-12-31).
  Future<OrderPaymentStatus> moveToMilkBill(String orderId) async {
    final response = await _send('POST', 'v1/orders/$orderId/milk-bill');
    return OrderPaymentStatus.fromOrderJson(
      _paymentJson(response)['order'] as Map<String, dynamic>,
    );
  }

  /// The payment methods this customer can choose (`GET
  /// /v1/me/payment-methods`): also "monthly_bill" with a milk
  /// subscription (2026-12-31).
  Future<List<String>> fetchMyPaymentMethods() async {
    final response = await _send('GET', 'v1/me/payment-methods');
    final list = _paymentJson(response)['payment_methods'] as List? ?? const [];
    return [
      for (final m in list)
        if (m is String) m,
    ];
  }

  /// Changes an unpaid online order to Cash on Delivery.
  Future<OrderPaymentStatus> switchToCashOnDelivery(String orderId) async {
    final response = await _send(
      'POST',
      'v1/orders/$orderId/payment/cash-on-delivery',
    );
    return OrderPaymentStatus.fromOrderJson(
      _paymentJson(response)['order'] as Map<String, dynamic>,
    );
  }

  /// The order's payment as the server has it, without asking
  /// Cashfree.
  Future<OrderPaymentStatus> fetchPaymentStatus(String orderId) async {
    final response = await _send('GET', 'v1/orders/$orderId');
    return OrderPaymentStatus.fromOrderJson(
      _paymentJson(response)['order'] as Map<String, dynamic>,
    );
  }

  /// The bill messages for this order's receipt (`GET
  /// /v1/orders/{id}/receipt-messages`, 2026-12-29): wishes or offers
  /// set by Sudhamrtam, at most two.
  Future<List<String>> fetchReceiptMessages(String orderId) async {
    final response = await _send('GET', 'v1/orders/$orderId/receipt-messages');
    final list = _paymentJson(response)['messages'] as List? ?? const [];
    return [
      for (final m in list)
        if (m is String) m,
    ];
  }

  /// The customer's recent orders as the server sends them (`GET
  /// /v1/orders`, newest first), also those placed on another phone,
  /// the website or by staff.
  Future<List<Map<String, dynamic>>> fetchOrdersJson() async {
    final response = await _send('GET', 'v1/orders');
    final orders = _paymentJson(response)['orders'] as List? ?? const [];
    return orders.cast<Map<String, dynamic>>();
  }

  /// The payment status of each order in [orders] (from
  /// [fetchOrdersJson]), by order ID.
  static Map<String, OrderPaymentStatus> paymentStatusesOf(
    List<Map<String, dynamic>> orders,
  ) => {
    for (final order in orders)
      order['id'] as String: OrderPaymentStatus.fromOrderJson(order),
  };

  static Map<String, dynamic> _paymentJson(http.Response response) {
    Map<String, dynamic>? json;
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map<String, dynamic>) json = decoded;
    } catch (_) {
      // Not JSON.
    }

    final status = response.statusCode;
    if (status == 200 && json != null) return json;

    if (status == 401) {
      throw const OrderApiException('Please sign in again to pay.');
    }

    final code = json?['error'] as String?;
    final message = json?['message'] as String?;
    if (code != null && status >= 400 && status < 500 || status == 503) {
      throw PaymentRejectedException(
        code ?? 'PAYMENT_NOT_OFFERED',
        message ?? 'Online payment is not available right now.',
      );
    }

    throw OrderApiException(
      message ??
          'The payment service did not respond (error $status). '
              'Please try again.',
    );
  }

  Future<http.Response> _send(
    String method,
    String path, {
    Map<String, Object?>? body,
    Map<String, String> headers = const {},
  }) async {
    final token = _token();
    if (token == null) {
      throw const OrderApiException('Please sign in to place your order.');
    }

    final request = http.Request(method, _baseUri.resolve(path))
      ..headers.addAll(headers)
      ..headers['authorization'] = 'Bearer $token';
    if (body != null) {
      request.headers['content-type'] = 'application/json';
      request.body = jsonEncode(body);
    }

    try {
      return await http.Response.fromStream(
        await _http.send(request).timeout(timeout),
      ).timeout(timeout);
    } on TimeoutException {
      throw const OrderApiException(
        'Sudhamrtam did not respond. Your order is kept; please try again.',
      );
    } catch (_) {
      throw const OrderApiException(
        'No internet connection. Your order is kept; please try again.',
      );
    }
  }

  static Exception _failure(http.Response response) {
    String? code;
    String? message;
    try {
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      if (json is Map) {
        code = json['error'] as String?;
        message = json['message'] as String?;
      }
    } catch (_) {
      // Not JSON.
    }

    final status = response.statusCode;

    if (status == 401) {
      return const OrderApiException(
        'Please sign in again to place your order.',
      );
    }

    // 400/409/422: the server refused this exact order.
    if (status == 400 || status == 409 || status == 422) {
      return OrderRejectedException(
        code ?? 'INVALID_ORDER',
        message ?? 'Sudhamrtam could not accept this order.',
      );
    }

    return OrderApiException(
      'Sudhamrtam could not take the order right now (error $status). '
      'Your order is kept; please try again.',
    );
  }
}

/// Whether this device can open Cashfree's checkout: phones and the
/// website, not the Windows desktop app.
bool get onlinePaymentWorksHere =>
    kIsWeb ||
    defaultTargetPlatform == TargetPlatform.android ||
    defaultTargetPlatform == TargetPlatform.iOS;
