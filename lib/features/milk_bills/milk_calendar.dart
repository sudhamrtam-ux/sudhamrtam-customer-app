import 'package:flutter/material.dart';

import '../../app/sudhamrtam_app.dart';
import '../../models/milk_subscription.dart';
import '../../models/milk_subscription_manager.dart';
import '../../models/upcoming_deliveries.dart';
import '../milk_plan/milk_plan_merge_dialog.dart' show milkName, shiftText;
import '../../services/milk_bill_api_client.dart';
import '../milk_plan/vacation_days_screen.dart';
import 'milk_bills_screen.dart';
import 'spoiled_milk.dart';

const _green = Color(0xFF4E8A1E);
const _deliveredFill = Color(0xFFE5F0D7);
const _missedFill = Color(0xFFFDE2E1);
const _missedText = Color(0xFFC62828);
const _pendingFill = Color(0xFFFFF4D6);
const _pausedFill = Color(0xFFECEFF1);
const _pausedText = Color(0xFF607D8B);
const _pendingText = Color(0xFF8A6D00);
const _vacationFill = Color(0xFFE3F2FD);
const _vacationText = Color(0xFF1565C0);
const _comingFill = Color(0xFFF4F9EE);
const _comingText = Color(0xFF5B7F33);

/// Delivered, then reported spoiled: waiting or reimbursed (owner
/// decision 2026-12-21, pink as in the staff app).
const _spoiledFill = Color(0xFFFCE4EC);
const _spoiledText = Color(0xFFC2185B);

/// Months ahead the calendar shows what is coming.
const _monthsAhead = 2;

String _milkName(String productId) =>
    sudhamrtamSubscriptionProducts.nameOf(productId);

