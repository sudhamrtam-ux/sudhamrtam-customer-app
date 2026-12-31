import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../database/order_database_service.dart';
import '../../models/customer_order.dart';
import '../../services/order_api_client.dart';

/// "Move to milk bill" (owner decisions 2026-12-31): a subscriber puts
/// a Cash on Delivery order on their monthly milk bill, until 9 PM the
/// day before delivery. Asks first; returns true when it was moved.
Future<bool> moveOrderToMilkBill(
  BuildContext context, {
  required OrderApiClient api,
  required CustomerOrder order,
  String? orderRef,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(tr('Add to your milk bill?')),
      content: Text(
        tr(
          '{order} goes on your monthly milk bill. Nothing to pay at the door.',
          {'order': orderRef ?? tr('This order')},
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(tr('Not now')),
        ),
        FilledButton(
          key: const Key('move-to-milk-bill-yes'),
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF82B440),
          ),
          onPressed: () => Navigator.pop(context, true),
          child: Text(tr('Add to milk bill')),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return false;
  final messenger = ScaffoldMessenger.of(context);
  try {
    await api.moveToMilkBill(order.id);
    // Keep the order on this phone in step with the server.
    await OrderDatabaseService.instance.updatePaymentMethod(
      order.id,
      OrderPaymentMethod.monthlyBill,
    );
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          tr('{order} is on your milk bill.', {
            'order': orderRef ?? tr('The order'),
          }),
        ),
      ),
    );
    return true;
  } on PaymentRejectedException catch (error) {
    messenger.showSnackBar(SnackBar(content: Text(tr(error.message))));
  } on OrderApiException catch (error) {
    messenger.showSnackBar(SnackBar(content: Text(tr(error.message))));
  }
  return false;
}
