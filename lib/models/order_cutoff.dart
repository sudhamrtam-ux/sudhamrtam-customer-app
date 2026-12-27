import 'cart_item.dart';
import 'product.dart';
import '../core/lang.dart';

/// Closing time for next-morning delivery (owner decisions
/// 2026-12-20): the shop closes at 9 PM, vegetables at 7 PM because
/// they are bought then. An order with vegetables follows the 7 PM, as
/// on the server.

/// The shop's own closing hour (India time), where the server's order
/// rules are not at hand.
const shopCutoffHour = 21;

DateTime _india(DateTime now) =>
    now.toUtc().add(const Duration(hours: 5, minutes: 30));

/// The morning an order placed at [now] comes when ordering closes at
/// [hour]: tomorrow before it, otherwise the day after.
DateTime deliveryDateAt(DateTime now, int hour) {
  final ist = _india(now);
  return DateTime(ist.year, ist.month, ist.day + (ist.hour < hour ? 1 : 2));
}

/// 19 → "7 PM".
String cutoffHourText(int hour) {
  final h = hour % 12 == 0 ? 12 : hour % 12;
  return '$h ${hour % 24 < 12 ? 'AM' : 'PM'}';
}

const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// "Tue, 22 Dec".
String shortDayText(DateTime date) =>
    '${_days[date.weekday - 1]}, ${date.day} ${_months[date.month - 1]}';

/// For a product that closes before the shop: "Order by 7 PM for
/// tomorrow", then "Comes Tue, 22 Dec"; null for the others.
String? productCutoffText(Product? product, DateTime now) {
  final hour = product?.cutoffHourIst;
  if (hour == null) return null;
  return _india(now).hour < hour
      ? tr('Order by {time} for tomorrow', {'time': cutoffHourText(hour)})
      : tr('Comes {date}', {'date': shortDayText(deliveryDateAt(now, hour))});
}

/// What [items] hold that closes early.
class CartCutoff {
  const CartCutoff._(this.hour, this.onlyEarly);

  /// Null when nothing in the cart closes before the shop.
  /// [comboHour] gives the hour of a combo offer's products.
  static CartCutoff? of(
    Iterable<CartItem> items, {
    int? Function(String productId)? comboHour,
  }) {
    int? earliest;
    var only = true;
    for (final item in items) {
      final hour =
          item.product.cutoffHourIst ?? comboHour?.call(item.product.id);
      if (hour == null) {
        only = false;
      } else if (earliest == null || hour < earliest) {
        earliest = hour;
      }
    }
    return earliest == null ? null : CartCutoff._(earliest, only);
  }

  final int hour;

  /// Everything in the cart closes early.
  final bool onlyEarly;

  /// What the customer should know about the day at [now]; the shop
  /// itself closes at [shopHour].
  String text(DateTime now, {int shopHour = shopCutoffHour}) {
    final closes = cutoffHourText(hour);
    final date = deliveryDateAt(now, hour);
    if (_india(now).hour < hour) {
      return tr(
        'Your cart has vegetables: order by {time} today for '
        'tomorrow morning.',
        {'time': closes},
      );
    }
    final comes = shortDayText(date);
    final restSooner = !onlyEarly && deliveryDateAt(now, shopHour) != date;
    return restSooner
        ? tr(
            'Vegetables for tomorrow closed at {time}, so the whole order '
            'comes on {date}. To get the rest tomorrow morning, remove the '
            'vegetables and order them separately.',
            {'time': closes, 'date': comes},
          )
        : tr(
            'Vegetables for tomorrow closed at {time}. This order comes on '
            '{date}.',
            {'time': closes, 'date': comes},
          );
  }
}
