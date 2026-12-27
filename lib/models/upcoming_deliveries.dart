import 'milk_subscription.dart';

/// One delivery the customer's subscriptions will bring on a day
/// (owner request 2026-11-25, calendar of deliveries).
class UpcomingDelivery {
  const UpcomingDelivery({
    required this.productId,
    required this.shift,
    required this.quantity,
  });

  final String productId;
  final MilkDeliveryShift shift;

  /// ml, or packs for a pack product.
  final int quantity;
}

DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// Whole days from [from] to [to] (dates only, no clock change issues).
int _daysBetween(DateTime from, DateTime to) => DateTime.utc(
  to.year,
  to.month,
  to.day,
).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

/// The day alternate days count from on [day]: the start date, or the
/// day after the last run of [restartDates] that ended before [day]
/// (owner decision 2026-12-21: paused the 5th, milk 6, 8, 10). The
/// server's `alternateFrom` in deliveries/schedule.ts.
DateTime alternateFrom(
  MilkShiftSchedule schedule,
  DateTime day, [
  Iterable<DateTime> restartDates = const [],
]) {
  final date = _dateOnly(day);
  var from = _dateOnly(schedule.startDate);
  final restarts = {for (final d in restartDates) _dateOnly(d)};
  for (final r in restarts) {
    final next = DateTime(r.year, r.month, r.day + 1);
    if (r.isBefore(date) && !restarts.contains(next) && next.isAfter(from)) {
      from = next;
    }
  }
  return from;
}

/// Whether [schedule] delivers on [day]: the server's rule
/// (`deliversOn` in the backend's deliveries/schedule.ts). Alternate
/// days start again after [restartDates].
bool scheduleDeliversOn(
  MilkShiftSchedule schedule,
  DateTime day, [
  Iterable<DateTime> restartDates = const [],
]) {
  final date = _dateOnly(day);
  if (date.isBefore(_dateOnly(schedule.startDate))) return false;
  final end = schedule.endDate;
  if (end != null && date.isAfter(_dateOnly(end))) return false;
  switch (schedule.frequency) {
    case MilkDeliveryFrequency.daily:
      return true;
    case MilkDeliveryFrequency.alternateDays:
      return _daysBetween(alternateFrom(schedule, date, restartDates), date) %
              2 ==
          0;
    case MilkDeliveryFrequency.selectedDays:
      return schedule.selectedWeekdays.contains(date.weekday);
    case MilkDeliveryFrequency.randomDays:
      return schedule.selectedRandomDates.any((d) => _dateOnly(d) == date);
  }
}

/// What [plans] will deliver on [day], as they are now: not for
/// cancelled plans or ones waiting for approval, not on vacation days,
/// and for a paused plan only from its return date. One-day changes
/// and skips are not known here.
List<UpcomingDelivery> upcomingDeliveriesOn(
  Iterable<MilkSubscription> plans,
  DateTime day,
) {
  final date = _dateOnly(day);
  final result = <UpcomingDelivery>[];
  for (final plan in plans) {
    if (plan.status == MilkSubscriptionStatus.cancelled) continue;
    if (plan.approval == 'pending' || plan.approval == 'rejected') continue;
    if (plan.status == MilkSubscriptionStatus.paused) {
      final back = plan.resumeOn;
      if (back == null || date.isBefore(_dateOnly(back))) continue;
    }
    if (plan.isVacationDay(date)) continue;
    for (final schedule in plan.shiftSchedules) {
      if (scheduleDeliversOn(schedule, date, plan.restartDates)) {
        result.add(
          UpcomingDelivery(
            productId: plan.productId,
            shift: schedule.shift,
            quantity: schedule.quantityMl,
          ),
        );
      }
    }
  }
  result.sort((a, b) => a.shift.index.compareTo(b.shift.index));
  return result;
}

/// Whether [plan] runs at all on [day], whatever its frequency: not
/// cancelled, started, not ended and not paused until later. A vacation
/// on a day it does not run changes nothing (owner 2026-12-27: a
/// vacation saved on a plan that starts on 1 Jan left the other milk
/// coming).
bool planRunsOn(MilkSubscription plan, DateTime day) {
  final date = _dateOnly(day);
  if (plan.status == MilkSubscriptionStatus.cancelled) return false;
  if (plan.approval == 'rejected') return false;
  if (plan.status == MilkSubscriptionStatus.paused) {
    final back = plan.resumeOn;
    if (back == null || date.isBefore(_dateOnly(back))) return false;
  }
  final schedules = plan.shiftSchedules;
  if (schedules.isEmpty) return false;
  return schedules.any(
    (s) =>
        !date.isBefore(_dateOnly(s.startDate)) &&
        (s.endDate == null || !date.isAfter(_dateOnly(s.endDate!))),
  );
}

/// When [plan] starts if it has not started by [day]: its first shift's
/// start date after [day], or null.
DateTime? planStartsAfter(MilkSubscription plan, DateTime day) {
  final date = _dateOnly(day);
  DateTime? first;
  for (final s in plan.shiftSchedules) {
    final start = _dateOnly(s.startDate);
    if (!start.isAfter(date)) return null;
    if (first == null || start.isBefore(first)) first = start;
  }
  return first;
}
