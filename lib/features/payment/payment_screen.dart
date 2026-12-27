import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/widgets/site_layout.dart';

import '../../database/order_database_service.dart';
import '../../models/customer_order.dart';
import '../../services/order_api_client.dart';
import '../checkout/order_destination.dart';
import '../orders/order_details_screen.dart';
import 'payment_launcher.dart';
import '../../core/widgets/page_app_bar.dart';
import '../../core/lang.dart';

const _green = Color(0xFF82B440);

enum _Phase {
  starting,
  paying,
  checking,
  paid,
  notPaid,
  cashOnDelivery,
  closed,
}

/// Pays for a placed online order with Cashfree.
///
/// The order already exists on the server. Whether it is paid is
/// always decided by the server (which asks Cashfree), never by
/// the payment screen's own result. If the payment does not go
/// through, the customer can try again or switch the order to
/// Cash on Delivery.
class PaymentScreen extends StatefulWidget {
  PaymentScreen({
    super.key,
    required this.order,
    OrderApiClient? api,
    PaymentLauncher? launcher,
    this.confirmDelay = const Duration(seconds: 2),
    this.autoStart = true,
    this.payLater = false,
  }) : api = api ?? OrderDestination.server,
       launcher = launcher ?? CashfreePaymentLauncher();

  final CustomerOrder order;

  /// Null when the app has no server (payment impossible).
  final OrderApiClient? api;
  final PaymentLauncher launcher;

  /// Wait between checks while Cashfree confirms a payment.
  final Duration confirmDelay;

  /// Opens the payment screen at once.
  final bool autoStart;

  /// A Cash on Delivery order paid online later (2026-11-26): not
  /// paying leaves it Cash on Delivery, with Try Again.
  final bool payLater;

  @override
  State<PaymentScreen> createState() => _PaymentScreenState();
}

class _PaymentScreenState extends State<PaymentScreen> {
  _Phase _phase = _Phase.starting;
  String? _message;
  DateTime? _payBy;
  bool _sandbox = false;
  bool _busy = false;

  String get _orderId => widget.order.id;

  @override
  void initState() {
    super.initState();
    if (widget.api == null) {
      _phase = _Phase.notPaid;
      _message = tr('Online payment needs a connection to Sudhamrtam.');
    } else if (widget.autoStart) {
      _pay();
    } else {
      _check();
    }
  }

  void _show(_Phase phase, [String? message]) {
    if (!mounted) return;
    setState(() {
      _phase = phase;
      _message = message;
    });
  }

  Future<void> _pay() async {
    final api = widget.api;
    if (api == null || _busy) return;
    // The Windows app (2026-11-25) has no Cashfree checkout: starting a
    // payment would leave a Cashfree order open, which then holds up
    // "Pay by Cash on Delivery instead" until Cashfree closes it.
    if (!onlinePaymentWorksHere) {
      _show(_Phase.notPaid, onlinePaymentNotHere);
      return;
    }
    _busy = true;
    _show(_Phase.starting);

    try {
      final PaymentSession session;
      try {
        session = await api.startPayment(_orderId);
      } on PaymentRejectedException catch (error) {
        if (error.isAlreadyPaid) {
          await _confirm(api);
        } else {
          await _applyRejection(error);
        }
        return;
      }

      if (mounted) setState(() => _sandbox = session.isSandbox);
      _show(_Phase.paying);

      final result = await widget.launcher.launch(session);
      // Why it failed, told to Sudhamrtam in the background (2026-12-25).
      if (result is PaymentLaunchFailed) {
        unawaited(api.reportPaymentFailure(_orderId, result.detail));
      }
      await _confirm(
        api,
        launchMessage: result is PaymentLaunchFailed
            ? tr(result.message)
            : null,
        expectPaid: result is PaymentLaunchFinished,
      );
    } on OrderApiException catch (error) {
      _show(_Phase.notPaid, tr(error.message));
    } finally {
      _busy = false;
    }
  }

  /// Checks with the server. After a reported success, Cashfree
  /// may need a moment, so a few checks are made.
  Future<void> _confirm(
    OrderApiClient api, {
    String? launchMessage,
    bool expectPaid = false,
  }) async {
    _show(_Phase.checking);
    var status = await api.checkPayment(_orderId);

    for (var i = 0; expectPaid && status.isAwaitingPayment && i < 3; i++) {
      await Future<void>.delayed(widget.confirmDelay);
      status = await api.checkPayment(_orderId);
    }

    await _applyStatus(
      status,
      notPaidMessage: expectPaid
          ? tr(
              'We have not received the payment confirmation yet. If money was deducted, tap Check Payment in a minute.',
            )
          : launchMessage ?? tr('The payment was not completed.'),
    );
  }

