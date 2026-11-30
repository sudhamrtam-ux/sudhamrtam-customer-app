import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:sudhamrtam_customer_app/database/milk_database_service.dart';
import 'package:sudhamrtam_customer_app/features/milk_plan/milk_subscription_setup_screen.dart';
import 'package:sudhamrtam_customer_app/features/milk_plan/offered_shifts.dart';
import 'package:sudhamrtam_customer_app/models/customer_address.dart';
import 'package:sudhamrtam_customer_app/models/milk_subscription.dart';
import 'package:sudhamrtam_customer_app/services/catalog_api_client.dart';

/// Shift switches per society (owner decisions 2026-11-30,
/// docs/SHIFT_SWITCHES.md): e.g. Evening off at Praneeth Pranav Flora.
const early = MilkDeliveryShift.earlyMorning;
const morning = MilkDeliveryShift.morning;
const evening = MilkDeliveryShift.evening;

CustomerAddress address({
  String id = 'a1',
  String? areaId = 'nizampet',
  String? societyId,
  bool isHouse = false,
  bool isDefault = true,
}) {
  final now = DateTime(2026, 11, 30);
  return CustomerAddress(
    id: id,
    customerId: 'local_customer',
    areaId: areaId,
    label: 'Home',
    recipientName: 'Test Person',
    phoneNumber: '9876543210',
    addressLine1: 'Road 4',
    landmark: '',
    city: 'Hyderabad',
    state: 'Telangana',
    postalCode: '500090',
    isDefault: isDefault,
    societyId: societyId,
    isHouse: isHouse,
    createdAt: now,
    updatedAt: now,
  );
}

const areas = [
  DeliveryArea(id: 'nizampet', name: 'Nizampet', shifts: {early, morning}),
];
const societies = [
  SocietyChoice(id: 'flora', name: 'Praneeth Pranav Flora', shifts: {morning}),
  SocietyChoice(id: 'other', name: 'Other Society'),
];

MilkSubscription plan(List<MilkDeliveryShift> shifts) {
  final start = DateTime(2026, 11, 1);
  return MilkSubscription(
    id: 'p1',
    productId: 'cow_milk',
    shiftSchedules: [
      for (final shift in shifts)
        MilkShiftSchedule(
          shift: shift,
          quantityMl: 1000,
          frequency: MilkDeliveryFrequency.daily,
          startDate: start,
        ),
    ],
    quantity: 1,
    frequency: MilkDeliveryFrequency.daily,
    startDate: start,
  );
}

