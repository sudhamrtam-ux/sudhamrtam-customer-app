import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:sudhamrtam_customer_app/app/sudhamrtam_app.dart';
import 'package:sudhamrtam_customer_app/database/milk_database_service.dart';
import 'package:sudhamrtam_customer_app/features/milk_plan/milk_plan_screen.dart';
import 'package:sudhamrtam_customer_app/models/milk_subscription.dart';

/// Vacation with several subscriptions (owner decision 2026-12-25):
/// nobody is at home, so the app asks whether all milk stops.
void main() {
  late Directory directory;

  MilkSubscription plan(String id, String productId) {
    final start = DateTime(2026, 11, 1);
    return MilkSubscription(
      id: id,
      productId: productId,
      shiftSchedules: [
        MilkShiftSchedule(
          shift: MilkDeliveryShift.morning,
          quantityMl: 500,
          frequency: MilkDeliveryFrequency.daily,
          startDate: start,
        ),
      ],
      quantity: 1,
      frequency: MilkDeliveryFrequency.daily,
      startDate: start,
      approval: 'approved',
    );
  }

  setUpAll(sqfliteFfiInit);
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('sudhamrtam_vac_');
    MilkDatabaseService.instance.configureForTesting(
      factory: databaseFactoryFfi,
      databasePath: '${directory.path}${Platform.pathSeparator}x.db',
    );
  });
  tearDown(() async {
    await MilkDatabaseService.instance.close();
    MilkDatabaseService.instance.resetTestingConfiguration();
    await directory.delete(recursive: true);
  });

  /// Tomorrow: the first day vacation can be chosen.
  final now = DateTime.now();
  final day = DateTime(now.year, now.month, now.day + 1);
  final key =
      '${day.year}-${day.month.toString().padLeft(2, '0')}-'
      '${day.day.toString().padLeft(2, '0')}';

  /// Waits until [done] (a result, not a fixed time: the full run is
  /// slow), at most about 5 seconds.
  Future<void> settle(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 250 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  /// Opens Pause → Going on vacation on the buffalo card, picks
  /// tomorrow and saves.
  Future<void> pickTomorrow(WidgetTester tester) async {
    tester.view.physicalSize = const Size(412, 3000) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() => MilkDatabaseService.instance.database);
    await sudhamrtamMilkSubscriptions.loadSavedSubscriptions([
      plan('b1', 'buffalo_milk'),
      plan('c1', 'cow_milk'),
    ]);
    await tester.pumpWidget(const MaterialApp(home: MilkPlanScreen()));
    final card = find.byKey(const ValueKey('milk_buffalo_milk'));
    await settle(tester, () => card.evaluate().isNotEmpty);
    await tester.tap(
      find.descendant(of: card, matching: find.byKey(const Key('planPause'))),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pauseVacation')));
    await tester.pumpAndSettle();
    // On the last day of a month the calendar opens on the next month.
    if (find.byKey(Key('vacationDay-$key')).evaluate().isEmpty) {
      await tester.tap(find.byKey(const Key('vacationNextMonth')));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byKey(Key('vacationDay-$key')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('vacationSave')));
    await tester.pumpAndSettle();
  }

  bool away(String id) => sudhamrtamMilkSubscriptions.subscriptions
      .firstWhere((p) => p.id == id)
      .isVacationDay(day);

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(sudhamrtamMilkSubscriptions.forgetAll);
  }

  testWidgets('Stop all: the other subscription stops too', (tester) async {
    await pickTomorrow(tester);
    expect(find.byKey(const Key('askAllSubscriptions')), findsOneWidget);
    expect(find.text('Nobody at home?'), findsOneWidget);
    expect(find.textContaining('You also get Cow Milk'), findsOneWidget);
    await tester.tap(find.byKey(const Key('allSubscriptions')));
    await settle(tester, () => away('b1') && away('c1'));
    expect(away('b1'), isTrue);
    expect(away('c1'), isTrue);
    expect(find.textContaining('for all your subscriptions'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('Only this one: the other still comes', (tester) async {
    await pickTomorrow(tester);
    await tester.tap(find.byKey(const Key('onlyThisSubscription')));
    await settle(tester, () => away('b1'));
    expect(away('b1'), isTrue);
    expect(away('c1'), isFalse);
    await finish(tester);
  });

  // Owner 2026-12-27: the vacation went on a subscription that starts
  // later, so "Only this one" left the other milk coming. The app now
  // says so and offers to stop the other one.
  Future<void> pickTomorrowOnLaterCow(WidgetTester tester) async {
    tester.view.physicalSize = const Size(412, 3000) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() => MilkDatabaseService.instance.database);
    final later = DateTime(day.year, day.month, day.day + 5);
    final cow = plan('c1', 'cow_milk');
    await sudhamrtamMilkSubscriptions.loadSavedSubscriptions([
      plan('b1', 'buffalo_milk'),
      cow.copyWith(
        startDate: later,
        shiftSchedules: [
          for (final s in cow.shiftSchedules) s.copyWith(startDate: later),
        ],
      ),
    ]);
    await tester.pumpWidget(const MaterialApp(home: MilkPlanScreen()));
    final card = find.byKey(const ValueKey('milk_cow_milk'));
    await settle(tester, () => card.evaluate().isNotEmpty);
    await tester.tap(
      find.descendant(of: card, matching: find.byKey(const Key('planPause'))),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pauseVacation')));
    await tester.pumpAndSettle();
    // On the last day of a month the calendar opens on the next month.
    if (find.byKey(Key('vacationDay-$key')).evaluate().isEmpty) {
      await tester.tap(find.byKey(const Key('vacationNextMonth')));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byKey(Key('vacationDay-$key')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('vacationSave')));
    await tester.pumpAndSettle();
  }

  testWidgets('vacation on a plan not started yet: offers to stop the other', (
    tester,
  ) async {
    await pickTomorrowOnLaterCow(tester);
    expect(find.byKey(const Key('askAllSubscriptions')), findsOneWidget);
    expect(find.text('No Cow Milk on these days anyway'), findsOneWidget);
    expect(find.textContaining('changes nothing'), findsOneWidget);
    expect(
      find.textContaining('Buffalo Milk still comes on these days.'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('allSubscriptions')));
    await settle(tester, () => away('b1') && away('c1'));
    expect(away('b1'), isTrue);
    await finish(tester);
  });

  // Pause until I resume, and Resume (owner decision 2026-12-25): the
  // same question as for vacation days.
  MilkSubscriptionStatus status(String id) => sudhamrtamMilkSubscriptions
      .subscriptions
      .firstWhere((p) => p.id == id)
      .status;

  Future<void> open(WidgetTester tester, List<MilkSubscription> plans) async {
    tester.view.physicalSize = const Size(412, 3000) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() => MilkDatabaseService.instance.database);
    await sudhamrtamMilkSubscriptions.loadSavedSubscriptions(plans);
    await tester.pumpWidget(const MaterialApp(home: MilkPlanScreen()));
    final card = find.byKey(const ValueKey('milk_buffalo_milk'));
    await settle(tester, () => card.evaluate().isNotEmpty);
    await tester.tap(
      find.descendant(of: card, matching: find.byKey(const Key('planPause'))),
    );
    await tester.pumpAndSettle();
  }

  Future<void> pauseUntilResumed(WidgetTester tester) async {
    await open(tester, [plan('b1', 'buffalo_milk'), plan('c1', 'cow_milk')]);
    await tester.tap(find.byKey(const Key('pauseUntilResumed')));
    await tester.pumpAndSettle();
  }

  const paused = MilkSubscriptionStatus.paused;
  const active = MilkSubscriptionStatus.active;

  testWidgets('Pause all: every subscription pauses', (tester) async {
    await pauseUntilResumed(tester);
    expect(find.byKey(const Key('askAllSubscriptions')), findsOneWidget);
    expect(find.text('Pause all your milk?'), findsOneWidget);
    expect(find.textContaining('You also get Cow Milk'), findsOneWidget);
    await tester.tap(find.byKey(const Key('allSubscriptions')));
    await settle(
      tester,
      () => status('b1') == paused && status('c1') == paused,
    );
    expect(status('b1'), paused);
    expect(status('c1'), paused);
    expect(find.text('All your milk subscriptions paused.'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('Pause, only this one: the other still comes', (tester) async {
    await pauseUntilResumed(tester);
    await tester.tap(find.byKey(const Key('onlyThisSubscription')));
    await settle(tester, () => status('b1') == paused);
    expect(status('b1'), paused);
    expect(status('c1'), active);
    await finish(tester);
  });

  testWidgets('Resume all: both paused ones start again', (tester) async {
    await open(tester, [
      plan('b1', 'buffalo_milk').copyWith(status: paused),
      plan('c1', 'cow_milk').copyWith(status: paused),
    ]);
    expect(find.text('Resume all your milk?'), findsOneWidget);
    expect(find.textContaining('Cow Milk is also paused'), findsOneWidget);
    await tester.tap(find.byKey(const Key('allSubscriptions')));
    await settle(
      tester,
      () => status('b1') == active && status('c1') == active,
    );
    expect(status('b1'), active);
    expect(status('c1'), active);
    await finish(tester);
  });

  testWidgets('one subscription: no question', (tester) async {
    await open(tester, [plan('b1', 'buffalo_milk')]);
    await tester.tap(find.byKey(const Key('pauseUntilResumed')));
    await tester.pump();
    expect(find.byKey(const Key('askAllSubscriptions')), findsNothing);
    await settle(tester, () => status('b1') == paused);
    expect(status('b1'), paused);
    await finish(tester);
  });
}
