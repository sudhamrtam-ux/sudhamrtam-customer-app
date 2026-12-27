import 'package:flutter/material.dart';

import '../../app/sudhamrtam_app.dart';
import '../../models/milk_subscription.dart';
import '../../models/milk_subscription_manager.dart';
import '../../core/lang.dart';

/// The customer's milk account at a glance (owner decision
/// 2026-11-10), so a paused customer sees it on Home.
enum AccountState { active, waiting, vacation, paused, inactive }

class AccountStatus {
  const AccountStatus(this.state, this.label, this.detail);

  final AccountState state;

  /// "Active", "Waiting for approval", "On vacation", "Paused",
  /// "Inactive".
  final String label;
  final String detail;

  Color get color => switch (state) {
    AccountState.active => const Color(0xFF2E7D32),
    AccountState.waiting => const Color(0xFF6A1B9A),
    AccountState.vacation => const Color(0xFF1565C0),
    AccountState.paused => const Color(0xFFEF6C00),
    AccountState.inactive => const Color(0xFF757575),
  };

  IconData get icon => switch (state) {
    AccountState.active => Icons.check_circle,
    AccountState.waiting => Icons.hourglass_top,
    AccountState.vacation => Icons.luggage,
    AccountState.paused => Icons.pause_circle,
    AccountState.inactive => Icons.do_not_disturb_on_outlined,
  };
}

String _milk(String productId) =>
    sudhamrtamSubscriptionProducts.nameOf(productId);

String _date(DateTime d) {
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${d.day} ${months[d.month - 1]}';
}

/// The status from the customer's plans on [today].
///
/// - Active: some milk is coming (a plan back from vacation counts).
/// - Waiting for approval: only new plans Sudhamrtam has not approved.
/// - On vacation: every open plan is paused with a return date, or
///   has today as a vacation day.
/// - Paused: open plans, none delivering.
/// - Inactive: no open plan.
AccountStatus accountStatusFor(List<MilkSubscription> plans, DateTime today) {
  final open = [
    for (final p in plans)
      if (p.status != MilkSubscriptionStatus.cancelled) p,
  ];
  if (open.isEmpty) {
    return AccountStatus(
      AccountState.inactive,
      tr('Inactive'),
      tr('No subscription yet. Start one for fresh milk at your door.'),
    );
  }
  final waiting = [
    for (final p in open)
      if (p.isWaitingForApproval) p,
  ];
  final decided = [
    for (final p in open)
      if (!p.isWaitingForApproval) p,
  ];
  if (decided.isEmpty) {
    return AccountStatus(
      AccountState.waiting,
      tr('Waiting for approval'),
      tr(
        'Sudhamrtam will check your new subscription. Milk starts once it is approved.',
      ),
    );
  }
  // Active plans with today as a vacation day.
  final awayToday = [
    for (final p in decided)
      if (p.status == MilkSubscriptionStatus.active && p.isVacationDay(today))
        p,
  ];
  final delivering = [
    for (final p in decided)
      if ((p.status == MilkSubscriptionStatus.active &&
              !awayToday.contains(p)) ||
          (p.status == MilkSubscriptionStatus.paused &&
              p.resumeOn != null &&
              !p.isOnVacation(today)))
        p,
  ];
  final away = [
    for (final p in decided)
      if (p.isOnVacation(today) || awayToday.contains(p)) p,
  ];
  // The first day milk comes again after a vacation.
  DateTime backOn(MilkSubscription p) {
    if (p.resumeOn != null && p.status == MilkSubscriptionStatus.paused) {
      return p.resumeOn!;
    }
    var day = DateTime(today.year, today.month, today.day + 1);
    while (p.isVacationDay(day)) {
      day = DateTime(day.year, day.month, day.day + 1);
    }
    return day;
  }

  final stopped = [
    for (final p in decided)
      if (!delivering.contains(p) && !away.contains(p)) p,
  ];

  if (delivering.isNotEmpty) {
    final names = {for (final p in delivering) _milk(p.productId)};
    final notes = [
      for (final p in away)
        tr('{milk} on vacation until {date}', {
          'milk': _milk(p.productId),
          'date': _date(backOn(p).subtract(const Duration(days: 1))),
        }),
      for (final p in stopped)
        tr('{milk} paused', {'milk': _milk(p.productId)}),
      for (final p in waiting)
        tr('{milk} waiting for approval', {'milk': _milk(p.productId)}),
    ];
    return AccountStatus(
      AccountState.active,
      tr('Active'),
      [
        tr('{milk} on the way', {'milk': names.join(' ${tr('and')} ')}),
        ...notes,
      ].join(' · '),
    );
  }
  if (stopped.isEmpty) {
    final back = away.map(backOn).reduce((a, b) => a.isBefore(b) ? a : b);
    return AccountStatus(
      AccountState.vacation,
      tr('On vacation'),
      tr('Milk restarts on {date}. Enjoy your trip!', {'date': _date(back)}),
    );
  }
  return AccountStatus(
    AccountState.paused,
    tr('Paused'),
    tr('No milk is coming. Tap to resume in Subscriptions.'),
  );
}

