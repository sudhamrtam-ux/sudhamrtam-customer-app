import 'package:flutter/material.dart';

import '../../core/widgets/site_layout.dart';

import '../../app/sudhamrtam_app.dart';
import '../account/address_location_gate.dart';
import '../../models/milk_quantity.dart';
import '../../models/milk_subscription.dart';
import '../../services/intro_offer_client.dart';
import '../../services/milk_plan_api_client.dart';
import '../../models/milk_plan_merge.dart';
import '../../models/subscription_products.dart';
import 'milk_plan_merge_dialog.dart';
import 'early_morning_note.dart';
import 'intro_offer_screen.dart' show openIntroOffer;
import 'offered_shifts.dart';
import '../../services/catalog_api_client.dart' show apiBaseUrl;
import '../../core/widgets/page_app_bar.dart';
import '../tour/app_tour.dart';
import '../tour/subscription_guide.dart' show markSubscriptionGuideSeen;
import '../../core/lang.dart';

const _brandGreen = Color(0xFF82B440);

class _ShiftDraft {
  bool enabled;
  int quantityMl;
  MilkDeliveryFrequency frequency;
  final Set<int> weekdays;
  final Set<DateTime> randomDates;
  DateTime startDate;
  DateTime? endDate;

  /// A running plan's quantity and frequency: still allowed after the
  /// owner changes the product's settings.
  int? originalQuantity;
  MilkDeliveryFrequency? originalFrequency;

  _ShiftDraft({
    this.enabled = false,
    this.quantityMl = 500,
    this.frequency = MilkDeliveryFrequency.daily,
    Set<int>? weekdays,
    Set<DateTime>? randomDates,
    DateTime? startDate,
    this.endDate,
  }) : weekdays = weekdays ?? <int>{},
       randomDates = randomDates ?? <DateTime>{},
       startDate = startDate ?? DateUtils.dateOnly(DateTime.now());

  factory _ShiftDraft.fromSchedule(MilkShiftSchedule schedule) {
    return _ShiftDraft(
        enabled: true,
        quantityMl: schedule.quantityMl,
        frequency: schedule.frequency,
        weekdays: schedule.selectedWeekdays.toSet(),
        randomDates: schedule.selectedRandomDates
            .map(DateUtils.dateOnly)
            .toSet(),
        startDate: DateUtils.dateOnly(schedule.startDate),
        endDate: schedule.endDate,
      )
      ..originalQuantity = schedule.quantityMl
      ..originalFrequency = schedule.frequency;
  }

  MilkShiftSchedule toSchedule(MilkDeliveryShift shift) {
    final days = weekdays.toList()..sort();
    final dates = randomDates.toList()..sort();
    final start = frequency == MilkDeliveryFrequency.randomDays
        ? dates.first
        : startDate;
    return MilkShiftSchedule(
      shift: shift,
      quantityMl: quantityMl,
      frequency: frequency,
      selectedWeekdays: frequency == MilkDeliveryFrequency.selectedDays
          ? days
          : <int>[],
      selectedRandomDates: frequency == MilkDeliveryFrequency.randomDays
          ? dates
          : <DateTime>[],
      startDate: start,
      endDate: endDate,
    );
  }
}

class MilkSubscriptionSetupScreen extends StatefulWidget {
  /// The product to subscribe to (owner request 2026-11-25: any
  /// subscription product). Older callers name a milk instead.
  final String? productId;
  final String? productName;
  final MilkSubscription? existingSubscription;

  /// Before a new plan: the milk's address must be on the map.
  final MilkAddressCheck checkAddress;

  /// The shifts switched on at the customer's milk address (owner
  /// decisions 2026-11-30, docs/SHIFT_SWITCHES.md). Null: the server's
  /// lists ([offeredMilkShifts]), or none to check without a server.
  final OfferedShiftsLookup? offeredShifts;

  /// When Early morning is switched on: how to leave the milk (owner
  /// request 2026-12-02), saved as the milk address's delivery note.
  final EarlyMorningNoteAsk earlyMorningNote;

  /// Lights up each part of the form in turn when it opens (owner
  /// request 2026-12-11: new customers are shown how).
  final bool showGuide;

  const MilkSubscriptionSetupScreen({
    super.key,
    this.productId,
    this.productName,
    this.existingSubscription,
    this.checkAddress = checkMilkAddressLocation,
    this.offeredShifts,
    this.earlyMorningNote = askEarlyMorningNote,
    this.showGuide = false,
  });

  @override
  State<MilkSubscriptionSetupScreen> createState() =>
      _MilkSubscriptionSetupScreenState();
}

