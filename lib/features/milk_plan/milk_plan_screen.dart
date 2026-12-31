import 'package:flutter/material.dart';

import '../../app/sudhamrtam_app.dart';
import '../../core/widgets/site_layout.dart';
import '../../services/milk_plan_api_client.dart';
import '../account/phone_login_screen.dart';
import '../milk_bills/milk_bills_screen.dart';
import '../milk_bills/milk_calendar.dart';
import '../milk_bills/spoiled_milk.dart';
import '../../models/milk_quantity.dart';
import '../../models/milk_subscription.dart';
import '../../models/milk_subscription_manager.dart';
import '../../models/milk_plan_merge.dart';
import '../../models/subscription_products.dart';
import '../../models/upcoming_deliveries.dart';
import 'milk_plan_merge_dialog.dart';
import 'milk_subscription_setup_screen.dart';
import 'not_approved_card.dart';
import 'vacation_days_screen.dart';
import '../../core/lang.dart';
import '../tour/subscription_guide.dart'
    show hasSubscription, subscriptionGuideSeen;

// ============================================================
// MILK PLAN SCREEN
// ============================================================

class MilkPlanScreen extends StatelessWidget {
  const MilkPlanScreen({super.key});

  static const _brandGreen = Color(0xFF82B440);

  Widget _sectionTitle(BuildContext context, String title) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Text(
      title,
      style: Theme.of(context).textTheme.titleMedium
          ?.copyWith(fontWeight: FontWeight.bold),
    ),
  );

  /// What can be subscribed to (owner request 2026-11-25: the owner's
  /// subscription products), two side by side.
  Widget _startPlan(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _sectionTitle(context, tr('Start a new subscription')),
      _offerGrid(context),
    ],
  );

  /// The products, two side by side; [pick] opens one's setup.
  Widget _offerGrid(BuildContext context, {void Function(String)? pick}) =>
      ListenableBuilder(
        listenable: sudhamrtamSubscriptionProducts,
        builder: (context, _) {
          final offers = sudhamrtamSubscriptionProducts.offered;
          final rows = <Widget>[];
          for (var i = 0; i < offers.length; i += 2) {
            if (i > 0) rows.add(const SizedBox(height: 12));
            rows.add(
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: _offerCard(context, offers[i], pick)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: i + 1 < offers.length
                          ? _offerCard(context, offers[i + 1], pick)
                          : const SizedBox.shrink(),
                    ),
                  ],
                ),
              ),
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: rows,
          );
        },
      );

  Widget _offerCard(
    BuildContext context,
    SubscriptionOffer offer,
    void Function(String)? pick,
  ) => _MilkProductCard(
    name: offer.name,
    description: offer.saveBp > 0
        ? tr('Save {pct} on subscription', {'pct': offer.savePercent})
        : switch (offer.productId) {
            'buffalo_milk' => tr('Rich and creamy'),
            'cow_milk' => tr('Fresh and wholesome'),
            _ =>
              offer.isPack
                  ? tr('{unit} packs', {'unit': offer.unitLabel})
                  : tr('From {qty}', {
                      'qty': offer.quantityText(offer.quantities.first),
                    }),
          },
    icon: switch (offer.productId) {
      'buffalo_milk' => Icons.water_drop,
      'cow_milk' => Icons.water_drop_outlined,
      _ =>
        offer.isPack
            ? Icons.shopping_basket_outlined
            : Icons.local_drink_outlined,
    },
    onTap: () => pick != null
        ? pick(offer.productId)
        : openMilkPlanSetup(context, offer.productId),
  );

  /// "+ New subscription" (owner redesign 2026-12-25): the products in
  /// a sheet instead of tiles on the page.
  void _chooseNew(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _sectionTitle(sheet, tr('Start a new subscription')),
              _offerGrid(
                sheet,
                pick: (productId) {
                  Navigator.of(sheet).pop();
                  openMilkPlanSetup(context, productId);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The customer's plans, one card per milk.
  Widget _myPlans(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _sectionTitle(context, tr('My subscriptions')),
      ListenableBuilder(
        listenable: sudhamrtamMilkSync,
        builder: (context, _) {
          final message = sudhamrtamMilkSync.message;
          if (message == null) return const SizedBox.shrink();
          return Container(
            key: const Key('milkSyncMessage'),
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF8E1),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr(message)),
                TextButton(
                  onPressed: sudhamrtamMilkSync.syncNow,
                  child: Text(tr('Try again')),
                ),
              ],
            ),
          );
        },
      ),
      ListenableBuilder(
        listenable: sudhamrtamMilkSubscriptions,
        builder: (context, child) {
          final subscriptions = sudhamrtamMilkSubscriptions.subscriptions;

          if (subscriptions.isEmpty) {
            return Container(
              key: const Key('noMilkPlans'),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFFF5F8F0),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Icon(Icons.event_note_outlined, size: 32, color: _brandGreen),
                  SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tr('No subscriptions yet'),
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        SizedBox(height: 2),
                        Text(
                          tr('Choose a product above to start one.'),
                          style: TextStyle(color: Colors.black54),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final group in sudhamrtamMilkSubscriptions.duplicatePlans)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: DuplicatePlansBanner(group: group),
                ),
              // One card per product, with every shift in it: in the
              // owner's order, then any others.
              for (final productId in {
                for (final o in sudhamrtamSubscriptionProducts.offered)
                  o.productId,
                for (final plan in subscriptions) plan.productId,
              })
                if (sudhamrtamMilkSubscriptions.plansFor(productId).isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: MilkProductCard(
                      key: ValueKey('milk_$productId'),
                      productId: productId,
                      plans: sudhamrtamMilkSubscriptions.plansFor(productId),
                    ),
                  ),
              _CancelledPlans(
                plans: [
                  for (final plan in subscriptions)
                    if (plan.status == MilkSubscriptionStatus.cancelled) plan,
                ],
              ),
            ],
          );
        },
      ),
    ],
  );

  /// Whether "My deliveries" can show: the customer is signed in to
  /// Sudhamrtam and has a subscription that is not cancelled.
  static bool _showDeliveries() {
    final api = sudhamrtamMilkBills;
    return api != null &&
        api.isSignedIn &&
        sudhamrtamMilkSubscriptions.subscriptions.any(
          (plan) => plan.status != MilkSubscriptionStatus.cancelled,
        );
  }

  /// The month's deliveries on the page itself (owner request 22 Dec
  /// 2026: the small "Delivery calendar" link was easy to miss), with
  /// the bills one tap away.
  Widget _myDeliveries(BuildContext context, Widget calendar) => Column(
    key: const Key('myDeliveries'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [_sectionTitle(context, tr('My deliveries')), calendar],
  );

  /// The page's two buttons, side by side at the top (owner 25 Dec
  /// 2026): Milk bills (white, green border) and New subscription
  /// (solid green), both easy to see.
  List<Widget> _topButtons(BuildContext context, {required bool fill}) {
    const shape = StadiumBorder();
    const padding = EdgeInsets.symmetric(horizontal: 18, vertical: 14);
    final text = Theme.of(context).textTheme.labelLarge
        ?.copyWith(fontSize: 15, fontWeight: FontWeight.w700);
    Widget sized(Widget child) => fill ? Expanded(child: child) : child;
    return [
      if (_showDeliveries())
        sized(
          OutlinedButton.icon(
            key: const Key('openMilkBills'),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const MilkBillsScreen()),
            ),
            style: OutlinedButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: const Color(0xFF3F6B1A),
              side: const BorderSide(color: Color(0xFF82B440), width: 1.6),
              shape: shape,
              padding: padding,
              textStyle: text,
            ),
            icon: const Icon(Icons.receipt_long_outlined, size: 20),
            label: FittedBox(child: Text(tr('Milk bills'))),
          ),
        ),
      if (_showDeliveries()) const SizedBox(width: 10),
      sized(
        FilledButton.icon(
          key: const Key('newSubscription'),
          onPressed: () => _chooseNew(context),
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF82B440),
            foregroundColor: Colors.white,
            shape: shape,
            padding: padding,
            textStyle: text,
          ),
          icon: const Icon(Icons.add, size: 20),
          label: FittedBox(child: Text(tr('New subscription'))),
        ),
      ),
    ];
  }

  /// A compact dashboard (owner redesign 2026-12-25): with a
  /// subscription, the month strip and the subscriptions, then the
  /// calendar (beside them on a website); a new one from the button
  /// at the top. Without one, the products to start one come first.
  Widget _body(BuildContext context, bool wide) {
    final active = sudhamrtamMilkSubscriptions.subscriptions.any(
      (plan) => plan.status != MilkSubscriptionStatus.cancelled,
    );
    if (!active) {
      if (wide) {
        return Row(
          key: const Key('milkPlanWide'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: 3, child: _startPlan(context)),
            const SizedBox(width: 24),
            Expanded(flex: 2, child: _myPlans(context)),
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _startPlan(context),
          const SizedBox(height: 22),
          _myPlans(context),
        ],
      );
    }
    if (!_showDeliveries()) {
      if (!wide) return _myPlans(context);
      return Row(
        key: const Key('milkPlanWide'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 3, child: _myPlans(context)),
          const Spacer(flex: 2),
        ],
      );
    }
    return MilkCalendar(
      api: sudhamrtamMilkBills!,
      layout: (calendar, summary) {
        if (wide) {
          // A website: the month and the subscriptions on the left,
          // the calendar on the right.
          return Row(
            key: const Key('milkPlanWide'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 1,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    summary,
                    const SizedBox(height: 18),
                    _myPlans(context),
                  ],
                ),
              ),
              const SizedBox(width: 24),
              Expanded(flex: 1, child: _myDeliveries(context, calendar)),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            summary,
            const SizedBox(height: 18),
            _myPlans(context),
            const SizedBox(height: 10),
            _myDeliveries(context, calendar),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final wide = isWideSite(context);

    return Scaffold(
      // The app's bar (phone) or the site's header is above this page,
      // and the page has its own heading.
      body: SafeArea(
        child: RefreshIndicator(
          // Pull down: the latest from Sudhamrtam (e.g. an approval).
          onRefresh: () => sudhamrtamMilkSync.refresh(force: true),
          child: ListView(
            padding: EdgeInsets.fromLTRB(16, wide ? 24 : 16, 16, 24),
            children: [
              const MilkBillsReminder(),
              const FreshPromiseCard(),
              // A new subscription Sudhamrtam did not approve, and why.
              const NotApprovedCard(),
              ListenableBuilder(
                listenable: sudhamrtamMilkSubscriptions,
                builder: (context, _) {
                  final active = sudhamrtamMilkSubscriptions.subscriptions.any(
                    (plan) => plan.status != MilkSubscriptionStatus.cancelled,
                  );
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            // Smaller on a narrow phone, never wrapped.
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                tr('Subscriptions'),
                                maxLines: 1,
                                style: Theme.of(context).textTheme.headlineSmall
                                    ?.copyWith(fontWeight: FontWeight.bold),
                              ),
                            ),
                          ),
                          if (active && wide) ...[
                            const SizedBox(width: 8),
                            ..._topButtons(context, fill: false),
                          ],
                        ],
                      ),
                      // A phone: the two buttons in their own row.
                      if (active && !wide) ...[
                        const SizedBox(height: 10),
                        Row(children: _topButtons(context, fill: true)),
                      ],
                      // What the customer has, in one line (owner 25 Dec).
                      if (active) ...[
                        const SizedBox(height: 12),
                        const SubscriptionsStrip(),
                      ],
                      if (!active) ...[
                        const SizedBox(height: 4),
                        Text(
                          tr(
                            'Fresh milk at your door, early morning to evening. Pause it any time you travel.',
                          ),
                          style: TextStyle(color: Colors.black54),
                        ),
                      ],
                      SizedBox(height: active ? 6 : 18),
                      _body(context, wide),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ============================================================
// SAVED MILK SUBSCRIPTION CARD
// ============================================================

/// One plan inside a milk's card: its shift(s) and its actions.
class _SavedSubscriptionCard extends StatefulWidget {
  final MilkSubscription subscription;

  /// True when the milk has more than one plan (e.g. a separate
  /// morning and evening plan): each gets compact buttons.
  final bool compact;

  const _SavedSubscriptionCard({
    super.key,
    required this.subscription,
    this.compact = false,
  });

  @override
  State<_SavedSubscriptionCard> createState() => _SavedSubscriptionCardState();
}

class _SavedSubscriptionCardState extends State<_SavedSubscriptionCard> {
  bool _isProcessing = false;
  MilkSubscription get subscription => widget.subscription;

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  /// Vacation days (owner decision 2026-11-11): any days or ranges
  /// without milk; the plan stays active.
  Future<void> _editVacation() async {
    if (_isProcessing) return;
    final choice = await Navigator.of(context).push<VacationChoice>(
      MaterialPageRoute(
        builder: (_) => VacationDaysScreen(
          milkName: _productName,
          initial: subscription.vacationDaysFrom(DateTime.now()),
          // Alternate days can start again after a pause (2026-12-21).
          alternate: [
            for (final s in subscription.shiftSchedules)
              if (s.frequency == MilkDeliveryFrequency.alternateDays) s,
          ],
          initialRestarts: subscription.restartDates,
        ),
      ),
    );
    if (choice == null || !mounted) return;
    final days = choice.days;

    // The other subscriptions (owner decision 2026-12-25): nobody is
    // at home, so ask whether they stop on these days too.
    DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    final before = {
      for (final d in subscription.vacationDates)
        if (!dateOnly(d).isBefore(tomorrow)) dateOnly(d),
    };
    final after = {for (final d in days) dateOnly(d)};
    final added = after.difference(before).toList()..sort();
    final removed = before.difference(after).toList()..sort();
    final others = [
      for (final o in sudhamrtamMilkSubscriptions.subscriptions)
        if (o.id != subscription.id &&
            o.status != MilkSubscriptionStatus.cancelled &&
            (added.any((d) => upcomingDeliveriesOn([o], d).isNotEmpty) ||
                removed.any(o.isVacationDay)))
          o,
    ];
    // Days this subscription brings nothing anyway (not started yet,
    // paused or ended) while another one still delivers (owner
    // 2026-12-27): "Only this one" there would leave the milk coming.
    final idle = [
      for (final d in added)
        if (!planRunsOn(subscription, d) &&
            others.any((o) => upcomingDeliveriesOn([o], d).isNotEmpty))
          d,
    ];
    var all = false;
    if (others.isNotEmpty) {
      final names = {for (final o in others) milkName(o.productId)}.join(', ');
      final startsOn = idle.isEmpty
          ? null
          : planStartsAfter(subscription, idle.first);
      final idleText = idle.isEmpty
          ? ''
          : startsOn != null
          ? tr(
              '{milk} starts on {date}, so a vacation on {days} changes '
              'nothing.',
              {
                'milk': _productName,
                'date': vacationDaysText([startsOn]),
                'days': vacationDaysText(idle),
              },
            )
          : tr(
              'There is no {milk} on {days}, so a vacation there changes '
              'nothing.',
              {'milk': _productName, 'days': vacationDaysText(idle)},
            );
      final answer = await askAllSubscriptions(
        context,
        title: idle.isNotEmpty
            ? tr('No {milk} on these days anyway', {'milk': _productName})
            : added.isNotEmpty
            ? tr('Nobody at home?')
            : tr('Milk back for all?'),
        message: idle.isNotEmpty
            ? '$idleText '
                  '${tr('{names} still comes on these days. Stop {names} too?', {'names': names})}'
            : added.isNotEmpty
            ? tr(
                'You also get {names} on some of these days. Stop all your '
                'milk on {days}?',
                {'names': names, 'days': vacationDaysText(added)},
              )
            : tr(
                '{names} also has no milk on {days}. '
                'Start all your milk again on these days?',
                {'names': names, 'days': vacationDaysText(removed)},
              ),
        allLabel: added.isNotEmpty ? tr('Stop all') : tr('Start all again'),
      );
      if (answer == null || !mounted) return;
      all = answer;
    }

    setState(() => _isProcessing = true);
    try {
      var success = await sudhamrtamMilkSubscriptions.setVacationDates(
        subscription.id,
        days,
        restartDates: choice.restartDates,
      );
      if (success && all) {
        final restartAdded = {for (final d in choice.restartDates) dateOnly(d)}
            .intersection(added.toSet());
        for (final o in others) {
          final mine = {for (final d in o.vacationDates) dateOnly(d), ...added}
            ..removeAll(removed);
          final today = DateTime(now.year, now.month, now.day);
          // Alternate days start again as this subscription's do.
          final restarts = [
            for (final r in o.restartDates)
              if (dateOnly(r).isBefore(today) || mine.contains(dateOnly(r)))
                dateOnly(r),
            ...restartAdded,
          ];
          success =
              await sudhamrtamMilkSubscriptions.setVacationDates(
                o.id,
                mine.toList()..sort(),
                restartDates: restarts,
              ) &&
              success;
        }
      }
      if (!mounted) return;
      _showMessage(
        !success
            ? tr('Unable to save vacation days. Please try again.')
            : days.isEmpty
            ? (all
                  ? tr(
                      'Vacation days removed for all your subscriptions. '
                      'Milk comes as usual.',
                    )
                  : tr('Vacation days removed. Milk comes as usual.'))
            : (all
                  ? tr(
                      'Enjoy your trip! No milk for all your subscriptions '
                      'on {days}.',
                      {'days': vacationDaysText(days)},
                    )
                  : tr('Enjoy your trip! No milk on {days}.', {
                      'days': vacationDaysText(days),
                    })),
      );
    } catch (error) {
      debugPrint('Milk vacation error: $error');
      _showMessage(
        error is MilkPlanSyncException
            ? tr(error.message)
            : tr('Unable to save vacation days. Please try again.'),
      );
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _changeStatus({required bool pause}) async {
    if (_isProcessing) return;
    if (pause) {
      final choice = await askPauseKind(context);
      if (choice == null || !mounted) return;
      if (choice == PauseKind.vacation) {
        await _editVacation();
        return;
      }
    }
    // The other subscriptions (owner decision 2026-12-25, as for
    // vacation days): pause or resume them all, or only this one.
    final from = pause
        ? MilkSubscriptionStatus.active
        : MilkSubscriptionStatus.paused;
    final others = [
      for (final o in sudhamrtamMilkSubscriptions.subscriptions)
        if (o.id != subscription.id && o.status == from && !o.isRejected) o,
    ];
    var all = false;
    if (others.isNotEmpty) {
      final names = {for (final o in others) milkName(o.productId)}.join(', ');
      final answer = await askAllSubscriptions(
        context,
        title: pause ? tr('Pause all your milk?') : tr('Resume all your milk?'),
        message: pause
            ? tr(
                'You also get {names}. Nobody at home? Pause all your milk '
                'until you tap Resume?',
                {'names': names},
              )
            : tr('{names} is also paused. Start all your milk again?', {
                'names': names,
              }),
        allLabel: pause ? tr('Pause all') : tr('Resume all'),
      );
      if (answer == null || !mounted) return;
      all = answer;
    }
    setState(() => _isProcessing = true);
    try {
      Future<bool> change(String id) => pause
          ? sudhamrtamMilkSubscriptions.pauseSubscription(id)
          : sudhamrtamMilkSubscriptions.resumeSubscription(id);
      var success = await change(subscription.id);
      if (success && all) {
        for (final o in others) {
          success = await change(o.id) && success;
        }
      }
      if (!mounted) return;
      final forAll = all
          ? tr('All your milk subscriptions')
          : tr('Milk subscription');
      _showMessage(
        success
            ? (pause
                  ? tr('{what} paused.', {'what': forAll})
                  : tr('{what} resumed.', {'what': forAll}))
            : tr('Unable to change subscription status. Please try again.'),
      );
    } catch (error) {
      debugPrint('Milk subscription status error: $error');
      _showMessage(
        error is MilkPlanSyncException
            ? tr(error.message)
            : tr('Unable to save subscription status. Please try again.'),
      );
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  // ==========================================================
  // PRODUCT NAME
  // ==========================================================

  String get _productName => milkName(subscription.productId);

  // ==========================================================
  // DELIVERY FREQUENCY NAME
  // ==========================================================

  String get _frequencyName {
    switch (subscription.frequency) {
      case MilkDeliveryFrequency.daily:
        return tr('Daily Delivery');

      case MilkDeliveryFrequency.alternateDays:
        return tr('Alternate Days');

      case MilkDeliveryFrequency.selectedDays:
        return tr('Selected Days');

      case MilkDeliveryFrequency.randomDays:
        return tr('Random Days');
    }
  }

  // ==========================================================
  // DELIVERY DETAILS
  // ==========================================================

  String get _deliveryDetails {
    if (subscription.frequency == MilkDeliveryFrequency.selectedDays) {
      const weekdayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

      final days = subscription.selectedWeekdays
          .where((day) => day >= 1 && day <= 7)
          .map((day) => weekdayNames[day - 1])
          .join(', ');

      return days.isEmpty ? tr('No weekdays selected') : days;
    }

    if (subscription.frequency == MilkDeliveryFrequency.randomDays) {
      final dates = subscription.selectedRandomDates.toList()..sort();

      if (dates.isEmpty) {
        return tr('No dates selected');
      }

      return dates
          .map((date) {
            return '${date.day}/${date.month}/${date.year}';
          })
          .join(', ');
    }

    if (subscription.frequency == MilkDeliveryFrequency.alternateDays) {
      return tr('Every other day');
    }

    return tr('Every day');
  }

  // ==========================================================
  // STEP 120.3.2 — EDIT SUBSCRIPTION
  // ==========================================================

  void _editSubscription(BuildContext context) {
    // Cancelled subscriptions cannot be edited.
    if (subscription.status == MilkSubscriptionStatus.cancelled) {
      return;
    }

    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => MilkSubscriptionSetupScreen(
          productId: subscription.productId,
          existingSubscription: subscription,
        ),
      ),
    );
  }

  /// The last delivery day of a plan that ends (a trial week or a set
  /// end), from today on; null when it goes on.
  DateTime? get _endsOn {
    final today = DateUtils.dateOnly(DateTime.now());
    DateTime? last;
    for (final s in subscription.shiftSchedules) {
      if (s.frequency == MilkDeliveryFrequency.randomDays) return null;
      final end = s.endDate;
      if (end == null) return null;
      if (last == null || end.isAfter(last)) last = end;
    }
    return last == null || last.isBefore(today) ? null : last;
  }

  /// Removes the end, so deliveries go on (owner request 2026-11-25:
  /// after Try for 7 days). A product that ends keeps its own end.
  Future<void> _keepGoing() async {
    if (_isProcessing) return;
    setState(() => _isProcessing = true);
    try {
      final ok = await sudhamrtamMilkSubscriptions.updateSubscription(
        subscription.copyWith(
          shiftSchedules: [
            for (final s in subscription.shiftSchedules)
              s.copyWith(clearEndDate: true),
          ],
        ),
      );
      _showMessage(
        ok
            ? tr('Done: {name} keeps coming.', {'name': _productName})
            : tr('Unable to change this subscription. Please try again.'),
      );
    } catch (error) {
      _showMessage(
        error is MilkPlanSyncException
            ? tr(error.message)
            : tr('Unable to change this subscription. Please try again.'),
      );
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  /// Not when the product itself ends on that day.
  bool get _canKeepGoing {
    final offer = sudhamrtamSubscriptionProducts.offerFor(
      subscription.productId,
    );
    final productEnds = offer?.endsOn;
    final end = _endsOn;
    return end != null && (productEnds == null || end.isBefore(productEnds));
  }

  // ==========================================================
  // STEP 119 — CANCEL SUBSCRIPTION
  // ==========================================================

  Future<void> _confirmCancellation(BuildContext context) async {
    final shouldCancel = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text(
            tr('Cancel {name} Subscription?', {'name': _productName}),
          ),
          content: Text(
            tr(
              'Are you sure you want to cancel your '
              '{name} subscription?\n\n'
              'This action cannot be undone. You can create a new subscription later.',
              {'name': _productName},
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(dialogContext).pop(false);
              },
              child: Text(tr('Keep Subscription')),
            ),
            TextButton(
              onPressed: () {
                Navigator.of(dialogContext).pop(true);
              },
              style: TextButton.styleFrom(foregroundColor: Colors.red),
              child: Text(tr('Yes, Cancel')),
            ),
          ],
        );
      },
    );

    if (shouldCancel != true) {
      return;
    }

    if (!context.mounted) {
      return;
    }

    // Check the latest status in the manager.
    final matchingSubscriptions = sudhamrtamMilkSubscriptions.subscriptions
        .where((item) => item.id == subscription.id);

    if (matchingSubscriptions.isEmpty) {
      return;
    }

    if (matchingSubscriptions.first.status ==
        MilkSubscriptionStatus.cancelled) {
      return;
    }

    if (_isProcessing) return;
    setState(() => _isProcessing = true);
    try {
      final success = await sudhamrtamMilkSubscriptions.cancelSubscription(
        subscription.id,
      );
      if (!mounted) return;
      _showMessage(
        success
            ? tr('{name} subscription cancelled.', {'name': _productName})
            : tr('Unable to cancel this subscription. Please try again.'),
      );
    } catch (error) {
      debugPrint('Milk subscription cancellation error: $error');
      _showMessage(
        error is MilkPlanSyncException
            ? tr(error.message)
            : tr('Unable to save cancellation. Please try again.'),
      );
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  // ==========================================================
  // BUILD SUBSCRIPTION CARD
  // ==========================================================

  @override
  Widget build(BuildContext context) {
    const brandGreen = Color(0xFF82B440);

    final isActive = subscription.status == MilkSubscriptionStatus.active;

    final isCancelled = subscription.status == MilkSubscriptionStatus.cancelled;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // =================================================
        // DELIVERY SCHEDULES, EARLY MORNING TO EVENING
        // =================================================
        if (subscription.isWaitingForApproval) ...[
          Container(
            key: const Key('approvalNote'),
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFF3E5F5),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              tr(
                'Waiting for approval · Sudhamrtam will check your subscription. Milk starts once it is approved.',
              ),
              style: TextStyle(
                color: Color(0xFF6A1B9A),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
        if (subscription.approvalNoteOn(DateTime.now()) case final note?) ...[
          Container(
            key: Key('approvalMessage_${subscription.id}'),
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFEAF3DE),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.chat_bubble_outline,
                  size: 18,
                  color: Color(0xFF3F6A14),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tr('Note from Sudhamrtam: {note}', {'note': note}),
                    style: const TextStyle(
                      color: Color(0xFF3F6A14),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
        // More milk asked for (owner decision 2026-12-02).
        if (!isCancelled && subscription.increaseMl != null) ...[
          Container(
            key: Key('increaseWaiting_${subscription.id}'),
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF3E0),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              tr(
                'More milk asked: {more} a '
                'day · waiting for approval. Until Sudhamrtam approves it, you '
                'get {now} a day.',
                {
                  'more': milkLitresText(subscription.increaseMl!),
                  'now': milkLitresText(subscription.combinedQuantityMl),
                },
              ),
              style: const TextStyle(
                color: Color(0xFF8A4B00),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(height: 8),
        ] else if (!isCancelled &&
            subscription.increaseRejectReason != null) ...[
          Container(
            key: Key('increaseRejected_${subscription.id}'),
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFFDECEA),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              tr('More milk not approved: {reason} You get {now} a day.', {
                'reason': endSentence(tr(subscription.increaseRejectReason!)),
                'now': milkLitresText(subscription.combinedQuantityMl),
              }),
              style: const TextStyle(
                color: Color(0xFFB3261E),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
        if (subscription.isOnVacation(DateTime.now())) ...[
          Container(
            key: const Key('vacationNote'),
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFE3F2FD),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              tr('On vacation · milk restarts on {date}', {
                'date': planDateText(subscription.resumeOn!),
              }),
              style: const TextStyle(
                color: Color(0xFF1565C0),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
        if (!isCancelled &&
            subscription.vacationDaysFrom(DateTime.now()).isNotEmpty) ...[
          Container(
            key: const Key('vacationDaysNote'),
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
            decoration: BoxDecoration(
              color: const Color(0xFFE3F2FD),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                const Icon(Icons.luggage, color: Color(0xFF1565C0), size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tr('Vacation · no milk on {days}', {
                      'days': vacationDaysText(
                        subscription.vacationDaysFrom(DateTime.now()),
                      ),
                    }),
                    style: const TextStyle(
                      color: Color(0xFF1565C0),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                TextButton(
                  key: const Key('vacationDaysChange'),
                  onPressed: _isProcessing ? null : _editVacation,
                  child: Text(tr('Change')),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
        if (!isCancelled && _endsOn != null) ...[
          Container(
            key: Key('endsNote_${subscription.id}'),
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF8E1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.event_busy_outlined,
                  color: Color(0xFFB26A00),
                  size: 18,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tr('Last delivery {date}', {
                      'date': planDateText(_endsOn!),
                    }),
                    style: const TextStyle(
                      color: Color(0xFF8A5A00),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (_canKeepGoing)
                  TextButton(
                    key: Key('keepGoing_${subscription.id}'),
                    onPressed: _isProcessing ? null : _keepGoing,
                    child: Text(tr('Keep it going')),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
        if (subscription.shiftSchedules.isNotEmpty) ...[
          for (final shift in MilkDeliveryShift.values)
            for (final schedule in subscription.shiftSchedules.where(
              (item) => item.shift == shift,
            )) ...[
              _ShiftScheduleSummary(
                schedule: schedule,
                productId: subscription.productId,
                paused: !isActive,
              ),
              const SizedBox(height: 8),
            ],
        ] else ...[
          // Plans created before the shift upgrade.
          Text(
            tr('Earlier subscription — original delivery schedule'),
            style: TextStyle(color: Colors.black54, fontSize: 12),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              const Icon(
                Icons.local_drink_outlined,
                color: brandGreen,
                size: 20,
              ),
              const SizedBox(width: 8),
              Text(
                tr('{n} unit(s) per delivery', {'n': subscription.quantity}),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Icon(
                Icons.calendar_today_outlined,
                color: brandGreen,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(child: Text(_frequencyName)),
            ],
          ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.only(left: 28),
            child: Text(
              _deliveryDetails,
              style: const TextStyle(color: Colors.black54, fontSize: 13),
            ),
          ),
        ],

        if (_isProcessing) ...[
          const SizedBox(height: 12),
          const LinearProgressIndicator(),
        ],

        // =================================================
        // ACTIVE / PAUSED SUBSCRIPTION ACTIONS
        // =================================================
        if (!isCancelled && widget.compact)
          Wrap(
            alignment: WrapAlignment.end,
            children: [
              TextButton.icon(
                onPressed: _isProcessing
                    ? null
                    : () => _editSubscription(context),
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: Text(tr('Edit')),
                style: TextButton.styleFrom(foregroundColor: brandGreen),
              ),
              TextButton.icon(
                onPressed: _isProcessing
                    ? null
                    : () => _changeStatus(pause: isActive),
                icon: Icon(
                  isActive
                      ? Icons.pause_circle_outline
                      : Icons.play_circle_outline,
                  size: 18,
                ),
                label: Text(isActive ? tr('Pause') : tr('Resume')),
                style: TextButton.styleFrom(foregroundColor: brandGreen),
              ),
              TextButton.icon(
                onPressed: _isProcessing
                    ? null
                    : () => _confirmCancellation(context),
                icon: const Icon(Icons.cancel_outlined, size: 18),
                label: Text(tr('Cancel')),
                style: TextButton.styleFrom(foregroundColor: Colors.red),
              ),
            ],
          ),

        // Edit, pause and cancel side by side (owner, 2026-11-24: less
        // scrolling).
        if (!isCancelled && !widget.compact) ...[
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  key: const Key('planEdit'),
                  onPressed: _isProcessing
                      ? null
                      : () => _editSubscription(context),
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: FittedBox(child: Text(tr('Edit subscription'))),
                  style: FilledButton.styleFrom(
                    backgroundColor: brandGreen,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('planPause'),
                  onPressed: _isProcessing
                      ? null
                      : () => _changeStatus(pause: isActive),
                  icon: Icon(
                    isActive
                        ? Icons.pause_circle_outline
                        : Icons.play_circle_outline,
                    size: 18,
                  ),
                  label: FittedBox(
                    child: Text(isActive ? tr('Pause') : tr('Resume')),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: brandGreen,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('planCancel'),
                  onPressed: _isProcessing
                      ? null
                      : () => _confirmCancellation(context),
                  icon: const Icon(Icons.cancel_outlined, size: 18),
                  label: FittedBox(child: Text(tr('Cancel'))),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.red,
                    side: const BorderSide(color: Colors.red),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                ),
              ),
            ],
          ),
        ],

        // =================================================
        // CANCELLED SUBSCRIPTION
        // =================================================
        if (isCancelled) ...[
          const SizedBox(height: 16),

          Row(
            children: [
              Icon(Icons.info_outline, color: Colors.black54, size: 18),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  tr('This subscription has been cancelled.'),
                  style: TextStyle(color: Colors.black54, fontSize: 13),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

// ============================================================
// SHIFT SCHEDULE DISPLAY
// ============================================================

class _ShiftScheduleSummary extends StatelessWidget {
  final MilkShiftSchedule schedule;
  final String productId;
  final bool paused;

  const _ShiftScheduleSummary({
    required this.schedule,
    required this.productId,
    this.paused = false,
  });

  String _formatLitres(int quantity) => quantityTextFor(productId, quantity);

  String get _frequencyLabel {
    switch (schedule.frequency) {
      case MilkDeliveryFrequency.daily:
        return tr('Daily Delivery');
      case MilkDeliveryFrequency.alternateDays:
        return tr('Alternate Days');
      case MilkDeliveryFrequency.selectedDays:
        return tr('Selected Days');
      case MilkDeliveryFrequency.randomDays:
        return tr('Random Days');
    }
  }

  String get _scheduleDetails {
    switch (schedule.frequency) {
      case MilkDeliveryFrequency.daily:
        return tr('Every day');
      case MilkDeliveryFrequency.alternateDays:
        return tr('Every other day');
      case MilkDeliveryFrequency.selectedDays:
        const names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
        final weekdays = schedule.selectedWeekdays.toList()..sort();
        final labels = weekdays
            .where((day) => day >= 1 && day <= 7)
            .map((day) => names[day - 1]);
        return labels.isEmpty ? tr('No weekdays selected') : labels.join(', ');
      case MilkDeliveryFrequency.randomDays:
        final dates = schedule.selectedRandomDates.toList()..sort();
        if (dates.isEmpty) return tr('No dates selected');
        return dates
            .map((date) => '${date.day}/${date.month}/${date.year}')
            .join(', ');
    }
  }

  @override
  Widget build(BuildContext context) {
    const brandGreen = Color(0xFF82B440);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFF5F8F0),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(shiftIcon(schedule.shift), color: brandGreen, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  tr('{shift} Delivery', {'shift': shiftText(schedule.shift)}),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              Text(
                paused
                    ? tr('{qty} (paused)', {
                        'qty': _formatLitres(schedule.quantityMl),
                      })
                    : _formatLitres(schedule.quantityMl),
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: paused ? Colors.black45 : null,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          // "Daily Delivery", or "Selected Days · Mon, Wed, Fri".
          Text(
            schedule.frequency == MilkDeliveryFrequency.daily ||
                    schedule.frequency == MilkDeliveryFrequency.alternateDays
                ? _frequencyLabel
                : '$_frequencyLabel · $_scheduleDetails',
            style: const TextStyle(color: Colors.black54, fontSize: 13),
          ),
        ],
      ),
    );
  }
}

// ============================================================
// REUSABLE MILK PRODUCT CARD
// ============================================================

class _MilkProductCard extends StatelessWidget {
  final String name;
  final String description;
  final IconData icon;
  final VoidCallback onTap;

  const _MilkProductCard({
    required this.name,
    required this.description,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    const brandGreen = Color(0xFF82B440);

    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xFFE1EBCF)),
      ),
      child: InkWell(
        key: Key('startPlan-$name'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: const Color(0xFFF5F8F0),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: brandGreen, size: 24),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      name,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      description,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.black54,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            tr('Start subscription'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: Color(0xFF3F6B17),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        SizedBox(width: 2),
                        Icon(
                          Icons.arrow_forward,
                          size: 14,
                          color: Color(0xFF3F6B17),
                        ),
                      ],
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
}

/// Offers to combine plans for the same milk into one plan.
class DuplicatePlansBanner extends StatefulWidget {
  const DuplicatePlansBanner({super.key, required this.group});

  final DuplicateMilkPlans group;

  @override
  State<DuplicatePlansBanner> createState() => _DuplicatePlansBannerState();
}

class _DuplicatePlansBannerState extends State<DuplicatePlansBanner> {
  bool _working = false;

  Future<void> _combine() async {
    setState(() => _working = true);
    String? failure;
    var ok = false;
    try {
      ok = await sudhamrtamMilkSubscriptions.combinePlans(
        widget.group.productId,
      );
    } on MilkPlanSyncException catch (error) {
      failure = error.message;
    }
    if (!mounted) return;
    setState(() => _working = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? tr('Merged your {name} deliveries.', {
                  'name': milkName(widget.group.productId),
                })
              : failure != null
              ? tr(failure)
              : tr(
                  'The subscriptions could not be combined. Please try again.',
                ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final group = widget.group;
    final name = milkName(group.productId);
    final summaries = [
      for (final plan in group.plans)
        plan.shiftSchedules
            .map(
              (s) =>
                  '${shiftText(s.shift)} '
                  '${quantityTextFor(group.productId, s.quantityMl)}',
            )
            .join(' + '),
    ];

    final shared = {
      for (final outcome in group.changes.shifts)
        shiftText(outcome.shift).toLowerCase(),
    }.join(' and ');

    final detail = group.canCombine
        ? [
            tr(
              'Merge the {shifts} deliveries? Each shift keeps one subscription.',
              {'shifts': shared},
            ),
            ...mergeLines(group.changes),
          ].join('\n')
        : [
            ...mergeLines(group.changes),
            tr(
              'Please edit or cancel one of them, so each shift has one '
              '{name} subscription.',
              {'name': name},
            ),
          ].join('\n');

    return Container(
      key: Key('duplicatePlans_${group.productId}'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF8E1),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFFFD54F)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            group.plans.length == 2
                ? tr('Two {name} subscriptions deliver in the same shift', {
                    'name': name,
                  })
                : tr('{n} {name} subscriptions deliver in the same shift', {
                    'n': group.plans.length,
                    'name': name,
                  }),
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          const SizedBox(height: 4),
          Text(summaries.join('   |   ')),
          const SizedBox(height: 8),
          Text(detail),
          if (group.canCombine) ...[
            const SizedBox(height: 12),
            FilledButton(
              key: const Key('combinePlans'),
              onPressed: _working ? null : _combine,
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF82B440),
              ),
              child: Text(_working ? tr('Merging…') : tr('Merge deliveries')),
            ),
          ],
        ],
      ),
    );
  }
}

/// One card per milk: every shift (from one or more plans), each
/// plan's actions, and the total.
class MilkProductCard extends StatelessWidget {
  const MilkProductCard({
    super.key,
    required this.productId,
    required this.plans,
  });

  final String productId;

  /// Not cancelled, for this milk.
  final List<MilkSubscription> plans;

  @override
  Widget build(BuildContext context) {
    const brandGreen = Color(0xFF82B440);

    // Morning plan first.
    final ordered = [...plans]
      ..sort(
        (a, b) => a.shiftSchedules.first.shift.index.compareTo(
          b.shiftSchedules.first.shift.index,
        ),
      );

    final active = plans
        .where((p) => p.status == MilkSubscriptionStatus.active)
        .toList();
    final today = DateTime.now();
    final status = plans.every((p) => p.isWaitingForApproval)
        ? tr('Waiting for approval')
        : active.length == plans.length
        ? tr('Active')
        : active.isEmpty && plans.every((p) => p.isOnVacation(today))
        ? tr('On vacation')
        : active.isEmpty
        ? tr('Paused')
        : tr('Partly paused');

    return Card(
      key: Key('milkCard_$productId'),
      elevation: 1,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  sudhamrtamSubscriptionProducts.isPack(productId)
                      ? Icons.shopping_basket_outlined
                      : Icons.water_drop,
                  color: brandGreen,
                  size: 30,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    milkName(productId),
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: status == 'Active'
                        ? const Color(0xFFE5F0D7)
                        : const Color(0xFFEEEEEE),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    status,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: status == 'Active'
                          ? const Color(0xFF4D7726)
                          : Colors.black54,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            for (final plan in ordered)
              _SavedSubscriptionCard(
                key: ValueKey(plan.id),
                subscription: plan,
                compact: plans.length > 1,
              ),
            const Divider(height: 24),
            Row(
              children: [
                const Icon(
                  Icons.local_drink_outlined,
                  color: brandGreen,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    milkTotalText(plans),
                    key: Key('milkTotal_$productId'),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The milk delivered per day across a milk's plans, counting only
/// deliveries that are not paused, e.g. "Total: 1.5 L every day".
String milkTotalText(List<MilkSubscription> plans) {
  final active = [
    for (final plan in plans)
      if (plan.status == MilkSubscriptionStatus.active) ...plan.shiftSchedules,
  ];
  final paused = [
    for (final plan in plans)
      if (plan.status != MilkSubscriptionStatus.active)
        for (final schedule in plan.shiftSchedules)
          shiftText(schedule.shift).toLowerCase(),
  ];
  final note = paused.isEmpty
      ? ''
      : ' ${tr('({shifts} paused)', {'shifts': paused.join(tr(' and '))})}';

  if (active.isEmpty) return tr('All deliveries are paused');

  final total = active.fold<int>(0, (sum, s) => sum + s.quantityMl);
  final productId = plans.first.productId;
  String litresText(int q) => quantityTextFor(productId, q);
  if (active.length == 1) {
    return tr('Total: {qty} {days}', {
          'qty': litresText(total),
          'days': deliveryDaysText(active.single),
        }) +
        note;
  }

  // A different amount on some days (2026-12-31): chosen weekdays
  // only, so the litres of each weekday: "0.5 L Mon–Fri, 1.5 L Sat, Sun".
  final byWeekday = active.every(
    (s) => s.frequency == MilkDeliveryFrequency.selectedDays,
  );
  final linked = [
    for (final (i, a) in active.indexed)
      for (final b in active.skip(i + 1))
        if (a.shift == b.shift && neverSameDay(a, b)) true,
  ].isNotEmpty;
  if (byWeekday && linked) {
    final perDay = {
      for (var d = 1; d <= 7; d++)
        d: active
            .where((s) => s.selectedWeekdays.contains(d))
            .fold<int>(0, (sum, s) => sum + s.quantityMl),
    };
    final groups = <int, List<int>>{};
    for (final MapEntry(key: day, value: ml) in perDay.entries) {
      if (ml > 0) groups.putIfAbsent(ml, () => []).add(day);
    }
    final parts = [
      for (final MapEntry(key: ml, value: days) in groups.entries)
        '${litresText(ml)} ${weekdaysText(days)}',
    ];
    return tr('Total: {list}', {'list': parts.join(', ')}) + note;
  }

  final sameDays = active.every((s) => sameDeliveryDays(active.first, s));
  return sameDays
      ? tr('Total: {qty} {days}', {
              'qty': litresText(total),
              'days': deliveryDaysText(active.first),
            }) +
            note
      : tr('Up to {qty} on days with both deliveries', {
              'qty': litresText(total),
            }) +
            note;
}

enum PauseKind { untilResumed, vacation }

/// Asks how to pause: until the customer resumes, or vacation days
/// (the plan stays active; no milk on the chosen days).
Future<PauseKind?> askPauseKind(BuildContext context) {
  return showModalBottomSheet<PauseKind>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            key: const Key('pauseVacation'),
            leading: const Icon(Icons.luggage_outlined),
            title: Text(tr('Going on vacation')),
            subtitle: Text(
              tr(
                'Pick the days you are away: one day, several days or a date range. Milk comes as usual on the other days.',
              ),
            ),
            onTap: () => Navigator.pop(context, PauseKind.vacation),
          ),
          ListTile(
            key: const Key('pauseUntilResumed'),
            leading: const Icon(Icons.pause_circle_outline),
            title: Text(tr('Pause until I resume')),
            subtitle: Text(tr('Milk stops until you tap Resume.')),
            onTap: () => Navigator.pop(context, PauseKind.untilResumed),
          ),
        ],
      ),
    ),
  );
}

/// "8 Nov 2026".
String planDateText(DateTime date) {
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${date.day} ${months[date.month - 1]} ${date.year}';
}

/// "Started 8 Nov 2026 · Cancelled 10 Nov 2026" for a cancelled plan.
String planDatesText(MilkSubscription plan) {
  final start = plan.shiftSchedules.isEmpty
      ? plan.startDate
      : plan.shiftSchedules
            .map((s) => s.startDate)
            .reduce((a, b) => a.isBefore(b) ? a : b);
  final cancelled = plan.cancelledAt;
  return [
    tr('Started {date}', {'date': planDateText(start)}),
    if (cancelled != null)
      '${plan.isRejected ? tr('Not approved') : tr('Cancelled')} '
          '${planDateText(cancelled)}',
  ].join(' · ');
}

/// Cancelled plans, listed briefly at the bottom.
class _CancelledPlans extends StatelessWidget {
  const _CancelledPlans({required this.plans});

  final List<MilkSubscription> plans;

  @override
  Widget build(BuildContext context) {
    if (plans.isEmpty) return const SizedBox.shrink();

    return ExpansionTile(
      key: const Key('cancelledPlans'),
      tilePadding: EdgeInsets.zero,
      title: Text(
        tr('Cancelled subscriptions ({n})', {'n': plans.length}),
        style: const TextStyle(color: Colors.black54),
      ),
      children: [
        for (final plan in plans)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.history, color: Colors.black38),
            title: Text(milkName(plan.productId)),
            subtitle: Text(
              [
                plan.shiftSchedules
                    .map(
                      (s) =>
                          '${shiftText(s.shift)} '
                          '${quantityTextFor(plan.productId, s.quantityMl)} '
                          '${deliveryDaysText(s)}',
                    )
                    .join(', '),
                planDatesText(plan),
                if (plan.isRejected && plan.rejectReason != null)
                  tr('Reason: {reason}', {'reason': tr(plan.rejectReason!)}),
              ].join('\n'),
            ),
          ),
      ],
    );
  }
}

/// Opens the setup for a new subscription to [productId]. With a
/// server, subscriptions belong to the account, so the customer signs
/// in first.
/// Opens the form for a new subscription to [productId], after
/// sign-in when needed. [guide]: show how it works (the Home card);
/// otherwise it shows by itself the first time on this phone for a
/// customer without a subscription (owner decisions 2026-12-11).
Future<void> openMilkPlanSetup(
  BuildContext context,
  String productId, {
  bool guide = false,
}) async {
  final auth = sudhamrtamAuth;
  if (sudhamrtamMilkSync.isAvailable &&
      auth != null &&
      auth.currentUser == null) {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => PhoneLoginScreen(auth: auth)),
    );
    if (!context.mounted || auth.currentUser == null) return;
  }
  if (!context.mounted) return;
  var showGuide = guide;
  if (!showGuide && !hasSubscription(sudhamrtamMilkSubscriptions)) {
    try {
      showGuide = !await subscriptionGuideSeen();
    } catch (_) {
      // No setting to read: no guide.
    }
    if (!context.mounted) return;
  }
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (context) => MilkSubscriptionSetupScreen(
        productId: productId,
        showGuide: showGuide,
      ),
    ),
  );
}

/// [text] as one sentence: a full stop added unless it already ends
/// with one (or ! or ?), so a reason does not run into the next
/// sentence (owner 2026-12-03).
String endSentence(String text) {
  final t = text.trim();
  return t.isEmpty || '.!?'.contains(t[t.length - 1]) ? t : '$t.';
}