/// The status card on Home; tap to open the Milk Plan tab.
class AccountStatusCard extends StatelessWidget {
  const AccountStatusCard({
    super.key,
    this.plans,
    this.onOpen,
    this.today = DateTime.now,
    this.compact = false,
  });

  /// A small badge for a corner of Home (owner, 2026-11-17): "Milk
  /// plan" over the status, details in the Milk Plan tab it opens.
  final bool compact;

  /// Defaults to the app's milk plans.
  final MilkSubscriptionManager? plans;
  final VoidCallback? onOpen;
  final DateTime Function() today;

  @override
  Widget build(BuildContext context) {
    final manager = plans ?? sudhamrtamMilkSubscriptions;
    return ListenableBuilder(
      listenable: manager,
      builder: (context, _) {
        final status = accountStatusFor(manager.subscriptions, today());
        if (compact) {
          return Tooltip(
            message: status.detail,
            // Wider and stronger so it stands out (owner 2026-11-29):
            // the same height, at least 200 wide.
            child: Material(
              key: const Key('accountStatus'),
              color: status.color.withValues(alpha: 0.16),
              elevation: 1,
              shadowColor: status.color.withValues(alpha: 0.4),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(
                  color: status.color.withValues(alpha: 0.75),
                  width: 1.5,
                ),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: onOpen,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 200),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 7),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          tr('Subscription'),
                          style: TextStyle(
                            fontSize: 11,
                            color: status.color,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.3,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(status.icon, color: status.color, size: 17),
                            const SizedBox(width: 5),
                            Text(
                              status.label,
                              key: const Key('accountStatusLabel'),
                              style: TextStyle(
                                fontSize: 14,
                                color: status.color,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        }
        // A small button with text (owner, 2026-11-17); the details
        // are in the Milk Plan tab it opens.
        return Align(
          alignment: Alignment.centerLeft,
          child: Tooltip(
            message: status.detail,
            child: Material(
              key: const Key('accountStatus'),
              color: status.color.withValues(alpha: 0.10),
              shape: StadiumBorder(
                side: BorderSide(color: status.color.withValues(alpha: 0.45)),
              ),
              child: InkWell(
                customBorder: const StadiumBorder(),
                onTap: onOpen,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(status.icon, color: status.color, size: 18),
                      const SizedBox(width: 6),
                      Text(
                        tr('Subscription: '),
                        style: TextStyle(
                          color: status.color,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      Text(
                        status.label,
                        key: const Key('accountStatusLabel'),
                        style: TextStyle(
                          color: status.color,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (onOpen != null)
                        Icon(
                          Icons.chevron_right,
                          color: status.color,
                          size: 18,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
