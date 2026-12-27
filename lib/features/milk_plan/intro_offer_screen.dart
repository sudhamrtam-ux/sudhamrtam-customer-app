import 'package:flutter/material.dart';

import '../../app/sudhamrtam_app.dart';
import '../../core/widgets/page_app_bar.dart';
import '../../models/milk_quantity.dart';
import '../../services/intro_offer_client.dart';
import '../account/address_location_gate.dart';
import '../milk_bills/milk_bills_screen.dart' show billRupees;
import 'milk_plan_merge_dialog.dart' show shiftText;
import '../../core/lang.dart';

const _green = Color(0xFF82B440);
const _deepGreen = Color(0xFF4F7A1F);

/// "4 days", "1 day".
String introDays(int n) => n == 1 ? tr('1 day') : tr('{n} days', {'n': n});

/// Opens the one-page form of the introductory offer; true when the
/// customer started it.
Future<bool> openIntroOffer(
  BuildContext context,
  IntroOfferStore store,
  IntroOffer offer, {
  String? productId,
}) async =>
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) =>
            IntroOfferScreen(store: store, offer: offer, productId: productId),
      ),
    ) ??
    false;

/// Starting the introductory offer on one page (owner request
/// 2026-12-19): milk, quantity, delivery time, first day, and what it
/// costs. Nothing is paid now: the days to pay go on the milk bill.
class IntroOfferScreen extends StatefulWidget {
  const IntroOfferScreen({
    super.key,
    required this.store,
    required this.offer,
    this.productId,
    this.checkAddress = checkMilkAddressLocation,
    this.onStarted,
  });

  final IntroOfferStore store;
  final IntroOffer offer;

  /// The milk chosen at first.
  final String? productId;
  final Future<bool> Function(BuildContext context) checkAddress;

  /// Brings the new subscription to the phone; tests replace it.
  final Future<void> Function()? onStarted;

  @override
  State<IntroOfferScreen> createState() => _IntroOfferScreenState();
}

class _IntroOfferScreenState extends State<IntroOfferScreen> {
  /// One per page, so trying again never starts it twice.
  final _planId = DateTime.now().microsecondsSinceEpoch.toString();

  late IntroMilk _milk =
      widget.offer.milks
          .where((m) => m.productId == widget.productId)
          .firstOrNull ??
      widget.offer.milks.first;
  late IntroQuantity _quantity = _usual(_milk);
  late IntroShift _shift = _milk.shifts.first;
  late DateTime _start = _shift.earliestStart;
  bool _saving = false;
  String? _error;

  IntroOffer get _offer => widget.offer;

  /// Half a litre when offered, else the smallest.
  static IntroQuantity _usual(IntroMilk milk) =>
      milk.quantities.where((q) => q.quantityMl == 500).firstOrNull ??
      milk.quantities.first;

  void _pickMilk(IntroMilk milk) => setState(() {
    _milk = milk;
    _quantity =
        milk.quantities
            .where((q) => q.quantityMl == _quantity.quantityMl)
            .firstOrNull ??
        _usual(milk);
    _setShift(
      milk.shifts.where((s) => s.shift == _shift.shift).firstOrNull ??
          milk.shifts.first,
    );
  });

  /// A start before the delivery time can begin moves to its first day.
  void _setShift(IntroShift shift) {
    _shift = shift;
    if (_start.isBefore(shift.earliestStart)) _start = shift.earliestStart;
  }

  Future<void> _pickDate() async {
    final first = _shift.earliestStart;
    final today = DateUtils.dateOnly(DateTime.now());
    // The server takes a start up to 30 days ahead.
    final last = today.add(const Duration(days: 30));
    final picked = await showDatePicker(
      context: context,
      initialDate: _start,
      firstDate: first,
      lastDate: last.isBefore(_start) ? _start : last,
      helpText: tr('First milk on'),
    );
    if (picked != null && mounted) setState(() => _start = picked);
  }

