import 'dart:math';

import '../../models/customer_address.dart';

import '../../models/cart_manager.dart';
import '../../models/customer_order.dart';
import '../../models/order_item.dart';
import 'checkout_validator.dart';

/// Prepares a validated customer order from the shopping cart.
///
/// This service does not save orders, clear the cart,
/// or initiate payment transactions.
class OrderPreparationService {
  const OrderPreparationService._();

  /// Creates a customer order snapshot ready for persistence.
  static CustomerOrder prepare({
    required CartManager cart,
    required FulfillmentMethod fulfillmentMethod,
    required OrderPaymentMethod paymentMethod,
    String? deliveryAddress,
    String? recipientName,
    String? recipientPhone,
    String? addressId,
    String? deliveryInstructions,
    String? deliveryDate,
    CustomerAddress? billing,
    String? couponCode,
    String? couponTitle,
    int? couponDiscountPaise,
  }) {
    final normalizedAddress = deliveryAddress?.trim();
    final normalizedRecipientName = recipientName?.trim();
    final normalizedRecipientPhone = recipientPhone?.trim();
    final normalizedInstructions = deliveryInstructions?.trim();

    final isDelivery = fulfillmentMethod == FulfillmentMethod.delivery;
    final billedElsewhere = billing != null && billing.id != addressId;

    // Delivery orders must say who receives them and how
    // to reach that person.
    if (isDelivery &&
        (normalizedRecipientName == null ||
            normalizedRecipientName.isEmpty ||
            normalizedRecipientPhone == null ||
            normalizedRecipientPhone.isEmpty)) {
      throw StateError(
        'A recipient name and phone number are required '
        'for Home Delivery.',
      );
    }

    // Validate the current cart and checkout selections.
    final validation = CheckoutValidator.validate(
      cart: cart,
      fulfillmentMethod: fulfillmentMethod,
      paymentMethod: paymentMethod,
      deliveryAddress: normalizedAddress,
    );

    if (!validation.isValid) {
      throw StateError(validation.errors.join('\n'));
    }

    // Capture product details and prices at preparation time.
    final orderItems = <OrderItem>[
      for (final cartItem in cart.items)
        OrderItem.fromProduct(cartItem.product, quantity: cartItem.quantity),
    ];

    // Generate a random order identifier.
    final random = Random.secure();
    final randomBytes = List<int>.generate(16, (_) => random.nextInt(256));

    final orderId = randomBytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();

    return CustomerOrder(
      id: orderId,
      createdAt: DateTime.now().toUtc(),
      items: orderItems,
      fulfillmentMethod: fulfillmentMethod,
      paymentMethod: paymentMethod,
      status: OrderStatus.pending,
      deliveryAddress: isDelivery ? normalizedAddress : null,
      recipientName: isDelivery ? normalizedRecipientName : null,
      recipientPhone: isDelivery ? normalizedRecipientPhone : null,
      addressId: isDelivery ? addressId : null,
      deliveryDate: isDelivery ? deliveryDate : null,
      // Billed to another saved address; the same one is no change.
      billingAddressId: isDelivery && billedElsewhere ? billing.id : null,
      billingName: isDelivery && billedElsewhere ? billing.recipientName : null,
      billingPhone: isDelivery && billedElsewhere ? billing.phoneNumber : null,
      billingAddress: isDelivery && billedElsewhere
          ? billing.formattedAddress
          : null,
      // A coupon the server accepted for this cart (2026-12-03).
      couponCode: couponCode,
      couponTitle: couponCode == null ? null : couponTitle,
      couponDiscountPaise: couponCode == null ? null : couponDiscountPaise,
      notes:
          fulfillmentMethod == FulfillmentMethod.delivery &&
              normalizedInstructions != null &&
              normalizedInstructions.isNotEmpty
          ? normalizedInstructions
          : null,
    );
  }
}