  Future<void> _check() async {
    final api = widget.api;
    if (api == null || _busy) return;
    _busy = true;
    try {
      await _confirm(
        api,
        launchMessage: tr('This order has not been paid yet.'),
      );
    } on OrderApiException catch (error) {
      _show(_Phase.notPaid, tr(error.message));
    } on PaymentRejectedException catch (error) {
      await _applyRejection(error);
    } finally {
      _busy = false;
    }
  }

  Future<void> _switchToCashOnDelivery() async {
    final api = widget.api;
    if (api == null || _busy) return;
    _busy = true;
    _show(_Phase.checking);

    try {
      final status = await api.switchToCashOnDelivery(_orderId);
      await _applyStatus(status);
    } on PaymentRejectedException catch (error) {
      if (error.isAlreadyPaid) {
        await _applyStatus(await api.fetchPaymentStatus(_orderId));
      } else if (error.code == 'PAYMENT_IN_PROGRESS') {
        _show(_Phase.notPaid, tr(error.message));
      } else {
        await _applyRejection(error);
      }
    } on OrderApiException catch (error) {
      _show(_Phase.notPaid, tr(error.message));
    } finally {
      _busy = false;
    }
  }

  Future<void> _applyStatus(
    OrderPaymentStatus status, {
    String? notPaidMessage,
  }) async {
    if (mounted) setState(() => _payBy = status.paymentDueAt);

    if (status.isPaid) {
      // Keep the order on this phone in step with the server.
      await OrderDatabaseService.instance.updatePaymentMethod(
        _orderId,
        OrderPaymentMethod.online,
      );
      _show(_Phase.paid);
    } else if (status.isCashOnDelivery) {
      // Keep the order on this phone in step with the server.
      await OrderDatabaseService.instance.updatePaymentMethod(
        _orderId,
        OrderPaymentMethod.cashOnDelivery,
      );
      _show(_Phase.cashOnDelivery);
    } else if (status.isCancelledUnpaid) {
      await OrderDatabaseService.instance.updateOrderStatus(
        _orderId,
        OrderStatus.cancelled,
      );
      _show(
        _Phase.closed,
        tr('This order was cancelled because it was not paid in time.'),
      );
    } else {
      _show(
        _Phase.notPaid,
        notPaidMessage ?? tr('This order has not been paid yet.'),
      );
    }
  }

  Future<void> _applyRejection(PaymentRejectedException error) async {
    switch (error.code) {
      case 'NOT_ONLINE_PAYMENT':
        await OrderDatabaseService.instance.updatePaymentMethod(
          _orderId,
          OrderPaymentMethod.cashOnDelivery,
        );
        _show(_Phase.cashOnDelivery);
      case 'ORDER_CANCELLED':
      case 'PAYMENT_WINDOW_CLOSED':
        _show(_Phase.closed, tr(error.message));
      case 'PAY_LATER_CLOSED':
        _show(_Phase.cashOnDelivery, tr(error.message));
      default:
        _show(_Phase.notPaid, tr(error.message));
    }
  }

