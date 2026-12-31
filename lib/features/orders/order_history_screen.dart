import 'package:flutter/material.dart';

import '../../core/widgets/period_filter.dart';
import '../../core/widgets/site_layout.dart';

import '../../app/sudhamrtam_app.dart';
import '../../database/order_database_service.dart';
import '../../database/order_ref_service.dart';
import '../../models/combo_offer.dart';
import '../../models/customer_order.dart';
import '../../models/order_item.dart';
import '../../models/product.dart';
import '../../services/order_api_client.dart';
import '../../services/returns_api_client.dart';
import '../checkout/order_destination.dart';
import '../payment/move_to_milk_bill.dart';
import '../payment/payment_screen.dart';
import '../shop/product_image.dart';
import '../../services/support_api_client.dart';
import '../support/help_support_screen.dart';
import '../support/support_conversation_screen.dart';
import 'ask_to_cancel.dart';
import 'order_details_screen.dart';
import 'order_number.dart';
import 'server_orders.dart';
import 'order_parts_note.dart';
import 'order_status_labels.dart';
import 'return_request_screen.dart';
import 'returns_list.dart';
import 'track_order_sheet.dart';
import '../../core/widgets/page_app_bar.dart';
import '../../core/lang.dart';

/// The product an order line was, as it is in the shop today; null when
/// it is gone. Products from the catalog, combo lines from today's combos.
typedef OrderProductLookup = Product? Function(String productId);

Product? _shopProduct(String id) => isComboProductId(id)
    ? sudhamrtamCombos.productById(id)
    : sudhamrtamCatalog.productById(id);

const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

/// "18 November 2026".
String longDate(DateTime date) {
  final local = date.toLocal();
  return '${local.day} ${_months[local.month - 1]} ${local.year}';
}

/// "6 December" from the chosen delivery day "2026-12-06"; null if
/// it cannot be read.
String? deliveryDayLabel(String? deliveryDate) {
  final day = deliveryDate == null ? null : DateTime.tryParse(deliveryDate);
  return day == null ? null : '${day.day} ${_months[day.month - 1]}';
}

/// The big line at the top of an order: where it is now.
StatusLabel orderHeadline(CustomerOrder order, OrderStatus status) {
  final label = deliveryLabel(status);
  final waiting =
      status == OrderStatus.pending ||
      status == OrderStatus.confirmed ||
      status == OrderStatus.preparing;
  final day = deliveryDayLabel(order.deliveryDate);
  if (!waiting || day == null) return label;
  return StatusLabel(
    order.fulfillmentMethod == FulfillmentMethod.pickup
        ? tr('Pickup on {day}', {'day': day})
        : tr('Arriving {day}', {'day': day}),
    const Color(0xFF2E7D6B),
    label.icon,
  );
}

/// Still on its way to the customer (not delivered, picked up, given
/// up on or cancelled).
bool isOpenOrder(OrderStatus status) =>
    status != OrderStatus.delivered &&
    status != OrderStatus.pickedUp &&
    status != OrderStatus.notDelivered &&
    status != OrderStatus.cancelled;

