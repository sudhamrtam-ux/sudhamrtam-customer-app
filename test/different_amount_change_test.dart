import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:sudhamrtam_customer_app/app/sudhamrtam_app.dart';
import 'package:sudhamrtam_customer_app/database/milk_database_service.dart';
import 'package:sudhamrtam_customer_app/features/milk_plan/milk_subscription_setup_screen.dart';
import 'package:sudhamrtam_customer_app/models/milk_subscription.dart';

/// A different amount on some days (owner decisions 2026-12-31):
/// changing a running daily subscription. Its own file: run after the
/// other form test's save in one file, its save never finished (1 Jan
/// 2027), so each saving test starts with a fresh app.
const m = MilkDeliveryShift.morning;

void main() {
  group('the form, changing', () {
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

    testWidgets('a running daily subscription keeps the usual days', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 6000);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final today = DateUtils.dateOnly(DateTime.now());
      final running = MilkSubscription(
        id: 'running',
        productId: 'buffalo_milk',
        shiftSchedules: [
          MilkShiftSchedule(
            shift: m,
            quantityMl: 500,
            frequency: MilkDeliveryFrequency.daily,
            startDate: today,
          ),
        ],
        quantity: 1,
        frequency: MilkDeliveryFrequency.daily,
        startDate: today,
      );
      await tester.runAsync(
        () => sudhamrtamMilkSubscriptions.addSubscription(running),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: MilkSubscriptionSetupScreen(existingSubscription: running),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('other-days')));
      await tester.pumpAndSettle();
      // Only Sunday.
      await tester.tap(find.byKey(const Key('other-day-6')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save Changes'));
      await waitUntil(
        tester,
        () =>
            !sudhamrtamMilkSubscriptions.isWriting &&
            sudhamrtamMilkSubscriptions.plansFor('buffalo_milk').length == 2,
      );
      final plans = sudhamrtamMilkSubscriptions.plansFor('buffalo_milk');
      expect(plans.first.id, 'running');
      expect(
        [
          for (final p in plans)
            for (final s in p.shiftSchedules)
              '${s.quantityMl} ${s.selectedWeekdays.join()} '
                  '${s.startDate == today ? 'today' : 'later'}',
        ],
        ['500 123456 today', '1500 7 later'],
      );
    });
  });
}