class _MilkSubscriptionSetupScreenState
    extends State<MilkSubscriptionSetupScreen> {
  late _ShiftDraft _earlyMorning;
  late _ShiftDraft _morning;
  late _ShiftDraft _evening;
  bool _isSaving = false;

  /// Shifts on at the milk address (null: all), and whether that is
  /// still being read.
  Set<MilkDeliveryShift>? _offeredHere;
  bool _checkingShifts = true;

  /// The guide: waiting for the delivery times to be checked, then on.
  late bool _guidePending = widget.showGuide;
  bool _guiding = false;
  final _guideShiftKey = GlobalKey();
  final _guideQuantityKey = GlobalKey();
  final _guideFrequencyKey = GlobalKey();
  final _guideStartKey = GlobalKey();
  final _guideSaveKey = GlobalKey();

  /// Try for 7 days (owner request 2026-11-25): a new subscription
  /// that stops by itself after a week.
  bool _trial = false;

  /// A different amount on some days (owner decisions 2026-12-31):
  /// daily milk saved as two subscriptions, the usual litres on the
  /// other days and [_otherQty] on [_otherDays].
  bool _other = false;
  final _otherDays = <int>{6, 7};
  final _otherMl = <MilkDeliveryShift, int>{};

  List<MilkDeliveryShift> get _chosenShifts => [
    for (final shift in _shifts)
      if (_drafts[shift]!.enabled) shift,
  ];

  /// Milk, every chosen time daily, not a trial week.
  bool get _canOther =>
      _isMilk &&
      !_trial &&
      _chosenShifts.isNotEmpty &&
      _chosenShifts.every(
        (s) => _drafts[s]!.frequency == MilkDeliveryFrequency.daily,
      );

  bool get _otherOn => _other && _canOther;

  /// The litres on the other days: at first 1 L more than usual.
  int _otherQty(MilkDeliveryShift shift) =>
      _otherMl[shift] ??
      _offer.quantities.firstWhere(
        (q) => q >= _drafts[shift]!.quantityMl + 1000,
        orElse: () => _offer.quantities.last,
      );

  List<int> get _usualDays => [
    for (var d = 1; d <= 7; d++)
      if (!_otherDays.contains(d)) d,
  ];

  /// "0.5 L Mon–Fri, 1.5 L Sat, Sun" for one time.
  String _otherLine(MilkDeliveryShift shift) =>
      '${shiftText(shift)}: ${_quantityLabel(_drafts[shift]!.quantityMl)} '
      '${weekdaysText(_usualDays)}, ${_quantityLabel(_otherQty(shift))} '
      '${weekdaysText(_otherDays)}';

  /// Try for 7 days is for new customers only (owner decision
  /// 2026-11-26): none who has or had a subscription, waiting ones
  /// included; a rejected one does not count.
  bool get _canTry =>
      !_isEditing &&
      !sudhamrtamMilkSubscriptions.subscriptions.any((s) => !s.isRejected);

  /// The introductory offer, when it has this milk (2026-12-19).
  IntroOffer? get _introOffer {
    final offer = _isEditing ? null : sudhamrtamIntroOffer?.offer;
    return offer != null &&
            offer.milks.any((m) => m.productId == _offer.productId)
        ? offer
        : null;
  }

  Future<void> _openIntroOffer(IntroOffer offer) async {
    final started = await openIntroOffer(
      context,
      sudhamrtamIntroOffer!,
      offer,
      productId: _offer.productId,
    );
    if (!mounted) return;
    if (started) {
      Navigator.of(context).pop();
    } else {
      setState(() {});
    }
  }

  /// The product and its settings.
  late final SubscriptionOffer _offer;

  bool get _isMilk => !_offer.isPack;

  /// Each shift's draft, in delivery order.
  Map<MilkDeliveryShift, _ShiftDraft> get _drafts => {
    MilkDeliveryShift.earlyMorning: _earlyMorning,
    MilkDeliveryShift.morning: _morning,
    MilkDeliveryShift.evening: _evening,
  };

  bool get _isEditing => widget.existingSubscription != null;

  /// The shifts to show: the product's that are switched on at the
  /// milk address, plus any a running plan has (owner decision
  /// 2026-11-30: a customer keeps a shift switched off after they
  /// started it, but cannot add it back once stopped).
  List<MilkDeliveryShift> get _shifts => [
    for (final shift in MilkDeliveryShift.values)
      if ((_offer.shifts.contains(shift) &&
              (_offeredHere?.contains(shift) ?? true)) ||
          widget.existingSubscription?.scheduleFor(shift) != null)
        shift,
  ];

  Future<void> _loadOfferedShifts() async {
    final lookup =
        widget.offeredShifts ?? (apiBaseUrl.isEmpty ? null : offeredMilkShifts);
    if (lookup == null) {
      _checkingShifts = false;
      return;
    }
    Set<MilkDeliveryShift>? offered;
    try {
      offered = await lookup();
    } catch (_) {
      offered = null;
    }
    if (!mounted) return;
    setState(() {
      _offeredHere = offered;
      _checkingShifts = false;
      final shown = _shifts;
      for (final shift in MilkDeliveryShift.values) {
        if (!shown.contains(shift)) _drafts[shift]!.enabled = false;
      }
      // A new plan starts with one delivery time chosen: the first one
      // still offered when the usual one is off here.
      if (!_isEditing &&
          shown.isNotEmpty &&
          !_drafts.values.any((draft) => draft.enabled)) {
        final first = shown.contains(MilkDeliveryShift.morning)
            ? MilkDeliveryShift.morning
            : shown.first;
        _drafts[first]!.enabled = true;
      }
    });
  }

  static SubscriptionOffer _resolveOffer(MilkSubscriptionSetupScreen w) {
    final id =
        w.productId ??
        w.existingSubscription?.productId ??
        (w.productName == 'Buffalo Milk' ? 'buffalo_milk' : 'cow_milk');
    return sudhamrtamSubscriptionProducts.offerFor(id) ??
        SubscriptionOffer(
          productId: id,
          name: sudhamrtamSubscriptionProducts.nameOf(id),
          unitLabel: '',
          measure: SubscriptionMeasure.pack,
          quantities: const [1],
          shifts: MilkDeliveryShift.values,
          weekdays: const [1, 2, 3, 4, 5, 6, 7],
        );
  }

  /// A new draft for this product: its smallest quantity (milk: 0.5 L,
  /// or 1 L in the morning), on the days it comes.
  _ShiftDraft _newDraft({bool enabled = false, int? quantity}) {
    final first = _offer.quantities.first;
    return _ShiftDraft(
      enabled: enabled,
      quantityMl: quantity != null && _offer.quantities.contains(quantity)
          ? quantity
          : first,
      frequency: _offer.comesEveryDay
          ? MilkDeliveryFrequency.daily
          : MilkDeliveryFrequency.selectedDays,
      weekdays: _offer.comesEveryDay ? null : _offer.weekdays.toSet(),
    );
  }

  @override
  void initState() {
    super.initState();
    _offer = _resolveOffer(widget);
    _loadOfferedShifts();
    // Milk starts with 1 L in the morning, as before; other products
    // with their first delivery time.
    final firstShift = _offer.shifts.contains(MilkDeliveryShift.morning)
        ? MilkDeliveryShift.morning
        : (_offer.shifts.isEmpty
              ? MilkDeliveryShift.morning
              : _offer.shifts.first);
    _earlyMorning = _newDraft(
      enabled: firstShift == MilkDeliveryShift.earlyMorning,
    );
    _morning = _newDraft(
      enabled: firstShift == MilkDeliveryShift.morning,
      quantity: 1000,
    );
    _evening = _newDraft(enabled: firstShift == MilkDeliveryShift.evening);

    final existing = widget.existingSubscription;
    if (existing == null) return;

    if (existing.shiftSchedules.isNotEmpty) {
      final earlySchedule = existing.scheduleFor(
        MilkDeliveryShift.earlyMorning,
      );
      _earlyMorning = earlySchedule == null
          ? _newDraft()
          : _ShiftDraft.fromSchedule(earlySchedule);
      final morningSchedule = existing.scheduleFor(MilkDeliveryShift.morning);
      final eveningSchedule = existing.scheduleFor(MilkDeliveryShift.evening);
      _morning = morningSchedule == null
          ? _newDraft()
          : _ShiftDraft.fromSchedule(morningSchedule);
      _evening = eveningSchedule == null
          ? _newDraft()
          : _ShiftDraft.fromSchedule(eveningSchedule);
    } else {
      // Migration of plans created before morning/evening support.
      // The old quantity represented units; treat one unit as 1 litre.
      _morning = _ShiftDraft(
        enabled: true,
        quantityMl: existing.quantity * 1000,
        frequency: existing.frequency,
        weekdays: existing.selectedWeekdays.toSet(),
        randomDates: existing.selectedRandomDates
            .map(DateUtils.dateOnly)
            .toSet(),
        startDate: DateUtils.dateOnly(existing.startDate),
        endDate: existing.endDate,
      );
      _evening = _newDraft();
    }
  }

  String _quantityLabel(int quantity) => _offer.quantityText(quantity);

  /// Subscribe & save (owner decision 2026-11-25): "₹108 a pack when
  /// you subscribe (₹120 in the shop) · Save 10%". Null without a
  /// saving or a known price.
  String? _priceLine() {
    if (_offer.saveBp <= 0) return null;
    final product = sudhamrtamCatalog.productById(_offer.productId);
    if (product == null || product.price <= 0) return null;
    final shop = (product.price * 100).round();
    final saved = _offer.savedPricePaise(shop);
    String rupees(int paise) => paise % 100 == 0
        ? '₹${paise ~/ 100}'
        : '₹${(paise / 100).toStringAsFixed(2)}';
    final args = {
      'price': rupees(saved),
      'shop': rupees(shop),
      'pct': _offer.savePercent,
    };
    return _offer.isPack
        ? tr(
            '{price} a pack when you subscribe ({shop} in the shop) · Save {pct}',
            args,
          )
        : tr(
            '{price} a litre when you subscribe ({shop} in the shop) · Save {pct}',
            args,
          );
  }

  /// The quantities [draft] may have: the product's, plus what the
  /// running plan already has.
  List<int> _quantitiesFor(_ShiftDraft draft) {
    final all = {
      ..._offer.quantities,
      if (draft.originalQuantity != null) draft.originalQuantity!,
    }.toList()..sort();
    return all;
  }

  int? _nextQuantity(_ShiftDraft draft) {
    for (final q in _quantitiesFor(draft)) {
      if (q > draft.quantityMl) return q;
    }
    return null;
  }

  int? _previousQuantity(_ShiftDraft draft) {
    int? previous;
    for (final q in _quantitiesFor(draft)) {
      if (q >= draft.quantityMl) break;
      previous = q;
    }
    return previous;
  }

  /// The frequencies [draft] may use: on some days only, a product
  /// comes on selected or random days (a running plan keeps its own).
  List<MilkDeliveryFrequency> _frequenciesFor(_ShiftDraft draft) => [
    for (final f in MilkDeliveryFrequency.values)
      if (_offer.comesEveryDay ||
          f == MilkDeliveryFrequency.selectedDays ||
          f == MilkDeliveryFrequency.randomDays ||
          f == draft.originalFrequency)
        f,
  ];

  bool _dayAllowed(DateTime day) => _offer.weekdays.contains(day.weekday);

  /// "Mon, Wed and Fri".
  String get _offerDaysText {
    const names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final days = [for (final d in _offer.weekdays) names[d - 1]];
    if (days.length == 1) return days.single;
    return tr('{first} and {last}', {
      'first': days.sublist(0, days.length - 1).join(', '),
      'last': days.last,
    });
  }

  Future<void> _pickDate(_ShiftDraft draft) async {
    final today = DateUtils.dateOnly(DateTime.now());
    var initial = today;
    while (!_offer.comesEveryDay && !_dayAllowed(initial)) {
      initial = initial.add(const Duration(days: 1));
    }
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: today,
      lastDate: today.add(const Duration(days: 365)),
      selectableDayPredicate: _offer.comesEveryDay ? null : _dayAllowed,
      helpText: _isMilk
          ? tr('Select Milk Delivery Date')
          : tr('Select Delivery Date'),
    );
    if (!mounted || picked == null) return;
    setState(() => draft.randomDates.add(DateUtils.dateOnly(picked)));
  }

  /// The customer chooses when milk starts (owner request 2026-11-15).
  Future<void> _pickStart(_ShiftDraft draft) async {
    final today = DateUtils.dateOnly(DateTime.now());
    final picked = await showDatePicker(
      context: context,
      initialDate: draft.startDate.isBefore(today) ? today : draft.startDate,
      firstDate: today,
      lastDate: today.add(const Duration(days: 90)),
      helpText: _isMilk ? tr('Milk starts on') : tr('Starts on'),
    );
    if (!mounted || picked == null) return;
    setState(() => draft.startDate = DateUtils.dateOnly(picked));
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  bool _validateDraft(_ShiftDraft draft, String shiftName) {
    if (!draft.enabled) return true;
    if (!_quantitiesFor(draft).contains(draft.quantityMl)) {
      _showError(
        _isMilk && isMilkProductId(_offer.productId)
            ? tr(
                '{shift} quantity must be between 0.5 L and 10 L '
                '(whole litres plus 0.5 or 0.75 L).',
                {'shift': shiftName},
              )
            : tr('Choose a {shift} quantity offered for {name}.', {
                'shift': shiftName,
                'name': _offer.name,
              }),
      );
      return false;
    }
    if (!_frequenciesFor(draft).contains(draft.frequency)) {
      _showError(
        tr('{name} comes on {days} only.', {
          'name': _offer.name,
          'days': _offerDaysText,
        }),
      );
      return false;
    }
    if (draft.frequency == MilkDeliveryFrequency.selectedDays &&
        draft.originalFrequency != MilkDeliveryFrequency.selectedDays &&
        draft.weekdays.any((d) => !_offer.weekdays.contains(d))) {
      _showError(
        tr('{name} comes on {days} only.', {
          'name': _offer.name,
          'days': _offerDaysText,
        }),
      );
      return false;
    }
    if (_trial && draft.frequency == MilkDeliveryFrequency.randomDays) {
      _showError(
        tr(
          'Try for 7 days works with daily, alternate or selected days. '
          'Choose one of those for {shift}.',
          {'shift': shiftName},
        ),
      );
      return false;
    }
    if (draft.frequency == MilkDeliveryFrequency.selectedDays &&
        draft.weekdays.isEmpty) {
      _showError(
        tr('Select at least one {shift} delivery weekday.', {
          'shift': shiftName,
        }),
      );
      return false;
    }
    if (draft.frequency == MilkDeliveryFrequency.randomDays) {
      if (draft.randomDates.isEmpty) {
        _showError(
          tr('Select at least one {shift} delivery date.', {
            'shift': shiftName,
          }),
        );
        return false;
      }
      final today = DateUtils.dateOnly(DateTime.now());
      if (draft.randomDates.any((date) => date.isBefore(today))) {
        _showError(
          tr('Remove past {shift} delivery dates before saving.', {
            'shift': shiftName,
          }),
        );
        return false;
      }
    }
    if (draft.endDate != null && draft.endDate!.isBefore(draft.startDate)) {
      _showError(
        tr('{shift} end date cannot precede start date.', {'shift': shiftName}),
      );
      return false;
    }
    return true;
  }

  Future<void> _saveMilkSubscription() async {
    if (_isSaving) return;

    // Shifts the product does not have are never sent.
    for (final shift in MilkDeliveryShift.values) {
      if (!_shifts.contains(shift)) _drafts[shift]!.enabled = false;
    }
    if (!_drafts.values.any((draft) => draft.enabled)) {
      _showError(tr('Choose at least one delivery time.'));
      return;
    }
    for (final MapEntry(key: shift, value: draft) in _drafts.entries) {
      if (!_validateDraft(draft, shiftText(shift))) return;
    }

    // A new plan needs the home marked on the map (owner decision
    // 2026-11-16); a running plan can still be changed.
    if (widget.existingSubscription == null) {
      setState(() => _isSaving = true);
      final ok = await widget.checkAddress(context);
      if (!mounted) return;
      setState(() => _isSaving = false);
      if (!ok) return;
    }

    // A disabled Save button also prevents duplicate requests.
    setState(() => _isSaving = true);

    try {
      final existing = widget.existingSubscription;
      final productId = existing?.productId ?? _offer.productId;

      final schedules = <MilkShiftSchedule>[
        for (final MapEntry(key: shift, value: draft) in _drafts.entries)
          if (draft.enabled)
            // A trial week: the 7th day is the last.
            _trial && existing == null && _canTry
                ? draft
                      .toSchedule(shift)
                      .copyWith(
                        endDate: draft.startDate.add(const Duration(days: 6)),
                      )
                : draft.toSchedule(shift),
      ];

      // Maintain the legacy fields while the remaining screens migrate.
      final legacyStart = schedules
          .map((schedule) => schedule.startDate)
          .reduce((a, b) => a.isBefore(b) ? a : b);

      if (_otherOn) {
        await _saveWithOtherDays(schedules, legacyStart);
        return;
      }

      // One plan per milk and shift: a shift that another plan
      // already delivers is added to that plan (after asking).
      if (existing == null) {
        final changes = sudhamrtamMilkSubscriptions.checkNewPlan(
          MilkSubscription(
            id: DateTime.now().microsecondsSinceEpoch.toString(),
            productId: productId,
            shiftSchedules: schedules,
            quantity: 1,
            frequency: MilkDeliveryFrequency.daily,
            startDate: legacyStart,
          ),
        );
        if (changes.mergesIntoExisting) {
          await _offerAddToPlan(changes);
          return;
        }
      } else {
        // An edit may not add a shift another plan already has.
        final shared = sudhamrtamMilkSubscriptions
            .sharedShifts(existing.copyWith(shiftSchedules: schedules))
            .difference(sudhamrtamMilkSubscriptions.sharedShifts(existing));
        if (shared.isNotEmpty) {
          final names = shared.map(shiftText).join(tr(' and '));
          _showError(
            tr(
              'Another {name} subscription already has your '
              '{shifts} delivery. Change the quantity in that '
              'subscription instead.',
              {'name': milkName(productId), 'shifts': names.toLowerCase()},
            ),
          );
          return;
        }
      }

      bool saved;
      if (existing != null) {
        saved = await sudhamrtamMilkSubscriptions.updateSubscription(
          existing.copyWith(
            shiftSchedules: schedules,
            quantity: 1,
            frequency: MilkDeliveryFrequency.daily,
            selectedWeekdays: <int>[],
            selectedRandomDates: <DateTime>[],
            startDate: legacyStart,
          ),
        );
      } else {
        final subscription = MilkSubscription(
          id: DateTime.now().microsecondsSinceEpoch.toString(),
          productId: productId,
          shiftSchedules: schedules,
          quantity: 1,
          frequency: MilkDeliveryFrequency.daily,
          startDate: legacyStart,
        );
        saved = await sudhamrtamMilkSubscriptions.addSubscription(subscription);
      }

      if (!mounted) return;
      if (!saved) {
        _showError(
          tr(
            'Subscription was not saved. Please check your subscription and retry.',
          ),
        );
        return;
      }

      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop();
      final what = _isMilk
          ? tr('Milk subscription')
          : tr('{name} subscription', {'name': _offer.name});
      // 1 L or more a day extra waits for approval (2026-12-02).
      final asked = existing == null
          ? null
          : sudhamrtamMilkSubscriptions
                .plansFor(existing.productId)
                .where((p) => p.id == existing.id)
                .firstOrNull;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            asked?.increaseMl != null
                ? tr(
                    'More milk asked: {more} a '
                    'day. Sudhamrtam will approve it soon; until then you '
                    'get {now} a day.',
                    {
                      'more': milkLitresText(asked!.increaseMl!),
                      'now': milkLitresText(asked.combinedQuantityMl),
                    },
                  )
                : existing != null
                ? tr('{what} updated successfully!', {'what': what})
                : _trial
                ? tr(
                    '{what} saved: 7 days to try. Keep it going any time '
                    'from Subscriptions.',
                    {'what': what},
                  )
                : tr('{what} saved successfully!', {'what': what}),
          ),
        ),
      );
    } catch (error, stackTrace) {
      debugPrint('Milk subscription save error: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted) {
        _showError(
          error is MilkPlanSyncException
              ? tr(error.message)
              : tr('Unable to save subscription. Please try again.'),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  /// Saves the usual litres on the other days (the plan, new or
  /// changed) and a new plan on [_otherDays], together.
  Future<void> _saveWithOtherDays(
    List<MilkShiftSchedule> schedules,
    DateTime legacyStart,
  ) async {
    if (_otherDays.isEmpty) {
      _showError(tr('Choose the days with a different amount.'));
      return;
    }
    if (_otherDays.length == 7) {
      _showError(tr('Leave at least one day for your usual amount.'));
      return;
    }
    if (schedules.every((s) => _otherQty(s.shift) == s.quantityMl)) {
      _showError(tr('Choose a different amount for those days.'));
      return;
    }
    final existing = widget.existingSubscription;
    final productId = existing?.productId ?? _offer.productId;
    final otherDays = _otherDays.toList()..sort();
    final tomorrow = DateUtils.dateOnly(DateTime.now())
        .add(const Duration(days: 1));
    final usual = [
      for (final s in schedules)
        s.copyWith(
          frequency: MilkDeliveryFrequency.selectedDays,
          selectedWeekdays: _usualDays,
        ),
    ];
    final other = [
      for (final s in schedules)
        s.copyWith(
          quantityMl: _otherQty(s.shift),
          frequency: MilkDeliveryFrequency.selectedDays,
          selectedWeekdays: otherDays,
          // A running plan's start date is in the past: the new
          // amount starts tomorrow.
          startDate: existing != null && s.startDate.isBefore(tomorrow)
              ? tomorrow
              : s.startDate,
        ),
    ];

    // Another subscription of this milk already at this time.
    final clash = existing == null
        ? sudhamrtamMilkSubscriptions
              .checkNewPlan(
                MilkSubscription(
                  id: 'check',
                  productId: productId,
                  shiftSchedules: usual,
                  quantity: 1,
                  frequency: MilkDeliveryFrequency.daily,
                  startDate: legacyStart,
                ),
              )
              .mergesIntoExisting
        : sudhamrtamMilkSubscriptions
              .sharedShifts(existing.copyWith(shiftSchedules: usual))
              .difference(sudhamrtamMilkSubscriptions.sharedShifts(existing))
              .isNotEmpty;
    if (clash) {
      _showError(
        tr(
          'You already have a {name} subscription at this time. Change '
          'that subscription instead.',
          {'name': milkName(productId)},
        ),
      );
      return;
    }

    final id = DateTime.now().microsecondsSinceEpoch;
    final main = existing != null
        ? existing.copyWith(
            shiftSchedules: usual,
            quantity: 1,
            frequency: MilkDeliveryFrequency.daily,
            selectedWeekdays: <int>[],
            selectedRandomDates: <DateTime>[],
            startDate: legacyStart,
          )
        : MilkSubscription(
            id: '$id',
            productId: productId,
            shiftSchedules: usual,
            quantity: 1,
            frequency: MilkDeliveryFrequency.daily,
            startDate: legacyStart,
          );
    final partner = MilkSubscription(
      id: '${id + 1}',
      productId: productId,
      shiftSchedules: other,
      quantity: 1,
      frequency: MilkDeliveryFrequency.daily,
      startDate: other
          .map((s) => s.startDate)
          .reduce((a, b) => a.isBefore(b) ? a : b),
    );
    final saved = await sudhamrtamMilkSubscriptions.saveLinkedPlans([
      main,
      partner,
    ]);
    if (!mounted) return;
    if (!saved) {
      _showError(
        tr(
          'Subscription was not saved. Please check your subscription and retry.',
        ),
      );
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    final lines = [for (final s in schedules) _otherLine(s.shift)];
    Navigator.of(context).pop();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          tr('Milk subscription saved: {list}.', {'list': lines.join('; ')}),
        ),
      ),
    );
  }

  /// The different amount on some days: the switch, the days and the
  /// litres on them.
  Widget _otherCard() {
    final chosen = _chosenShifts;
    return Container(
      key: const Key('other-card'),
      margin: const EdgeInsets.only(bottom: 18),
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFDCE7CC)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwitchListTile(
            key: const Key('other-days'),
            contentPadding: EdgeInsets.zero,
            title: Text(
              tr('Different amount on some days'),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            subtitle: Text(tr('For example more milk on Saturday and Sunday')),
            value: _other,
            activeThumbColor: _brandGreen,
            onChanged: (on) => setState(() => _other = on),
          ),
          if (_other) ...[
            Text(tr('On these days:')),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (var d = 1; d <= 7; d++)
                  FilterChip(
                    key: Key('other-day-$d'),
                    label: Text(
                      const [
                        'Mon',
                        'Tue',
                        'Wed',
                        'Thu',
                        'Fri',
                        'Sat',
                        'Sun',
                      ][d - 1],
                    ),
                    selected: _otherDays.contains(d),
                    onSelected: (on) => setState(
                      () => on ? _otherDays.add(d) : _otherDays.remove(d),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            for (final shift in chosen)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        tr('{shift} on those days', {
                          'shift': shiftText(shift),
                        }),
                      ),
                    ),
                    DropdownButton<int>(
                      key: Key('other-qty-${shift.name}'),
                      value: _otherQty(shift),
                      items: [
                        for (final q in _offer.quantities)
                          DropdownMenuItem(
                            value: q,
                            child: Text(_quantityLabel(q)),
                          ),
                      ],
                      onChanged: (q) => setState(() {
                        if (q != null) _otherMl[shift] = q;
                      }),
                    ),
                  ],
                ),
              ),
            if (_otherDays.isNotEmpty && _otherDays.length < 7)
              Text(
                [
                  tr('Saved as two subscriptions:'),
                  for (final shift in chosen) _otherLine(shift),
                ].join('\n'),
                key: const Key('other-summary'),
                style: const TextStyle(fontSize: 12.5, color: Colors.black54),
              ),
          ],
        ],
      ),
    );
  }

  Future<void> _offerAddToPlan(MilkPlanChanges changes) async {
    final choice = await showAddToPlanDialog(context, changes: changes);
    if (!mounted) return;

    switch (choice) {
      case AddToPlanChoice.cancel:
        return;
      case AddToPlanChoice.edit:
        final plan = changes.blockingPlan;
        if (plan == null) return;
        await Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(
            builder: (context) => MilkSubscriptionSetupScreen(
              productId: plan.productId,
              existingSubscription: plan,
            ),
          ),
        );
        return;
      case AddToPlanChoice.add:
        final bool saved;
        try {
          saved = await sudhamrtamMilkSubscriptions.saveNewPlan(changes);
        } on MilkPlanSyncException catch (error) {
          if (mounted) _showError(tr(error.message));
          return;
        }
        if (!mounted) return;
        if (!saved) {
          _showError(
            tr('Your subscription was not updated. Please try again.'),
          );
          return;
        }
        final messenger = ScaffoldMessenger.of(context);
        Navigator.of(context).pop();
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              tr('Added to your {name} subscription.', {
                'name': milkName(changes.productId),
              }),
            ),
          ),
        );
    }
  }

  /// The shift card the guide points at: the first one switched on.
  MilkDeliveryShift? get _guideShift {
    final shown = _shifts;
    for (final s in shown) {
      if (_drafts[s]!.enabled) return s;
    }
    return shown.isEmpty ? null : shown.first;
  }

  /// [child] with the guide's [key] when [shift] is the guided one.
  Widget _guided(MilkDeliveryShift shift, GlobalKey key, Widget child) =>
      shift == _guideShift ? KeyedSubtree(key: key, child: child) : child;

  /// Scrolls the form to [key]'s part before the guide lights it up.
  Future<void> _reveal(GlobalKey key) async {
    final context = key.currentContext;
    if (context == null) return;
    await Scrollable.ensureVisible(
      context,
      alignment: 0.35,
      duration: const Duration(milliseconds: 300),
    );
  }

  List<TourStep> _guideSteps() {
    TourStep step(GlobalKey key, String title, String body, IconData icon) =>
        TourStep(
          title: title,
          body: body,
          icon: icon,
          target: () => rectOf(key),
          reveal: () => _reveal(key),
        );
    final first = _guideShift;
    final on = first == null ? null : shiftText(first);
    return [
      step(
        _guideShiftKey,
        tr('Delivery time'),
        [
          tr('Turn on the times you want it to come.'),
          if (on != null && _drafts[first]!.enabled)
            tr('{shift} is on already.', {'shift': on}),
          if (_shifts.length > 1) tr('You can turn on more than one.'),
        ].join(' '),
        Icons.schedule,
      ),
      step(
        _guideQuantityKey,
        tr('How much'),
        tr('Tap − or + to choose how much comes each time.'),
        Icons.water_drop_outlined,
      ),
      step(
        _guideFrequencyKey,
        tr('How often'),
        tr('Every day, every other day, or only on the days you pick.'),
        Icons.repeat,
      ),
      step(
        _guideStartKey,
        tr('Start date'),
        tr('It starts on this day. Tap Change to start later.'),
        Icons.event_outlined,
      ),
      step(
        _guideSaveKey,
        tr('Save'),
        tr(
          'Tap Save when it looks right. We check each new subscription and send you a message when it is approved. Pause or change it any time from Subscriptions.',
        ),
        Icons.check_circle_outline,
      ),
    ];
  }

  void _endGuide() {
    setState(() => _guiding = false);
    markSubscriptionGuideSeen().catchError((Object _) {});
  }

  Widget _shiftCard(MilkDeliveryShift shift, _ShiftDraft draft) {
    final title = shiftText(shift);
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final dates = draft.randomDates.toList()..sort();

    return Card(
      margin: const EdgeInsets.only(bottom: 18),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _guided(
              shift,
              _guideShiftKey,
              SwitchListTile(
                key: Key('shift-${shift.name}'),
                contentPadding: EdgeInsets.zero,
                secondary: Icon(shiftIcon(shift), color: _brandGreen),
                title: Text(
                  tr('{shift} Delivery', {'shift': title}),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                subtitle: Text(
                  [
                    if (shift == MilkDeliveryShift.earlyMorning && _isMilk)
                      tr("Last evening's milk, kept cold overnight."),
                    draft.enabled ? tr('Enabled') : tr('Not selected'),
                  ].join('\n'),
                ),
                value: draft.enabled,
                activeTrackColor: const Color(0xFFE5F0D7),
                activeThumbColor: _brandGreen,
                onChanged: (enabled) {
                  setState(() => draft.enabled = enabled);
                  if (enabled && shift == MilkDeliveryShift.earlyMorning) {
                    widget.earlyMorningNote(context);
                  }
                },
              ),
            ),
            if (draft.enabled) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  shiftDeadlineText(shift),
                  style: const TextStyle(fontSize: 12, color: Colors.black54),
                ),
              ),
              if (shift == MilkDeliveryShift.earlyMorning && _isMilk) ...[
                const SizedBox(height: 8),
                const RawMilkNote(),
                const SizedBox(height: 8),
              ],
              const Divider(),
              const SizedBox(height: 12),
              Text(
                tr('Quantity per delivery'),
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              _guided(
                shift,
                _guideQuantityKey,
                Row(
                  children: [
                    IconButton.filledTonal(
                      key: Key('$title-less'),
                      onPressed: _previousQuantity(draft) != null
                          ? () => setState(
                              () =>
                                  draft.quantityMl = _previousQuantity(draft)!,
                            )
                          : null,
                      icon: const Icon(Icons.remove),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Text(
                        _quantityLabel(draft.quantityMl),
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    IconButton.filledTonal(
                      key: Key('$title-more'),
                      onPressed: _nextQuantity(draft) != null
                          ? () => setState(
                              () => draft.quantityMl = _nextQuantity(draft)!,
                            )
                          : null,
                      icon: const Icon(Icons.add),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              Text(
                tr('Delivery frequency'),
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              _guided(
                shift,
                _guideFrequencyKey,
                DropdownButtonFormField<MilkDeliveryFrequency>(
                  key: ValueKey('$title-${draft.frequency.name}'),
                  initialValue: draft.frequency,
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final f in _frequenciesFor(draft))
                      DropdownMenuItem(
                        value: f,
                        child: Text(switch (f) {
                          MilkDeliveryFrequency.daily => tr('Daily Delivery'),
                          MilkDeliveryFrequency.alternateDays => tr(
                            'Alternate Days',
                          ),
                          MilkDeliveryFrequency.selectedDays => tr(
                            'Selected Days',
                          ),
                          MilkDeliveryFrequency.randomDays => tr('Random Days'),
                        }),
                      ),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      setState(() => draft.frequency = value);
                    }
                  },
                ),
              ),
              if (!_offer.comesEveryDay)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    tr('{name} comes on {days}.', {
                      'name': _offer.name,
                      'days': _offerDaysText,
                    }),
                    key: Key('offer-days-${shift.name}'),
                    style: const TextStyle(fontSize: 12, color: Colors.black54),
                  ),
                ),
              if (draft.frequency == MilkDeliveryFrequency.selectedDays) ...[
                const SizedBox(height: 18),
                Text(tr('Choose weekdays')),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: List.generate(7, (index) {
                    final day = index + 1;
                    if (!_offer.weekdays.contains(day) &&
                        !(draft.originalFrequency ==
                                MilkDeliveryFrequency.selectedDays &&
                            draft.weekdays.contains(day))) {
                      return const SizedBox.shrink();
                    }
                    return FilterChip(
                      key: Key('day-${shift.name}-$day'),
                      label: Text(weekdays[index]),
                      selected: draft.weekdays.contains(day),
                      selectedColor: const Color(0xFFE5F0D7),
                      onSelected: (selected) => setState(() {
                        if (selected) {
                          draft.weekdays.add(day);
                        } else {
                          draft.weekdays.remove(day);
                        }
                      }),
                    );
                  }),
                ),
              ],
              if (draft.frequency != MilkDeliveryFrequency.randomDays)
                _guided(
                  shift,
                  _guideStartKey,
                  _StartDateRow(
                    key: Key('$title-start'),
                    start: draft.startDate,
                    onChange: () => _pickStart(draft),
                  ),
                ),
              // A running plan that ends (a trial week, or a set end):
              // the customer keeps it going here.
              if (_isEditing &&
                  draft.endDate != null &&
                  draft.frequency != MilkDeliveryFrequency.randomDays)
                _EndDateRow(
                  key: Key('$title-end'),
                  end: draft.endDate!,
                  productEnds: _offer.endsOn,
                  onKeepGoing: () => setState(() => draft.endDate = null),
                ),
              if (draft.frequency == MilkDeliveryFrequency.randomDays) ...[
                const SizedBox(height: 18),
                OutlinedButton.icon(
                  onPressed: () => _pickDate(draft),
                  icon: const Icon(Icons.calendar_month_outlined),
                  label: Text(tr('Add Delivery Date')),
                ),
                const SizedBox(height: 8),
                if (dates.isEmpty)
                  Text(
                    tr('No delivery dates selected.'),
                    style: TextStyle(color: Colors.black54),
                  ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: dates.map((date) {
                    return InputChip(
                      label: Text('${date.day}/${date.month}/${date.year}'),
                      onDeleted: () =>
                          setState(() => draft.randomDates.remove(date)),
                    );
                  }).toList(),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final totalMl = [
      for (final shift in _shifts)
        if (_drafts[shift]!.enabled) _drafts[shift]!.quantityMl,
    ].fold<int>(0, (sum, q) => sum + q);
    final shiftNames = _shifts.map(shiftText).toList();
    final shiftsHint = shiftNames.isEmpty
        ? tr('{name} is not delivered to your address at the moment.', {
            'name': _offer.name,
          })
        : shiftNames.length == 1
        ? tr('{shift} delivery.', {'shift': shiftNames.single})
        : tr('Choose {first} or {last}, or more than one.', {
            'first': shiftNames.sublist(0, shiftNames.length - 1).join(', '),
            'last': shiftNames.last,
          });
    // The guide starts once the delivery times are known (the form
    // does not move under it).
    if (_guidePending && !_checkingShifts) {
      _guidePending = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _guiding = true);
      });
    }
    return SiteScaffold(
      appBar: PageAppBar(
        title: Text(
          _isMilk
              ? (_isEditing
                    ? tr('Edit Milk Subscription')
                    : tr('Set Up Milk Subscription'))
              : (_isEditing
                    ? tr('Edit Subscription')
                    : tr('Set Up Subscription')),
        ),
        actions: [
          IconButton(
            key: const Key('setup-guide'),
            tooltip: tr('How it works'),
            icon: const Icon(Icons.help_outline),
            onPressed: _guiding || _checkingShifts
                ? null
                : () => setState(() => _guiding = true),
          ),
        ],
      ),
      body: Stack(
        children: [
          SafeArea(
            // All of the form is built (not a lazy list), so the guide can
            // scroll to any part of it.
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF5F8F0),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(
                      children: [
                        Icon(
                          _isMilk
                              ? Icons.water_drop_outlined
                              : Icons.shopping_basket_outlined,
                          size: 56,
                          color: _brandGreen,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          _offer.isPack && _offer.unitLabel.isNotEmpty
                              ? '${_offer.name} · ${_offer.unitLabel}'
                              : _offer.name,
                          key: const Key('setup-product'),
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.headlineSmall
                              ?.copyWith(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 8),
                        if (_priceLine() case final price?) ...[
                          const SizedBox(height: 6),
                          Text(
                            price,
                            key: const Key('setup-price'),
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: _brandGreen,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                        const SizedBox(height: 6),
                        Text(shiftsHint, textAlign: TextAlign.center),
                        if (_offer.endsOn != null) ...[
                          const SizedBox(height: 8),
                          Text(
                            tr('{name} subscriptions end on {date}.', {
                              'name': _offer.name,
                              'date': MaterialLocalizations.of(context)
                                  .formatMediumDate(_offer.endsOn!),
                            }),
                            key: const Key('setup-product-ends'),
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Color(0xFFB26A00)),
                          ),
                        ],
                        if (_isEditing) ...[
                          const SizedBox(height: 12),
                          Chip(
                            label: Text(tr('Editing Existing Subscription')),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  // Where the introductory offer is on, it is better
                  // than a week at the full price (2026-12-19).
                  if (_introOffer case final intro?)
                    Card(
                      margin: const EdgeInsets.only(bottom: 18),
                      color: const Color(0xFFFFF8E1),
                      child: ListTile(
                        key: const Key('setup-intro-offer'),
                        leading: const Icon(
                          Icons.card_giftcard_outlined,
                          color: Color(0xFFB26A00),
                        ),
                        title: Text(
                          intro.title,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Text(
                          tr(
                            'An offer for new customers at your home. Tap to get it.',
                          ),
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _openIntroOffer(intro),
                      ),
                    )
                  else if (_canTry)
                    Card(
                      margin: const EdgeInsets.only(bottom: 18),
                      color: const Color(0xFFFFF8E1),
                      child: SwitchListTile(
                        key: const Key('try-7-days'),
                        secondary: const Icon(
                          Icons.local_offer_outlined,
                          color: Color(0xFFB26A00),
                        ),
                        title: Text(
                          tr('Try for 7 days'),
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Text(
                          _trial
                              ? tr(
                                  'Deliveries stop by themselves after 7 days. Liked it? Tap "Keep it going" in Subscriptions.',
                                )
                              : tr('Not sure yet? Get one week, then decide.'),
                        ),
                        value: _trial,
                        activeThumbColor: const Color(0xFFB26A00),
                        onChanged: (on) => setState(() => _trial = on),
                      ),
                    ),
                  if (_checkingShifts)
                    Padding(
                      key: Key('setup-checking-shifts'),
                      padding: EdgeInsets.only(bottom: 18),
                      child: Column(
                        children: [
                          LinearProgressIndicator(color: _brandGreen),
                          SizedBox(height: 8),
                          Text(
                            tr('Checking delivery times for your address...'),
                            style: TextStyle(color: Colors.black54),
                          ),
                        ],
                      ),
                    ),
                  for (final shift in _shifts)
                    _shiftCard(shift, _drafts[shift]!),
                  if (_canOther) _otherCard(),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF5F8F0),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tr(
                            'Combined quantity when all chosen shifts deliver',
                          ),
                          style: TextStyle(color: Colors.black54),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          totalMl == 0 ? '-' : _quantityLabel(totalMl),
                          style: const TextStyle(
                            fontSize: 22,
                            color: _brandGreen,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          tr(
                            'Actual daily quantity depends on each shift schedule.',
                          ),
                          style: TextStyle(fontSize: 12, color: Colors.black54),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    key: _guideSaveKey,
                    onPressed: _isSaving || _checkingShifts || _shifts.isEmpty
                        ? null
                        : _saveMilkSubscription,
                    icon: Icon(
                      _isEditing
                          ? Icons.save_outlined
                          : Icons.check_circle_outline,
                    ),
                    label: Text(
                      _isSaving
                          ? tr('Saving...')
                          : (_isEditing
                                ? tr('Save Changes')
                                : _isMilk
                                ? tr('Save Milk Subscription')
                                : tr('Save Subscription')),
                    ),
                    style: FilledButton.styleFrom(
                      backgroundColor: _brandGreen,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Center(
                    child: Text(
                      tr('Pure • Natural • Delivered Fresh'),
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_guiding)
            Positioned.fill(
              child: AppTourOverlay(
                key: const Key('subscription-guide'),
                steps: _guideSteps(),
                doneLabel: tr('Got it'),
                onEnd: _endGuide,
              ),
            ),
        ],
      ),
    );
  }
}

/// "Starts on Mon, 16 Nov 2026 [Change]". A plan already running
/// shows when it started; that cannot be changed here.
class _StartDateRow extends StatelessWidget {
  const _StartDateRow({super.key, required this.start, required this.onChange});

  final DateTime start;
  final VoidCallback onChange;

  @override
  Widget build(BuildContext context) {
    final today = DateUtils.dateOnly(DateTime.now());
    final started = start.isBefore(today);
    final label = MaterialLocalizations.of(context).formatFullDate(start);
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Row(
        children: [
          const Icon(Icons.event_outlined),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  started ? tr('Started on') : tr('Starts on'),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(label),
                if (!started)
                  Text(
                    tr(
                      'Choose a later day to start later. Lists already fixed are not changed.',
                    ),
                    style: TextStyle(fontSize: 12, color: Colors.black54),
                  ),
              ],
            ),
          ),
          if (!started)
            TextButton(onPressed: onChange, child: Text(tr('Change'))),
        ],
      ),
    );
  }
}

/// "Ends on Sat, 14 Nov 2026 [Keep it going]": a trial week or a set
/// end. Keep it going removes the end (not past a product's own end).
class _EndDateRow extends StatelessWidget {
  const _EndDateRow({
    super.key,
    required this.end,
    required this.productEnds,
    required this.onKeepGoing,
  });

  final DateTime end;
  final DateTime? productEnds;
  final VoidCallback onKeepGoing;

  @override
  Widget build(BuildContext context) {
    final label = MaterialLocalizations.of(context).formatFullDate(end);
    final fixed = productEnds != null && !end.isBefore(productEnds!);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        children: [
          const Icon(Icons.event_busy_outlined),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr('Last delivery'),
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(label),
                if (fixed)
                  Text(
                    tr('This product is no longer offered after that day.'),
                    style: TextStyle(fontSize: 12, color: Colors.black54),
                  ),
              ],
            ),
          ),
          if (!fixed)
            TextButton(
              key: const Key('keep-going'),
              onPressed: onKeepGoing,
              child: Text(tr('Keep it going')),
            ),
        ],
      ),
    );
  }
}
