import 'package:flutter/material.dart';

import '../../core/widgets/site_layout.dart';
import '../checkout/order_destination.dart';

import '../../models/combo_offer.dart';
import '../../models/customer_order.dart';
import '../../models/order_item.dart';
import '../payment/order_payment_status.dart';
import '../../database/order_ref_service.dart';
import '../../services/order_api_client.dart' show OrderPaymentStatus;
import '../../services/returns_api_client.dart';
import '../milk_bills/bill_pdf.dart' show billLogo, outputBillPdf;
import 'order_number.dart';
import 'order_parts_note.dart';
import 'order_qr_and_rating.dart';
import 'order_receipt_pdf.dart';
import 'order_status_labels.dart';
import 'return_request_screen.dart';
import 'returns_list.dart' show ReplacementForNote;
import '../../core/widgets/page_app_bar.dart';
import '../../core/lang.dart';

/// One order (owner request 2026-11-26: everything on one screen). A
/// computer shows the products on the left and delivery and payment on
/// the right; a phone shows the same cards one under the other.
class OrderDetailsScreen extends StatelessWidget {
  final CustomerOrder order;

  /// The server's view, for an order delivered in parts; null if unknown.
  final OrderPaymentStatus? server;

  /// Returns and replacements; null without a server. Pops true
  /// after a request was sent from here.
  final ReturnsApiClient? returns;

  const OrderDetailsScreen({
    super.key,
    required this.order,
    this.server,
    this.returns,
  });

  static const Color _brandGreen = Color(0xFF82B440);
  static const Color _line = Color(0xFFD6E0C8);
  static const Color _heading = Color(0xFF4F7A1F);

  static const _shadow = [
    BoxShadow(color: Color(0x0F2F4A14), blurRadius: 12, offset: Offset(0, 4)),
  ];

  String _formatDate(DateTime date) {
    final local = date.toLocal();

    final day = local.day.toString().padLeft(2, '0');
    final month = local.month.toString().padLeft(2, '0');
    final year = local.year;

    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');

    return '$day/$month/$year  $hour:$minute';
  }

  /// "Fri, 27 Nov" for a delivery day (YYYY-MM-DD).
  static String _dayText(String iso) {
    final d = DateTime.tryParse(iso);
    if (d == null) return iso;
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${days[d.weekday - 1]}, ${d.day} ${months[d.month - 1]}';
  }

  String _formatFulfillment(FulfillmentMethod method) {
    switch (method) {
      case FulfillmentMethod.delivery:
        return tr('Home Delivery');
      case FulfillmentMethod.pickup:
        return tr('Store Pickup');
    }
  }

  String _formatPayment(OrderPaymentMethod method) {
    switch (method) {
      case OrderPaymentMethod.online:
        return tr('Online Payment');
      case OrderPaymentMethod.cashOnDelivery:
        return tr('Cash on Delivery / Pickup');
      case OrderPaymentMethod.monthlyBill:
        return tr('On your monthly milk bill');
    }
  }