  Future<void> _viewOrder() async {
    final saved = await OrderDatabaseService.instance.getOrderById(_orderId);
    if (!mounted) return;
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (context) => OrderDetailsScreen(order: saved ?? widget.order),
      ),
    );
  }

  String _time(DateTime time) {
    final local = time.toLocal();
    final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
    final minute = local.minute.toString().padLeft(2, '0');
    final now = DateTime.now();
    final today =
        local.year == now.year &&
        local.month == now.month &&
        local.day == now.day;
    final clock = '$hour:$minute ${local.hour < 12 ? 'AM' : 'PM'}';
    return today
        ? tr('{time} today', {'time': clock})
        : tr('{time} on {date}', {
            'time': clock,
            'date': '${local.day}/${local.month}',
          });
  }

  @override
  Widget build(BuildContext context) {
    // Delivery is free: the items less any coupon (2026-12-03).
    final total = '₹${widget.order.total.toStringAsFixed(2)}';

    return SiteScaffold(
      appBar: PageAppBar(title: Text(tr('Payment'))),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            if (_sandbox)
              Container(
                key: const Key('sandboxBanner'),
                padding: const EdgeInsets.all(12),
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF8E1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  tr('Test mode: no real money is charged.'),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            Text(
              tr('Order total'),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            Text(
              total,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineMedium
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 32),
            ..._body(),
          ],
        ),
      ),
    );
  }

  List<Widget> _body() {
    switch (_phase) {
      case _Phase.starting:
        return _waiting(tr('Opening the payment page…'));
      case _Phase.checking:
        return _waiting(tr('Checking your payment…'));
      case _Phase.paying:
        return [
          ..._waiting(tr('Complete the payment on the Cashfree page.')),
          const SizedBox(height: 16),
          TextButton(
            onPressed: _check,
            child: Text(tr('I have paid: check payment')),
          ),
        ];
      case _Phase.paid:
        return _result(
          key: 'paymentPaid',
          icon: Icons.check_circle,
          color: _green,
          title: tr('Payment successful'),
          detail: tr('Thank you! Your order is confirmed and paid.'),
          actions: [_primary(tr('View Order'), _viewOrder)],
        );
      case _Phase.cashOnDelivery:
        if (widget.payLater) {
          final closed = _message != null;
          return _result(
            key: 'paymentCod',
            icon: Icons.payments_outlined,
            color: Colors.orange,
            title: closed ? tr('Pay on delivery') : tr('Not paid online'),
            detail:
                _message ??
                tr(
                  'Nothing was charged. Your order stays Cash on Delivery: pay the delivery partner in cash or UPI, or try paying online again until 9 PM the day before delivery.',
                ),
            actions: [
              if (!closed && onlinePaymentWorksHere) ...[
                _primary(tr('Try Again'), _pay),
                const SizedBox(height: 12),
              ],
              OutlinedButton(
                onPressed: _viewOrder,
                style: OutlinedButton.styleFrom(
                  foregroundColor: _green,
                  side: const BorderSide(color: _green),
                  minimumSize: const Size.fromHeight(48),
                ),
                child: Text(tr('View Order')),
              ),
            ],
          );
        }
        return _result(
          key: 'paymentCod',
          icon: Icons.payments_outlined,
          color: _green,
          title: tr('Cash on Delivery'),
          detail: tr(
            'Your order is confirmed. Please pay in cash on delivery.',
          ),
          actions: [_primary(tr('View Order'), _viewOrder)],
        );
      case _Phase.closed:
        return _result(
          key: 'paymentClosed',
          icon: Icons.cancel_outlined,
          color: Colors.red,
          title: tr('Order not paid'),
          detail: _message ?? tr('This order can no longer be paid.'),
          actions: [_primary(tr('View Order'), _viewOrder)],
        );
      case _Phase.notPaid:
        final payBy = _payBy;
        return _result(
          key: 'paymentNotPaid',
          icon: Icons.error_outline,
          color: Colors.orange,
          title: tr('Payment not completed'),
          detail: [
            _message ?? tr('The payment was not completed.'),
            if (payBy != null)
              tr('Pay by {time}, or the order is cancelled.', {
                'time': _time(payBy),
              }),
          ].join('\n\n'),
          actions: [
            if (onlinePaymentWorksHere) ...[
              _primary(tr('Try Again'), _pay),
              const SizedBox(height: 12),
            ],
            OutlinedButton(
              key: const Key('payByCash'),
              onPressed: _switchToCashOnDelivery,
              style: OutlinedButton.styleFrom(
                foregroundColor: _green,
                side: const BorderSide(color: _green),
                minimumSize: const Size.fromHeight(48),
              ),
              child: Text(tr('Pay by Cash on Delivery instead')),
            ),
            const SizedBox(height: 4),
            TextButton(onPressed: _check, child: Text(tr('Check Payment'))),
            TextButton(onPressed: _viewOrder, child: Text(tr('View Order'))),
          ],
        );
    }
  }

  List<Widget> _waiting(String text) => [
    const Center(child: CircularProgressIndicator(color: _green)),
    const SizedBox(height: 16),
    Text(text, textAlign: TextAlign.center),
  ];

  List<Widget> _result({
    required String key,
    required IconData icon,
    required Color color,
    required String title,
    required String detail,
    required List<Widget> actions,
  }) => [
    Icon(icon, key: Key(key), size: 72, color: color),
    const SizedBox(height: 16),
    Text(
      title,
      textAlign: TextAlign.center,
      style: Theme.of(context).textTheme.titleLarge
          ?.copyWith(fontWeight: FontWeight.bold),
    ),
    const SizedBox(height: 8),
    Text(detail, textAlign: TextAlign.center),
    const SizedBox(height: 32),
    ...actions,
  ];

  Widget _primary(String label, VoidCallback onPressed) => FilledButton(
    onPressed: onPressed,
    style: FilledButton.styleFrom(
      backgroundColor: _green,
      minimumSize: const Size.fromHeight(48),
    ),
    child: Text(label),
  );
}
