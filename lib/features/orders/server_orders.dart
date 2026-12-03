import 'package:flutter/foundation.dart';

import '../../models/combo_offer.dart';
import '../../models/customer_order.dart';
import '../../models/order_item.dart';

/// An order from `GET /v1/orders` as the phone's order model, for My
/// Orders (2026-12-02): orders placed on another phone, the website or
/// by staff showed nowhere, because My Orders listed only this phone's.
/// Shown only, never saved: the phone's orders are not cleared at sign
/// out, so saving them could show them to the next account here.
/// Null when the order cannot be read.
CustomerOrder? customerOrderFromServer(Map<String, dynamic> json) {
  try {
    final items = [
      for (final i in (json['items'] as List).cast<Map<String, dynamic>>())
        // A combo's products are its one combo line below.
        if (i['combo_id'] == null)
          OrderItem(
            productId: i['product_id'] as String,
            productName: i['product_name'] as String,
            unit: i['unit_label'] as String,
            quantity: (i['quantity'] as num).toInt(),
            unitPrice: (i['unit_price_paise'] as num) / 100,
          ),
      // As the phone keeps a combo: one line at the combo price.
      for (final c
          in ((json['combos'] as List?) ?? const [])
              .cast<Map<String, dynamic>>())
        OrderItem(
          productId: comboProductId(c['combo_id'] as String),
          productName: c['title'] as String,
          unit:
              'Combo, save ${_rupees((c['full_paise'] as num).toInt() - (c['price_paise'] as num).toInt())} each',
          quantity: (c['quantity'] as num).toInt(),
          unitPrice: (c['price_paise'] as num) / 100,
        ),
    ];
    return CustomerOrder(
      id: json['id'] as String,
      createdAt: DateTime.parse(
        (json['client_created_at'] ?? json['received_at']) as String,
      ),
      items: items,
      fulfillmentMethod: json['fulfillment'] == 'pickup'
          ? FulfillmentMethod.pickup
          : FulfillmentMethod.delivery,
      paymentMethod: json['payment_method'] == 'online'
          ? OrderPaymentMethod.online
          : OrderPaymentMethod.cashOnDelivery,
      // Not delivered and the rest: the card shows the server's status.
      status: switch (json['status']) {
        'delivered' => OrderStatus.delivered,
        'cancelled' => OrderStatus.cancelled,
        _ => OrderStatus.pending,
      },
      deliveryAddress: json['delivery_address'] as String?,
      recipientName: json['recipient_name'] as String?,
      recipientPhone: json['recipient_phone'] as String?,
      addressId: json['address_id'] as String?,
      notes: json['notes'] as String?,
      deliveryDate: json['delivery_date'] as String?,
      billingName: json['billing_same_as_delivery'] == true
          ? null
          : json['billing_name'] as String?,
      billingPhone: json['billing_same_as_delivery'] == true
          ? null
          : json['billing_phone'] as String?,
      billingAddress: json['billing_same_as_delivery'] == true
          ? null
          : json['billing_address'] as String?,
      // A coupon (2026-12-03): the order's discount is the coupon's.
      couponCode: json['coupon_code'] as String?,
      couponTitle: json['coupon_title'] as String?,
      couponDiscountPaise: json['coupon_code'] == null
          ? null
          : (json['discount_paise'] as num?)?.toInt(),
    );
  } catch (error) {
    debugPrint('My Orders: a server order could not be read: $error');
    return null;
  }
}

/// This phone's orders, then the server's that the phone does not have,
/// newest first.
List<CustomerOrder> withServerOrders(
  List<CustomerOrder> local,
  List<CustomerOrder> server,
) {
  final ids = {for (final o in local) o.id};
  return [
    ...local,
    for (final o in server)
      if (!ids.contains(o.id)) o,
  ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
}

/// As [ComboOffer.toProduct] writes the saving.
String _rupees(int paise) => '₹${(paise / 100).toStringAsFixed(2)}';
