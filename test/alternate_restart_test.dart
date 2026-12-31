import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:sudhamrtam_customer_app/database/milk_database_service.dart';
import 'package:sudhamrtam_customer_app/database/milk_subscription_repository.dart';
import 'package:sudhamrtam_customer_app/features/milk_plan/vacation_days_screen.dart';
import 'package:sudhamrtam_customer_app/models/milk_subscription.dart';
import 'package:sudhamrtam_customer_app/models/milk_subscription_manager.dart';
import 'package:sudhamrtam_customer_app/models/upcoming_deliveries.dart';
import 'package:sudhamrtam_customer_app/services/milk_plan_api_client.dart';

/// Alternate days start again after a pause (owner decision
/// 2026-12-21): paused the 5th of 1, 3, 5, 7, the milk comes 6, 8, 10,
/// if the customer chooses. Made-up plans.
DateTime nov(int day) => DateTime(2026, 11, day);

/// Alternate days from Sunday 8 November: 8, 10, 12, 14, ...
final alternate = MilkShiftSchedule(
  shift: MilkDeliveryShift.morning,
  quantityMl: 1000,
  frequency: MilkDeliveryFrequency.alternateDays,
  startDate: nov(8),
);

MilkSubscription plan({
  List<DateTime> vacation = const [],
  List<DateTime> restarts = const [],
}) => MilkSubscription(
  id: 'a',
  productId: 'cow_milk',
  shiftSchedules: [alternate],
  quantity: 1,
  frequency: MilkDeliveryFrequency.alternateDays,
  startDate: nov(8),
  approval: 'approved',
  vacationDates: vacation,
  restartDates: restarts,
);

