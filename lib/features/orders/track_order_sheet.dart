import 'package:flutter/material.dart';

import '../../app/sudhamrtam_app.dart';
import '../../services/returns_api_client.dart';
import 'order_qr_and_rating.dart';
import '../../core/lang.dart';

const _green = Color(0xFF4F7A1F);
const _brand = Color(0xFF82B440);
const _grey = Color(0xFF9E9E9E);

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// "Tue 10 Nov" for a delivery day (YYYY-MM-DD).
String trackDay(String date) {
  final d = DateTime.tryParse(date);
  if (d == null) return date;
  return '${_weekdays[d.weekday - 1]} ${d.day} ${_months[d.month - 1]}';
}

/// "Tue 10 Nov, 6:42 AM" in the phone's time.
String trackTime(DateTime at) {
  final t = at.toLocal();
  final hour = t.hour % 12 == 0 ? 12 : t.hour % 12;
  final minute = t.minute.toString().padLeft(2, '0');
  return '${_weekdays[t.weekday - 1]} ${t.day} ${_months[t.month - 1]}, '
      '$hour:$minute ${t.hour < 12 ? 'AM' : 'PM'}';
}

String _shift(String? shift) => switch (shift) {
  'early_morning' => 'early morning',
  'evening' => 'evening',
  _ => 'morning',
};

/// One line of the track: done (green tick) or still to come (grey).
class TrackLine {
  const TrackLine(
    this.title,
    this.detail, {
    required this.done,
    this.bad = false,
  });

  final String title;
  final String? detail;
  final bool done;

  /// Not delivered or cancelled (red).
  final bool bad;
}

/// The lines "Track order" shows for [steps] (from the server): what
/// happened, then what is still to come while the order is on its way.
/// [deliveryDate]: the chosen day (YYYY-MM-DD), for "Arriving".
List<TrackLine> trackLines(List<TrackStep> steps, {String? deliveryDate}) {
  final lines = <TrackLine>[];
  for (final s in steps) {
    final when = s.at == null ? null : trackTime(s.at!);
    final day = s.deliveryDate == null
        ? null
        : '${trackDay(s.deliveryDate!)}, ${_shift(s.shift)}';
    switch (s.step) {
      case 'placed':
        lines.add(TrackLine(tr('Order placed'), when, done: true));
      case 'packed':
        lines.add(TrackLine(tr('Packed'), when, done: true));
      case 'on_list':
        lines.add(TrackLine(tr('Out for delivery'), day, done: true));
      case 'delivered':
        lines.add(TrackLine(tr('Delivered'), when ?? day, done: true));
      case 'not_delivered':
        lines.add(
          TrackLine(tr('Not delivered'), when ?? day, done: true, bad: true),
        );
      case 'cancelled':
        lines.add(TrackLine(tr('Cancelled'), when, done: true, bad: true));
    }
  }
  final ended = steps.any(
    (s) => s.step == 'delivered' || s.step == 'cancelled',
  );
  final lastNotDelivered =
      steps.isNotEmpty && steps.last.step == 'not_delivered';
  if (!ended && !lastNotDelivered) {
    final arriving = deliveryDate == null ? null : trackDay(deliveryDate);
    if (!steps.any((s) => s.step == 'on_list')) {
      lines.add(
        TrackLine(
          tr('Out for delivery'),
          arriving == null
              ? null
              : tr('Arriving {arriving}', {'arriving': arriving}),
          done: false,
        ),
      );
    }
    lines.add(TrackLine(tr('Delivered'), null, done: false));
  }
  return lines;
}

/// "Track order" (owner request 2026-12-26): where the order is, from
/// the server; a sheet over the orders list.
Future<void> showTrackOrder(
  BuildContext context, {
  required String orderId,
  String? orderRef,
  String? deliveryDate,
  ReturnsApiClient? api,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (_) => _TrackSheet(
      orderId: orderId,
      orderRef: orderRef,
      deliveryDate: deliveryDate,
      api: api ?? sudhamrtamReturns,
    ),
  );
}

class _TrackSheet extends StatefulWidget {
  const _TrackSheet({
    required this.orderId,
    required this.orderRef,
    required this.deliveryDate,
    required this.api,
  });

  final String orderId;
  final String? orderRef;
  final String? deliveryDate;
  final ReturnsApiClient? api;

  @override
  State<_TrackSheet> createState() => _TrackSheetState();
}

class _TrackSheetState extends State<_TrackSheet> {
  List<TrackStep>? _steps;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = widget.api;
    if (api == null) {
      setState(() => _error = tr('Tracking needs the internet and sign-in.'));
      return;
    }
    setState(() => _error = null);
    try {
      final steps = await api.track(widget.orderId);
      if (mounted) setState(() => _steps = steps);
    } on ReturnsException catch (e) {
      if (mounted) setState(() => _error = tr(e.message));
    }
  }

  Widget _line(TrackLine line, {required bool last}) {
    final color = line.bad
        ? const Color(0xFFC62828)
        : (line.done ? _brand : _grey);
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 28,
            child: Column(
              children: [
                Icon(
                  line.bad
                      ? Icons.cancel
                      : line.done
                      ? Icons.check_circle
                      : Icons.radio_button_unchecked,
                  color: color,
                  size: 24,
                ),
                if (!last)
                  Expanded(
                    child: Container(
                      width: 2,
                      color: line.done ? _brand : const Color(0xFFE0E0E0),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    line.title,
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w600,
                      color: line.done ? Colors.black87 : Colors.black45,
                    ),
                  ),
                  if (line.detail != null)
                    Text(
                      line.detail!,
                      style: const TextStyle(color: Colors.black54),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final steps = _steps;
    final lines = steps == null
        ? const <TrackLine>[]
        : trackLines(steps, deliveryDate: widget.deliveryDate);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: Column(
          key: const Key('track-order'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.orderRef == null
                  ? tr('Track order')
                  : tr('Track {orderRef}', {'orderRef': widget.orderRef}),
              style: const TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.bold,
                color: _green,
              ),
            ),
            const SizedBox(height: 16),
            if (_error != null) ...[
              Text(_error!, style: const TextStyle(color: Color(0xFFB3261E))),
              const SizedBox(height: 8),
              OutlinedButton(onPressed: _load, child: Text(tr('Try again'))),
            ] else if (steps == null)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator(color: _brand)),
              )
            else
              for (final (i, line) in lines.indexed)
                _line(line, last: i == lines.length - 1),
          ],
        ),
      ),
    );
  }
}

/// "Rate this order" from the order card: the same stars as the order
/// details page ([RateOrderCard]), in a dialog.
Future<void> showRateOrder(BuildContext context, {required String orderId}) {
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(tr('Rate this order')),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(child: RateOrderCard(orderId: orderId)),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Close')),
        ),
      ],
    ),
  );
}
