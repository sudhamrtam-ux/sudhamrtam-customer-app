import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../services/support_api_client.dart';

/// "Ask to cancel" (owner decision 2026-12-31): a phone order Sudhamrtam
/// placed for the customer cannot be cancelled in the app; the customer
/// sends a request in the order's Help & Support conversation, and
/// Sudhamrtam reviews it and cancels it. The message is in English, for
/// the staff app. Returns true when the request was sent.
Future<bool> askToCancelOrder(
  BuildContext context, {
  required SupportApiClient support,
  required String orderId,
  String? orderRef,
  String? queryId,
}) async {
  final reason = await showDialog<String>(
    context: context,
    builder: (_) => _AskToCancelDialog(orderRef: orderRef),
  );
  if (reason == null || !context.mounted) return false;
  final messenger = ScaffoldMessenger.of(context);
  final message = cancelRequestMessage(orderRef, reason);
  try {
    var id = queryId;
    if (id == null) {
      try {
        await support.send(
          newSupportQueryId(),
          topic: 'order',
          message: message,
          orderId: orderId,
        );
      } on SupportException catch (error) {
        // The order has a conversation already: write there.
        if (error.code != 'ORDER_HAS_QUERY' || error.queryId == null) {
          rethrow;
        }
        id = error.queryId;
      }
    }
    if (id != null) {
      await support.sendMessage(id, newSupportQueryId(), message);
    }
    messenger.showSnackBar(
      SnackBar(
        content: Text(tr('Request sent. We will review it and reply here.')),
      ),
    );
    return true;
  } on SupportException catch (error) {
    messenger.showSnackBar(SnackBar(content: Text(tr(error.message))));
    return false;
  }
}

/// What Sudhamrtam reads: "Please cancel SUD0000123. Reason: …".
String cancelRequestMessage(String? orderRef, String reason) {
  final why = reason.trim();
  return [
    'Please cancel ${orderRef ?? 'this order'}.',
    if (why.isNotEmpty) 'Reason: $why',
  ].join('\n');
}

/// Asks for an optional reason; pops it ('' without one), or null.
class _AskToCancelDialog extends StatefulWidget {
  const _AskToCancelDialog({this.orderRef});

  final String? orderRef;

  @override
  State<_AskToCancelDialog> createState() => _AskToCancelDialogState();
}

class _AskToCancelDialogState extends State<_AskToCancelDialog> {
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr('Ask to cancel this order?')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr(
              'Sudhamrtam placed {order} for you, so we cancel it for you. Send a request: we review it and reply in the app.',
              {'order': widget.orderRef ?? tr('This order')},
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('ask-cancel-reason'),
            controller: _reason,
            maxLength: 300,
            maxLines: 2,
            decoration: InputDecoration(
              labelText: tr('Reason (optional)'),
              border: const OutlineInputBorder(),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Keep order')),
        ),
        FilledButton(
          key: const Key('ask-cancel-send'),
          onPressed: () => Navigator.pop(context, _reason.text),
          child: Text(tr('Send request')),
        ),
      ],
    );
  }
}
