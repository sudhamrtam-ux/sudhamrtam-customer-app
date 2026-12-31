import 'package:flutter/material.dart';

import '../../app/sudhamrtam_app.dart';
import '../../models/milk_plan_merge.dart';
import '../../models/milk_quantity.dart';
import '../../models/milk_subscription.dart';
import '../../core/lang.dart';

const _green = Color(0xFF82B440);

/// "1 L", "1.5 L", "0.5 L".
String litresText(int ml) => milkLitresText(ml);

/// [quantity] of [productId]: "1.50 L", or packs "2 × 500 g".
String quantityTextFor(String productId, int quantity) =>
    sudhamrtamSubscriptionProducts.quantityText(productId, quantity);

String shiftText(MilkDeliveryShift shift) => switch (shift) {
  MilkDeliveryShift.earlyMorning => tr('Early morning'),
  MilkDeliveryShift.morning => tr('Morning'),
  MilkDeliveryShift.evening => tr('Evening'),
};

IconData shiftIcon(MilkDeliveryShift shift) => switch (shift) {
  MilkDeliveryShift.earlyMorning => Icons.bedtime_outlined,
  MilkDeliveryShift.morning => Icons.wb_sunny_outlined,
  MilkDeliveryShift.evening => Icons.nights_stay_outlined,
};

/// When changes to a shift's delivery close.
String shiftDeadlineText(MilkDeliveryShift shift) => switch (shift) {
  MilkDeliveryShift.earlyMorning => tr(
    'Changes close at 9 PM the evening before.',
  ),
  MilkDeliveryShift.morning => tr('Changes close at 6 AM that morning.'),
  MilkDeliveryShift.evening => tr('Changes close at 6 PM that evening.'),
};

/// "every day", "on alternate days", "on Mon, Thu", ...
/// Weekdays (1 Monday … 7 Sunday) in words: three or more in a row as a
/// run ("Mon–Fri"), others one by one ("Sat, Sun").
String weekdaysText(Iterable<int> weekdays) {
  const names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  final days = weekdays.toSet().toList()..sort();
  final parts = <String>[];
  var i = 0;
  while (i < days.length) {
    var j = i;
    while (j + 1 < days.length && days[j + 1] == days[j] + 1) {
      j++;
    }
    if (j - i >= 2) {
      parts.add('${names[days[i] - 1]}–${names[days[j] - 1]}');
    } else {
      for (var k = i; k <= j; k++) {
        parts.add(names[days[k] - 1]);
      }
    }
    i = j + 1;
  }
  return parts.join(', ');
}

String deliveryDaysText(MilkShiftSchedule schedule) {
  switch (schedule.frequency) {
    case MilkDeliveryFrequency.daily:
      return tr('every day');
    case MilkDeliveryFrequency.alternateDays:
      return tr('on alternate days');
    case MilkDeliveryFrequency.selectedDays:
      return tr('on {days}', {'days': weekdaysText(schedule.selectedWeekdays)});
    case MilkDeliveryFrequency.randomDays:
      return tr('on selected dates');
  }
}

/// The product's name ("Cow Milk", "Curd").
String milkName(String productId) =>
    sudhamrtamSubscriptionProducts.nameOf(productId);

/// One line per shift explaining what happens to it.
List<String> mergeLines(MilkPlanChanges changes) => [
  for (final outcome in changes.shifts) _line(outcome, changes.productId),
];

