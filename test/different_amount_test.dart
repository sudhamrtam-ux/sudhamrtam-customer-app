import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:sudhamrtam_customer_app/app/sudhamrtam_app.dart';
import 'package:sudhamrtam_customer_app/database/milk_database_service.dart';
import 'package:sudhamrtam_customer_app/features/milk_plan/milk_plan_merge_dialog.dart';
import 'package:sudhamrtam_customer_app/features/milk_plan/milk_plan_screen.dart';
import 'package:sudhamrtam_customer_app/features/milk_plan/milk_subscription_setup_screen.dart';
import 'package:sudhamrtam_customer_app/models/milk_plan_merge.dart';
import 'package:sudhamrtam_customer_app/models/milk_subscription.dart';

/// A different amount on some days (owner decisions 2026-12-31): the
/// same milk at the same time in two subscriptions whose chosen
/// weekdays never meet, e.g. 0.5 L Monday to Friday, 1.5 L at the
/// weekend.
const m = MilkDeliveryShift.morning;
const weekdays = [1, 2, 3, 4, 5];
const weekend = [6, 7];

MilkShiftSchedule days(int ml, List<int>? on) => MilkShiftSchedule(
  shift: m,
  quantityMl: ml,
  frequency: on == null
      ? MilkDeliveryFrequency.daily
      : MilkDeliveryFrequency.selectedDays,
  selectedWeekdays: on ?? const [],
  startDate: DateTime(2026, 11, 8),
);

MilkSubscription plan(String id, MilkShiftSchedule s) => MilkSubscription(
  id: id,
  productId: 'buffalo_milk',
  shiftSchedules: [s],
  quantity: 1,
  frequency: MilkDeliveryFrequency.daily,
  startDate: s.startDate,
);

void main() {
  test('weekdays in words: runs of three or more as from–to', () {
    expect(weekdaysText(weekdays), 'Mon–Fri');
    expect(weekdaysText([7, 6]), 'Sat, Sun');
    expect(weekdaysText([1, 3, 5]), 'Mon, Wed, Fri');
    expect(deliveryDaysText(days(500, weekdays)), 'on Mon–Fri');
  });

  test('days that never meet: chosen weekdays with none in common', () {
    expect(neverSameDay(days(500, weekdays), days(1500, weekend)), isTrue);
    expect(neverSameDay(days(500, weekdays), days(1500, [5, 6])), isFalse);
    expect(neverSameDay(days(500, null), days(1500, weekend)), isFalse);
  });

  test('a weekend subscription next to a weekday one is not merged', () {
    final mine = [plan('a', days(500, weekdays))];
    final changes = planNewSubscription(mine, plan('b', days(1500, weekend)));
    expect(changes.mergesIntoExisting, isFalse);
    expect(changes.shifts.single.kind, ShiftMergeKind.newPlan);
    // Every day, or days that meet, still are.
    expect(
      planNewSubscription(mine, plan('c', days(1500, [5, 6]))).isPossible,
      isFalse,
    );
    // No "two subscriptions deliver in the same shift" warning.
    expect(
      combineSharedShifts([...mine, plan('b', days(1500, weekend))]),
      isNull,
    );
    expect(
      combineSharedShifts([
        ...mine,
        plan('c', days(1000, [5, 6])),
      ]),
      isNotNull,
    );
  });

  test('the card total: the litres of each day', () {
    expect(
      milkTotalText([
        plan('a', days(500, weekdays)),
        plan('b', days(1500, weekend)),
      ]),
      'Total: 0.50 L Mon–Fri, 1.50 L Sat, Sun',
    );
  });

  group('the form', () {
    late Directory directory;

    // One database for the group: the app's shared subscription list
    // stays in memory between tests, so the database is not reopened.
    setUpAll(() async {
      sqfliteFfiInit();
      directory = await Directory.systemTemp.createTemp('sudhamrtam_amount_');
      MilkDatabaseService.instance.configureForTesting(
        factory: databaseFactoryFfi,
        databasePath: '${directory.path}${Platform.pathSeparator}milk.db',
      );
    });

    tearDownAll(() async {
      await MilkDatabaseService.instance.close();
      MilkDatabaseService.instance.resetTestingConfiguration();
      await directory.delete(recursive: true);
    });

    /// SQLite runs outside the test clock: real waiting with frames
    /// until [done] (up to about 10 seconds).
    Future<void> waitUntil(WidgetTester tester, bool Function() done) async {
      for (var i = 0; i < 500 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
    }

    testWidgets('daily milk saved as two subscriptions', (tester) async {
      tester.view.physicalSize = const Size(1080, 6000);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(
          home: MilkSubscriptionSetupScreen(productName: 'Cow Milk'),
        ),
      );
      await tester.pumpAndSettle();

      // 1 L every morning; a different amount on Saturday and Sunday.
      expect(find.byKey(const Key('other-days')), findsOneWidget);
      await tester.tap(find.byKey(const Key('other-days')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('other-qty-morning')), findsOneWidget);
      expect(
        find.text(
          'Saved as two subscriptions:\nMorning: 1.00 L Mon–Fri, 2.00 L Sat, Sun',
        ),
        findsOneWidget,
      );

      // Every day chosen: cannot save.
      for (var d = 1; d <= 5; d++) {
        await tester.tap(find.byKey(Key('other-day-$d')));
      }
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save Milk Subscription'));
      await tester.pumpAndSettle();
      expect(
        find.text('Leave at least one day for your usual amount.'),
        findsOneWidget,
      );
      for (var d = 1; d <= 5; d++) {
        await tester.tap(find.byKey(Key('other-day-$d')));
      }
      await tester.pumpAndSettle();

      await tester.tap(find.text('Save Milk Subscription'));
      await waitUntil(
        tester,
        () =>
            !sudhamrtamMilkSubscriptions.isWriting &&
            sudhamrtamMilkSubscriptions.plansFor('cow_milk').length == 2,
      );
      final plans = sudhamrtamMilkSubscriptions.plansFor('cow_milk');
      expect(
        [
          for (final p in plans)
            for (final s in p.shiftSchedules)
              '${s.shift.name} ${s.quantityMl} ${s.frequency.name} '
                  '${s.selectedWeekdays.join()}',
        ],
        ['morning 1000 selectedDays 12345', 'morning 2000 selectedDays 67'],
      );
    });

    testWidgets('only with daily milk', (tester) async {
      tester.view.physicalSize = const Size(1080, 6000);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        const MaterialApp(
          home: MilkSubscriptionSetupScreen(productName: 'Cow Milk'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('other-days')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('Morning-daily')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Alternate Days').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('other-days')), findsNothing);
    });
  });
}
