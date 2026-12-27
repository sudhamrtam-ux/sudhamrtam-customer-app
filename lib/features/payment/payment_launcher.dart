import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_cashfree_pg_sdk/api/cferrorresponse/cferrorresponse.dart';
import 'package:flutter_cashfree_pg_sdk/api/cfpayment/cfwebcheckoutpayment.dart';
import 'package:flutter_cashfree_pg_sdk/api/cfpaymentgateway/cfpaymentgatewayservice.dart';
import 'package:flutter_cashfree_pg_sdk/api/cfsession/cfsession.dart';
import 'package:flutter_cashfree_pg_sdk/api/cftheme/cftheme.dart';
import 'package:flutter_cashfree_pg_sdk/utils/cfenums.dart';

import '../../services/order_api_client.dart';
import 'web_checkout.dart';
import '../../core/lang.dart';

/// How the payment screen closed. This is never proof of payment:
/// only the server's check (with Cashfree) decides that.
sealed class PaymentLaunchResult {
  const PaymentLaunchResult();
}

/// The payment screen reported success; verify with the server.
class PaymentLaunchFinished extends PaymentLaunchResult {
  const PaymentLaunchFinished();
}

/// The payment failed or the customer closed the screen.
class PaymentLaunchFailed extends PaymentLaunchResult {
  /// What the customer is shown.
  final String message;

  /// The provider's own words when [message] is a plainer text.
  final String? providerMessage;

  const PaymentLaunchFailed(this.message, {this.providerMessage});

  /// Why it failed, told to Sudhamrtam (2026-12-25).
  String get detail => providerMessage ?? message;
}

/// Why online payment is not offered in the Windows app.
String get onlinePaymentNotHere => tr(
  'Online payment works in the Sudhamrtam phone app and on sudhamrtam.in. Please pay there, or choose Cash on Delivery.',
);

/// Cashfree refuses payments in an app that was not installed from the
/// Play Store, e.g. our APK from Drive (its server says "… is not
/// trusted source …"; owner test 2026-12-25): said plainly instead.
String get onlinePaymentNeedsPlayStore => tr(
  'Online payment in this app works only when the app is installed from the Play Store. Please install it from the Play Store, or pay on sudhamrtam.in. For an order you can also choose Cash on Delivery.',
);

/// What to show for Cashfree's [message] about a failed payment.
String paymentFailureText(String? message) {
  if (message == null || message.trim().isEmpty) {
    return tr('The payment was not completed.');
  }
  final text = message.toLowerCase();
  if (text.contains('not trusted source') || text.contains('whitelisted')) {
    return onlinePaymentNeedsPlayStore;
  }
  return message;
}

/// Opens a payment provider's payment screen.
abstract class PaymentLauncher {
  Future<PaymentLaunchResult> launch(PaymentSession session);
}

/// Cashfree's web checkout (UPI apps, cards, net banking). On the
/// website: Cashfree's pop-up checkout over the page (the SDK's own
/// web checkout would leave the website).
class CashfreePaymentLauncher implements PaymentLauncher {
  @override
  Future<PaymentLaunchResult> launch(PaymentSession session) {
    if (kIsWeb) return launchWebCheckout(session);
    if (!onlinePaymentWorksHere) {
      // The Windows app has no Cashfree checkout.
      return Future.value(PaymentLaunchFailed(onlinePaymentNotHere));
    }
    final completer = Completer<PaymentLaunchResult>();

    try {
      final cfSession = CFSessionBuilder()
          .setEnvironment(
            session.isSandbox
                ? CFEnvironment.SANDBOX
                : CFEnvironment.PRODUCTION,
          )
          .setOrderId(session.orderId)
          .setPaymentSessionId(session.paymentSessionId)
          .build();

      final theme = CFThemeBuilder()
          .setNavigationBarBackgroundColorColor('#82B440')
          .setNavigationBarTextColor('#FFFFFF')
          .setButtonBackgroundColor('#82B440')
          .build();

      final payment = CFWebCheckoutPaymentBuilder()
          .setSession(cfSession)
          .setTheme(theme)
          .build();

      final gateway = CFPaymentGatewayService();
      gateway.setCallback(
        (String orderId) {
          if (!completer.isCompleted) {
            completer.complete(const PaymentLaunchFinished());
          }
        },
        (CFErrorResponse error, String orderId) {
          if (!completer.isCompleted) {
            completer.complete(
              PaymentLaunchFailed(
                paymentFailureText(error.getMessage()),
                providerMessage: error.getMessage(),
              ),
            );
          }
        },
      );
      gateway.doPayment(payment);
    } catch (error) {
      if (!completer.isCompleted) {
        completer.complete(
          PaymentLaunchFailed(
            tr('The payment screen could not open: {why}', {'why': '$error'}),
          ),
        );
      }
    }

    return completer.future;
  }
}