String _line(ShiftMergeOutcome outcome, String productId) {
  String litresText(int q) => quantityTextFor(productId, q);
  final pack = sudhamrtamSubscriptionProducts.isPack(productId);
  final shift = shiftText(outcome.shift);
  final days = deliveryDaysText(outcome.schedule);
  final otherDays = outcome.otherSchedule == null
      ? ''
      : deliveryDaysText(outcome.otherSchedule!);

  switch (outcome.kind) {
    case ShiftMergeKind.newPlan:
      return tr('{shift}: {qty} {days}, as a separate subscription', {
        'shift': shift,
        'qty': litresText(outcome.addedMl),
        'days': days,
      });
    case ShiftMergeKind.addQuantity:
      return '$shift: ${litresText(outcome.existingMl)} → '
          '${litresText(outcome.resultMl)} $days';
    case ShiftMergeKind.differentSchedule:
      return tr(
        '{shift}: one delivery is {days}, the other {other}. '
        'One shift has one schedule, so they cannot be added together.',
        {'shift': shift, 'days': days, 'other': otherDays},
      );
    case ShiftMergeKind.overLimit:
      return tr(
        '{shift}: {have} + {add} is more than the {limit} limit per delivery.',
        {
          'shift': shift,
          'have': litresText(outcome.existingMl),
          'add': litresText(outcome.addedMl),
          'limit': litresText(
            pack
                ? sudhamrtamSubscriptionProducts
                      .offerFor(productId)!
                      .quantities
                      .last
                : maximumShiftQuantityMl,
          ),
        },
      );
    case ShiftMergeKind.unpackable:
      final args = {
        'shift': shift,
        'have': litresText(outcome.existingMl),
        'add': litresText(outcome.addedMl),
        'total': litresText(outcome.existingMl + outcome.addedMl),
      };
      return pack
          ? tr(
              '{shift}: {have} + {add} makes {total}, which is not a quantity we offer.',
              args,
            )
          : tr(
              '{shift}: {have} + {add} makes {total}, which we cannot pack '
              '(we deliver 1 L, 500 ml and 750 ml packets).',
              args,
            );
    case ShiftMergeKind.differentStatus:
      return tr(
        '{shift}: one subscription is paused and the other is active.',
        {'shift': shift},
      );
  }
}

enum AddToPlanChoice { add, edit, cancel }

/// Asks before merging a new plan's deliveries into the plan that
/// already delivers that milk in that shift (or, if that is not
/// possible, offers to edit that plan).
Future<AddToPlanChoice> showAddToPlanDialog(
  BuildContext context, {
  required MilkPlanChanges changes,
}) async {
  final name = milkName(changes.productId);
  final pausedShifts = [
    for (final outcome in changes.shifts)
      if (outcome.kind == ShiftMergeKind.addQuantity &&
          outcome.target?.status == MilkSubscriptionStatus.paused)
        shiftText(outcome.shift).toLowerCase(),
  ];

  final choice = await showDialog<AddToPlanChoice>(
    context: context,
    builder: (context) => AlertDialog(
      key: const Key('addToPlanDialog'),
      title: Text(tr('You already get {name}', {'name': name})),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              changes.isPossible
                  ? tr(
                      'Each shift has one {name} subscription, so this is added to '
                      'your existing delivery:',
                      {'name': name},
                    )
                  : tr('This cannot be added to your existing delivery:'),
            ),
            const SizedBox(height: 12),
            for (final line in mergeLines(changes))
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  '• $line',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            const SizedBox(height: 4),
            Text(
              changes.isPossible
                  ? '${tr('The new quantity starts with your next delivery.')}'
                        '${pausedShifts.isEmpty ? '' : ' ${tr('Your {shifts} subscription is paused and stays paused until you resume it.', {'shifts': pausedShifts.join(tr(' and '))})}'}'
                  : tr(
                      'You can edit that subscription to change its quantity or delivery days.',
                    ),
              style: const TextStyle(color: Colors.black54),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(AddToPlanChoice.cancel),
          child: Text(tr('Cancel')),
        ),
        FilledButton(
          key: const Key('addToPlanConfirm'),
          style: FilledButton.styleFrom(backgroundColor: _green),
          onPressed: () => Navigator.of(context).pop(
            changes.isPossible ? AddToPlanChoice.add : AddToPlanChoice.edit,
          ),
          child: Text(
            changes.isPossible
                ? tr('Add to my subscription')
                : tr('Edit my subscription'),
          ),
        ),
      ],
    ),
  );
  return choice ?? AddToPlanChoice.cancel;
}