class OrderHistoryScreen extends StatefulWidget {
  OrderHistoryScreen({
    super.key,
    OrderApiClient? api,
    OrderProductLookup? productLookup,
    SupportApiClient? support,
    ReturnsApiClient? returns,
    this.showReturns = false,
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now,
       api = api ?? OrderDestination.server,
       productLookup = productLookup ?? _shopProduct,
       support = support ?? sudhamrtamSupport,
       returns = returns ?? sudhamrtamReturns;

  /// Payment statuses come from here; null without a server.
  final OrderApiClient? api;

  /// Each order's help conversation; null without a server.
  final SupportApiClient? support;

  /// Track order, returns and replacements; null without a server.
  final ReturnsApiClient? returns;

  /// Opens on the Returns tab.
  final bool showReturns;

  /// For photos and "Buy it again".
  final OrderProductLookup productLookup;

  /// Today, for the period filter; replaceable in tests.
  final DateTime Function() clock;

  @override
  State<OrderHistoryScreen> createState() => _OrderHistoryScreenState();
}

class _OrderHistoryScreenState extends State<OrderHistoryScreen>
    with SingleTickerProviderStateMixin {
  static const Color _brandGreen = Color(0xFF82B440);
  static const Color _headerGrey = Color(0xFFF0F2F2);
  static const Color _border = Color(0xFFD5D9D9);

  /// Items shown on a card; the rest are in the order details.
  static const int _itemsShown = 3;

  late Future<List<CustomerOrder>> _ordersFuture;

  /// The server's payment status per order; empty if unknown
  /// (no server, offline, or a local test order).
  Map<String, OrderPaymentStatus> _payments = const {};

  /// The account's orders on the server, also those placed elsewhere
  /// (2026-12-02); shown, not saved.
  List<CustomerOrder> _serverOrders = const [];

  /// The server's list was read at least once: it decides what shows
  /// ([serverOrdersWin]). Until then, or offline, the phone's orders.
  bool _serverAnswered = false;

  /// Waiting for the server's first answer: the list waits too, so
  /// orders the server no longer has do not flash up.
  late bool _serverPending = widget.api != null;

  /// Why the latest statuses could not be read; null when they were
  /// (or there is no server).
  String? _paymentsProblem;

  /// The help conversation of each order that has one.
  Map<String, SupportQuery> _help = const {};

  final _search = TextEditingController();
  String _query = '';
  bool _openOnly = false;

  /// How far back the list goes (owner request 2026-11-26).
  Period _period = Period.all;

  /// Orders and Returns (owner decision 2026-12-26), for signed-in
  /// customers of a server build.
  late final TabController _tabs = TabController(
    length: 2,
    vsync: this,
    initialIndex: widget.showReturns ? 1 : 0,
  );
  final _returnsList = GlobalKey<ReturnsListState>();

  bool get _hasReturnsTab => widget.returns?.isSignedIn ?? false;

  @override
  void initState() {
    super.initState();
    _loadOrders();
  }

  @override
  void dispose() {
    _search.dispose();
    _tabs.dispose();
    super.dispose();
  }

  void _loadOrders() {
    _ordersFuture = OrderDatabaseService.instance.getAllOrders();
    _loadPayments();
    _loadHelp();
  }

  Future<void> _loadHelp() async {
    final support = widget.support;
    if (support == null || !support.isSignedIn) return;
    try {
      final mine = await support.fetchMine();
      if (!mounted) return;
      setState(
        () => _help = {
          for (final q in mine)
            if (q.orderId != null) q.orderId!: q,
        },
      );
    } on SupportException {
      // The cards offer "Get help" as before.
    }
  }

  /// The order's conversation (a new one when it has none); Help &
  /// Support without a server or sign-in.
  Future<void> _openHelp(CustomerOrder order) async {
    final support = widget.support;
    final navigator = Navigator.of(context);
    if (support == null || !support.isSignedIn) {
      await navigator.push(
        MaterialPageRoute<void>(builder: (_) => const HelpSupportScreen()),
      );
      return;
    }
    final server = _payments[order.id];
    final info = SupportOrderInfo(
      orderId: order.id,
      title: orderTitle(order.id, server?.orderRef),
      status: tr(orderHeadline(order, effectiveStatus(order, server)).text),
      lines: [
        for (final i in order.items)
          '${i.quantity} × ${i.productName} (${i.unit})',
      ],
      total: '₹${order.total.toStringAsFixed(2)}',
    );
    await navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => SupportConversationScreen(
          queryId: _help[order.id]?.id,
          order: info,
          api: support,
        ),
      ),
    );
    await _loadHelp();
  }

  Future<void> _loadPayments() async {
    final api = widget.api;
    if (api == null) return;
    try {
      final json = await api.fetchOrdersJson();
      final payments = OrderApiClient.paymentStatusesOf(json);
      final server = [for (final o in json) ?customerOrderFromServer(o)];
      if (mounted) {
        setState(() {
          _payments = payments;
          _serverOrders = server;
          _serverAnswered = true;
          _serverPending = false;
          _paymentsProblem = null;
        });
      }
      await _saveServerStatuses(payments);
      // Keep the short order numbers for offline use and the details.
      final refs = {
        for (final e in payments.entries)
          if (e.value.orderRef != null) e.key: e.value.orderRef!,
      };
      try {
        await OrderRefService.instance.saveAll(refs);
      } catch (_) {
        // They show again next time.
      }
    } catch (error) {
      // The cards show what the phone knows: the payment method, and
      // the status saved here.
      debugPrint('My Orders: latest statuses not loaded: $error');
      if (mounted) {
        setState(() {
          _serverPending = false;
          _paymentsProblem = error is OrderApiException
              ? tr(error.message)
              : tr('Could not read the latest order statuses.');
        });
      }
    }
  }

