import 'package:flutter/material.dart';

import '../../core/widgets/site_layout.dart';
import '../../core/widgets/page_app_bar.dart';
import '../../models/milk_subscription.dart';
import '../../models/upcoming_deliveries.dart';
import '../../core/lang.dart';

const _brandGreen = Color(0xFF82B440);

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

const _fullMonths = [
  'January', 'February', 'March', 'April', 'May', 'June', //
  'July', 'August', 'September', 'October', 'November', 'December',
];

DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

DateTime _nextDay(DateTime d) => DateTime(d.year, d.month, d.day + 1);

/// "15 Nov, 18 Nov, 22–24 Nov, 30 Nov – 2 Dec": vacation days with
/// days in a row shown as a range.
/// With several subscriptions (owner decision 2026-12-25): nobody is
/// at home on vacation, so ask whether the others stop too. True:
/// all ([allLabel], the main button); false: only this one; null:
/// closed, nothing is saved.
Future<bool?> askAllSubscriptions(
  BuildContext context, {
  required String title,
  required String message,
  required String allLabel,
}) => showDialog<bool>(
  context: context,
  barrierDismissible: false,
  builder: (context) => AlertDialog(
    key: const Key('askAllSubscriptions'),
    title: Text(title),
    content: Text(message),
    actions: [
      TextButton(
        key: const Key('onlyThisSubscription'),
        onPressed: () => Navigator.of(context).pop(false),
        child: Text(tr('Only this one')),
      ),
      FilledButton(
        key: const Key('allSubscriptions'),
        onPressed: () => Navigator.of(context).pop(true),
        child: Text(allLabel),
      ),
    ],
  ),
);

String vacationDaysText(List<DateTime> days) {
  final sorted = {for (final d in days) _dateOnly(d)}.toList()..sort();
  final parts = <String>[];
  var i = 0;
  while (i < sorted.length) {
    var j = i;
    while (j + 1 < sorted.length && sorted[j + 1] == _nextDay(sorted[j])) {
      j++;
    }
    final a = sorted[i];
    final b = sorted[j];
    String text(DateTime d) => '${d.day} ${_months[d.month - 1]}';
    parts.add(
      i == j
          ? text(a)
          : a.month == b.month
          ? '${a.day}–${text(b)}'
          : '${text(a)} – ${text(b)}',
    );
    i = j + 1;
  }
  return parts.join(', ');
}

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

String _dayText(DateTime d) =>
    '${_weekdays[d.weekday - 1]} ${d.day} ${_months[d.month - 1]}';

/// What the vacation screen saves: the days without milk and, for
/// alternate days, the ones after which the days start again (owner
/// decision 2026-12-21), past ones included.
class VacationChoice {
  const VacationChoice({required this.days, this.restartDates = const []});

  final List<DateTime> days;
  final List<DateTime> restartDates;
}

/// Picks a date range; tests replace it.
typedef VacationRangePicker = Future<DateTimeRange?> Function(
  BuildContext context,
  DateTime first,
  DateTime last,
);

Future<DateTimeRange?> _showRangePicker(
  BuildContext context,
  DateTime first,
  DateTime last,
) => showDateRangePicker(
  context: context,
  firstDate: first,
  lastDate: last,
  helpText: tr('Away from – to'),
  saveText: tr('Add these days'),
);

/// Vacation days for one milk plan (owner decision 2026-11-11): the
/// customer taps each day they are away, or adds a range, in any
/// mix: one day, several separate days or a long trip. Pops a
/// [VacationChoice] (days sorted), or null when closed without saving.
///
/// On alternate days (owner decision 2026-12-21) each run of days asks
/// when milk comes again: the next day, then every other day (chosen
/// at first), or on the customer's usual days.
class VacationDaysScreen extends StatefulWidget {
  const VacationDaysScreen({
    super.key,
    required this.milkName,
    this.initial = const [],
    this.alternate = const [],
    this.initialRestarts = const [],
    this.today,
    this.pickRange = _showRangePicker,
  });

  final String milkName;
  final List<DateTime> initial;

  /// The plan's alternate-day shifts; none: no question asked.
  final List<MilkShiftSchedule> alternate;

  /// The plan's saved restart days, past ones too.
  final List<DateTime> initialRestarts;

  /// Tests set the day; null means now.
  final DateTime? today;
  final VacationRangePicker pickRange;

  /// Days can be chosen up to this far ahead (as the server allows).
  static const maxDaysAhead = 180;

  @override
  State<VacationDaysScreen> createState() => _VacationDaysScreenState();
}

class _VacationDaysScreenState extends State<VacationDaysScreen> {
  late final DateTime _today = _dateOnly(widget.today ?? DateTime.now());
  late final DateTime _first = _nextDay(_today);
  late final DateTime _last = DateTime(
    _today.year,
    _today.month,
    _today.day + VacationDaysScreen.maxDaysAhead,
  );
  late final Set<DateTime> _days = {
    for (final d in widget.initial)
      if (!_dateOnly(d).isBefore(_first)) _dateOnly(d),
  };

