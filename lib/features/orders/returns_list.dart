import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../services/returns_api_client.dart';
import '../milk_bills/milk_bills_screen.dart' show billMonthLabel, billRupees;
import '../shop/product_image.dart';
import 'return_request_screen.dart' show replyTimeText, returnProblems;
import 'track_order_sheet.dart' show trackDay, trackTime;
import '../../core/lang.dart';

/// What happened to a request, in the customer's words: the headline
/// and the lines under it (owner decisions 2026-12-26).
({String title, Color color, List<String> lines}) returnOutcome(
  CustomerReturn r,
) {
  const amber = Color(0xFFB26A00);
  const green = Color(0xFF2E7D32);
  const red = Color(0xFFC62828);
  if (r.isPending) {
    return (
      title: tr('Waiting for our reply'),
      color: amber,
      lines: [replyTimeText],
    );
  }
  if (r.status == 'rejected') {
    return (
      title: tr('Not approved'),
      color: red,
      lines: [
        if (r.decisionNote != null && r.decisionNote!.trim().isNotEmpty)
          r.decisionNote!.trim(),
      ],
    );
  }
  final lines = <String>[];
  String title;
  if (r.decision == 'replacement') {
    title = tr('Replacement approved');
    final ref = r.replacementOrderRef;
    final day = r.replacementDate;
    if (ref != null && day != null) {
      lines.add(
        tr('Free order {ref}, coming {day}. Nothing to pay.', {
          'ref': ref,
          'day': trackDay(day),
        }),
      );
    } else if (ref != null) {
      lines.add(tr('Free order {ref}. Nothing to pay.', {'ref': ref}));
    }
  } else {
    final amount = r.amountPaise;
    title = amount == null
        ? tr('Refund approved')
        : tr('Refund of {amount} approved', {'amount': billRupees(amount)});
    switch (r.refundWay) {
      case 'cashfree':
        lines.add(
          r.refundedAt == null
              ? tr('It goes back to the way you paid.')
              : tr('Refunded to the way you paid on {refundedAt}.', {
                  'refundedAt': trackTime(r.refundedAt!),
                }),
        );
      case 'bill':
        lines.add(
          r.creditedMonth == null
              ? tr('It comes off your next milk bill.')
              : tr('Taken off your {creditedMonth} milk bill.', {
                  'creditedMonth': billMonthLabel(r.creditedMonth!),
                }),
        );
      case 'cash_upi':
        lines.add(
          r.refundedAt == null
              ? tr('We will give it back in cash or by UPI.')
              : tr('Given back on {refundedAt}.', {
                  'refundedAt': trackTime(r.refundedAt!),
                }),
        );
    }
  }
  if (r.collectBack) {
    lines.add(switch (r.collected) {
      'collected' => tr('The item was collected back.'),
      'not_given' => tr(
        'The item was not handed back to our delivery partner.',
      ),
      _ => tr('Our delivery partner will collect the item back.'),
    });
  }
  return (title: title, color: green, lines: lines);
}

/// The Returns tab: the customer's return and replacement requests,
/// newest first.
class ReturnsList extends StatefulWidget {
  const ReturnsList({super.key, required this.api});

  final ReturnsApiClient api;

  @override
  State<ReturnsList> createState() => ReturnsListState();
}

class ReturnsListState extends State<ReturnsList> {
  late Future<List<CustomerReturn>> _returns = widget.api.mine();

  /// Reads the list again (after a new request).
  Future<void> reload() async {
    final next = widget.api.mine();
    setState(() => _returns = next);
    try {
      await next;
    } catch (_) {
      // Shown by the builder.
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<CustomerReturn>>(
      future: _returns,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(
            child: CircularProgressIndicator(color: Color(0xFF82B440)),
          );
        }
        final Widget body;
        if (snapshot.hasError) {
          final error = snapshot.error;
          body = _message(
            key: const Key('returns-error'),
            icon: Icons.cloud_off_outlined,
            text: error is ReturnsException
                ? tr(error.message)
                : tr('Your returns could not be read. Pull down to try again.'),
          );
        } else if (snapshot.data!.isEmpty) {
          body = _message(
            key: const Key('returns-empty'),
            icon: Icons.assignment_return_outlined,
            text: tr(
              'No returns yet. If something in a delivered order is not right, tap "Return or replace items" on the order within 24 hours.',
            ),
          );
        } else {
          body = Column(
            children: [
              for (final r in snapshot.data!)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _ReturnCard(r: r, api: widget.api),
                ),
            ],
          );
        }
        return RefreshIndicator(
          onRefresh: reload,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(14),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 900),
                  child: body,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _message({
    required Key key,
    required IconData icon,
    required String text,
  }) {
    return Padding(
      key: key,
      padding: const EdgeInsets.only(top: 60, left: 20, right: 20),
      child: Column(
        children: [
          Icon(icon, size: 56, color: Colors.black26),
          const SizedBox(height: 12),
          Text(
            text,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.black54),
          ),
        ],
      ),
    );
  }
}

