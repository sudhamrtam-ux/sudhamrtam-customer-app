import 'order_item.dart';

/// How the customer receives the order.
enum FulfillmentMethod { delivery, pickup }

/// Customer's selected payment method. [monthlyBill]: on the monthly
/// milk bill, for customers with a milk subscription (2026-12-31).
enum OrderPaymentMethod { online, cashOnDelivery, monthlyBill }

/// Current lifecycle status of an order.
enum OrderStatus {
  pending,
  confirmed,
  preparing,
  outForDelivery,
  readyForPickup,
  delivered,
  pickedUp,

  /// The delivery person could not deliver it (from the server).
  notDelivered,
  cancelled,
}

/// Represents a Sudhamrtam customer order.
///
/// This model holds order data only.
/// Database storage and payment processing will be
/// implemented in later steps.
class CustomerOrder {
  final String id;
  final DateTime createdAt;
  final List<OrderItem> items;
  final FulfillmentMethod fulfillmentMethod;
  final OrderPaymentMethod paymentMethod;
  final OrderStatus status;

  // Required for delivery orders.
  final String? deliveryAddress;

  // Delivery contact captured at checkout (schema v8).
  // Null for pickup orders and for delivery orders
  // saved before v8.
  final String? recipientName;
  final String? recipientPhone;

  // The saved address the order goes to (schema v11). The server
  // needs it to check the delivery area. Null for orders placed
  // before v11 and for orders saved on the phone only.
  final String? addressId;

  // Optional customer instructions.
  final String? notes;

  // The delivery date the customer chose, YYYY-MM-DD (schema v20).
  // Null: the earliest date (and for orders placed before v20).
  final String? deliveryDate;

  // Billed to another saved address (schema v23, owner request
  // 2026-11-26). Null: the same as the delivery address.
  final String? billingAddressId;
  final String? billingName;
  final String? billingPhone;
  final String? billingAddress;

  bool get billedElsewhere => billingAddress != null;

  // A discount coupon (schema v26, owner request 2026-12-03): its code
  // and title, and what it took off in paise, as the server checked it
  // at checkout. All null without a coupon.
  final String? couponCode;
  final String? couponTitle;
  final int? couponDiscountPaise;

  bool get hasCoupon => couponCode != null && (couponDiscountPaise ?? 0) > 0;

  /// The coupon's discount in rupees (0 without one).
  double get couponDiscount => (couponDiscountPaise ?? 0) / 100;

  CustomerOrder({
    required this.id,
    required this.createdAt,
    required List<OrderItem> items,
    required this.fulfillmentMethod,
    required this.paymentMethod,
    this.status = OrderStatus.pending,
    this.deliveryAddress,
    this.recipientName,
    this.recipientPhone,
    this.addressId,
    this.notes,
    this.deliveryDate,
    this.billingAddressId,
    this.billingName,
    this.billingPhone,
    this.billingAddress,
    this.couponCode,
    this.couponTitle,
    this.couponDiscountPaise,
  }) : items = List<OrderItem>.unmodifiable(items) {
    if (id.trim().isEmpty) {
      throw ArgumentError('Order ID cannot be empty.');
    }

    if (this.items.isEmpty) {
      throw ArgumentError('An order must contain at least one item.');
    }

    if (fulfillmentMethod == FulfillmentMethod.delivery &&
        (deliveryAddress == null || deliveryAddress!.trim().isEmpty)) {
      throw ArgumentError(
        'A delivery address is required for delivery orders.',
      );
    }
  }

  /// Total number of units in this order.
  int get totalQuantity =>
      items.fold<int>(0, (total, item) => total + item.quantity);

  /// Total product value before any delivery charges,
  /// discounts or taxes.
  double get subtotal =>
      items.fold<double>(0.0, (total, item) => total + item.totalPrice);

  /// What is paid: the products less the coupon's discount.
  double get total => subtotal - couponDiscount;

  /// True if all products have configured positive prices.
  bool get hasValidPrices => items.every((item) => item.unitPrice > 0);

  /// Creates a copy with updated order status.
  CustomerOrder copyWith({OrderStatus? status}) {
    return CustomerOrder(
      id: id,
      createdAt: createdAt,
      items: items,
      fulfillmentMethod: fulfillmentMethod,
      paymentMethod: paymentMethod,
      status: status ?? this.status,
      deliveryAddress: deliveryAddress,
      recipientName: recipientName,
      recipientPhone: recipientPhone,
      addressId: addressId,
      notes: notes,
      deliveryDate: deliveryDate,
      billingAddressId: billingAddressId,
      billingName: billingName,
      billingPhone: billingPhone,
      billingAddress: billingAddress,
      couponCode: couponCode,
      couponTitle: couponTitle,
      couponDiscountPaise: couponDiscountPaise,
    );
  }

  /// Converts order information into a database-ready map.
  ///
  /// Order items will be stored in a separate SQLite table.
  Map<String, Object?> toMap() {
    return {
      'id': id,
      'created_at': createdAt.toIso8601String(),
      'fulfillment_method': fulfillmentMethod.name,
      'payment_method': paymentMethod.name,
      'status': status.name,
      'delivery_address': deliveryAddress,
      // Recipient keys are written only when present, so
      // orders without them serialize exactly as before v8.
      // Durable pending payloads are compared byte-for-byte.
      if (recipientName != null) 'recipient_name': recipientName,
      if (recipientPhone != null) 'recipient_phone': recipientPhone,
      // Same rule for the address ID (v11).
      if (addressId != null) 'address_id': addressId,
      'notes': notes,
      'subtotal': subtotal,
      // Same rule for the chosen delivery date (v20).
      if (deliveryDate != null) 'delivery_date': deliveryDate,
      // Same rule for the billing address (v23).
      if (billingAddressId != null) 'billing_address_id': billingAddressId,
      if (billingName != null) 'billing_name': billingName,
      if (billingPhone != null) 'billing_phone': billingPhone,
      if (billingAddress != null) 'billing_address': billingAddress,
      // Same rule for the coupon (v26).
      if (couponCode != null) 'coupon_code': couponCode,
      if (couponTitle != null) 'coupon_title': couponTitle,
      if (couponDiscountPaise != null)
        'coupon_discount_paise': couponDiscountPaise,
    };
  }

  /// Restores an order and its items from stored data.
  factory CustomerOrder.fromMap(
    Map<String, Object?> map, {
    required List<OrderItem> items,
  }) {
    return CustomerOrder(
      id: map['id'] as String,
      createdAt: DateTime.parse(map['created_at'] as String),
      items: items,
      fulfillmentMethod: FulfillmentMethod.values.byName(
        map['fulfillment_method'] as String,
      ),
      paymentMethod: OrderPaymentMethod.values.byName(
        map['payment_method'] as String,
      ),
      status: OrderStatus.values.byName(map['status'] as String),
      deliveryAddress: map['delivery_address'] as String?,
      recipientName: map['recipient_name'] as String?,
      recipientPhone: map['recipient_phone'] as String?,
      addressId: map['address_id'] as String?,
      notes: map['notes'] as String?,
      deliveryDate: map['delivery_date'] as String?,
      billingAddressId: map['billing_address_id'] as String?,
      billingName: map['billing_name'] as String?,
      billingPhone: map['billing_phone'] as String?,
      billingAddress: map['billing_address'] as String?,
      couponCode: map['coupon_code'] as String?,
      couponTitle: map['coupon_title'] as String?,
      couponDiscountPaise: (map['coupon_discount_paise'] as num?)?.toInt(),
    );
  }
}
