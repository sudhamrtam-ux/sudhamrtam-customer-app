import 'package:flutter/material.dart';

import '../../app/sudhamrtam_app.dart';
import '../../models/milk_subscription.dart';
import '../../models/milk_subscription_manager.dart';
import '../../models/upcoming_deliveries.dart';
import '../milk_plan/milk_plan_merge_dialog.dart' show milkName, shiftText;
import '../../services/milk_bill_api_client.dart';
import '../../services/milk_tomorrow_client.dart';
import '../milk_plan/vacation_days_screen.dart';
import 'milk_bills_screen.dart';
import 'spoiled_milk.dart';
import '../../core/lang.dart';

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
  'customer_not_available' => tr('Nobody was available'),
  'customer_refused' => tr('Refused at the door'),
  'address_not_found' => tr('Address not found'),
  // Nobody marked it that day: not delivered, not charged.
  _ => tr('Not delivered'),
};

/// The month's milk as a calendar: each date shows the litres
/// delivered and their amount; tap a date for its deliveries.
/// Below it, the month's totals, as on the paper bill.
///
/// Vacation days the customer chose (owner decision 2026-11-11) show
/// from today on, from their milk plans, so the calendar can go
/// forward to the months they are away.
class MilkCalendar extends StatefulWidget {
  const MilkCalendar({
    super.key,
    required this.api,
    this.today,
    this.plans,
    this.layout,
    this.tomorrow,
  });

  final MilkBillApiClient api;

  /// The customer's milk plans; defaults to the app's.
  final MilkSubscriptionManager? plans;

  /// For tests; defaults to now.
  final DateTime Function()? today;

  /// Places the calendar and the month strip; defaults to the strip
  /// above the calendar, or beside it on a wide screen.
  final Widget Function(Widget calendar, Widget summary)? layout;

  /// Tomorrow's milk as the server has it, with one-day changes;
  /// defaults to the app's.
  final MilkTomorrowClient? tomorrow;

  @override
  State<MilkCalendar> createState() => _MilkCalendarState();
}

class _MilkCalendarState extends State<MilkCalendar> {
  late final String _thisMonth;
  late String _month;
  MilkDeliveryMonth? _data;
  String? _error;
  bool _loading = false;

  /// Tomorrow from the server: one-day changes ("Need extra") are not
  /// in the plans (owner 2026-12-25: the coming days must add up).
  TomorrowMilk? _tomorrow;

  DateTime get _today => (widget.today ?? DateTime.now)();

  String get _earliest => _addMonths(_thisMonth, -(_historyMonths - 1));

  MilkSubscriptionManager get _plans =>
      widget.plans ?? sudhamrtamMilkSubscriptions;

  /// Upcoming vacation days: date → the milk not coming that day.
  /// Days a plan does not run anyway (not started yet or ended) are
  /// left out: see [_idleVacation] (owner 2026-12-27).
  Map<String, List<String>> get _vacation {
    final days = <String, List<String>>{};
    for (final plan in _plans.subscriptions) {
      if (plan.status != MilkSubscriptionStatus.active) continue;
      for (final d in plan.vacationDaysFrom(_today)) {
        if (!planRunsOn(plan, d)) continue;
        (days[_dateKey(d)] ??= []).add(_milkName(plan.productId));
      }
    }
    return days;
  }