void main() {
  group('the server\'s shifts lists', () {
    test('missing, empty or unknown means every shift is on', () {
      expect(parseOfferedShifts(null), isNull);
      expect(parseOfferedShifts(<String>[]), isNull);
      expect(parseOfferedShifts(['night']), isNull);
      expect(parseOfferedShifts('morning'), isNull);
    });

    test('server names, unknown ones ignored', () {
      expect(parseOfferedShifts(['early_morning', 'morning', 'night']), {
        early,
        morning,
      });
    });
  });

  group('which switches an address follows', () {
    // The owner makes each society its own area (2026-11-30): the
    // area's switches apply to everyone there.
    test('the area applies to everyone in it', () {
      for (final a in [
        address(),
        address(societyId: 'other'),
        address(societyId: 'gone'),
        address(societyId: 'flora', isHouse: true),
      ]) {
        expect(
          shiftsOfferedAt(a, areas: areas, societies: societies),
          {early, morning},
        );
      }
    });

    test('a listed society can only switch more off', () {
      // Area: early morning and morning; Flora: morning only.
      expect(
        shiftsOfferedAt(
          address(societyId: 'flora'),
          areas: areas,
          societies: societies,
        ),
        {morning},
      );
      // A society cannot switch on what its area has off.
      expect(
        shiftsOfferedAt(
          address(societyId: 'all'),
          areas: areas,
          societies: const [
            SocietyChoice(id: 'all', name: 'All', shifts: {early, morning, evening}),
          ],
        ),
        {early, morning},
      );
      // An area that sends no switches: the society's.
      expect(
        shiftsOfferedAt(
          address(areaId: 'open', societyId: 'flora'),
          areas: const [DeliveryArea(id: 'open', name: 'Open')],
          societies: societies,
        ),
        {morning},
      );
    });

    test('an unknown area: every shift', () {
      expect(
        shiftsOfferedAt(
          address(areaId: 'elsewhere', societyId: 'flora'),
          areas: areas,
          societies: societies,
        ),
        isNull,
      );
    });

    test('the milk address: the default one', () async {
      final got = await offeredMilkShifts(
        loadAddresses: () async => [
          address(id: 'office', isDefault: false),
          address(id: 'home', societyId: 'flora'),
        ],
        fetchAreas: () async => areas,
        fetchSocieties: (areaId) async => societies,
      );
      expect(got, {morning});
    });

    test('offline, no address or no area: every shift shows', () async {
      Future<List<DeliveryArea>> offline() async =>
          throw const CatalogApiException('offline');
      expect(
        await offeredMilkShifts(
          loadAddresses: () async => [address(societyId: 'flora')],
          fetchAreas: offline,
          fetchSocieties: (areaId) async => societies,
        ),
        isNull,
      );
      expect(
        await offeredMilkShifts(
          loadAddresses: () async => [],
          fetchAreas: () async => areas,
          fetchSocieties: (areaId) async => societies,
        ),
        isNull,
      );
      expect(
        await offeredMilkShifts(
          loadAddresses: () async => [address(areaId: null)],
          fetchAreas: () async => areas,
          fetchSocieties: (areaId) async => societies,
        ),
        isNull,
      );
    });

    test('a server that never answers: every shift shows', () async {
      expect(
        await offeredMilkShifts(
          loadAddresses: () async => [address()],
          fetchAreas: () => Completer<List<DeliveryArea>>().future,
          fetchSocieties: (areaId) async => societies,
          timeout: const Duration(milliseconds: 50),
        ),
        isNull,
      );
    });
  });

  group('the subscription screen', () {
    late Directory directory;

    setUpAll(sqfliteFfiInit);

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('sudhamrtam_shifts_');
      MilkDatabaseService.instance.configureForTesting(
        factory: databaseFactoryFfi,
        databasePath: '${directory.path}${Platform.pathSeparator}milk.db',
      );
    });

    tearDown(() async {
      await MilkDatabaseService.instance.close();
      MilkDatabaseService.instance.resetTestingConfiguration();
      await directory.delete(recursive: true);
    });

    Future<void> open(
      WidgetTester tester, {
      required OfferedShiftsLookup offered,
      MilkSubscription? existing,
    }) async {
      tester.view.physicalSize = const Size(1080, 6000);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.runAsync(() => MilkDatabaseService.instance.database);
      await tester.pumpWidget(
        MaterialApp(
          home: MilkSubscriptionSetupScreen(
            productName: 'Cow Milk',
            existingSubscription: existing,
            offeredShifts: offered,
            checkAddress: (_) async => true,
          ),
        ),
      );
      await tester.pump();
    }

    Finder card(MilkDeliveryShift shift) =>
        find.byKey(Key('shift-${shift.name}'));

    bool switchedOn(WidgetTester tester, MilkDeliveryShift shift) =>
        tester.widget<SwitchListTile>(card(shift)).value;

    testWidgets('Evening off at Flora: a new customer does not see it', (
      tester,
    ) async {
      await open(tester, offered: () async => {morning});
      expect(card(morning), findsOneWidget);
      expect(card(evening), findsNothing);
      expect(card(early), findsNothing);
      expect(switchedOn(tester, morning), isTrue);
      expect(find.text('Morning delivery.'), findsOneWidget);
    });

    testWidgets('Morning off: the new plan starts on what is offered', (
      tester,
    ) async {
      await open(tester, offered: () async => {evening});
      expect(card(morning), findsNothing);
      expect(switchedOn(tester, evening), isTrue);
    });

    testWidgets('an existing Evening customer keeps seeing Evening', (
      tester,
    ) async {
      await open(
        tester,
        offered: () async => {morning},
        existing: plan([evening]),
      );
      expect(card(evening), findsOneWidget);
      expect(switchedOn(tester, evening), isTrue);
    });

    testWidgets('a stopped Evening cannot be added back', (tester) async {
      await open(
        tester,
        offered: () async => {morning},
        existing: plan([morning]),
      );
      expect(card(morning), findsOneWidget);
      expect(card(evening), findsNothing);
    });

    testWidgets('unknown (offline, old server): every shift shows', (
      tester,
    ) async {
      await open(tester, offered: () async => null);
      for (final shift in MilkDeliveryShift.values) {
        expect(card(shift), findsOneWidget);
      }
    });

    testWidgets('Save waits until the delivery times are known', (
      tester,
    ) async {
      final answer = Completer<Set<MilkDeliveryShift>?>();
      await open(tester, offered: () => answer.future);
      expect(find.byKey(const Key('setup-checking-shifts')), findsOneWidget);
      FilledButton save() => tester.widget<FilledButton>(
        find.ancestor(
          of: find.text('Save Milk Subscription'),
          matching: find.byWidgetPredicate((w) => w is FilledButton),
        ),
      );
      expect(save().onPressed, isNull);

      answer.complete({morning});
      await tester.pump();
      expect(find.byKey(const Key('setup-checking-shifts')), findsNothing);
      expect(save().onPressed, isNotNull);
    });
  });
}
