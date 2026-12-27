import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../app/sudhamrtam_app.dart' show sudhamrtamFeedback;
import '../../database/order_ref_service.dart';
import '../../services/feedback_api_client.dart';
import '../checkout/order_destination.dart';
import '../../core/lang.dart';

const _green = Color(0xFF4F7A1F);
const _brand = Color(0xFF82B440);
const _line = Color(0xFFD6E0C8);

/// "QR" next to Receipt (owner request 2026-12-24): the order's number
/// as a QR, for Sudhamrtam staff to scan when the customer asks about
/// the order. Shown once the order has its short number.
class OrderQrButton extends StatefulWidget {
  const OrderQrButton({super.key, required this.orderId, this.orderRef});

  final String orderId;

  /// Known already (from the server); else read from the phone.
  final String? orderRef;

  @override
  State<OrderQrButton> createState() => _OrderQrButtonState();
}

class _OrderQrButtonState extends State<OrderQrButton> {
  String? _ref;

  @override
  void initState() {
    super.initState();
    _ref = widget.orderRef;
    if (_ref == null && OrderDestination.sendsToServer) _lookUp();
  }

  Future<void> _lookUp() async {
    try {
      final ref = await OrderRefService.instance.refFor(widget.orderId);
      if (mounted && ref != null) setState(() => _ref = ref);
    } catch (_) {
      // No QR without the number.
    }
  }

  void _show(String ref) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      key: const Key('order-qr-dialog'),
      title: Text(tr('Order {ref}', {'ref': ref})),
      content: SizedBox(
        width: 260,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            QrImageView(
              key: const Key('order-qr-image'),
              data: ref,
              size: 220,
              backgroundColor: Colors.white,
            ),
            const SizedBox(height: 8),
            Text(
              tr(
                'Show this to Sudhamrtam staff when you ask about this order. It only has the order number.',
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Close')),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final ref = _ref;
    if (ref == null) return const SizedBox.shrink();
    return OutlinedButton.icon(
      key: const Key('order-qr'),
      onPressed: () => _show(ref),
      style: OutlinedButton.styleFrom(
        foregroundColor: _green,
        side: const BorderSide(color: _brand),
        visualDensity: VisualDensity.compact,
      ),
      icon: const Icon(Icons.qr_code_2, size: 18),
      label: const Text('QR'),
    );
  }
}

/// "How was this order?" (owner decision 2026-12-24): after delivery,
/// stars and an optional note, once per order; Sudhamrtam sees it on the
/// order. Hidden when not signed in or without the server.
class RateOrderCard extends StatefulWidget {
  const RateOrderCard({super.key, required this.orderId, this.api});

  final String orderId;

  /// For tests; else the app's feedback client.
  final FeedbackApiClient? api;

  @override
  State<RateOrderCard> createState() => _RateOrderCardState();
}

class _RateOrderCardState extends State<RateOrderCard> {
  FeedbackApiClient? get _api => widget.api ?? sudhamrtamFeedback;

  /// Null while checking; then the saved rating, or 0 for not rated.
  int? _rated;
  bool _hidden = false;
  int _stars = 0;
  final _note = TextEditingController();
  bool _busy = false;
  String? _error;

  /// Kept for retries, so it is saved once.
  final _id = newFeedbackId();

  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    final api = _api;
    if (api == null || !api.isSignedIn) {
      setState(() => _hidden = true);
      return;
    }
    try {
      final mine = await api.fetchMine();
      final saved = mine.where((f) => f.orderId == widget.orderId);
      if (mounted) {
        setState(() => _rated = saved.isEmpty ? 0 : saved.first.rating);
      }
    } catch (_) {
      // Offline: ask; the server says if it was rated already.
      if (mounted) setState(() => _rated = 0);
    }
  }

  Future<void> _send() async {
    final api = _api;
    if (api == null || _stars == 0 || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final saved = await api.send(
        _id,
        rating: _stars,
        topic: 'products',
        message: _note.text.trim(),
        orderId: widget.orderId,
      );
      if (mounted) setState(() => _rated = saved.rating);
    } on FeedbackException catch (e) {
      if (!mounted) return;
      if (e.code == 'ALREADY_RATED') {
        setState(() => _rated = _stars);
      } else if (e.code == 'NOT_DELIVERED' || e.code == 'ORDER_NOT_FOUND') {
        setState(() => _hidden = true);
      } else {
        setState(() => _error = tr(e.message));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _starRow({required int filled, bool tappable = false}) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (var i = 1; i <= 5; i++)
        tappable
            ? IconButton(
                key: Key('rate-star-$i'),
                tooltip: '$i of 5',
                visualDensity: VisualDensity.compact,
                onPressed: _busy ? null : () => setState(() => _stars = i),
                icon: Icon(
                  i <= filled ? Icons.star_rounded : Icons.star_outline_rounded,
                  color: const Color(0xFFE8A317),
                  size: 32,
                ),
              )
            : Icon(
                i <= filled ? Icons.star_rounded : Icons.star_outline_rounded,
                color: const Color(0xFFE8A317),
                size: 22,
              ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final rated = _rated;
    if (_hidden || rated == null) return const SizedBox.shrink();
    return Container(
      key: const Key('rate-order'),
      width: double.infinity,
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEF),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _line),
      ),
      child: rated > 0
          ? Row(
              key: const Key('rate-order-done'),
              children: [
                Expanded(
                  child: Text(
                    tr('Thank you for rating this order.'),
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                _starRow(filled: rated),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr('How was this order?'),
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: _green,
                  ),
                ),
                const SizedBox(height: 4),
                _starRow(filled: _stars, tappable: true),
                if (_stars > 0) ...[
                  const SizedBox(height: 6),
                  TextField(
                    key: const Key('rate-note'),
                    controller: _note,
                    maxLines: 2,
                    maxLength: 500,
                    decoration: InputDecoration(
                      hintText: tr('Tell us more (optional)'),
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        _error!,
                        style: const TextStyle(color: Color(0xFFB3261E)),
                      ),
                    ),
                  FilledButton(
                    key: const Key('rate-send'),
                    onPressed: _busy ? null : _send,
                    style: FilledButton.styleFrom(backgroundColor: _brand),
                    child: Text(_busy ? tr('Sending…') : tr('Send rating')),
                  ),
                ],
              ],
            ),
    );
  }
}