  /// Keeps the server's Cancelled / Delivered on the phone too, so the
  /// details page and the home card show it, also offline. Not
  /// delivered is only shown: the phone's orders table (schema v3)
  /// does not take that status, and the server keeps telling it.
  Future<void> _saveServerStatuses(
    Map<String, OrderPaymentStatus> payments,
  ) async {
    try {
      final local = await _ordersFuture;
      var changed = false;
      for (final order in local) {
        final status = effectiveStatus(order, payments[order.id]);
        if (status != order.status && status != OrderStatus.notDelivered) {
          changed |= await OrderDatabaseService.instance.updateOrderStatus(
            order.id,
            status,
          );
        }
      }
      if (changed && mounted) {
        setState(() {
          _ordersFuture = OrderDatabaseService.instance.getAllOrders();
        });
      }
    } catch (error) {
      debugPrint('My Orders: statuses not saved: $error');
    }
  }

  Future<void> _refreshOrders() async {
    setState(() {
      _loadOrders();
    });

    try {
      await _ordersFuture;
    } catch (_) {
      // Database errors are displayed by FutureBuilder.
    }
  }

  String _formatFulfillment(FulfillmentMethod method) {
    switch (method) {
      case FulfillmentMethod.delivery:
        return tr('Home delivery');

      case FulfillmentMethod.pickup:
        return tr('Store pickup');
    }
  }

