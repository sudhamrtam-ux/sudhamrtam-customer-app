import 'package:flutter/material.dart';

import '../../services/order_api_client.dart';
import 'order_status_labels.dart';
import '../../core/lang.dart';

/// Orders delivered in parts (owner request 2026-12-09): Sudhamrtam
/// held some items back to a later day (out of stock, from the
/// supplier) or cancelled them. The server sends each item's day and
/// status; these show them in My Orders and the order details.

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// "12 Dec" from "2026-12-12"; the text itself when it cannot be read.
String partDayText(String iso) {
  final d = DateTime.tryParse(iso);
  return d == null ? iso : '${d.day} ${_months[d.month - 1]}';
}

/// Why an item comes later, in the customer's words (as in the
/// notification the server sends).
String heldReasonText(String reason) => switch (reason) {
  'out_of_stock' => 'out of stock',
  'supplier_delay' => 'coming from our supplier',
  _ => 'not ready yet',
};

/// The headline of an order in parts while some of it is still to
/// come: "Partly delivered · rest 12 Dec" or "Arriving 10 Dec"; null
/// when the order is not in parts or is finished.
StatusLabel? partsHeadline(OrderPaymentStatus? server) {
  if (server == null || !server.isSplit) return null;
  final pending = [
    for (final p in server.parts)
      if (p.status == 'pending') p.deliveryDate,
  ]..sort();
  if (pending.isEmpty) return null;
  final next = partDayText(pending.first);
  final someDelivered = server.parts.any((p) => p.status == 'delivered');
  return someDelivered
      ? StatusLabel(
          tr('Partly delivered · rest {next}', {'next': next}),
          const Color(0xFF2E7D6B),
          Icons.local_shipping_outlined,
        )
      : StatusLabel(
          tr('Arriving {next}', {'next': next}),
          const Color(0xFF2E7D6B),
          Icons.schedule_outlined,
        );
}

/// Each item of an order in parts with when it comes or what happened,
/// and the refund for items cancelled after paying online. Nothing for
/// an order not in parts.
class OrderPartsNote extends StatelessWidget {
  const OrderPartsNote({super.key, required this.server});

  final OrderPaymentStatus? server;

  static String lineText(OrderItemPart p) {
    final what = '${p.name} (${p.unit}) × ${p.quantity}';
    final state = switch (p.status) {
      'delivered' => tr('delivered'),
      'not_delivered' => tr('not delivered'),
      'cancelled' =>
        tr('cancelled') +
            (p.heldReason == null ? '' : ' (${heldReasonText(p.heldReason!)})'),
      _ =>
        tr('arriving {day}', {'day': partDayText(p.deliveryDate)}) +
            (p.heldReason == null ? '' : ' (${heldReasonText(p.heldReason!)})'),
    };
    return '$what: $state';
  }

  @override
  Widget build(BuildContext context) {
    final s = server;
    if (s == null || !s.isSplit) return const SizedBox.shrink();
    return Container(
      key: const Key('order-parts-note'),
      width: double.infinity,
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF8E8),
        border: Border.all(color: const Color(0xFFF0D9A8)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr('Delivered in parts'),
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          for (final p in s.parts)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                lineText(p),
                style: TextStyle(
                  fontSize: 13,
                  color: p.status == 'cancelled'
                      ? Colors.black45
                      : Colors.black87,
                ),
              ),
            ),
          if (s.refundDuePaise > 0)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                tr(
                  '₹{amount} will be refunded to you for the cancelled items.',
                  {'amount': (s.refundDuePaise / 100).toStringAsFixed(2)},
                ),
                key: const Key('order-refund-due'),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          if (s.paymentMethod == 'cash_on_delivery' &&
              s.parts.any((p) => p.status == 'pending'))
            Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                tr('Cash on Delivery: you pay for each part when it comes.'),
                style: TextStyle(fontSize: 12, color: Colors.black54),
              ),
            ),
        ],
      ),
    );
  }
}