  /// Chosen days after which alternate days start again.
  late final Set<DateTime> _restart = {
    for (final d in widget.initialRestarts)
      if (_days.contains(_dateOnly(d))) _dateOnly(d),
  };

  /// Saved restart days before tomorrow: they stay as they are.
  late final List<DateTime> _pastRestarts = [
    for (final d in widget.initialRestarts)
      if (_dateOnly(d).isBefore(_first)) _dateOnly(d),
  ];

  DateTime _prevDay(DateTime d) => DateTime(d.year, d.month, d.day - 1);

  /// A new day joins the choice of the days next to it; on its own it
  /// starts again the next day.
  void _addDay(DateTime day) {
    if (!_days.add(day)) return;
    final prev = _prevDay(day);
    final next = _nextDay(day);
    final restart = _days.contains(prev)
        ? _restart.contains(prev)
        : _days.contains(next)
        ? _restart.contains(next)
        : true;
    if (restart) _restart.add(day);
  }

  /// Runs of days in a row, in order.
  List<List<DateTime>> _runs() {
    final sorted = _days.toList()..sort();
    final runs = <List<DateTime>>[];
    for (final d in sorted) {
      if (runs.isNotEmpty && _nextDay(runs.last.last) == d) {
        runs.last.add(d);
      } else {
        runs.add([d]);
      }
    }
    return runs;
  }

  /// Whether [run] starts the days again: its last day decides.
  bool _restarts(List<DateTime> run) => _restart.contains(run.last);

  void _setRestart(List<DateTime> run, bool restart) {
    setState(() {
      for (final d in run) {
        restart ? _restart.add(d) : _restart.remove(d);
      }
    });
  }

  /// The restart days to save: each run as its last day says.
  List<DateTime> _restartsToSave() => [
    ..._pastRestarts,
    for (final run in _runs())
      if (_restarts(run)) ...run,
  ]..sort();

  /// The first day after [run] with milk, if it starts again
  /// ([restart]) or not; null when none within two weeks.
  DateTime? _nextMilk(List<DateTime> run, bool restart) {
    final restarts = {..._restartsToSave()}..removeAll(run);
    if (restart) restarts.addAll(run);
    for (var i = 1; i <= 14; i++) {
      final d = DateTime(run.last.year, run.last.month, run.last.day + i);
      if (_days.contains(d)) continue;
      if (widget.alternate.any((s) => scheduleDeliversOn(s, d, restarts))) {
        return d;
      }
    }
    return null;
  }