  Future<void> _startOffer() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (!await widget.checkAddress(context)) return;
      await widget.store.client.start(
        _offer.id,
        planId: _planId,
        productId: _milk.productId,
        quantityMl: _quantity.quantityMl,
        shift: _shift.shift,
        startDate: _start,
      );
      await (widget.onStarted ??
          () => sudhamrtamMilkSync.refresh(force: true))();
      await widget.store.load();
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop(true);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            tr('Your offer is booked. We will confirm it soon and tell you.'),
          ),
        ),
      );
    } on IntroOfferException catch (e) {
      if (mounted) setState(() => _error = e.message);
      // It ended, or the home changed: Home shows what is true now.
      if (e.code != null) await widget.store.load();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 8),
    child: Text(
      text,
      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
    ),
  );

  Widget _chip(String key, String label, bool selected, VoidCallback onTap) =>
      ChoiceChip(
        key: Key(key),
        label: Text(label),
        selected: selected,
        selectedColor: const Color(0xFFDCEBC6),
        onSelected: _saving ? null : (_) => onTap(),
      );

  Widget _point(IconData icon, String text) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: _deepGreen),
        const SizedBox(width: 8),
        Expanded(child: Text(text)),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final day = MaterialLocalizations.of(context);
    final pay = introDays(_offer.payDays);
    final free = introDays(_offer.freeDays);
    final all = introDays(_offer.days);
    return Scaffold(
      appBar: PageAppBar(title: Text(tr('Introductory offer'))),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  _offer.title,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: _deepGreen,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  tr(
                    'Fresh milk at your door for {all}. You pay for {pay} only.',
                    {'all': all, 'pay': pay},
                  ),
                ),
                if (_offer.milks.length > 1) ...[
                  _heading(tr('Your milk')),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final m in _offer.milks)
                        _chip(
                          'intro-milk-${m.productId}',
                          m.name,
                          m == _milk,
                          () => _pickMilk(m),
                        ),
                    ],
                  ),
                ] else
                  _heading(_milk.name),
                _heading(tr('How much a day')),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final q in _milk.quantities)
                      _chip(
                        'intro-quantity-${q.quantityMl}',
                        milkLitresText(q.quantityMl),
                        q == _quantity,
                        () => setState(() => _quantity = q),
                      ),
                  ],
                ),
                _heading(tr('When it comes')),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final s in _milk.shifts)
                      _chip(
                        'intro-shift-${s.shift.apiName}',
                        shiftText(s.shift),
                        s == _shift,
                        () => setState(() => _setShift(s)),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                ListTile(
                  key: const Key('intro-start-date'),
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.event_outlined, color: _deepGreen),
                  title: Text(tr('First milk on')),
                  subtitle: Text(day.formatFullDate(_start)),
                  trailing: Text(
                    tr('Change'),
                    style: TextStyle(
                      color: _deepGreen,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onTap: _saving ? null : _pickDate,
                ),
                const SizedBox(height: 8),
                Container(
                  key: const Key('intro-amounts'),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF5F8F0),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFFD7E6C3)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr('You pay {amount} for {pay}', {
                          'amount': billRupees(_quantity.payPaise),
                          'pay': pay,
                        }),
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        tr('{free} free: you save {amount}', {
                          'free': free,
                          'amount': billRupees(_quantity.savePaise),
                        }),
                        style: const TextStyle(
                          color: _deepGreen,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      _point(
                        Icons.receipt_long_outlined,
                        tr(
                          'Nothing to pay now. It comes on your monthly milk bill.',
                        ),
                      ),
                      _point(
                        Icons.event_available_outlined,
                        tr(
                          'It stops by itself after {all}. Liked it? Tap '
                          '"Keep it going".',
                          {'all': all},
                        ),
                      ),
                      _point(
                        Icons.info_outline,
                        tr(
                          'You pay for the first {pay} of milk we deliver; the '
                          'next {free} are free. A day we miss is not counted: '
                          'tap "Keep it going" to get your free days later.',
                          {'pay': pay, 'free': free},
                        ),
                      ),
                    ],
                  ),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      tr(_error!),
                      key: const Key('intro-error'),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                const SizedBox(height: 16),
                FilledButton(
                  key: const Key('intro-start'),
                  style: FilledButton.styleFrom(
                    backgroundColor: _green,
                    minimumSize: const Size.fromHeight(52),
                  ),
                  onPressed: _saving ? null : _startOffer,
                  child: _saving
                      ? const SizedBox.square(
                          dimension: 22,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(tr('Get {all} of milk', {'all': all})),
                ),
                const SizedBox(height: 8),
                Text(
                  tr('For new milk customers, once per home.'),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: Colors.black54),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