  /// Vacation days on which the plan brings no milk anyway (it starts
  /// later or has ended): milk name → those days. Such a vacation
  /// changes nothing, so the calendar says so instead of marking the
  /// day away (owner 2026-12-27).
  Map<String, List<DateTime>> get _idleVacation {
    final idle = <String, List<DateTime>>{};
    for (final plan in _plans.subscriptions) {
      if (plan.status != MilkSubscriptionStatus.active) continue;
      for (final d in plan.vacationDaysFrom(_today)) {
        if (planRunsOn(plan, d)) continue;
        (idle[_milkName(plan.productId)] ??= []).add(d);
      }
    }
    return idle;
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
      final key = _dateKey(date);
      final coming =
          _serverDay(key) ?? upcomingDeliveriesOn(_plans.subscriptions, date);
      if (coming.isNotEmpty) result[key] = coming;
    }
    return result;
  }

  /// What the server says comes on [date] (tomorrow only), with the
  /// day's changes and skips; null to work it out from the plans.
  List<UpcomingDelivery>? _serverDay(String date) {
    final day = _tomorrow;
    if (day == null || day.date != date) return null;
    final result = <UpcomingDelivery>[];
    for (final s in day.shifts) {
      final shift = MilkDeliveryShift.values
          .where((v) => v.apiName == s.shift)
          .firstOrNull;
      // An older server without product ids: use the plans.
      if (shift == null || s.productId.isEmpty) return null;
      if (s.skipped || s.quantityMl <= 0) continue;
      result.add(
        UpcomingDelivery(
          productId: s.productId,
          shift: shift,
          quantity: s.quantityMl,
        ),
      );
    }
    result.sort((a, b) => a.shift.index.compareTo(b.shift.index));
    return result;
  }

  Future<void> _loadTomorrow() async {
    final client = widget.tomorrow ?? sudhamrtamMilkTomorrow;
    if (client == null || !client.isSignedIn) return;
    try {
      final day = await client.fetch();
      if (mounted) setState(() => _tomorrow = day);
    } catch (_) {
      // Offline: the plans' own days.
    }
  }

  @override
  void initState() {
    super.initState();
    _thisMonth = _monthOf(_today);
    _month = _thisMonth;
    _plans.addListener(_plansChanged);
    _load();
    _loadTomorrow();
  }

  @override
  void dispose() {
    _plans.removeListener(_plansChanged);
    super.dispose();
  }

  void _plansChanged() {
    if (!mounted) return;
    setState(() {});
    // A change to the plans (a skip, a vacation) may change tomorrow.
    _loadTomorrow();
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
        _error = tr(error.message);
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
    // Vacation days with no milk at all, and days one subscription is
    // away while other milk still comes (owner 2026-12-25).
    final vacationThisMonth = <DateTime>[];
    final partlyAwayThisMonth = <DateTime>[];
    for (final key in vacation.keys) {
      if (!key.startsWith(_month)) continue;
      final kind = _kindOf(
        data?.on(key) ?? const [],
        onVacation: true,
        coming: coming[key] ?? const [],
      );
      (kind == _DayKind.vacation ? vacationThisMonth : partlyAwayThisMonth).add(
        DateTime.parse(key),
      );
    }
    vacationThisMonth.sort();
    partlyAwayThisMonth.sort();
    // Who is away and whose milk still comes on those days, by name
    // (owner 2026-12-27: "one subscription" left the customer guessing).
    final awayNames = <String>{};
    final stillNames = <String>{};
    for (final d in partlyAwayThisMonth) {
      final key = _dateKey(d);
      awayNames.addAll(vacation[key] ?? const []);
      for (final c in coming[key] ?? const <UpcomingDelivery>[]) {
        stillNames.add(_milkName(c.productId));
      }
    }
    stillNames.removeAll(awayNames);
    final idleThisMonth = <String, List<DateTime>>{
      for (final e in _idleVacation.entries)
        if (e.value.any((d) => _dateKey(d).startsWith(_month)))
          e.key: [
            for (final d in e.value)
              if (_dateKey(d).startsWith(_month)) d,
          ],
    };
    final calendar = _Tile(
      key: const Key('calendarTile'),
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconButton(
                tooltip: tr('Previous month'),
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
                tooltip: tr('Next month'),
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
              var partlyAway = false;
              for (var d = 1; d <= days; d++) {
                final date = '$_month-${d.toString().padLeft(2, '0')}';
                final on = data?.on(date) ?? const <MilkDelivery>[];
                final kind = _kindOf(
                  on,
                  onVacation: vacation.containsKey(date),
                  coming: coming[date] ?? const [],
                );
                kinds.add(kind);
                partlyAway =
                    partlyAway ||
                    (vacation.containsKey(date) && kind != _DayKind.vacation);
                partly = partly || _partlyMissed(on);
              }
              kinds.remove(_DayKind.none);
              if (kinds.isEmpty && !partly && !partlyAway) {
                return const SizedBox.shrink();
              }
              return _Legend(
                kinds: kinds,
                partlyMissed: partly,
                partlyAway: partlyAway,
              );
            },
          ),
        ],
      ),
    );

    // One compact month strip (owner redesign 2026-12-25): the counts,
    // litres and amount, what is still coming and the vacation days.
    final summary = _MonthStrip(
      data: isFuture ? null : data,
      isFuture: isFuture,
      isThisMonth: _month == _thisMonth,
      loading: _loading && data == null,
      error: _error,
      onRetry: _load,
      coming: coming,
      vacationDays: vacationThisMonth,
      partlyAwayDays: partlyAwayThisMonth,
      awayNames: awayNames.toList(),
      stillComingNames: stillNames.toList(),
      idleVacation: idleThisMonth,
    );

    if (widget.layout case final layout?) return layout(calendar, summary);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 760) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [summary, const SizedBox(height: 12), calendar],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 3, child: calendar),
              const SizedBox(width: 14),
              Expanded(flex: 2, child: summary),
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
                    tr('Vacation: no {what} this day.', {
                      'what': away.join(tr(' or ')),
                    }),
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
                Text(
                  tr('Coming'),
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
                Text(
                  tr(
                    'As your subscriptions are now. To change a day, use Tomorrow on Home or edit the subscription.',
                  ),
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

const _shortMonths = [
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

/// What each subscription brings, in one line (owner 2026-12-25):
/// "Buffalo Milk · Early morning 0.50 L · Daily  |  Cow Milk · Morning
/// 1.00 L · Alternate days · from 1 Jan". Not yet started, paused or
/// waiting for approval say so; cancelled and refused ones are left
/// out. Null without a subscription.
String? subscriptionsLine(Iterable<MilkSubscription> plans, DateTime today) {
  final day = DateTime(today.year, today.month, today.day);
  String howOften(MilkDeliveryFrequency f) => switch (f) {
    MilkDeliveryFrequency.daily => tr('Daily'),
    MilkDeliveryFrequency.alternateDays => tr('Alternate days'),
    MilkDeliveryFrequency.selectedDays => tr('Selected days'),
    MilkDeliveryFrequency.randomDays => tr('Chosen dates'),
  };
  final parts = <String>[];
  for (final plan in plans) {
    if (plan.status == MilkSubscriptionStatus.cancelled) continue;
    if (plan.approval == 'rejected') continue;
    final shifts = [
      for (final s in plan.shiftSchedules)
        [
          '${shiftText(s.shift)} '
              '${sudhamrtamSubscriptionProducts.quantityText(plan.productId, s.quantityMl)}',
          howOften(s.frequency),
          if (s.startDate.isAfter(day))
            tr('from {date}', {
              'date':
                  '${s.startDate.day} ${_shortMonths[s.startDate.month - 1]}',
            }),
        ].join(' · '),
    ].join(', ');
    final state = plan.approval == 'pending'
        ? ' (waiting for approval)'
        : plan.status == MilkSubscriptionStatus.paused
        ? ' (paused)'
        : '';
    parts.add('${milkName(plan.productId)} · $shifts$state');
  }
  return parts.isEmpty ? null : parts.join('  |  ');
}

/// With two or more subscriptions, what is paused or away and what
/// still comes (owner 2026-12-27: a customer paused one and did not
/// know the other milk keeps coming). One line per paused plan or
/// vacation; empty when nothing needs saying.
List<String> subscriptionsHighlight(
  Iterable<MilkSubscription> plans,
  DateTime today,
) {
  final day = DateTime(today.year, today.month, today.day);
  final open = [
    for (final p in plans)
      if (p.status != MilkSubscriptionStatus.cancelled &&
          p.approval != 'rejected')
        p,
  ];
  if (open.length < 2) return const [];
  String names(Iterable<MilkSubscription> list) =>
      {for (final p in list) milkName(p.productId)}.join(', ');
  final soon = [
    for (var i = 1; i <= 14; i++) DateTime(day.year, day.month, day.day + i),
  ];
  final lines = <String>[];
  for (final plan in open) {
    final others = [
      for (final o in open)
        if (o.id != plan.id) o,
    ];
    final name = milkName(plan.productId);
    if (plan.status == MilkSubscriptionStatus.paused) {
      final coming = [
        for (final o in others)
          if (soon.any((d) => upcomingDeliveriesOn([o], d).isNotEmpty)) o,
      ];
      if (coming.isEmpty) continue;
      final back = plan.resumeOn;
      lines.add(
        '${back == null ? tr('{milk} is paused.', {'milk': name}) : tr('{milk} is paused, milk again from {date}.', {
                'milk': name,
                'date': vacationDaysText([back]),
              })} '
        '${tr('{names} is still active, so that milk keeps coming.', {'names': names(coming)})}',
      );
      continue;
    }
    if (plan.status != MilkSubscriptionStatus.active) continue;
    final away = <DateTime>[];
    final idle = <DateTime>[];
    final coming = <MilkSubscription>{};
    for (final d in plan.vacationDaysFrom(day)) {
      final still = [
        for (final o in others)
          if (upcomingDeliveriesOn([o], d).isNotEmpty) o,
      ];
      if (still.isEmpty) continue;
      coming.addAll(still);
      (planRunsOn(plan, d) ? away : idle).add(d);
    }
    if (away.isNotEmpty) {
      lines.add(
        '${tr('{milk} is on vacation on {days}.', {'milk': name, 'days': vacationDaysText(away)})} '
        '${tr('{names} still comes on these days.', {'names': names(coming)})}',
      );
    }
    if (idle.isNotEmpty) {
      final startsOn = planStartsAfter(plan, idle.first);
      lines.add(
        '${startsOn != null ? tr('{milk} starts on {date}, so a vacation on {days} changes nothing.', {
                'milk': name,
                'date': vacationDaysText([startsOn]),
                'days': vacationDaysText(idle),
              }) : tr('There is no {milk} on {days}, so a vacation there changes nothing.', {'milk': name, 'days': vacationDaysText(idle)})} '
        '${tr('{names} still comes on these days.', {'names': names(coming)})}',
      );
    }
  }
  return lines;
}

