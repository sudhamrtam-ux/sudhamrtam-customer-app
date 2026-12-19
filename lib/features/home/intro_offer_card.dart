import 'package:flutter/material.dart';

import '../../app/sudhamrtam_app.dart';
import '../../models/milk_subscription_manager.dart';
import '../../services/intro_offer_client.dart';
import '../../services/milk_plan_api_client.dart';
import '../account/address_location_gate.dart';
import '../milk_bills/milk_bills_screen.dart' show billRupees;
import '../milk_plan/intro_offer_screen.dart';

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
        title: const Text('Keep the milk coming?'),
        content: Text(
          '${mine.productName} comes every day'
          '${mine.freeDaysLeft > 0 ? ', your free days included' : ''}. '
          'After that you pay the normal price on your monthly bill. '
          'Pause or stop any time in Subscriptions.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Not now'),
          ),
          FilledButton(
            key: const Key('intro-keep-confirm'),
            style: FilledButton.styleFrom(backgroundColor: _green),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Yes, keep it going'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;

    final plans = widget.plans ?? sudhamrtamMilkSubscriptions;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    var message = 'Unable to change this subscription. Please try again.';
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
      if (ok) message = 'Done: ${mine.productName} keeps coming.';
      await store.load();
    } on MilkPlanSyncException catch (e) {
      message = e.message;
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
          'New here? Get ${offer.milks.map((m) => m.name).join(' or ')} at '
          'your door for ${introDays(offer.days)}; '
          '${introDays(offer.freeDays)} are free.',
        ),
        const SizedBox(height: 4),
        Text(
          'From ${billRupees(least.payPaise)}, on your monthly bill. '
          'Nothing to pay now.',
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        _button(
          'intro-offer-open',
          'Get the offer',
          () => widget.openOffer(context, store, offer),
        ),
        const SizedBox(height: 6),
        Text(
          'Until ${day.formatMediumDate(offer.endsOn)} · for your first '
          'subscription, once per home',
          style: const TextStyle(fontSize: 12, color: Colors.black54),
        ),
      ],
    );
  }

  Widget _needsAddress(IntroOfferStore store) => _card(
    key: const Key('intro-needs-address'),
    icon: Icons.card_giftcard_outlined,
    title: 'Is there an offer at your home?',
    children: [
      const Text(
        'Some communities have an introductory milk offer now. '
        'Add your address and we will check.',
      ),
      _button('intro-add-address', 'Add address', () => _addAddress(store)),
    ],
  );

  Widget _mine(IntroOfferStore store, MyIntroOffer mine) {
    final day = MaterialLocalizations.of(context);
    final ends = mine.endsOn;
    if (mine.isWaiting) {
      return _card(
        key: const Key('intro-waiting'),
        icon: Icons.hourglass_top_outlined,
        title: 'Your ${introDays(mine.days)} of milk are booked',
        children: [
          Text(
            '${mine.productName} from ${day.formatMediumDate(mine.startsOn)}. '
            'We will confirm it soon and tell you.',
          ),
        ],
      );
    }
    if (mine.isOver) {
      return _card(
        key: const Key('intro-over'),
        icon: Icons.favorite_outline,
        title: 'Did you like the milk?',
        children: [
          Text(
            'Your offer ended on ${day.formatMediumDate(ends!)}. '
            '${mine.freeDaysLeft > 0 ? 'You still have ${introDays(mine.freeDaysLeft)} free: keep it going to get '
                      '${mine.freeDaysLeft == 1 ? 'it' : 'them'}.' : 'Keep it going and it comes every day again.'}',
          ),
          _button('intro-keep', 'Keep it going', () => _keepGoing(store, mine)),
        ],
      );
    }
    final done = mine.deliveredDays.clamp(0, mine.days);
    return _card(
      key: const Key('intro-running'),
      icon: Icons.card_giftcard_outlined,
      title: 'Your introductory offer',
      children: [
        Text(
          done == 0
              ? '${mine.productName} starts on '
                    '${day.formatMediumDate(mine.startsOn)}.'
              : '$done of ${introDays(mine.days)} delivered · '
                    '${mine.freeDaysUsed} of ${mine.freeDays} free',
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
          const Text('Your milk keeps coming every day.')
        else ...[
          Text('Last day: ${day.formatMediumDate(ends)}.'),
          _button('intro-keep', 'Keep it going', () => _keepGoing(store, mine)),
        ],
      ],
    );
  }
}
