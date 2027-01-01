import 'package:flutter/material.dart';

import '../../app/sudhamrtam_app.dart';
import '../../models/milk_subscription_manager.dart';
import '../../services/intro_offer_client.dart';
import '../../services/milk_plan_api_client.dart';
import '../account/address_location_gate.dart';
import '../milk_bills/milk_bills_screen.dart' show billRupees;
import '../milk_plan/intro_offer_screen.dart';
import '../../core/lang.dart';

const _green = Color(0xFF82B440);
const _deepGreen = Color(0xFF4F7A1F);

/// Home: the introductory milk offer (owner request 2026-12-19). The
/// offer to start, "add your address" for a new customer without one,
/// or how the customer's own offer is going. [otherwise] shows when
/// there is none of it.
class IntroOfferCard extends StatefulWidget {
  const IntroOfferCard({
    super.key,
    required this.store,
    this.plans,
    required this.otherwise,
    this.addAddress = checkMilkAddressLocation,
    this.openOffer = openIntroOffer,
  });

  /// Null without a server.
  final IntroOfferStore? store;

  /// Default: the app's subscriptions.
  final MilkSubscriptionManager? plans;
  final Widget otherwise;
  final Future<bool> Function(BuildContext context) addAddress;
  final Future<bool> Function(BuildContext, IntroOfferStore, IntroOffer)
  openOffer;

  @override
  State<IntroOfferCard> createState() => _IntroOfferCardState();
}

class _IntroOfferCardState extends State<IntroOfferCard> {
  bool _busy = false;

  Future<void> _addAddress(IntroOfferStore store) async {
    await widget.addAddress(context);
    await store.load();
  }

