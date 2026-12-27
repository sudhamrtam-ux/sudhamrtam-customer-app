import 'package:flutter/material.dart';

import '../shop/quantity_bill.dart' show billRupees;
import '../../core/lang.dart';

/// One product line of a combo's price table.
class ComboPriceLine {
  const ComboPriceLine({
    required this.name,
    required this.quantity,
    required this.unitPricePaise,
  });

  /// e.g. "Coconut Oil 1 kg".
  final String name;
  final int quantity;
  final int unitPricePaise;
}

/// How a combo's price is worked out (owner request 2026-12-02): each
/// product at its price, the total, the offer's discount and what the
/// customer pays. Total, discount and price are the server's own
/// figures, so the table always matches what is charged.
class ComboPriceTable extends StatelessWidget {
  const ComboPriceTable({
    super.key,
    required this.lines,
    required this.fullPaise,
    required this.savingsPaise,
    required this.pricePaise,
    required this.discountLabel,
    required this.ink,
  });

  final List<ComboPriceLine> lines;
  final int fullPaise;
  final int savingsPaise;
  final int pricePaise;

  /// e.g. "8% off".
  final String discountLabel;

  /// The text colour: white on the tile, dark on a plain sheet.
  final Color ink;

  static String _rupees(int paise) => billRupees(paise / 100);

  @override
  Widget build(BuildContext context) {
    // White words on a coloured tile, dark words on a plain sheet.
    final onDark = ink.computeLuminance() > 0.5;
    final soft = ink.withValues(alpha: 0.72);
    final rule = ink.withValues(alpha: onDark ? 0.22 : 0.12);
    final accent = onDark ? const Color(0xFFFFD66B) : const Color(0xFF2E7D32);
    const digits = [FontFeature.tabularFigures()];

    Widget cell(
      String text, {
      bool right = false,
      bool head = false,
      Key? key,
    }) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 6),
      child: Text(
        text,
        key: key,
        textAlign: right ? TextAlign.right : TextAlign.left,
        style: TextStyle(
          color: head ? soft : ink,
          fontSize: head ? 10.5 : 13,
          fontWeight: head ? FontWeight.w700 : FontWeight.w500,
          letterSpacing: head ? 0.6 : 0,
          height: 1.25,
          fontFeatures: digits,
        ),
      ),
    );

    Widget sum(String label, String amount, {Color? colour, Key? key}) =>
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(color: colour ?? soft, fontSize: 13),
                ),
              ),
              const SizedBox(width: 16),
              Text(
                amount,
                key: key,
                style: TextStyle(
                  color: colour ?? ink,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  fontFeatures: digits,
                ),
              ),
            ],
          ),
        );

    return Container(
      key: const Key('combo-price-table'),
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
      decoration: BoxDecoration(
        color: onDark
            ? Colors.white.withValues(alpha: 0.10)
            : const Color(0xFFF4F8EE),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: rule),
      ),
      child: IntrinsicWidth(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Table(
              defaultColumnWidth: const IntrinsicColumnWidth(),
              columnWidths: const {0: IntrinsicColumnWidth(flex: 1)},
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              children: [
                TableRow(
                  decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: rule)),
                  ),
                  children: [
                    cell(tr('PRODUCT'), head: true),
                    cell(tr('QTY'), right: true, head: true),
                    cell(tr('PRICE'), right: true, head: true),
                    cell(tr('AMOUNT'), right: true, head: true),
                  ],
                ),
                for (final l in lines)
                  TableRow(
                    children: [
                      cell(l.name),
                      cell('${l.quantity}', right: true),
                      cell(_rupees(l.unitPricePaise), right: true),
                      cell(_rupees(l.unitPricePaise * l.quantity), right: true),
                    ],
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Divider(height: 1, thickness: 1, color: rule),
            ),
            sum(tr('Total'), _rupees(fullPaise)),
            sum(
              tr('Offer discount ({discount})', {'discount': discountLabel}),
              '− ${_rupees(savingsPaise)}',
              colour: accent,
              key: const Key('combo-price-discount'),
            ),
            const SizedBox(height: 6),
            // What is charged, like a bill's last line.
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: onDark
                    ? Colors.white.withValues(alpha: 0.16)
                    : const Color(0xFFE3F1D3),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      tr('You pay'),
                      style: TextStyle(
                        color: onDark ? ink : const Color(0xFF2F5D12),
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Text(
                    _rupees(pricePaise),
                    key: const Key('combo-price-pay'),
                    style: TextStyle(
                      color: onDark ? ink : const Color(0xFF2F5D12),
                      fontSize: 15,
                      fontWeight: FontWeight.w900,
                      fontFeatures: digits,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The table in a panel from the bottom, for phones, where the tile has
/// no room for it.
Future<void> showComboPriceDetails(
  BuildContext context, {
  required String title,
  required Widget Function(Color ink) table,
}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  // Taller than half the screen when the combo has many products.
  isScrollControlled: true,
  builder: (context) => SafeArea(
    child: SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          key: const Key('combo-price-sheet'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text(
              tr('How the offer price is worked out'),
              style: TextStyle(color: Colors.black54),
            ),
            const SizedBox(height: 12),
            SizedBox(width: double.infinity, child: table(Colors.black87)),
          ],
        ),
      ),
    ),
  ),
);