/// The top of the Milk Bills page: what the customer subscribes to, in
/// one strip (owner 2026-12-25).
class SubscriptionsStrip extends StatelessWidget {
  const SubscriptionsStrip({super.key, this.plans, this.today});

  /// Defaults to the app's.
  final MilkSubscriptionManager? plans;
  final DateTime Function()? today;

  @override
  Widget build(BuildContext context) {
    final manager = plans ?? sudhamrtamMilkSubscriptions;
    return ListenableBuilder(
      listenable: manager,
      builder: (context, _) {
        final line = subscriptionsLine(
          manager.subscriptions,
          (today ?? DateTime.now)(),
        );
        if (line == null) return const SizedBox.shrink();
        final highlight = subscriptionsHighlight(
          manager.subscriptions,
          (today ?? DateTime.now)(),
        );
        final strip = Container(
          key: const Key('subscriptionsStrip'),
          margin: EdgeInsets.only(bottom: highlight.isEmpty ? 12 : 6),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          // Light green with a green edge, dark text: easy to read
          // (owner 25 Dec 2026).
          decoration: BoxDecoration(
            color: const Color(0xFFEFF6E4),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFA9CF7A), width: 1.4),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.water_drop, color: _green, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: tr('Your subscriptions: '),
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      TextSpan(text: line),
                    ],
                  ),
                  key: const Key('subscriptionsLine'),
                  style: const TextStyle(
                    fontSize: 15,
                    height: 1.35,
                    color: Color(0xFF1F3A12),
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        );
        if (highlight.isEmpty) return strip;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            strip,
            // Amber, so it stands out from the green strip (owner
            // 2026-12-27): what is paused or away and what still comes.
            Container(
              key: const Key('subscriptionsHighlight'),
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF4D6),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE5B84B), width: 1.4),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.info_outline,
                    color: Color(0xFF8A5A00),
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      highlight.join('\n'),
                      style: const TextStyle(
                        fontSize: 14.5,
                        height: 1.35,
                        color: Color(0xFF5C3D00),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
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
  // Vacation only when no milk comes at all (owner 2026-12-25): with
  // two subscriptions, one away, the other's milk still shows.
  if (onVacation && coming.isEmpty && deliveries.every((d) => d.isPaused)) {
    return _DayKind.vacation;
  }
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

  static const double height = 50;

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
      lines = [tr('Vacation')];
      textColor = _vacationText;
    } else if (kind == _DayKind.coming) {
      fill = _comingFill;
      final ml = coming
          .where((c) => !sudhamrtamSubscriptionProducts.isPack(c.productId))
          .fold(0, (s, c) => s + c.quantity);
      final packs = coming
          .where((c) => sudhamrtamSubscriptionProducts.isPack(c.productId))
          .fold(0, (s, c) => s + c.quantity);
      lines = [tr('Coming'), if (ml > 0) billLitres(ml) else '$packs pk'];
      textColor = _comingText;
    } else if (kind == _DayKind.none) {
      fill = null;
      lines = const [];
    } else if (kind == _DayKind.spoiled) {
      fill = _spoiledFill;
      lines = [
        tr('Spoiled'),
        reports.any((c) => c.isPending) ? tr('Checking') : tr('Not charged'),
      ];
      textColor = _spoiledText;
    } else if (kind == _DayKind.delivered) {
      fill = _deliveredFill;
      final ml = delivered.fold(0, (s, d) => s + d.quantityMl);
      final packs = delivered.fold(0, (s, d) => s + d.packs);
      // Litres only; the amount shows on tap (owner 2026-12-25).
      lines = [ml > 0 ? billLitres(ml) : '$packs pk'];
      textColor = _green;
    } else if (kind == _DayKind.missed) {
      fill = _missedFill;
      lines = [tr('Missed')];
      textColor = _missedText;
    } else if (kind == _DayKind.paused) {
      fill = _pausedFill;
      lines = [tr('Paused')];
      textColor = _pausedText;
    } else {
      fill = _pendingFill;
      lines = [tr('Pending')];
      textColor = _pendingText;
    }

    final mixed = _partlyMissed(deliveries);
    final partlyAway = onVacation && kind != _DayKind.vacation;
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
                if (partlyAway)
                  Positioned(
                    left: 2,
                    top: 2,
                    child: Tooltip(
                      message: tr(
                        'One subscription is on vacation; other milk still comes',
                      ),
                      child: CircleAvatar(
                        radius: 4,
                        backgroundColor: _vacationText,
                      ),
                    ),
                  ),
                if (mixed)
                  Positioned(
                    right: 2,
                    top: 2,
                    child: Tooltip(
                      message: tr("One of the day's deliveries was missed"),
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
  const _Legend({
    required this.kinds,
    required this.partlyMissed,
    this.partlyAway = false,
  });

  final Set<_DayKind> kinds;
  final bool partlyMissed;

  /// A day one subscription is away and other milk still comes.
  final bool partlyAway;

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
        for (final (kind, color, text) in [
          (_DayKind.delivered, _deliveredFill, tr('Delivered')),
          (_DayKind.missed, _missedFill, tr('Missed')),
          (_DayKind.spoiled, _spoiledFill, tr('Spoiled (reported)')),
          (_DayKind.paused, _pausedFill, tr('Paused')),
          (_DayKind.vacation, _vacationFill, tr('Vacation')),
          (_DayKind.pending, _pendingFill, tr('Not marked yet')),
          (_DayKind.coming, _comingFill, tr('Coming')),
        ])
          if (kinds.contains(kind)) item(color, text),
        if (partlyAway)
          Row(
            key: Key('legend-partly-away'),
            mainAxisSize: MainAxisSize.min,
            children: [
              CircleAvatar(radius: 4, backgroundColor: _vacationText),
              SizedBox(width: 4),
              Flexible(
                child: Text(
                  tr(
                    'Blue dot: one subscription on vacation, other milk comes',
                  ),
                  style: TextStyle(fontSize: 12, color: Colors.black54),
                ),
              ),
            ],
          ),
        if (partlyMissed)
          Row(
            key: Key('legend-partly-missed'),
            mainAxisSize: MainAxisSize.min,
            children: [
              CircleAvatar(radius: 4, backgroundColor: _missedText),
              SizedBox(width: 4),
              // Two lines on a narrow phone.
              Flexible(
                child: Text(
                  tr("Red dot: one of the day's deliveries was missed"),
                  style: TextStyle(fontSize: 12, color: Colors.black54),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

/// The month at a glance (owner redesign 2026-12-25): delivered,
/// missed, litres and amount, then what is still coming and the
/// vacation days, like the paper bill.
class _MonthStrip extends StatelessWidget {
  const _MonthStrip({
    required this.data,
    required this.isFuture,
    required this.isThisMonth,
    required this.loading,
    required this.error,
    required this.onRetry,
    required this.coming,
    required this.vacationDays,
    this.partlyAwayDays = const [],
    this.awayNames = const [],
    this.stillComingNames = const [],
    this.idleVacation = const {},
  });

  final MilkDeliveryMonth? data;
  final bool isFuture;
  final bool isThisMonth;
  final bool loading;
  final String? error;
  final VoidCallback onRetry;
  final Map<String, List<UpcomingDelivery>> coming;
  final List<DateTime> vacationDays;

  /// Days one subscription is away and other milk still comes.
  final List<DateTime> partlyAwayDays;

  /// The milk on vacation on [partlyAwayDays], and the milk that still
  /// comes then.
  final List<String> awayNames;
  final List<String> stillComingNames;

  /// Vacation that changes nothing: milk name → days it does not run.
  final Map<String, List<DateTime>> idleVacation;

  static const _small = TextStyle(fontSize: 12, color: Colors.black54);

  @override
  Widget build(BuildContext context) {
    final data = this.data;
    final billTotal = data?.billTotalPaise;
    final hasMilk = data != null && data.deliveries.isNotEmpty;

    final children = <Widget>[
      Row(
        children: [
          const Icon(Icons.receipt_long_outlined, color: _green, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              isFuture
                  ? tr('Coming this month')
                  : (isThisMonth
                        ? tr('This month so far')
                        : tr('Month summary')),
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
            ),
          ),
        ],
      ),
      const SizedBox(height: 10),
    ];

    if (loading) {
      children.add(
        const Center(
          child: Padding(
            padding: EdgeInsets.all(8),
            child: CircularProgressIndicator(),
          ),
        ),
      );
    } else if (error != null) {
      children.addAll([
        Text(error!, textAlign: TextAlign.center),
        Center(
          child: TextButton(onPressed: onRetry, child: Text(tr('Try again'))),
        ),
      ]);
    } else if (data != null && !hasMilk) {
      children.add(
        Text(
          tr('No milk deliveries this month.'),
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.black54),
        ),
      );
    } else if (data != null) {
      final rates = data.rates.toList()..sort();
      final packTotals = <String, int>{};
      var reimbursed = 0;
      var free = 0;
      for (final d in data.deliveries) {
        for (final i in d.items) {
          // Spoiled and not charged (2026-12-18), free days of the
          // introductory offer (2026-12-19): already off the amount.
          reimbursed += i.priceOf(i.reimbursedQuantity);
          free += i.priceOf(i.freeQuantity);
          if (!d.isDelivered || !i.isPack) continue;
          final name = '${i.productName} ${i.unitLabel ?? ''}'.trim();
          packTotals[name] = (packTotals[name] ?? 0) + i.quantityMl;
        }
      }
      // Spoiled days (owner 2026-12-25): reported, waiting or not
      // charged; like the pink days of the calendar.
      final spoiledDays = <String>{};
      final checkingDays = <String>{};
      for (final d in data.deliveries) {
        for (final c in _spoiledReports([d])) {
          spoiledDays.add(d.date);
          if (c.isPending) checkingDays.add(d.date);
        }
      }
      final others = [
        if (checkingDays.isNotEmpty)
          checkingDays.length == 1
              ? tr('1 spoiled day being checked')
              : tr('{n} spoiled days being checked', {
                  'n': checkingDays.length,
                }),
        if (data.pausedCount > 0) tr('{n} paused', {'n': data.pausedCount}),
        if (data.notMarkedCount > 0)
          tr('{n} not marked yet', {'n': data.notMarkedCount}),
      ];
      children.addAll([
        Row(
          children: [
            _Stat(
              key: const Key('stat-delivered'),
              value: '${data.deliveredCount}',
              label: tr('Delivered'),
            ),
            _Stat(
              key: const Key('stat-missed'),
              value: '${data.missedCount}',
              label: tr('Missed'),
              color: data.missedCount > 0 ? _missedText : null,
            ),
            if (spoiledDays.isNotEmpty)
              _Stat(
                key: const Key('stat-spoiled'),
                value: '${spoiledDays.length}',
                label: tr('Spoiled'),
                color: _spoiledText,
              ),
            _Stat(
              key: const Key('stat-litres'),
              value: billLitres(data.deliveredMl),
              label: tr('Litres'),
            ),
            _Stat(
              key: const Key('stat-amount'),
              value: billRupees(data.amountPaise),
              label: billTotal != null || !isThisMonth
                  ? tr('Amount')
                  : tr('Amount so far'),
              color: _green,
            ),
          ],
        ),
        if (others.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(others.join(' · '), style: _small),
        ],
        const SizedBox(height: 6),
        // Pack products (owner request 2026-11-25), by name.
        for (final e in packTotals.entries)
          _line(e.key, tr('{n} packs', {'n': e.value})),
        if (rates.isNotEmpty)
          _line(
            tr('Rate'),
            tr('{rate} per litre', {'rate': rates.map(billRupees).join(', ')}),
          ),
        if (reimbursed > 0)
          _line(tr('Reimbursed, not charged'), billRupees(reimbursed)),
        if (free > 0) _line(tr('Free with your offer'), billRupees(free)),
      ]);
    }

    if (coming.isNotEmpty) {
      final totals = <String, int>{};
      for (final day in coming.values) {
        for (final c in day) {
          totals[c.productId] = (totals[c.productId] ?? 0) + c.quantity;
        }
      }
      children.add(
        _note(
          key: const Key('calendarComing'),
          icon: Icons.local_shipping_outlined,
          fill: _comingFill,
          color: _comingText,
          title:
              '${isFuture ? tr('Coming') : tr('Still coming')}: '
              '${coming.length == 1 ? tr('1 day') : tr('{n} days', {'n': coming.length})}',
          text: [
            for (final e in totals.entries)
              sudhamrtamSubscriptionProducts.isPack(e.key)
                  ? '${milkName(e.key)}: ${tr('{n} packs', {'n': e.value})}'
                  : '${milkName(e.key)}: ${billLitres(e.value)}',
          ].join(' · '),
        ),
      );
    }
    if (partlyAwayDays.isNotEmpty) {
      children.add(
        _note(
          key: const Key('calendarPartlyAway'),
          icon: Icons.beach_access,
          fill: _vacationFill,
          color: _vacationText,
          title: awayNames.isEmpty
              ? tr('Vacation for one subscription on {days}', {
                  'days': vacationDaysText(partlyAwayDays),
                })
              : tr('Vacation for {names} on {days}', {
                  'names': awayNames.join(', '),
                  'days': vacationDaysText(partlyAwayDays),
                }),
          text: stillComingNames.isEmpty
              ? tr(
                  'Milk from your other subscription still comes on these days.',
                )
              : tr('{names} still comes on these days.', {
                  'names': stillComingNames.join(', '),
                }),
        ),
      );
    }
    for (final e in idleVacation.entries) {
      children.add(
        _note(
          key: Key('calendarIdleVacation-${e.key}'),
          icon: Icons.info_outline,
          fill: _vacationFill,
          color: _vacationText,
          title: tr('Vacation for {names} on {days}', {
            'names': e.key,
            'days': vacationDaysText(e.value),
          }),
          text: tr(
            'There is no {milk} on these days anyway, so this vacation '
            'changes nothing. To stop your other milk, set the vacation on '
            'that subscription.',
            {'milk': e.key},
          ),
        ),
      );
    }
    if (vacationDays.isNotEmpty) {
      children.add(
        _note(
          key: const Key('calendarVacation'),
          icon: Icons.beach_access,
          fill: _vacationFill,
          color: _vacationText,
          title: tr('Vacation: no milk on {days}.', {
            'days': vacationDaysText(vacationDays),
          }),
        ),
      );
    }
    if (!loading && error == null && (hasMilk || coming.isNotEmpty)) {
      children.addAll([
        const SizedBox(height: 8),
        Text(
          billTotal != null && data != null
              ? tr('Your bill for {month} has been sent: {amount}.', {
                  'month': billMonthLabel(data.month),
                  'amount': billRupees(billTotal),
                })
              : [
                  tr(
                    'Only delivered milk is charged; tap a day for its details.',
                  ),
                  if (coming.isNotEmpty)
                    tr('Coming days are as your subscriptions are now.'),
                  tr('Your bill comes after the month ends.'),
                ].join(' '),
          style: _small,
        ),
      ]);
    }

    return _Tile(
      key: const Key('calendarTotals'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }

  Widget _line(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      children: [
        Expanded(child: Text(label, style: const TextStyle(fontSize: 13))),
        Text(
          value,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
      ],
    ),
  );

  Widget _note({
    required Key key,
    required IconData icon,
    required Color fill,
    required Color color,
    required String title,
    String? text,
  }) => Container(
    key: key,
    margin: const EdgeInsets.only(top: 8),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    decoration: BoxDecoration(
      color: fill,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: color, size: 18),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(color: color, fontWeight: FontWeight.w600),
              ),
              if (text != null && text.isNotEmpty)
                Text(text, style: const TextStyle(fontSize: 13)),
            ],
          ),
        ),
      ],
    ),
  );
}

/// One figure of the month strip: a value over its label.
class _Stat extends StatelessWidget {
  const _Stat({
    super.key,
    required this.value,
    required this.label,
    this.color,
  });

  final String value;
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Column(
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            value,
            maxLines: 1,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: color ?? Colors.black87,
            ),
          ),
        ),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            label,
            maxLines: 1,
            style: const TextStyle(fontSize: 12, color: Colors.black54),
          ),
        ),
      ],
    ),
  );
}

class _DeliveryDetail extends StatelessWidget {
  const _DeliveryDetail(this.delivery, {required this.onReport});

  final MilkDelivery delivery;
  final void Function(MilkDeliveryItem item) onReport;

  @override
  Widget build(BuildContext context) {
    final (status, color) = switch (delivery.outcome) {
      'delivered' => (tr('Delivered'), _green),
      'not_delivered' => (missedReasonLabel(delivery.reason), _missedText),
      'paused' => (tr('Paused'), _pausedText),
      _ => (tr('Not marked yet'), _pendingText),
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
                tr('Free with your offer: {amount} not charged', {
                  'amount': billRupees(item.priceOf(item.freeQuantity)),
                }),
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
                  label: Text(tr('Milk not good? Report it')),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
