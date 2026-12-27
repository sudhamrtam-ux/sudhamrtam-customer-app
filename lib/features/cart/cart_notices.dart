import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/sudhamrtam_app.dart';
import '../../database/pending_order_submission_service.dart';
import '../../models/cart_item.dart';
import '../../models/cart_manager.dart';
import '../../services/order_api_client.dart';
import '../checkout/checkout_screen.dart';
import '../checkout/order_destination.dart';
import '../../core/lang.dart';

const _warning = Color(0xFF8A5200);

/// Why [item] cannot be ordered as it is in the cart (out of stock, or
/// more than is left); null when it can.
String? cartStockNote(CartItem item) {
  final product = item.product;
  if (product.stockLeft == null) return null;
  if (product.stockLeft! <= 0) {
    return tr('Out of stock right now. Please remove it.');
  }
  if (item.quantity > CartManager.maxQuantityOf(product)) {
    return tr('Only {n} left. Please lower the quantity.', {
      'n': product.stockLeft,
    });
  }
  return null;
}

/// [cartStockNote] as text under a cart item.
class CartStockNote extends StatelessWidget {
  const CartStockNote({super.key, required this.item});

  final CartItem item;

  @override
  Widget build(BuildContext context) {
    final note = cartStockNote(item);
    if (note == null) return const SizedBox.shrink();
    return Padding(
      key: Key('cart-stock-note-${item.product.id}'),
      padding: const EdgeInsets.only(top: 6),
      child: Text(
        note,
        style: const TextStyle(color: _warning, fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// Says why the cart cannot be changed, with a way out (owner report
/// 2026-12-19: after an order was refused for low stock, − and Delete did
/// nothing and nothing said why).
///
/// An order that was prepared but not finished keeps the cart locked. The
/// customer finishes it at checkout, or cancels it here and keeps the
/// cart. As everywhere, the server is asked first, so an order it already
/// has is never cancelled.
class CartLockedNotice extends StatefulWidget {
  const CartLockedNotice({super.key});

  @override
  State<CartLockedNotice> createState() => _CartLockedNoticeState();
}

class _CartLockedNoticeState extends State<CartLockedNotice> {
  bool _cancelling = false;
  String? _message;

  Future<void> _cancel() async {
    if (_cancelling) return;
    setState(() {
      _cancelling = true;
      _message = null;
    });

    var locked = false;
    String? message;
    try {
      // Nobody else may send the order while it is being cancelled.
      locked = await sudhamrtamCart.beginCheckoutCartLock();
      if (!locked) {
        message = tr('Your order is being placed. Please wait a moment.');
        return;
      }
      final pendingService = PendingOrderSubmissionService.instance;
      final pending = await pendingService.getPendingOrder();
      if (pending == null) {
        message = tr(
          'This order could not be checked. Please close the app and open it again.',
        );
      } else if (!await OrderDestination.canDiscard(pending.id)) {
        message = tr(
          'Sudhamrtam already has this order, so it was not cancelled. Tap Finish order.',
        );
      } else if (!await pendingService.cancelUnsavedSubmission(pending.id)) {
        message = tr(
          'The order could not be cancelled because its state changed. Tap Finish order.',
        );
      } else {
        sudhamrtamCart.endCheckoutRecoveryLock();
        // The stock left and prices may be why it was refused.
        unawaited(sudhamrtamCatalog.refresh());
        unawaited(sudhamrtamCombos.refresh());
      }
    } on OrderApiException catch (error) {
      message = tr('The order was not cancelled: {why}', {
        'why': tr(error.message),
      });
    } catch (error) {
      debugPrint('Unfinished order not cancelled: $error');
      message = tr('The order could not be cancelled. Please try again.');
    } finally {
      if (locked) sudhamrtamCart.endCheckoutCartLock();
      if (mounted) {
        setState(() {
          _cancelling = false;
          _message = message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!sudhamrtamCart.isCheckoutRecoveryLocked) {
      return const SizedBox.shrink();
    }
    final busy = _cancelling || sudhamrtamCart.isPlacingOrder;
    return Container(
      key: const Key('cart-locked-notice'),
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF8F0),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFFFD8A8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr('Your last order was not completed'),
            style: TextStyle(fontWeight: FontWeight.bold, color: _warning),
          ),
          const SizedBox(height: 4),
          Text(
            tr(
              'The cart cannot be changed until you finish that order or cancel it. If you cancel, your products stay in the cart.',
            ),
            style: TextStyle(color: _warning),
          ),
          if (_message != null) ...[
            const SizedBox(height: 8),
            Text(
              _message!,
              key: const Key('cart-locked-message'),
              style: const TextStyle(
                color: Color(0xFFB3261E),
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(
                key: const Key('cart-locked-cancel'),
                onPressed: busy ? null : _cancel,
                child: Text(
                  _cancelling
                      ? tr('Cancelling...')
                      : tr('Cancel order, edit cart'),
                ),
              ),
              OutlinedButton(
                key: const Key('cart-locked-finish'),
                onPressed: busy
                    ? null
                    : () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (context) => CheckoutScreen(),
                        ),
                      ),
                child: Text(tr('Finish order')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
