import 'package:flutter/material.dart';

import '../../app/sudhamrtam_app.dart';
import '../../models/combo_offer.dart';
import '../../models/order_cutoff.dart';

/// The earliest closing hour of a combo offer's products (vegetables);
/// null without any, or when it is not a combo.
int? comboCutoffHour(String productId) {
  if (!isComboProductId(productId)) return null;
  final id = comboIdOf(productId);
  final combo = sudhamrtamCombos.combos.where((c) => c.id == id).firstOrNull;
  int? earliest;
  for (final item in combo?.items ?? const <ComboOfferItem>[]) {
    final hour = sudhamrtamCatalog.productById(item.productId)?.cutoffHourIst;
    if (hour != null && (earliest == null || hour < earliest)) earliest = hour;
  }
  return earliest;
}

/// [CartCutoff] of the cart as it is now.
CartCutoff? currentCartCutoff() =>
    CartCutoff.of(sudhamrtamCart.items, comboHour: comboCutoffHour);

/// Says when a cart with vegetables comes (owner decision 2026-12-20);
/// nothing without vegetables.
class CartCutoffNotice extends StatelessWidget {
  const CartCutoffNotice({super.key, this.now, this.shopHour = shopCutoffHour});

  final DateTime? now;
  final int shopHour;

  // Listens itself: a const child is not rebuilt with its screen.
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      sudhamrtamCart,
      sudhamrtamCatalog,
      sudhamrtamCombos,
    ]),
    builder: (context, _) => _notice(),
  );

  Widget _notice() {
    final cutoff = currentCartCutoff();
    if (cutoff == null) return const SizedBox.shrink();
    return Container(
      key: const Key('cart-cutoff-notice'),
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF5F8F0),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFCFE0B4)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.eco_outlined, color: Color(0xFF2F4A14), size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              cutoff.text(now ?? DateTime.now(), shopHour: shopHour),
              style: const TextStyle(
                color: Color(0xFF2F4A14),
                fontWeight: FontWeight.w600,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