class _ReturnCard extends StatelessWidget {
  const _ReturnCard({required this.r, required this.api});

  final CustomerReturn r;
  final ReturnsApiClient api;

  @override
  Widget build(BuildContext context) {
    final outcome = returnOutcome(r);
    final wants = r.wants == 'replacement' ? tr('Replacement') : tr('Refund');
    final problem = returnProblems[r.problem] ?? r.problem;
    return Container(
      key: Key('return-card-${r.id}'),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFD5D9D9)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: const BoxDecoration(
              color: Color(0xFFF0F2F2),
              borderRadius: BorderRadius.vertical(top: Radius.circular(10)),
            ),
            child: Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                Text(
                  tr('Order {orderRef}', {'orderRef': r.orderRef}),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(
                  tr('Asked {createdAt}', {
                    'createdAt': trackTime(r.createdAt),
                  }),
                  style: const TextStyle(color: Colors.black54),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  outcome.title,
                  key: Key('return-status-${r.id}'),
                  style: TextStyle(
                    color: outcome.color,
                    fontWeight: FontWeight.w700,
                    fontSize: 16,
                  ),
                ),
                for (final line in outcome.lines)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(line),
                  ),
                const SizedBox(height: 12),
                for (final item in r.items)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 44,
                          height: 44,
                          child: ProductImage(
                            productId: item.productId,
                            icon: Icons.shopping_basket_outlined,
                            iconSize: 22,
                            borderRadius: 6,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            '${item.productName} · ${item.unitLabel} × '
                            '${item.quantity}',
                          ),
                        ),
                      ],
                    ),
                  ),
                Text(
                  tr('You asked for: {wants} · {problem}', {
                    'wants': wants,
                    'problem': problem,
                  }),
                  style: const TextStyle(color: Colors.black54),
                ),
                if (r.note != null && r.note!.trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '"${r.note!.trim()}"',
                      style: const TextStyle(color: Colors.black54),
                    ),
                  ),
                if (r.askedBy == 'staff')
                  Padding(
                    padding: EdgeInsets.only(top: 4),
                    child: Text(
                      tr('Recorded for you by Sudhamrtam.'),
                      style: TextStyle(color: Colors.black54),
                    ),
                  ),
                if (r.photos > 0) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (var n = 1; n <= r.photos; n++)
                        _ReturnPhoto(
                          key: Key('return-card-photo-${r.id}-$n'),
                          load: () => api.photo(r.id, n),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A photo of the request, read from the server; tap to see it big.
class _ReturnPhoto extends StatefulWidget {
  const _ReturnPhoto({super.key, required this.load});

  final Future<Uint8List> Function() load;

  @override
  State<_ReturnPhoto> createState() => _ReturnPhotoState();
}

class _ReturnPhotoState extends State<_ReturnPhoto> {
  late final Future<Uint8List> _bytes = widget.load();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List>(
      future: _bytes,
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        return InkWell(
          onTap: bytes == null
              ? null
              : () => showDialog<void>(
                  context: context,
                  builder: (context) => Dialog(
                    child: InteractiveViewer(child: Image.memory(bytes)),
                  ),
                ),
          child: Container(
            width: 72,
            height: 72,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: const Color(0xFFF0F2F2),
              borderRadius: BorderRadius.circular(8),
            ),
            child: bytes != null
                ? Image.memory(bytes, fit: BoxFit.cover)
                : Icon(
                    snapshot.hasError
                        ? Icons.broken_image_outlined
                        : Icons.photo_outlined,
                    color: Colors.black38,
                  ),
          ),
        );
      },
    );
  }
}

/// On a free replacement order (2026-12-26): which order it replaces.
class ReplacementForNote extends StatelessWidget {
  const ReplacementForNote({super.key, required this.orderRef});

  final String orderRef;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFF3F8EC),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFD6E0C8)),
      ),
      child: Row(
        children: [
          const Icon(Icons.autorenew, size: 18, color: Color(0xFF4F7A1F)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              tr('Replacement for {orderRef}: free, nothing to pay.', {
                'orderRef': orderRef,
              }),
              style: const TextStyle(color: Color(0xFF3E6B12)),
            ),
          ),
        ],
      ),
    );
  }
}
