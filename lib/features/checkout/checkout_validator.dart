import '../../core/lang.dart';
import '../../models/cart_manager.dart';
import '../../models/customer_order.dart';

/// Result of validating the current checkout details.
class CheckoutValidationResult {
  final bool isValid;
  final List<String> errors;

  CheckoutValidationResult({
    required this.isValid,
    required List<String> errors,
  }) : errors = List.unmodifiable(errors);
}

/// Validates checkout readiness without creating an order
/// or initiating any payment.
class CheckoutValidator {
  const CheckoutValidator._();

  static CheckoutValidationResult validate({
    required CartManager cart,
    required FulfillmentMethod fulfillmentMethod,
    required OrderPaymentMethod paymentMethod,
    String? deliveryAddress,
  }) {
    final errors = <String>[];

    // 1. Check cart initialization.
    if (!cart.isInitialized || cart.isLoading) {
      errors.add(tr('Shopping cart is not ready.'));
    }

    // 2. Check cart contents.
    if (cart.isEmpty) {
      errors.add(tr('Your shopping cart is empty.'));
    }

    // 3. Check product quantities and prices.
    for (final item in cart.items) {
      if (item.quantity <= 0 ||
          item.quantity > CartManager.maxQuantityPerProduct) {
        errors.add(
          tr('Invalid quantity for {name}.', {'name': item.product.name}),
        );
      }

      final stockLeft = item.product.stockLeft;
      if (stockLeft != null && stockLeft <= 0) {
        errors.add(
          tr(
            '{name} is out of stock right now. '
            'Please remove it from your cart.',
            {'name': item.product.name},
          ),
        );
      } else if (stockLeft != null && item.quantity > stockLeft) {
        errors.add(
          tr(
            'Only {n} left of {name} '
            '({unit}). Please lower the quantity in your cart.',
            {
              'n': stockLeft,
              'name': item.product.name,
              'unit': item.product.unit,
            },
          ),
        );
      } else if (!item.product.isAvailable) {
        errors.add(
          tr(
            '{name} is not available in your delivery area. '
            'Please remove it from your cart.',
            {'name': item.product.name},
          ),
        );
      } else if (!item.product.price.isFinite || item.product.price <= 0) {
        errors.add(
          tr('Price is not configured for {name}.', {
            'name': item.product.name,
          }),
        );
      }
    }

    // 4. Check the total.
    if (!cart.subtotal.isFinite || (cart.isNotEmpty && cart.subtotal <= 0)) {
      errors.add(tr('Order subtotal is invalid.'));
    }

    // 5. Validate fulfillment details.
    if (fulfillmentMethod == FulfillmentMethod.delivery) {
      if (deliveryAddress == null || deliveryAddress.trim().isEmpty) {
        errors.add(tr('Please enter your delivery address.'));
      }
    }

    // 6. Verify supported payment options.
    switch (paymentMethod) {
      case OrderPaymentMethod.online:
      case OrderPaymentMethod.cashOnDelivery:
      case OrderPaymentMethod.monthlyBill:
        break;
    }

    return CheckoutValidationResult(isValid: errors.isEmpty, errors: errors);
  }
}