  /// When milk comes again after each run of days (alternate days).
  Widget _afterRuns() {
    final cards = <Widget>[];
    for (final run in _runs()) {
      final again = _nextMilk(run, true);
      final usual = _nextMilk(run, false);
      final key = _key(run.last);
      final when = vacationDaysText(run);
      if (again == null || usual == null || again == usual) {
        cards.add(
          Padding(
            key: Key('vacationAfter-$key'),
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              again == null
                  ? tr('After {when}: no milk in the next two weeks.', {
                      'when': when,
                    })
                  : tr('After {when}: milk again on {day}.', {
                      'when': when,
                      'day': _dayText(again),
                    }),
            ),
          ),
        );
        continue;
      }
      final restart = _restarts(run);
      final after = DateTime(again.year, again.month, again.day + 2);
      cards.add(
        Card(
          key: Key('vacationAfter-$key'),
          margin: const EdgeInsets.only(bottom: 8),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: Text(
                    tr('After {when}, when should milk come?', {'when': when}),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                RadioGroup<bool>(
                  groupValue: restart,
                  onChanged: (v) => _setRestart(run, v ?? true),
                  child: Column(
                    children: [
                      RadioListTile<bool>(
                        key: Key('vacationRestart-$key'),
                        value: true,
                        activeColor: _brandGreen,
                        title: Text(tr('From {day}', {'day': _dayText(again)})),
                        subtitle: Text(
                          tr('The next day, then every other day ({date}, …)', {
                            'date': '${after.day} ${_months[after.month - 1]}',
                          }),
                        ),
                      ),
                      RadioListTile<bool>(
                        key: Key('vacationKeep-$key'),
                        value: false,
                        activeColor: _brandGreen,
                        title: Text(
                          tr('Keep my days: {day}', {'day': _dayText(usual)}),
                        ),
                        subtitle: Text(tr('Milk on my usual alternate days')),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: cards,
    );
  }

  late DateTime _month = () {
    final start = _days.isEmpty ? _first : (_days.toList()..sort()).first;
    return DateTime(start.year, start.month);
  }();

  bool _canPick(DateTime day) => !day.isBefore(_first) && !day.isAfter(_last);

  void _toggle(DateTime day) {
    setState(() {
      if (_days.remove(day)) {
        _restart.remove(day);
      } else {
        _addDay(day);
      }
    });
  }

  Future<void> _addRange() async {
    final range = await widget.pickRange(context, _first, _last);
    if (range == null || !mounted) return;
    setState(() {
      for (
        var d = _dateOnly(range.start);
        !d.isAfter(range.end);
        d = _nextDay(d)
      ) {
        if (_canPick(d)) _addDay(d);
      }
      _month = DateTime(range.start.year, range.start.month);
    });
  }

  String _key(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  Widget _calendar() {
    final firstMonth = DateTime(_first.year, _first.month);
    final lastMonth = DateTime(_last.year, _last.month);
    final daysInMonth = DateTime(_month.year, _month.month + 1, 0).day;
    // Monday first.
    final blanks = DateTime(_month.year, _month.month).weekday - 1;

    return Column(
      children: [
        Row(
          children: [
            IconButton(
              key: const Key('vacationPrevMonth'),
              tooltip: tr('Previous month'),
              onPressed: _month.isAfter(firstMonth)
                  ? () => setState(
                      () => _month = DateTime(_month.year, _month.month - 1),
                    )
                  : null,
              icon: const Icon(Icons.chevron_left),
            ),
            Expanded(
              child: Text(
                '${_fullMonths[_month.month - 1]} ${_month.year}',
                key: const Key('vacationMonth'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            IconButton(
              key: const Key('vacationNextMonth'),
              tooltip: tr('Next month'),
              onPressed: _month.isBefore(lastMonth)
                  ? () => setState(
                      () => _month = DateTime(_month.year, _month.month + 1),
                    )
                  : null,
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        Row(
          children: [
            for (final name in ['M', 'T', 'W', 'T', 'F', 'S', 'S'])
              Expanded(
                child: Center(
                  child: Text(
                    name,
                    style: const TextStyle(
                      color: Colors.black54,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        GridView.count(
          crossAxisCount: 7,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          children: [
            for (var i = 0; i < blanks; i++) const SizedBox.shrink(),
            for (var n = 1; n <= daysInMonth; n++)
              _dayCell(DateTime(_month.year, _month.month, n)),
          ],
        ),
      ],
    );
  }

  Widget _dayCell(DateTime day) {
    final enabled = _canPick(day);
    final chosen = _days.contains(day);
    return Padding(
      padding: const EdgeInsets.all(3),
      child: Material(
        color: chosen ? _brandGreen : Colors.transparent,
        shape: CircleBorder(
          side: day == _today
              ? const BorderSide(color: _brandGreen)
              : BorderSide.none,
        ),
        child: InkWell(
          key: Key('vacationDay-${_key(day)}'),
          customBorder: const CircleBorder(),
          onTap: enabled ? () => _toggle(day) : null,
          child: Center(
            child: Text(
              '${day.day}',
              style: TextStyle(
                color: chosen
                    ? Colors.white
                    : enabled
                    ? Colors.black87
                    : Colors.black26,
                fontWeight: chosen ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sorted = _days.toList()..sort();
    return SiteScaffold(
      appBar: PageAppBar(
        title: Text(tr('Vacation · {name}', {'name': widget.milkName})),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            tr(
              'Tap each day you are away: one day, several days, or use "Add a date range" for a longer trip. No milk comes on these days and you pay nothing for them. Milk comes as usual on the other days.',
            ),
          ),
          const SizedBox(height: 6),
          Text(
            tr(
              'Choose from tomorrow. Early morning milk for a day stops only if you save by 9 PM the evening before.',
            ),
            style: TextStyle(fontSize: 12, color: Colors.black54),
          ),
          const SizedBox(height: 12),
          _calendar(),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const Key('vacationRange'),
            onPressed: _addRange,
            icon: const Icon(Icons.date_range),
            label: Text(tr('Add a date range')),
            style: OutlinedButton.styleFrom(foregroundColor: _brandGreen),
          ),
          const SizedBox(height: 16),
          Container(
            key: const Key('vacationSummary'),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFE3F2FD),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              sorted.isEmpty
                  ? tr('No vacation days chosen.')
                  : sorted.length == 1
                  ? tr('No milk on 1 day: {days}', {
                      'days': vacationDaysText(sorted),
                    })
                  : tr('No milk on {n} days: {days}', {
                      'n': sorted.length,
                      'days': vacationDaysText(sorted),
                    }),
              style: const TextStyle(color: Color(0xFF1565C0)),
            ),
          ),
          if (sorted.isNotEmpty && widget.alternate.isNotEmpty) ...[
            const SizedBox(height: 12),
            _afterRuns(),
          ],
          if (sorted.isNotEmpty)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                key: const Key('vacationClear'),
                onPressed: () => setState(() {
                  _days.clear();
                  _restart.clear();
                }),
                child: Text(tr('Clear all')),
              ),
            ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: FilledButton(
            key: const Key('vacationSave'),
            style: FilledButton.styleFrom(
              backgroundColor: _brandGreen,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            onPressed: () => Navigator.of(context).pop(
              VacationChoice(days: sorted, restartDates: _restartsToSave()),
            ),
            child: Text(tr('Save vacation days')),
          ),
        ),
      ),
    );
  }
}
