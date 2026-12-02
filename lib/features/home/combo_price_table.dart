import 'package:flutter/material.dart';

import '../shop/quantity_bill.dart' show billRupees;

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
    final soft = ink.withValues(alpha: 0.78);
    final rule = BorderSide(color: ink.withValues(alpha: 0.35));
    Widget cell(
      String text, {
      bool right = false,
      bool bold = false,
      bool head = false,
      Key? key,
    }) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 6),
      child: Text(
        text,
        key: key,
        textAlign: right ? TextAlign.right : TextAlign.left,
        style: TextStyle(
          color: head ? soft : ink,
          fontSize: head ? 11.5 : 13,
          fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
          height: 1.3,
        ),
      ),
    );
    TableRow sum(
      String label,
      String amount, {
      bool bold = false,
      bool lineAbove = false,
      Key? key,
    }) => TableRow(
      decoration: lineAbove ? BoxDecoration(border: Border(top: rule)) : null,
      children: [
        cell(label, bold: bold),
        const SizedBox(),
        const SizedBox(),
        cell(amount, right: true, bold: bold, key: key),
      ],
    );
    return Table(
      key: const Key('combo-price-table'),
      defaultColumnWidth: const IntrinsicColumnWidth(),
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      children: [
        TableRow(
          decoration: BoxDecoration(border: Border(bottom: rule)),
          children: [
            cell('Product', head: true),
            cell('Qty', right: true, head: true),
            cell('Price', right: true, head: true),
            cell('Amount', right: true, head: true),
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
        sum('Total', _rupees(fullPaise), lineAbove: true),
        sum(
          'Offer discount ($discountLabel)',
          '− ${_rupees(savingsPaise)}',
          key: const Key('combo-price-discount'),
        ),
        sum(
          'You pay',
          _rupees(pricePaise),
          bold: true,
          key: const Key('combo-price-pay'),
        ),
      ],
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
  builder: (context) => SafeArea(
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
          const Text(
            'How the offer price is worked out',
            style: TextStyle(color: Colors.black54),
          ),
          const SizedBox(height: 12),
          table(Colors.black87),
        ],
      ),
    ),
  ),
);