  Future<void> _keepGoing(IntroOfferStore store, MyIntroOffer mine) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Keep the milk coming?')),
        content: Text(
          mine.freeDaysLeft > 0
              ? tr(
                  '{milk} comes every day, your free days included. After that you pay the normal price on your monthly bill. Pause or stop any time in Subscriptions.',
                  {'milk': mine.productName},
                )
              : tr(
                  '{milk} comes every day. After that you pay the normal price on your monthly bill. Pause or stop any time in Subscriptions.',
                  {'milk': mine.productName},
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('Not now')),
          ),
          FilledButton(
            key: const Key('intro-keep-confirm'),
            style: FilledButton.styleFrom(backgroundColor: _green),
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Yes, keep it going')),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;

    final plans = widget.plans ?? sudhamrtamMilkSubscriptions;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    var message = tr('Unable to change this subscription. Please try again.');
    try {
      final plan = plans.subscriptions
          .where((p) => p.id == mine.planId)
          .firstOrNull;
      final ok =
          plan != null &&
          await plans.updateSubscription(
            plan.copyWith(
              shiftSchedules: [
                for (final s in plan.shiftSchedules)
                  s.copyWith(clearEndDate: true),
              ],
            ),
          );
      if (ok) {
        message = tr('Done: {milk} keeps coming.', {'milk': mine.productName});
      }
      await store.load();
    } on MilkPlanSyncException catch (e) {
      message = tr(e.message);
    } catch (_) {
      // The message above.
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    if (store == null) return widget.otherwise;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        if (store.mine case final mine?) return _mine(store, mine);
        if (store.offer case final offer?) return _offer(store, offer);
        if (store.needsAddress) return _needsAddress(store);
        // Not "no offer" before the server answered.
        return store.ready ? widget.otherwise : const SizedBox.shrink();
      },
    );
  }

  Widget _card({
    required Key key,
    required IconData icon,
    required String title,
    required List<Widget> children,
    bool strong = false,
  }) => Container(
    key: key,
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      gradient: LinearGradient(
        colors: strong
            ? const [Color(0xFFFFF6DC), Color(0xFFE9F5D8)]
            : const [Color(0xFFF7FAF2), Color(0xFFEAF4DC)],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: const Color(0xFFD7E6C3)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, color: _deepGreen),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  fontSize: strong ? 20 : 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ...children,
      ],
    ),
  );

  Widget _button(String key, String label, VoidCallback onPressed) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: SizedBox(
      width: double.infinity,
      child: FilledButton(
        key: Key(key),
        style: FilledButton.styleFrom(backgroundColor: _green),
        onPressed: _busy ? null : onPressed,
        child: Text(label),
      ),
    ),
  );

  Widget _offer(IntroOfferStore store, IntroOffer offer) {
    final day = MaterialLocalizations.of(context);
    // "from": the smallest quantity of the cheapest milk.
    final least = [
      for (final m in offer.milks)
        for (final q in m.quantities) q,
    ].reduce((a, b) => a.payPaise <= b.payPaise ? a : b);
    return _card(
      key: const Key('intro-offer-card'),
      icon: Icons.card_giftcard_outlined,
      title: offer.title,
      strong: true,
      children: [
        Text(
          tr(
            'New here? Get {milks} at your door for {days}; {free} are free.',
            {
              'milks': offer.milks.map((m) => m.name).join(' ${tr('or')} '),
              'days': introDays(offer.days),
              'free': introDays(offer.freeDays),
            },
          ),
        ),
        const SizedBox(height: 4),
        Text(
          tr('From {amount}, on your monthly bill. Nothing to pay now.', {
            'amount': billRupees(least.payPaise),
          }),
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        _button(
          'intro-offer-open',
          tr('Get the offer'),
          () => widget.openOffer(context, store, offer),
        ),
        const SizedBox(height: 6),
        Text(
          offer.openEnded
              ? tr('For your first subscription, once per home')
              : tr(
                  'Until {date} · for your first subscription, once per home',
                  {'date': day.formatMediumDate(offer.endsOn)},
                ),
          key: const Key('intro-offer-terms'),
          style: const TextStyle(fontSize: 12, color: Colors.black54),
        ),
      ],
    );
  }

  Widget _needsAddress(IntroOfferStore store) => _card(
    key: const Key('intro-needs-address'),
    icon: Icons.card_giftcard_outlined,
    title: tr('Is there an offer at your home?'),
    children: [
      Text(
        tr(
          'Some communities have an introductory milk offer now. Add your address and we will check.',
        ),
      ),
      _button('intro-add-address', tr('Add address'), () => _addAddress(store)),
    ],
  );

  Widget _mine(IntroOfferStore store, MyIntroOffer mine) {
    final day = MaterialLocalizations.of(context);
    final ends = mine.endsOn;
    if (mine.isWaiting) {
      return _card(
        key: const Key('intro-waiting'),
        icon: Icons.hourglass_top_outlined,
        title: tr('Your {days} of milk are booked', {
          'days': introDays(mine.days),
        }),
        children: [
          Text(
            tr('{milk} from {date}. We will confirm it soon and tell you.', {
              'milk': mine.productName,
              'date': day.formatMediumDate(mine.startsOn),
            }),
          ),
        ],
      );
    }
    if (mine.isOver) {
      return _card(
        key: const Key('intro-over'),
        icon: Icons.favorite_outline,
        title: tr('Did you like the milk?'),
        children: [
          Text(
            '${tr('Your offer ended on {date}.', {'date': day.formatMediumDate(ends!)})} '
            '${mine.freeDaysLeft <= 0
                ? tr('Keep it going and it comes every day again.')
                : mine.freeDaysLeft == 1
                ? tr('You still have 1 day free: keep it going to get it.')
                : tr('You still have {days} free: keep it going to get them.', {'days': introDays(mine.freeDaysLeft)})}',
          ),
          _button(
            'intro-keep',
            tr('Keep it going'),
            () => _keepGoing(store, mine),
          ),
        ],
      );
    }
    final done = mine.deliveredDays.clamp(0, mine.days);
    return _card(
      key: const Key('intro-running'),
      icon: Icons.card_giftcard_outlined,
      title: tr('Your introductory offer'),
      children: [
        Text(
          done == 0
              ? tr('{milk} starts on {date}.', {
                  'milk': mine.productName,
                  'date': day.formatMediumDate(mine.startsOn),
                })
              : tr('{done} of {days} delivered · {used} of {free} free', {
                  'done': done,
                  'days': introDays(mine.days),
                  'used': mine.freeDaysUsed,
                  'free': mine.freeDays,
                }),
        ),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(
            value: done / mine.days,
            minHeight: 8,
            color: _green,
            backgroundColor: Colors.white,
          ),
        ),
        const SizedBox(height: 8),
        if (ends == null)
          Text(tr('Your milk keeps coming every day.'))
        else ...[
          Text(tr('Last day: {date}.', {'date': day.formatMediumDate(ends)})),
          _button(
            'intro-keep',
            tr('Keep it going'),
            () => _keepGoing(store, mine),
          ),
        ],
      ],
    );
  }
}