  Future<void> _openOrderDetails(CustomerOrder order) async {
    // The status the card shows (the server's when known).
    final shown = order.copyWith(
      status: effectiveStatus(order, _payments[order.id]),
    );
    final returned = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (context) => OrderDetailsScreen(
          order: shown,
          server: _payments[order.id],
          returns: widget.returns,
        ),
      ),
    );
    // A return asked from the details page shows on the Returns tab.
    if (returned == true && mounted) {
      _tabs.animateTo(1);
      await _returnsList.currentState?.reload();
      await _loadPayments();
    }
  }

  /// Puts one of [item] in the cart, at today's price.
  void _buyAgain(OrderItem item) {
    final messenger = ScaffoldMessenger.of(context);
    final product = widget.productLookup(item.productId);
    final String message;
    if (product == null || !product.isAvailable) {
      message = tr('{productName} is not available right now.', {
        'productName': item.productName,
      });
    } else if (sudhamrtamCart.addProduct(product)) {
      message = tr('{name} ({unit}) added to your cart.', {
        'name': product.name,
        'unit': product.unit,
      });
    } else {
      message = tr(
        'Could not add {name}: the cart is busy or already has the most allowed.',
        {'name': product.name},
      );
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// Orders matching the search, the period and the "Not yet
  /// delivered" filter.
  List<CustomerOrder> _filtered(List<CustomerOrder> orders) {
    final q = _query.trim().toLowerCase();
    final now = widget.clock();
    return [
      for (final order in orders)
        if (_period.includes(order.createdAt, now) &&
            (!_openOnly ||
                isOpenOrder(effectiveStatus(order, _payments[order.id]))) &&
            (q.isEmpty ||
                order.items.any(
                  (i) => i.productName.toLowerCase().contains(q),
                ) ||
                order.id.toLowerCase().contains(q) ||
                (_payments[order.id]?.orderRef?.toLowerCase().contains(q) ??
                    false)))
          order,
    ];
  }

  // ==========================================
  // EMPTY ORDER HISTORY
  // ==========================================

  Widget _buildEmptyState() {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        SizedBox(height: 120),

        Icon(Icons.receipt_long_outlined, size: 72, color: _brandGreen),

        SizedBox(height: 20),

        Center(
          child: Text(
            tr('No Orders Yet'),
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
          ),
        ),

        SizedBox(height: 10),

        Padding(
          padding: EdgeInsets.symmetric(horizontal: 32),
          child: Text(
            tr(
              'Your order history will appear here once orders become available.',
            ),
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.black54),
          ),
        ),
      ],
    );
  }

  // ==========================================
  // SEARCH AND FILTER
  // ==========================================

  Widget _buildTop(int total, int shown) {
    final problem = _paymentsProblem;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (problem != null)
          Container(
            key: const Key('orders-status-problem'),
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.orange.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.cloud_off_outlined, color: Colors.orange),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    tr('Showing the statuses saved on this phone. {problem}', {
                      'problem': problem,
                    }),
                  ),
                ),
              ],
            ),
          ),
        TextField(
          key: const Key('order-search'),
          controller: _search,
          onChanged: (v) => setState(() => _query = v),
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: tr('Search your orders'),
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _query.isEmpty
                ? null
                : IconButton(
                    tooltip: tr('Clear search'),
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(() {
                      _search.clear();
                      _query = '';
                    }),
                  ),
            isDense: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            ChoiceChip(
              key: const Key('orders-all'),
              label: Text(tr('All orders')),
              selected: !_openOnly,
              onSelected: (_) => setState(() => _openOnly = false),
            ),
            ChoiceChip(
              key: const Key('orders-open'),
              label: Text(tr('Not yet delivered')),
              selected: _openOnly,
              onSelected: (_) => setState(() => _openOnly = true),
            ),
            PeriodFilter(
              value: _period,
              onChanged: (p) => setState(() => _period = p),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text.rich(
          key: const Key('orders-count'),
          TextSpan(
            children: [
              TextSpan(
                text: shown == 1
                    ? tr('1 order')
                    : tr('{n} orders', {'n': shown}),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              TextSpan(
                text: shown == total
                    ? tr(' placed')
                    : tr(' of {total} shown', {'total': total}),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
      ],
    );
  }

  // ==========================================
  // ORDER CARD
  // ==========================================

  /// From this width the card spreads out: header in one row, the
  /// buttons in a column beside the items.
  static const double _wideCard = 520;

  /// The list does not get wider than this (tablets, computers).
  static const double _maxListWidth = 1000;

  static const Color _linkColor = Color(0xFF007185);

  /// [child] at most [_maxListWidth] wide, centred.
  Widget _limitWidth(Widget child) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: _maxListWidth),
      child: child,
    ),
  );

  Widget _headerField(
    String label,
    String value, {
    CrossAxisAlignment align = CrossAxisAlignment.start,
  }) {
    return Column(
      crossAxisAlignment: align,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 11,
            letterSpacing: 0.5,
            color: Colors.black54,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 14),
        ),
      ],
    );
  }

  /// Who receives it: the delivery contact, or the store for pickup.
  String _deliverTo(CustomerOrder order) {
    if (order.fulfillmentMethod == FulfillmentMethod.pickup) {
      return tr('Store pickup');
    }
    final name = order.recipientName?.trim();
    return name == null || name.isEmpty ? tr('Home delivery') : name;
  }

  /// DELIVER TO with the whole address on hover (computer) or tap
  /// (phone), as Amazon's order cards (owner request 2026-12-26).
  Widget _deliverToField(CustomerOrder order) {
    final pickup = order.fulfillmentMethod == FulfillmentMethod.pickup;
    final address = order.deliveryAddress?.trim();
    if (pickup || address == null || address.isEmpty) {
      return _headerField(
        pickup ? tr('PICKUP') : tr('DELIVER TO'),
        _deliverTo(order),
      );
    }
    final phone = order.recipientPhone?.trim();
    return Tooltip(
      key: Key('deliver-to-${order.id}'),
      triggerMode: TooltipTriggerMode.tap,
      waitDuration: const Duration(milliseconds: 150),
      showDuration: const Duration(seconds: 8),
      preferBelow: true,
      padding: const EdgeInsets.all(14),
      margin: const EdgeInsets.symmetric(horizontal: 24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _border),
        boxShadow: const [
          BoxShadow(
            color: Color(0x33000000),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      richMessage: TextSpan(
        style: const TextStyle(
          color: Colors.black87,
          fontSize: 14,
          height: 1.4,
        ),
        children: [
          TextSpan(
            text: '${_deliverTo(order)}\n',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          TextSpan(text: address),
          if (phone != null && phone.isNotEmpty)
            TextSpan(text: tr('\nPhone: {phone}', {'phone': phone})),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            tr('DELIVER TO'),
            style: const TextStyle(
              fontSize: 11,
              letterSpacing: 0.5,
              color: Colors.black54,
            ),
          ),
          const SizedBox(height: 2),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  _deliverTo(order),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, color: _linkColor),
                ),
              ),
              const Icon(Icons.expand_more, size: 18, color: _linkColor),
            ],
          ),
        ],
      ),
    );
  }

  /// "Receipt": the order receipt PDF, as on the details page (named
  /// "Invoice" until 2026-12-27; the PDF says ORDER RECEIPT).
  Widget _receiptLink(CustomerOrder order) => InkWell(
    key: Key('receipt_${order.id}'),
    onTap: () => downloadOrderReceipt(
      context,
      order.copyWith(status: effectiveStatus(order, _payments[order.id])),
    ),
    child: Padding(
      padding: EdgeInsets.symmetric(vertical: 4),
      child: Text(
        tr('Receipt'),
        style: TextStyle(color: _linkColor, fontWeight: FontWeight.w600),
      ),
    ),
  );

  /// "View order details | Receipt".
  Widget _headerLinks(CustomerOrder order) => Wrap(
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      _detailsLink(order),
      const Padding(
        padding: EdgeInsets.symmetric(horizontal: 8),
        child: Text('|', style: TextStyle(color: Color(0xFFBBBBBB))),
      ),
      _receiptLink(order),
    ],
  );

  Widget _orderNumber(CustomerOrder order, OrderPaymentStatus? server) =>
      OrderNumberText(
        key: ValueKey('${order.id}-${server?.orderRef}'),
        orderId: order.id,
        orderRef: server?.orderRef,
        maxLines: 1,
        style: const TextStyle(fontSize: 12, color: Colors.black54),
      );

  Widget _detailsLink(CustomerOrder order) => InkWell(
    key: Key('details_${order.id}'),
    onTap: () => _openOrderDetails(order),
    child: Padding(
      padding: EdgeInsets.symmetric(vertical: 4),
      child: Text(
        tr('View order details'),
        style: TextStyle(color: _linkColor, fontWeight: FontWeight.w600),
      ),
    ),
  );

  Widget _buildHeader(
    CustomerOrder order,
    OrderPaymentStatus? server, {
    required bool wide,
  }) {
    final placed = _headerField(tr('ORDER PLACED'), longDate(order.createdAt));
    final total = _headerField(
      tr('TOTAL'),
      '₹${order.total.toStringAsFixed(2)}',
      align: wide ? CrossAxisAlignment.start : CrossAxisAlignment.end,
    );
    final deliverTo = _deliverToField(order);

    return Container(
      color: _headerGrey,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
      child: wide
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 150, child: placed),
                SizedBox(width: 100, child: total),
                Expanded(child: deliverTo),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      _orderNumber(order, server),
                      _headerLinks(order),
                    ],
                  ),
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: placed),
                    total,
                  ],
                ),
                const SizedBox(height: 8),
                deliverTo,
                const SizedBox(height: 8),
                _orderNumber(order, server),
                _headerLinks(order),
              ],
            ),
    );
  }

  Widget _buildItemRow(OrderItem item) {
    final product = widget.productLookup(item.productId);
    final combo = isComboProductId(item.productId);
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox.square(
            dimension: 80,
            child: ProductImage(
              key: Key('order-photo-${item.productId}'),
              productId: item.productId,
              icon:
                  product?.icon ??
                  (combo
                      ? Icons.local_offer_outlined
                      : Icons.shopping_basket_outlined),
              iconSize: 40,
              borderRadius: 8,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.productName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _linkColor,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${item.unit} × ${item.quantity}  ·  '
                  '₹${item.totalPrice.toStringAsFixed(2)}',
                  style: const TextStyle(fontSize: 13, color: Colors.black54),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  key: Key('buy-again-${item.productId}'),
                  onPressed: () => _buyAgain(item),
                  icon: const Icon(Icons.replay, size: 18),
                  label: Text(tr('Buy it again')),
                  // The site's soft green (owner request 2026-11-26).
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFEFF6E4),
                    foregroundColor: const Color(0xFF3F6A14),
                    side: const BorderSide(color: Color(0xFFB9D88F)),
                    elevation: 0,
                    visualDensity: VisualDensity.compact,
                    shape: const StadiumBorder(),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Asks, then cancels the order on the server (owner decision
  /// 2026-11-25: unpaid orders, before 9 PM the day before delivery).
  /// Pays a Cash on Delivery order online (owner request 2026-11-26).
  Future<void> _payOnline(CustomerOrder order) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            PaymentScreen(order: order, api: widget.api, payLater: true),
      ),
    );
    if (mounted) await _refreshOrders();
  }

  /// Puts a Cash on Delivery order on the milk bill (2026-12-31).
  Future<void> _moveToMilkBill(CustomerOrder order) async {
    final api = widget.api;
    if (api == null) return;
    final moved = await moveOrderToMilkBill(
      context,
      api: api,
      order: order,
      orderRef: _payments[order.id]?.orderRef,
    );
    if (moved && mounted) await _refreshOrders();
  }

  Future<void> _cancel(CustomerOrder order) async {
    final api = widget.api;
    if (api == null) return;
    final ref = _payments[order.id]?.orderRef;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Cancel this order?')),
        content: Text(
          tr(
            '{order} will not be delivered. Nothing has been paid, so there is nothing to refund.',
            {'order': ref ?? tr('This order')},
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('Keep order')),
          ),
          FilledButton(
            key: const Key('cancel-order-yes'),
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Cancel order')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await api.cancelOrder(order.id);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            tr('{order} is cancelled.', {'order': ref ?? tr('The order')}),
          ),
        ),
      );
    } on PaymentRejectedException catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(tr(error.message))));
    } on OrderApiException catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(tr(error.message))));
    }
    await _loadPayments();
  }

  /// "Ask to cancel": a request in the order's help conversation.
  Future<void> _askToCancel(CustomerOrder order) async {
    final support = widget.support;
    if (support == null) return;
    final sent = await askToCancelOrder(
      context,
      support: support,
      orderId: order.id,
      orderRef: _payments[order.id]?.orderRef,
      queryId: _help[order.id]?.id,
    );
    if (sent && mounted) await _loadHelp();
  }

  /// "Return or replace items"; the list is read again after a request.
  Future<void> _askReturn(CustomerOrder order) async {
    final sent = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ReturnRequestScreen(
          orderId: order.id,
          orderRef: _payments[order.id]?.orderRef,
          api: widget.returns,
        ),
      ),
    );
    if (sent == true && mounted) {
      // The new request shows on the Returns tab.
      _tabs.animateTo(1);
      await _returnsList.currentState?.reload();
      await _loadPayments();
    }
  }

  /// Delivered, or at least a part of it.
  bool _isDelivered(CustomerOrder order) {
    final server = _payments[order.id];
    return effectiveStatus(order, server) == OrderStatus.delivered ||
        (server?.parts.any((p) => p.status == 'delivered') ?? false);
  }

  /// "Track order", "Rate this order", "View order details", "Get help
  /// with this order", and "Cancel order" while the server allows it.
  List<Widget> _actions(CustomerOrder order) {
    final style = OutlinedButton.styleFrom(
      minimumSize: const Size.fromHeight(42),
      shape: const StadiumBorder(),
      foregroundColor: Colors.black87,
      side: const BorderSide(color: _border),
    );
    return [
      if (_payments[order.id]?.canPayOnline ?? false)
        FilledButton.icon(
          key: Key('pay-online-${order.id}'),
          onPressed: () => _payOnline(order),
          style: FilledButton.styleFrom(
            backgroundColor: _brandGreen,
            shape: const StadiumBorder(),
          ),
          icon: const Icon(Icons.credit_card, size: 18),
          label: Text(tr('Pay online now')),
        ),
      // Subscribers: on the milk bill instead (2026-12-31).
      if (widget.api != null &&
          (_payments[order.id]?.canMoveToMilkBill ?? false))
        OutlinedButton.icon(
          key: Key('move-to-milk-bill-${order.id}'),
          onPressed: () => _moveToMilkBill(order),
          style: style,
          icon: const Icon(Icons.receipt_long_outlined, size: 18),
          label: Text(tr('Move to milk bill')),
        ),
      // Track order (2026-12-26): orders the server knows.
      if ((widget.returns?.isSignedIn ?? false) &&
          _payments.containsKey(order.id))
        FilledButton(
          key: Key('track-${order.id}'),
          onPressed: () => showTrackOrder(
            context,
            orderId: order.id,
            orderRef: _payments[order.id]?.orderRef,
            deliveryDate: order.deliveryDate,
            api: widget.returns,
          ),
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(42),
            backgroundColor: const Color(0xFFFFD814),
            foregroundColor: Colors.black87,
            shape: const StadiumBorder(),
            elevation: 0,
          ),
          child: Text(tr('Track order')),
        ),
      // Return or replace (2026-12-26): while the server allows it
      // (24 hours after delivery, not Fresh Dairy).
      if ((widget.returns?.isSignedIn ?? false) &&
          _payments[order.id]?.returnUntil != null)
        OutlinedButton(
          key: Key('return-${order.id}'),
          onPressed: () => _askReturn(order),
          style: style,
          child: Text(tr('Return or replace items')),
        ),
      if (_isDelivered(order) &&
          OrderDestination.sendsToServer &&
          (sudhamrtamFeedback?.isSignedIn ?? false))
        OutlinedButton(
          key: Key('rate-${order.id}'),
          onPressed: () => showRateOrder(context, orderId: order.id),
          style: style,
          child: Text(tr('Rate this order')),
        ),
      OutlinedButton(
        key: Key('details-button-${order.id}'),
        onPressed: () => _openOrderDetails(order),
        style: style,
        child: Text(tr('View order details')),
      ),
      OutlinedButton(
        key: Key('help-${order.id}'),
        onPressed: () => _openHelp(order),
        style: style,
        child: Text(
          _help.containsKey(order.id)
              ? tr('Open help conversation')
              : tr('Get help with this order'),
        ),
      ),
      if (_payments[order.id]?.canCancel ?? false)
        OutlinedButton(
          key: Key('cancel-order-${order.id}'),
          onPressed: () => _cancel(order),
          style: style.copyWith(
            foregroundColor: WidgetStatePropertyAll(Colors.red.shade700),
          ),
          child: Text(tr('Cancel order')),
        ),
      // A phone order Sudhamrtam placed: a request instead (2026-12-31).
      if ((_payments[order.id]?.canAskToCancel ?? false) &&
          (widget.support?.isSignedIn ?? false))
        OutlinedButton(
          key: Key('ask-cancel-${order.id}'),
          onPressed: () => _askToCancel(order),
          style: style.copyWith(
            foregroundColor: WidgetStatePropertyAll(Colors.red.shade700),
          ),
          child: Text(tr('Ask to cancel')),
        ),
    ];
  }

  /// "Help request Q-1023 · New reply" under the status, when the order
  /// has a conversation; tapping it opens it.
  Widget? _helpLine(CustomerOrder order) {
    final q = _help[order.id];
    if (q == null) return null;
    final (String state, Color color) = q.unread
        ? (tr('New reply'), const Color(0xFFE65100))
        : q.isResolved
        ? (tr('Resolved'), const Color(0xFF4E8A1E))
        : q.lastFromSudhamrtam
        ? (tr('Replied'), const Color(0xFF4E8A1E))
        : (tr('Waiting for Sudhamrtam'), Colors.black54);
    return InkWell(
      key: Key('help-line-${order.id}'),
      onTap: () => _openHelp(order),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Icon(
              q.unread ? Icons.mark_chat_unread_outlined : Icons.chat_outlined,
              size: 18,
              color: color,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: tr('Help request {ref}', {'ref': q.ref ?? ''}),
                      style: const TextStyle(color: Colors.black87),
                    ),
                    const TextSpan(text: '  ·  '),
                    TextSpan(
                      text: state,
                      style: TextStyle(
                        color: color,
                        fontWeight: q.unread ? FontWeight.bold : null,
                      ),
                    ),
                  ],
                ),
                style: const TextStyle(fontSize: 13.5),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOrderCard(CustomerOrder order) {
    final server = _payments[order.id];
    final headline =
        partsHeadline(server) ??
        orderHeadline(order, effectiveStatus(order, server));
    final payment = paymentLabel(order, server);
    final more = order.items.length - _itemsShown;

    // Where the order is now, how it is paid, and its items.
    final summary = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // A soft tinted pill (owner request 2026-11-26).
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: headline.color.withValues(alpha: 0.09),
            border: Border.all(color: headline.color.withValues(alpha: 0.25)),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(headline.icon, color: headline.color, size: 18),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  tr(headline.text),
                  key: Key('delivery_${order.id}'),
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: headline.color,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 10,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            StatusChip(payment, key: Key('payment_${order.id}')),
            Text(
              _formatFulfillment(order.fulfillmentMethod),
              style: const TextStyle(fontSize: 13, color: Colors.black54),
            ),
          ],
        ),
        ?_helpLine(order),
        // Delivered in parts (2026-12-09).
        OrderPartsNote(server: server),
        if (server?.replacementForRef case final ref?)
          ReplacementForNote(
            key: Key('replacement-for-${order.id}'),
            orderRef: ref,
          ),
        const SizedBox(height: 16),
        for (final item in order.items.take(_itemsShown)) _buildItemRow(item),
        if (more > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              more == 1
                  ? tr('+ 1 more item')
                  : tr('+ {n} more items', {'n': more}),
              style: const TextStyle(color: Colors.black54),
            ),
          ),
      ],
    );

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: _border),
        borderRadius: BorderRadius.circular(10),
      ),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= _wideCard;
          final actions = _actions(order);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeader(order, server, wide: wide),
              const Divider(height: 1, color: _border),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                child: wide
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: summary),
                          const SizedBox(width: 24),
                          SizedBox(
                            width: 210,
                            child: Column(
                              children: [
                                for (final a in actions) ...[
                                  a,
                                  const SizedBox(height: 10),
                                ],
                              ],
                            ),
                          ),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          summary,
                          for (final a in actions) ...[
                            a,
                            const SizedBox(height: 10),
                          ],
                        ],
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  // ==========================================
  // DATABASE ERROR STATE
  // ==========================================

  Widget _buildErrorState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 56, color: Colors.orange),

            const SizedBox(height: 16),

            Text(
              tr('Unable to Load Orders'),
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),

            const SizedBox(height: 8),

            Text(tr('Please try again.'), textAlign: TextAlign.center),

            const SizedBox(height: 16),

            FilledButton(onPressed: _refreshOrders, child: Text(tr('Retry'))),
          ],
        ),
      ),
    );
  }

  // ==========================================
  // MAIN SCREEN
  // ==========================================

  @override
  Widget build(BuildContext context) {
    return SiteScaffold(
      appBar: PageAppBar(
        title: Text(_hasReturnsTab ? tr('Returns & Orders') : tr('My Orders')),
        actions: [
          IconButton(
            tooltip: tr('Refresh orders'),
            icon: const Icon(Icons.refresh),
            onPressed: _refreshOrders,
          ),
        ],
      ),

      body: _hasReturnsTab
          ? Column(
              children: [
                Material(
                  color: Colors.white,
                  child: TabBar(
                    controller: _tabs,
                    labelColor: const Color(0xFF3E6B12),
                    indicatorColor: _brandGreen,
                    tabs: [
                      Tab(key: Key('tab-orders'), text: tr('Orders')),
                      Tab(key: Key('tab-returns'), text: tr('Returns')),
                    ],
                  ),
                ),
                Expanded(
                  child: TabBarView(
                    controller: _tabs,
                    children: [
                      _ordersBody(),
                      ReturnsList(key: _returnsList, api: widget.returns!),
                    ],
                  ),
                ),
              ],
            )
          : _ordersBody(),
    );
  }

  Widget _ordersBody() {
    return FutureBuilder<List<CustomerOrder>>(
      future: _ordersFuture,
      builder: (context, snapshot) {
        // LOADING STATE

        if (snapshot.connectionState != ConnectionState.done ||
            _serverPending) {
          return const Center(
            child: CircularProgressIndicator(color: _brandGreen),
          );
        }

        // ERROR STATE

        if (snapshot.hasError) {
          return _buildErrorState();
        }

        final local = snapshot.data ?? <CustomerOrder>[];
        final orders = _serverAnswered
            ? serverOrdersWin(local, _serverOrders, serverIds: _payments.keys)
            : withServerOrders(local, _serverOrders);

        // EMPTY STATE

        if (orders.isEmpty) {
          return RefreshIndicator(
            onRefresh: _refreshOrders,
            child: _buildEmptyState(),
          );
        }

        // ORDER LIST

        final shown = _filtered(orders);
        return RefreshIndicator(
          onRefresh: _refreshOrders,
          child: ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(14),
            itemCount: shown.length + 1 + (shown.isEmpty ? 1 : 0),
            itemBuilder: (context, index) {
              if (index == 0) {
                return _limitWidth(_buildTop(orders.length, shown.length));
              }
              if (shown.isEmpty) {
                return Padding(
                  padding: EdgeInsets.only(top: 40),
                  child: Center(
                    child: Text(
                      tr('No orders match. Try another period or search.'),
                      style: TextStyle(color: Colors.black54),
                    ),
                  ),
                );
              }
              return _limitWidth(_buildOrderCard(shown[index - 1]));
            },
          ),
        );
      },
    );
  }
}