  /// A white card with a border, an icon and heading, and a line under
  /// the heading (owner request 2026-11-26: proper borders).
  Widget _card(String title, IconData icon, List<Widget> children, {Key? key}) {
    return Container(
      key: key,
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _line),
        boxShadow: _shadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            decoration: const BoxDecoration(
              color: Color(0xFFF6F9F1),
              borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
              border: Border(bottom: BorderSide(color: _line)),
            ),
            child: Row(
              children: [
                Icon(icon, size: 18, color: _heading),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: _heading,
                      letterSpacing: 0.3,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: children,
            ),
          ),
        ],
      ),
    );
  }

  Widget _detailRow(String label, String value, {bool strong = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 2,
            child: Text(label, style: const TextStyle(color: Colors.black54)),
          ),
          Expanded(
            flex: 3,
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: TextStyle(
                fontWeight: strong ? FontWeight.w800 : FontWeight.w600,
                fontSize: strong ? 15 : null,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOrderItem(OrderItem item) {
    const grey = TextStyle(color: Colors.black54, fontSize: 13);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.shopping_basket_outlined,
            color: _brandGreen,
            size: 22,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      item.productName,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    if (isComboProductId(item.productId))
                      Text(
                        tr('Combo offer'),
                        style: TextStyle(
                          color: Color(0xFFD14A6E),
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                Wrap(
                  spacing: 10,
                  children: [
                    Text(
                      tr('Quantity: {quantity} × {unit}', {
                        'quantity': item.quantity,
                        'unit': item.unit,
                      }),
                      style: grey,
                    ),
                    Text(
                      tr('Unit Price: ₹{unitPrice}', {
                        'unitPrice': item.unitPrice.toStringAsFixed(2),
                      }),
                      style: grey,
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '₹${item.totalPrice.toStringAsFixed(2)}',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
  }

  /// The order number, when it was placed and comes, and its status.
  Widget _header() {
    final day = order.deliveryDate;
    return Container(
      key: const Key('order-details-header'),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _line),
        boxShadow: _shadow,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                OrderNumberText(
                  orderId: order.id,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  [
                    tr('Placed {createdAt}', {
                      'createdAt': _formatDate(order.createdAt),
                    }),
                    if (day != null)
                      tr('Delivery {day}', {'day': _dayText(day)}),
                  ].join(' · '),
                  style: const TextStyle(color: Colors.black54, fontSize: 13),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              StatusChip(partsHeadline(server) ?? deliveryLabel(order.status)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                alignment: WrapAlignment.end,
                children: [
                  // For staff to scan (2026-12-24).
                  OrderQrButton(orderId: order.id, orderRef: server?.orderRef),
                  _ReceiptButton(order: order),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// "Return or replace": back to the list (true) once a request is sent.
  Future<void> _askReturn(BuildContext context) async {
    final navigator = Navigator.of(context);
    final sent = await navigator.push<bool>(
      MaterialPageRoute(
        builder: (_) => ReturnRequestScreen(
          orderId: order.id,
          orderRef: server?.orderRef,
          api: returns,
        ),
      ),
    );
    if (sent == true) navigator.pop(true);
  }

  Widget _products() => _card(
    tr('ORDERED PRODUCTS'),
    Icons.shopping_basket_outlined,
    key: const Key('order-details-products'),
    [
      ...order.items.map(_buildOrderItem),
      const Divider(height: 12),
      _detailRow(tr('Total Quantity'), '${order.totalQuantity}'),
      _detailRow(
        tr('Product Subtotal'),
        '₹${order.subtotal.toStringAsFixed(2)}',
        strong: !order.hasCoupon,
      ),
      // A discount coupon (2026-12-03) and what is paid.
      if (order.hasCoupon) ...[
        _detailRow(
          tr('Coupon {couponCode}', {'couponCode': order.couponCode}),
          '−₹${order.couponDiscount.toStringAsFixed(2)}',
        ),
        if ((order.couponTitle ?? '').isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              order.couponTitle!,
              key: const Key('order-details-coupon-title'),
              style: const TextStyle(color: Colors.black54, fontSize: 12),
            ),
          ),
        _detailRow(
          tr('Total'),
          '₹${order.total.toStringAsFixed(2)}',
          strong: true,
        ),
      ],
    ],
  );

  Widget _delivery() {
    final notes = order.notes?.trim();
    return _card(
      tr('DELIVERY & BILLING'),
      Icons.local_shipping_outlined,
      key: const Key('order-details-delivery'),
      [
        _detailRow(tr('Method'), _formatFulfillment(order.fulfillmentMethod)),
        if (order.fulfillmentMethod == FulfillmentMethod.delivery) ...[
          _detailRow(
            tr('Recipient'),
            [
              order.recipientName ?? tr('Not recorded'),
              if (order.recipientPhone != null) order.recipientPhone!,
            ].join(' · '),
          ),
          _detailRow(
            tr('Address'),
            order.deliveryAddress ?? tr('Not available'),
          ),
        ],
        if (notes != null && notes.isNotEmpty)
          _detailRow(tr('Instructions'), notes),
        // Billed to (owner request 2026-11-26).
        if (order.fulfillmentMethod == FulfillmentMethod.delivery)
          _detailRow(
            tr('Billed to'),
            order.billedElsewhere
                ? [
                    [
                      order.billingName ?? '',
                      if (order.billingPhone != null) order.billingPhone!,
                    ].where((p) => p.isNotEmpty).join(' · '),
                    order.billingAddress!,
                  ].join('\n')
                : tr('Same as delivery address'),
          ),
      ],
    );
  }

  Widget _payment() => _card(
    tr('PAYMENT INFORMATION'),
    Icons.account_balance_wallet_outlined,
    key: const Key('order-details-payment'),
    [
      // With a server: the method, status and Pay online from there
      // (a Cash on Delivery order can be paid online later).
      if (OrderDestination.server == null)
        _detailRow(tr('Method'), _formatPayment(order.paymentMethod))
      else
        OrderPaymentStatusView(order: order),
    ],
  );

  /// Delivered, or at least a part of it.
  bool get _delivered =>
      order.status == OrderStatus.delivered ||
      server?.orderStatus == 'delivered' ||
      (server?.parts.any((p) => p.status == 'delivered') ?? false);

  @override
  Widget build(BuildContext context) {
    return SiteScaffold(
      appBar: PageAppBar(title: Text(tr('Order Details'))),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 760;
          return SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1000),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _header(),
                    // Delivered in parts (2026-12-09).
                    OrderPartsNote(server: server),
                    if (server?.returnUntil != null &&
                        (returns?.isSignedIn ?? false))
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Builder(
                          builder: (context) => FilledButton.icon(
                            key: const Key('order-details-return'),
                            onPressed: () => _askReturn(context),
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFFFFD814),
                              foregroundColor: Colors.black87,
                            ),
                            icon: const Icon(
                              Icons.assignment_return_outlined,
                              size: 18,
                            ),
                            label: Text(tr('Return or replace items')),
                          ),
                        ),
                      ),
                    if (server?.replacementForRef case final ref?)
                      ReplacementForNote(
                        key: const Key('order-details-replacement-for'),
                        orderRef: ref,
                      ),
                    // "How was this order?" once delivered (2026-12-24).
                    if (_delivered && OrderDestination.sendsToServer)
                      RateOrderCard(orderId: order.id),
                    const SizedBox(height: 10),
                    if (wide)
                      Row(
                        key: const Key('order-details-wide'),
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Delivery & billing on the left, products on
                          // the right (owner request 2026-11-26).
                          Expanded(
                            child: Column(
                              children: [
                                _delivery(),
                                const SizedBox(height: 10),
                                _payment(),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(child: _products()),
                        ],
                      )
                    else ...[
                      _products(),
                      const SizedBox(height: 10),
                      _delivery(),
                      const SizedBox(height: 10),
                      _payment(),
                    ],
                    const SizedBox(height: 8),
                    Text(
                      tr(
                        'Product subtotal excludes any delivery charges, discounts or taxes.',
                      ),
                      style: TextStyle(color: Colors.black45, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Makes and shares the order receipt PDF (owner request 2026-11-26):
/// both addresses, the items, the total and the payment as the server
/// has it. Also the order card's "Receipt" (2026-12-26).
Future<void> downloadOrderReceipt(
  BuildContext context,
  CustomerOrder order,
) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    // The server's payment and short number when it can be asked.
    OrderPaymentStatus? server;
    var messages = const <String>[];
    final api = OrderDestination.server;
    if (api != null) {
      try {
        server = await api.fetchPaymentStatus(order.id);
      } catch (_) {
        // The phone's copy is enough for a receipt.
      }
      try {
        messages = await api.fetchReceiptMessages(order.id);
      } catch (_) {
        // A receipt without messages is still a receipt.
      }
    }
    String? ref = server?.orderRef;
    if (ref == null && OrderDestination.sendsToServer) {
      try {
        ref = await OrderRefService.instance.refFor(order.id);
      } catch (_) {}
    }
    final bytes = await buildOrderReceiptPdf(
      order,
      orderRef: ref,
      payment: paymentLabel(order, server).text,
      status: deliveryLabel(order.status).text,
      logo: await billLogo(),
      messages: messages,
    );
    await outputBillPdf(
      bytes,
      'Sudhamrtam receipt ${ref ?? order.id}',
      share: true,
    );
  } catch (_) {
    messenger.showSnackBar(
      SnackBar(content: Text(tr('Could not make the receipt. Try again.'))),
    );
  }
}

/// Downloads the order receipt PDF ([downloadOrderReceipt]).
class _ReceiptButton extends StatefulWidget {
  const _ReceiptButton({required this.order});

  final CustomerOrder order;

  @override
  State<_ReceiptButton> createState() => _ReceiptButtonState();
}

class _ReceiptButtonState extends State<_ReceiptButton> {
  bool _busy = false;

  Future<void> _download() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await downloadOrderReceipt(context, widget.order);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    key: const Key('order-receipt'),
    onPressed: _busy ? null : _download,
    style: OutlinedButton.styleFrom(
      foregroundColor: const Color(0xFF4F7A1F),
      side: const BorderSide(color: Color(0xFF82B440)),
      visualDensity: VisualDensity.compact,
    ),
    icon: _busy
        ? const SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : const Icon(Icons.receipt_long_outlined, size: 18),
    label: Text(tr('Receipt')),
  );
}