/// "2026-11-15" for [d].
String _dateKey(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// Months of history the server keeps for customers.
const _historyMonths = 12;

/// "2026-11" for [date].
String _monthOf(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}';

/// [month] ("2026-11") moved by [by] months.
String _addMonths(String month, int by) {
  final parts = month.split('-').map(int.parse).toList();
  return _monthOf(DateTime(parts[0], parts[1] + by));
}

/// Why milk was not delivered, in the customer's words.
String missedReasonLabel(String? reason) => switch (reason) {
  'customer_not_available' => 'Nobody was available',
  'customer_refused' => 'Refused at the door',
  'address_not_found' => 'Address not found',
  // Nobody marked it that day: not delivered, not charged.
  _ => 'Not delivered',
};

/// The month's milk as a calendar: each date shows the litres
/// delivered and their amount; tap a date for its deliveries.
/// Below it, the month's totals, as on the paper bill.
///
/// Vacation days the customer chose (owner decision 2026-11-11) show
/// from today on, from their milk plans, so the calendar can go
/// forward to the months they are away.
class MilkCalendar extends StatefulWidget {
  const MilkCalendar({super.key, required this.api, this.today, this.plans});

  final MilkBillApiClient api;

  /// The customer's milk plans; defaults to the app's.
  final MilkSubscriptionManager? plans;

  /// For tests; defaults to now.
  final DateTime Function()? today;

  @override
  State<MilkCalendar> createState() => _MilkCalendarState();
}

class _MilkCalendarState extends State<MilkCalendar> {
  late final String _thisMonth;
  late String _month;
  MilkDeliveryMonth? _data;
  String? _error;
  bool _loading = false;

  DateTime get _today => (widget.today ?? DateTime.now)();

  String get _earliest => _addMonths(_thisMonth, -(_historyMonths - 1));

  MilkSubscriptionManager get _plans =>
      widget.plans ?? sudhamrtamMilkSubscriptions;

  /// Upcoming vacation days: date → the milk not coming that day.
  Map<String, List<String>> get _vacation {
    final days = <String, List<String>>{};
    for (final plan in _plans.subscriptions) {
      if (plan.status != MilkSubscriptionStatus.active) continue;
      for (final d in plan.vacationDaysFrom(_today)) {
        (days[_dateKey(d)] ??= []).add(_milkName(plan.productId));
      }
    }
    return days;
  }

  /// The last month to show: what is coming two months ahead, or the
  /// last month with vacation.
  String get _lastMonth {
    final keys = _vacation.keys.toList()..sort();
    final ahead = _addMonths(_thisMonth, _monthsAhead);
    final last = keys.isEmpty ? ahead : keys.last.substring(0, 7);
    return last.compareTo(ahead) > 0 ? last : ahead;
  }

  /// What the subscriptions bring on each day after today in [month]
  /// (owner request 2026-11-25: calendar of deliveries).
  Map<String, List<UpcomingDelivery>> _comingIn(String month) {
    final parts = month.split('-').map(int.parse).toList();
    final days = DateTime(parts[0], parts[1] + 1, 0).day;
    final today = DateTime(_today.year, _today.month, _today.day);
    final result = <String, List<UpcomingDelivery>>{};
    for (var d = 1; d <= days; d++) {
      final date = DateTime(parts[0], parts[1], d);
      if (!date.isAfter(today)) continue;
      final coming = upcomingDeliveriesOn(_plans.subscriptions, date);
      if (coming.isNotEmpty) result[_dateKey(date)] = coming;
    }
    return result;
  }

  @override
  void initState() {
    super.initState();
    _thisMonth = _monthOf(_today);
    _month = _thisMonth;
    _plans.addListener(_plansChanged);
    _load();
  }

  @override
  void dispose() {
    _plans.removeListener(_plansChanged);
    super.dispose();
  }

  void _plansChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    final month = _month;
    // A month ahead has no deliveries yet: only vacation days.
    if (month.compareTo(_thisMonth) > 0) {
      setState(() {
        _loading = false;
        _error = null;
        _data = null;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await widget.api.fetchDeliveries(month);
      if (!mounted || month != _month) return;
      setState(() {
        _data = data;
        _loading = false;
      });
    } on MilkBillException catch (error) {
      if (!mounted || month != _month) return;
      setState(() {
        _error = error.message;
        _loading = false;
      });
    }
  }

  void _go(int by) {
    setState(() {
      _month = _addMonths(_month, by);
      _data = null;
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final vacation = _vacation;
    final coming = _comingIn(_month);
    final isFuture = _month.compareTo(_thisMonth) > 0;
    final vacationThisMonth = [
      for (final key in vacation.keys)
        if (key.startsWith(_month)) DateTime.parse(key),
    ];
    final calendar = _Tile(
      key: const Key('calendarTile'),
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconButton(
                tooltip: 'Previous month',
                icon: const Icon(Icons.chevron_left),
                onPressed: _month.compareTo(_earliest) > 0
                    ? () => _go(-1)
                    : null,
              ),
              Expanded(
                child: Text(
                  billMonthLabel(_month),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Next month',
                icon: const Icon(Icons.chevron_right),
                onPressed: _month.compareTo(_lastMonth) < 0
                    ? () => _go(1)
                    : null,
              ),
            ],
          ),
          const _WeekdayHeader(),
          const SizedBox(height: 4),
          _MonthGrid(
            month: _month,
            today: _today,
            data: data,
            vacation: vacation,
            coming: coming,
            onTapDay: (date) => _showDay(context, date),
          ),
          const SizedBox(height: 10),
          // Only the marks this month shows (2026-12-22).
          Builder(
            builder: (context) {
              final parts = _month.split('-').map(int.parse).toList();
              final days = DateTime(parts[0], parts[1] + 1, 0).day;
              final kinds = <_DayKind>{};
              var partly = false;
              for (var d = 1; d <= days; d++) {
                final date = '$_month-${d.toString().padLeft(2, '0')}';
                final on = data?.on(date) ?? const <MilkDelivery>[];
                kinds.add(
                  _kindOf(
                    on,
                    onVacation: vacation.containsKey(date),
                    coming: coming[date] ?? const [],
                  ),
                );
                partly = partly || _partlyMissed(on);
              }
              kinds.remove(_DayKind.none);
              if (kinds.isEmpty && !partly) return const SizedBox.shrink();
              return _Legend(kinds: kinds, partlyMissed: partly);
            },
          ),
        ],
      ),
    );

    final notes = <Widget>[
      if (vacationThisMonth.isNotEmpty)
        Container(
          key: const Key('calendarVacation'),
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: _vacationFill,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFBBDEFB)),
          ),
          child: Row(
            children: [
              const Icon(Icons.beach_access, color: _vacationText, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Vacation: no milk on '
                  '${vacationDaysText(vacationThisMonth)}.',
                  style: const TextStyle(
                    color: _vacationText,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      if (coming.isNotEmpty)
        _ComingTotals(coming: coming, thisMonth: !isFuture),
      if (isFuture)
        const SizedBox.shrink()
      else if (_loading && data == null)
        const Center(
          child: Padding(
            padding: EdgeInsets.all(8),
            child: CircularProgressIndicator(),
          ),
        )
      else if (_error != null)
        Column(
          children: [
            Text(_error!, textAlign: TextAlign.center),
            TextButton(onPressed: _load, child: const Text('Try again')),
          ],
        )
      else if (data != null)
        _MonthTotals(data: data, isThisMonth: _month == _thisMonth),
    ];

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 760) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [calendar, const SizedBox(height: 12), ...notes],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 3, child: calendar),
              const SizedBox(width: 14),
              Expanded(
                flex: 2,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: notes,
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// Spoiled milk, reported from its day (owner request 2026-12-18).
  Future<void> _report(MilkDelivery delivery, MilkDeliveryItem item) async {
    final sent = await openReportSpoiled(
      context,
      api: widget.api,
      delivery: delivery,
      item: item,
    );
    if (sent && mounted) await _load();
  }

  void _showDay(BuildContext context, String date) {
    final deliveries = _data?.on(date) ?? const <MilkDelivery>[];
    final away = _vacation[date] ?? const <String>[];
    final coming = _comingIn(date.substring(0, 7))[date] ?? const [];
    if (deliveries.isEmpty && away.isEmpty && coming.isEmpty) return;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                billDateLabel(date),
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              if (away.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text(
                    'Vacation: no ${away.join(' or ')} this day.',
                    style: const TextStyle(
                      color: _vacationText,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              for (final delivery in deliveries)
                _DeliveryDetail(
                  delivery,
                  onReport: (item) {
                    Navigator.of(context).pop();
                    _report(delivery, item);
                  },
                ),
              if (coming.isNotEmpty) ...[
                const Text(
                  'Coming',
                  style: TextStyle(
                    color: _comingText,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                for (final c in coming)
                  Padding(
                    key: Key('coming-$date-${c.productId}-${c.shift.name}'),
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '${shiftText(c.shift)} · ${milkName(c.productId)} '
                      '${sudhamrtamSubscriptionProducts.quantityText(c.productId, c.quantity)}',
                    ),
                  ),
                const SizedBox(height: 8),
                const Text(
                  'As your subscriptions are now. To change a day, use '
                  'Tomorrow on Home or edit the subscription.',
                  style: TextStyle(fontSize: 12, color: Colors.black54),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A white tile with a soft border.
class _Tile extends StatelessWidget {
  const _Tile({super.key, required this.child, this.padding});

  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) => Container(
    padding: padding ?? const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: const Color(0xFFDCE6D0), width: 1.2),
    ),
    child: child,
  );
}

class _WeekdayHeader extends StatelessWidget {
  const _WeekdayHeader();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (final day in const [
          'Mon',
          'Tue',
          'Wed',
          'Thu',
          'Fri',
          'Sat',
          'Sun',
        ])
          Expanded(
            child: Text(
              day,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 12,
                color: Colors.black54,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
      ],
    );
  }
}

/// What a date shows; the key lists only those in the month
/// (2026-12-22).
enum _DayKind {
  none,
  vacation,
  coming,
  spoiled,
  delivered,
  missed,
  paused,
  pending,
}

/// The kind of a date, from its deliveries, the customer's vacation
/// and what is coming.
_DayKind _kindOf(
  List<MilkDelivery> deliveries, {
  required bool onVacation,
  required List<UpcomingDelivery> coming,
}) {
  final delivered = deliveries.where((d) => d.isDelivered);
  final missed = deliveries.any((d) => d.isMissed);
  if (onVacation && delivered.isEmpty && !missed) return _DayKind.vacation;
  if (deliveries.isEmpty) {
    return coming.isNotEmpty ? _DayKind.coming : _DayKind.none;
  }
  if (_spoiledReports(deliveries).isNotEmpty) return _DayKind.spoiled;
  if (delivered.isNotEmpty) return _DayKind.delivered;
  if (missed) return _DayKind.missed;
  if (deliveries.every((d) => d.isPaused)) return _DayKind.paused;
  return _DayKind.pending;
}

/// Reports waiting or reimbursed; a refused one leaves it delivered.
List<MilkClaim> _spoiledReports(List<MilkDelivery> deliveries) => [
  for (final d in deliveries)
    if (d.isDelivered)
      for (final i in d.items)
        if (i.claim case final c? when c.isPending || c.isApproved) c,
];

/// Some milk came that day and another delivery was missed (the red
/// dot).
bool _partlyMissed(List<MilkDelivery> deliveries) =>
    deliveries.any((d) => d.isDelivered) && deliveries.any((d) => d.isMissed);

class _MonthGrid extends StatelessWidget {
  const _MonthGrid({
    required this.month,
    required this.today,
    required this.data,
    required this.onTapDay,
    this.vacation = const {},
    this.coming = const {},
  });

  final String month;
  final DateTime today;
  final MilkDeliveryMonth? data;
  final Map<String, List<String>> vacation;
  final Map<String, List<UpcomingDelivery>> coming;
  final void Function(String date) onTapDay;

  @override
  Widget build(BuildContext context) {
    final parts = month.split('-').map(int.parse).toList();
    final first = DateTime(parts[0], parts[1]);
    final days = DateTime(parts[0], parts[1] + 1, 0).day;
    // Monday = column 0.
    final blanks = first.weekday - 1;
    final cells = blanks + days;
    final rows = (cells / 7).ceil();
    final todayText =
        '${today.year}-${today.month.toString().padLeft(2, '0')}-'
        '${today.day.toString().padLeft(2, '0')}';

    return Column(
      children: [
        for (var row = 0; row < rows; row++)
          Row(
            children: [
              for (var col = 0; col < 7; col++)
                Expanded(
                  child: () {
                    final day = row * 7 + col - blanks + 1;
                    if (day < 1 || day > days) {
                      return const SizedBox(height: _DayCell.height);
                    }
                    final date = '$month-${day.toString().padLeft(2, '0')}';
                    return _DayCell(
                      key: Key('day-$date'),
                      day: day,
                      deliveries: data?.on(date) ?? const [],
                      onVacation: vacation.containsKey(date),
                      coming: coming[date] ?? const [],
                      isToday: date == todayText,
                      onTap: () => onTapDay(date),
                    );
                  }(),
                ),
            ],
          ),
      ],
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    super.key,
    required this.day,
    required this.deliveries,
    required this.isToday,
    required this.onTap,
    this.onVacation = false,
    this.coming = const [],
  });

  static const double height = 64;

  /// What the subscriptions bring that day (days after today).
  final List<UpcomingDelivery> coming;

  final int day;
  final List<MilkDelivery> deliveries;

  /// A vacation day the customer chose (today or later).
  final bool onVacation;
  final bool isToday;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final delivered = deliveries.where((d) => d.isDelivered).toList();
    final reports = _spoiledReports(deliveries);
    final kind = _kindOf(deliveries, onVacation: onVacation, coming: coming);

    final Color? fill;
    final List<String> lines;
    Color textColor = Colors.black87;
    if (kind == _DayKind.vacation) {
      fill = _vacationFill;
      lines = const ['Vacation'];
      textColor = _vacationText;
    } else if (kind == _DayKind.coming) {
      fill = _comingFill;
      final ml = coming
          .where((c) => !sudhamrtamSubscriptionProducts.isPack(c.productId))
          .fold(0, (s, c) => s + c.quantity);
      final packs = coming
          .where((c) => sudhamrtamSubscriptionProducts.isPack(c.productId))
          .fold(0, (s, c) => s + c.quantity);
      lines = ['Coming', if (ml > 0) billLitres(ml) else '$packs pk'];
      textColor = _comingText;
    } else if (kind == _DayKind.none) {
      fill = null;
      lines = const [];
    } else if (kind == _DayKind.spoiled) {
      fill = _spoiledFill;
      lines = [
        'Spoiled',
        reports.any((c) => c.isPending) ? 'Checking' : 'Not charged',
      ];
      textColor = _spoiledText;
    } else if (kind == _DayKind.delivered) {
      fill = _deliveredFill;
      final ml = delivered.fold(0, (s, d) => s + d.quantityMl);
      final packs = delivered.fold(0, (s, d) => s + d.packs);
      lines = [
        ml > 0 ? billLitres(ml) : '$packs pk',
        billRupees(delivered.fold(0, (s, d) => s + d.amountPaise)),
      ];
      textColor = _green;
    } else if (kind == _DayKind.missed) {
      fill = _missedFill;
      lines = const ['Missed'];
      textColor = _missedText;
    } else if (kind == _DayKind.paused) {
      fill = _pausedFill;
      lines = const ['Paused'];
      textColor = _pausedText;
    } else {
      fill = _pendingFill;
      lines = const ['Pending'];
      textColor = _pendingText;
    }

    final mixed = _partlyMissed(deliveries);
    return Padding(
      padding: const EdgeInsets.all(2),
      child: Material(
        color: fill ?? Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(
            color: fill == null
                ? const Color(0xFFE8ECE3)
                : Color.lerp(fill, Colors.black, 0.08)!,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: deliveries.isEmpty && !onVacation && coming.isEmpty
              ? null
              : onTap,
          child: Container(
            height: height,
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),
            decoration: isToday
                ? BoxDecoration(
                    border: Border.all(color: _green, width: 2),
                    borderRadius: BorderRadius.circular(8),
                  )
                : null,
            child: Stack(
              children: [
                if (mixed)
                  const Positioned(
                    right: 2,
                    top: 2,
                    child: Tooltip(
                      message: "One of the day's deliveries was missed",
                      child: CircleAvatar(
                        radius: 4,
                        backgroundColor: _missedText,
                      ),
                    ),
                  ),
                Positioned.fill(
                  child: Column(
                    children: [
                      Text(
                        '$day',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: isToday
                              ? FontWeight.bold
                              : FontWeight.w500,
                          color: deliveries.isEmpty && !onVacation
                              ? Colors.black45
                              : Colors.black87,
                        ),
                      ),
                      const Spacer(),
                      for (final line in lines)
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            line,
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: 11,
                              height: 1.2,
                              color: textColor,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The colour key: only what the month shows (2026-12-22).
class _Legend extends StatelessWidget {
  const _Legend({required this.kinds, required this.partlyMissed});

  final Set<_DayKind> kinds;
  final bool partlyMissed;

  @override
  Widget build(BuildContext context) {
    Widget item(Color color, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(3),
            border: Border.all(color: Color.lerp(color, Colors.black, 0.12)!),
          ),
        ),
        const SizedBox(width: 4),
        Text(text, style: const TextStyle(fontSize: 12, color: Colors.black54)),
      ],
    );
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 14,
      runSpacing: 4,
      children: [
        for (final (kind, color, text) in const [
          (_DayKind.delivered, _deliveredFill, 'Delivered'),
          (_DayKind.missed, _missedFill, 'Missed'),
          (_DayKind.spoiled, _spoiledFill, 'Spoiled (reported)'),
          (_DayKind.paused, _pausedFill, 'Paused'),
          (_DayKind.vacation, _vacationFill, 'Vacation'),
          (_DayKind.pending, _pendingFill, 'Not marked yet'),
          (_DayKind.coming, _comingFill, 'Coming'),
        ])
          if (kinds.contains(kind)) item(color, text),
        if (partlyMissed)
          const Row(
            key: Key('legend-partly-missed'),
            mainAxisSize: MainAxisSize.min,
            children: [
              CircleAvatar(radius: 4, backgroundColor: _missedText),
              SizedBox(width: 4),
              // Two lines on a narrow phone.
              Flexible(
                child: Text(
                  "Red dot: one of the day's deliveries was missed",
                  style: TextStyle(fontSize: 12, color: Colors.black54),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

/// What is still coming this month (or in a month ahead), per
/// product: "Cow Milk 30.00 L · Curd 500 g 14 packs".
class _ComingTotals extends StatelessWidget {
  const _ComingTotals({required this.coming, required this.thisMonth});

  final Map<String, List<UpcomingDelivery>> coming;
  final bool thisMonth;

  @override
  Widget build(BuildContext context) {
    final totals = <String, int>{};
    for (final day in coming.values) {
      for (final c in day) {
        totals[c.productId] = (totals[c.productId] ?? 0) + c.quantity;
      }
    }
    return Container(
      key: const Key('calendarComing'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _comingFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFD7E8C4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${thisMonth ? 'Still coming this month' : 'Coming this month'}'
            ' (${coming.length} day${coming.length == 1 ? '' : 's'})',
            style: const TextStyle(
              color: _comingText,
              fontWeight: FontWeight.bold,
            ),
          ),
          for (final e in totals.entries)
            Text(
              sudhamrtamSubscriptionProducts.isPack(e.key)
                  ? '${milkName(e.key)}: ${e.value} packs'
                  : '${milkName(e.key)}: ${billLitres(e.value)}',
            ),
          const Text(
            'As your subscriptions are now; vacation days left out.',
            style: TextStyle(fontSize: 12, color: Colors.black54),
          ),
        ],
      ),
    );
  }
}

/// The month's totals, like the paper bill: litres, rate, amount.
class _MonthTotals extends StatelessWidget {
  const _MonthTotals({required this.data, required this.isThisMonth});

  final MilkDeliveryMonth data;
  final bool isThisMonth;

  @override
  Widget build(BuildContext context) {
    if (data.deliveries.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(horizontal: 8),
        child: Text(
          'No milk deliveries this month.',
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.black54),
        ),
      );
    }

    final rates = data.rates.toList()..sort();
    final packTotals = <String, int>{};
    for (final d in data.deliveries) {
      if (!d.isDelivered) continue;
      for (final i in d.items) {
        if (!i.isPack) continue;
        final name = '${i.productName} ${i.unitLabel ?? ''}'.trim();
        packTotals[name] = (packTotals[name] ?? 0) + i.quantityMl;
      }
    }
    final counts = [
      '${data.deliveredCount} delivered',
      if (data.missedCount > 0) '${data.missedCount} missed',
      if (data.pausedCount > 0) '${data.pausedCount} paused',
      if (data.notMarkedCount > 0) '${data.notMarkedCount} not marked yet',
    ].join(' · ');

    Widget row(String label, String value, {bool bold = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(child: Text(label)),
          Text(
            value,
            style: TextStyle(
              fontWeight: bold ? FontWeight.bold : FontWeight.w600,
              fontSize: bold ? 17 : null,
              color: bold ? _green : null,
            ),
          ),
        ],
      ),
    );

    // Spoiled and not charged (2026-12-18): already off the amount.
    // Free days of the introductory offer (2026-12-19) too.
    var reimbursed = 0;
    var free = 0;
    for (final d in data.deliveries) {
      for (final i in d.items) {
        reimbursed += i.priceOf(i.reimbursedQuantity);
        free += i.priceOf(i.freeQuantity);
      }
    }

    final billTotal = data.billTotalPaise;
    return _Tile(
      key: const Key('calendarTotals'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.receipt_long_outlined, color: _green, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isThisMonth ? 'This month so far' : 'Month summary',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                  ),
                ),
              ),
            ],
          ),
          const Divider(height: 16),
          Text(counts, style: const TextStyle(color: Colors.black54)),
          const SizedBox(height: 6),
          row('Total litres', billLitres(data.deliveredMl)),
          // Pack products (owner request 2026-11-25), by name.
          for (final e in packTotals.entries) row(e.key, '${e.value} packs'),
          if (rates.isNotEmpty)
            row('Rate', '${rates.map(billRupees).join(', ')} per litre'),
          if (reimbursed > 0)
            row('Reimbursed, not charged', billRupees(reimbursed)),
          if (free > 0) row('Free with your offer', billRupees(free)),
          row(
            billTotal != null
                ? 'Amount'
                : (isThisMonth ? 'Amount so far' : 'Amount'),
            billRupees(data.amountPaise),
            bold: true,
          ),
          const SizedBox(height: 4),
          Text(
            billTotal != null
                ? 'Your bill for ${billMonthLabel(data.month)} has been '
                      'sent: ${billRupees(billTotal)}.'
                : 'Only delivered milk is charged. Your bill comes after '
                      'the month ends.',
            style: const TextStyle(fontSize: 12, color: Colors.black54),
          ),
        ],
      ),
    );
  }
}

class _DeliveryDetail extends StatelessWidget {
  const _DeliveryDetail(this.delivery, {required this.onReport});

  final MilkDelivery delivery;
  final void Function(MilkDeliveryItem item) onReport;

  @override
  Widget build(BuildContext context) {
    final (status, color) = switch (delivery.outcome) {
      'delivered' => ('Delivered', _green),
      'not_delivered' => (missedReasonLabel(delivery.reason), _missedText),
      'paused' => ('Paused', _pausedText),
      _ => ('Not marked yet', _pendingText),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  billShiftLabel(delivery.shift),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              Text(
                status,
                style: TextStyle(color: color, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          for (final item in delivery.items) ...[
            Text(
              [
                '${item.productName} ${item.amountText}',
                if (item.unitPricePaise != null)
                  '× ${billRupees(item.unitPricePaise!)}'
                      '${item.isPack ? '/pack' : '/L'}',
                // What was spoiled or free is taken off below.
                if (delivery.isDelivered)
                  '= ${billRupees(item.amountPaise + item.priceOf(item.reimbursedQuantity) + item.priceOf(item.freeQuantity))}',
              ].join(' '),
            ),
            if (item.freeQuantity > 0)
              Text(
                'Free with your offer: '
                '${billRupees(item.priceOf(item.freeQuantity))} not charged',
                style: const TextStyle(
                  color: _green,
                  fontWeight: FontWeight.w600,
                ),
              ),
            if (item.claim case final claim?)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: ClaimStatus(claim: claim, item: item),
              )
            else if (item.canClaim)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: Key(
                    'report-${delivery.date}-${delivery.shift}-${item.productId}',
                  ),
                  onPressed: () => onReport(item),
                  icon: const Icon(Icons.report_outlined, size: 18),
                  label: const Text('Milk not good? Report it'),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