void main() {
  List<int> milkDays(MilkSubscription p) => [
    for (var d = 8; d <= 21; d++)
      if (upcomingDeliveriesOn([p], nov(d)).isNotEmpty) d,
  ];

  test('the same days as the server', () {
    expect(milkDays(plan()), [8, 10, 12, 14, 16, 18, 20]);
    // Keep my days: paused the 12th.
    expect(milkDays(plan(vacation: [nov(12)])), [8, 10, 14, 16, 18, 20]);
    // From the next day: 13, 15, 17.
    expect(milkDays(plan(vacation: [nov(12)], restarts: [nov(12)])), [
      8,
      10,
      13,
      15,
      17,
      19,
      21,
    ]);
    // Paused the 16th to the 18th: milk again on the 19th.
    expect(
      milkDays(
        plan(
          vacation: [nov(16), nov(17), nov(18)],
          restarts: [nov(16), nov(17), nov(18)],
        ),
      ),
      [8, 10, 12, 14, 19, 21],
    );
    // A past restart keeps counting after it left the vacation days.
    expect(milkDays(plan(restarts: [nov(12)])).where((d) => d > 12), [
      13,
      15,
      17,
      19,
      21,
    ]);
    expect(alternateFrom(alternate, nov(20), [nov(12)]), nov(13));
    expect(scheduleDeliversOn(alternate, nov(13)), isFalse);
  });

  test('the server JSON carries the restart days', () {
    final json = MilkPlanApiClient.planToJson(
      plan(vacation: [DateTime(2030, 1, 2)], restarts: [nov(12)]),
    );
    expect(json['restart_dates'], ['2026-11-12']);
    final back = MilkPlanApiClient.planFromJson({
      ...json,
      'restart_dates': ['2030-01-02', '2026-11-12'],
    });
    expect(back.restartDates, [nov(12), DateTime(2030, 1, 2)]);
    // Older servers send none.
    expect(
      MilkPlanApiClient.planFromJson({...json}..remove('restart_dates'))
          .restartDates,
      isEmpty,
    );
  });

  testWidgets('each pause asks when milk comes again', (tester) async {
    VacationChoice? saved;
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                saved = await Navigator.of(context).push<VacationChoice>(
                  MaterialPageRoute(
                    builder: (_) => VacationDaysScreen(
                      milkName: 'Cow Milk',
                      // Wednesday 11 November.
                      today: DateTime(2026, 11, 11, 9),
                      alternate: [alternate],
                      // An earlier pause stays.
                      initialRestarts: [nov(3)],
                    ),
                  ),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    Future<void> tap(String key) async {
      await tester.ensureVisible(find.byKey(Key(key)));
      await tester.tap(find.byKey(Key(key)));
      await tester.pumpAndSettle();
    }

    // The 14th, a milk day: from the 15th (the next day) at first.
    await tap('vacationDay-2026-11-14');
    expect(find.text('After 14 Nov, when should milk come?'), findsOneWidget);
    expect(find.text('From Sun 15 Nov'), findsOneWidget);
    expect(find.textContaining('(17 Nov, …)'), findsOneWidget);
    expect(find.text('Keep my days: Mon 16 Nov'), findsOneWidget);

    // The 19th (a milk day after the restart): keep my days, the 21st.
    await tap('vacationDay-2026-11-19');
    expect(find.text('From Fri 20 Nov'), findsOneWidget);
    expect(find.text('Keep my days: Sat 21 Nov'), findsOneWidget);
    await tap('vacationKeep-2026-11-19');

    // The 24th is no milk day then: nothing to choose.
    await tap('vacationDay-2026-11-24');
    expect(
      find.text('After 24 Nov: milk again on Wed 25 Nov.'),
      findsOneWidget,
    );

    await tap('vacationSave');
    expect(saved!.days, [nov(14), nov(19), nov(24)]);
    expect(saved!.restartDates, [nov(3), nov(14), nov(24)]);
  });

  testWidgets('no question for plans without alternate days', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: VacationDaysScreen(
          milkName: 'Cow Milk',
          today: DateTime(2026, 11, 11, 9),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('vacationDay-2026-11-14')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('vacationAfter-2026-11-14')), findsNothing);
  });

  group('on the phone', () {
    late Directory directory;
    late String path;

    setUpAll(sqfliteFfiInit);
    setUp(() async {
      directory = await Directory.systemTemp.createTemp('sudhamrtam_restart_');
      path = '${directory.path}${Platform.pathSeparator}milk.db';
      MilkDatabaseService.instance.configureForTesting(
        factory: databaseFactoryFfi,
        databasePath: path,
      );
    });
    tearDown(() async {
      await MilkDatabaseService.instance.close();
      MilkDatabaseService.instance.resetTestingConfiguration();
      await directory.delete(recursive: true);
    });

    test('the restart days are saved; past ones stay', () async {
      final manager = MilkSubscriptionManager();
      expect(await manager.addSubscription(plan()), isTrue);
      final later = DateTime(2030, 1, 5);
      expect(
        await manager.setVacationDates(
          'a',
          [later],
          restartDates: [nov(3), later],
        ),
        isTrue,
      );
      var loaded = await MilkSubscriptionRepository().loadSubscriptions();
      expect(loaded.single.restartDates, [nov(3), later]);

      // Vacation days saved without a choice keep the past restart,
      // and the one still chosen.
      expect(await manager.setVacationDates('a', [later]), isTrue);
      loaded = await MilkSubscriptionRepository().loadSubscriptions();
      expect(loaded.single.restartDates, [nov(3), later]);
      expect(await manager.setVacationDates('a', const []), isTrue);
      loaded = await MilkSubscriptionRepository().loadSubscriptions();
      expect(loaded.single.restartDates, [nov(3)]);
    });

    test('v26 to v27 keeps subscriptions and adds no restart days', () async {
      await MilkSubscriptionRepository().saveSubscription(
        plan(vacation: [nov(20)]),
      );
      await MilkDatabaseService.instance.close();
      final old = await databaseFactoryFfi.openDatabase(path);
      await old.execute(
        'ALTER TABLE milk_subscriptions DROP COLUMN restart_dates',
      );
      await old.setVersion(26);
      await old.close();

      final db = await MilkDatabaseService.instance.database;
      expect(await db.getVersion(), MilkDatabaseService.databaseVersion);
      final loaded = await MilkSubscriptionRepository().loadSubscriptions();
      expect(loaded.single.vacationDates, [nov(20)]);
      expect(loaded.single.restartDates, isEmpty);
    });
  });
}
