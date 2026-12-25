import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:sudhamrtam_customer_app/app/sudhamrtam_app.dart';
import 'package:sudhamrtam_customer_app/database/milk_database_service.dart';
import 'package:sudhamrtam_customer_app/features/milk_plan/milk_plan_screen.dart';
import 'package:sudhamrtam_customer_app/models/milk_subscription.dart';
import 'package:sudhamrtam_customer_app/services/milk_bill_api_client.dart';

/// The Subscriptions page shows the month's deliveries itself (owner
/// request 2026-12-22): with a subscription, My subscriptions, then My
/// deliveries, then starting a new one; without one, as before.
void main() {
  late Directory directory;

  MilkSubscription plan(
    String id, {
    MilkSubscriptionStatus status = MilkSubscriptionStatus.active,
  }) {
    final start = DateTime(2026, 11, 8);
    return MilkSubscription(
      id: id,
      productId: 'buffalo_milk',
      shiftSchedules: [
        MilkShiftSchedule(
          shift: MilkDeliveryShift.morning,
          quantityMl: 1000,
          frequency: MilkDeliveryFrequency.daily,
          startDate: start,
        ),
      ],
      quantity: 1,
      frequency: MilkDeliveryFrequency.daily,
      startDate: start,
      status: status,
      approval: 'approved',
    );
  }

  MilkBillApiClient api() => MilkBillApiClient(
    baseUrl: 'https://api.test',
    token: () => 'tok',
    httpClient: MockClient((request) async {
      if (request.url.path == '/v1/milk-deliveries') {
        return http.Response(
          jsonEncode({
            'month': request.url.queryParameters['month'],
            'deliveries': <Object>[],
            'totals': {
              'delivered': 0,
              'not_delivered': 0,
              'paused': 0,
              'not_marked': 0,
              'delivered_ml': 0,
              'amount_paise': 0,
            },
            'bill': null,
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return http.Response('{}', 404);
    }),
  );

  setUpAll(sqfliteFfiInit);
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('sudhamrtam_subs_');
    MilkDatabaseService.instance.configureForTesting(
      factory: databaseFactoryFfi,
      databasePath: '${directory.path}${Platform.pathSeparator}x.db',
    );
  });
  tearDown(() async {
    sudhamrtamMilkBills = null;
    await MilkDatabaseService.instance.close();
    MilkDatabaseService.instance.resetTestingConfiguration();
    await directory.delete(recursive: true);
  });

  Future<void> show(
    WidgetTester tester,
    Size size,
    List<MilkSubscription> plans,
  ) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() => MilkDatabaseService.instance.database);
    await sudhamrtamMilkSubscriptions.loadSavedSubscriptions(plans);
    await tester.pumpWidget(const MaterialApp(home: MilkPlanScreen()));
    for (var i = 0; i < 50; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    // The app's one plan list, empty again for the next test.
    await tester.runAsync(sudhamrtamMilkSubscriptions.forgetAll);
  }

  double top(WidgetTester tester, String text) =>
      tester.getTopLeft(find.text(text)).dy;

  // The compact page (owner redesign 2026-12-25): the month, the
  // subscriptions, then the calendar; a new one from the top button.
  testWidgets('a phone with a subscription: month, plans, calendar', (
    tester,
  ) async {
    sudhamrtamMilkBills = api();
    await show(tester, const Size(412, 4000), [plan('p1')]);
    expect(find.byKey(const Key('myDeliveries')), findsOneWidget);
    expect(find.byKey(const Key('openMilkBills')), findsOneWidget);
    // A phone: the two buttons side by side under the title, then the
    // subscriptions line, all above the month.
    final bills = tester.getRect(find.byKey(const Key('openMilkBills')));
    final add = tester.getRect(find.byKey(const Key('newSubscription')));
    expect(bills.right, lessThan(add.left));
    expect(bills.top, greaterThan(top(tester, 'Subscriptions')));
    final strip = tester.getRect(find.byKey(const Key('subscriptionsStrip')));
    expect(strip.top, greaterThan(add.bottom));
    expect(
      strip.bottom,
      lessThan(tester.getTopLeft(find.byKey(const Key('calendarTotals'))).dy),
    );
    // The old small link is gone, and so are the tiles.
    expect(find.byKey(const Key('openDeliveryCalendar')), findsNothing);
    expect(find.byKey(const Key('deliveryOptions')), findsNothing);
    expect(find.text('Start a new subscription'), findsNothing);
    expect(
      tester.getTopLeft(find.byKey(const Key('calendarTotals'))).dy,
      lessThan(top(tester, 'My subscriptions')),
    );
    expect(
      top(tester, 'My subscriptions'),
      lessThan(top(tester, 'My deliveries')),
    );
    expect(tester.takeException(), isNull);

    // "+ New subscription": the products in a sheet.
    await tester.tap(find.byKey(const Key('newSubscription')));
    await tester.pumpAndSettle();
    expect(find.text('Start a new subscription'), findsOneWidget);
    expect(find.byKey(const Key('startPlan-Buffalo Milk')), findsOneWidget);
    expect(find.byKey(const Key('startPlan-Cow Milk')), findsOneWidget);
    await finish(tester);
  });

  testWidgets('a computer: the month and plans left, the calendar right', (
    tester,
  ) async {
    sudhamrtamMilkBills = api();
    await show(tester, const Size(1440, 3000), [plan('p1')]);
    expect(find.byKey(const Key('milkPlanWide')), findsOneWidget);
    final deliveries = tester.getRect(find.byKey(const Key('myDeliveries')));
    final month = tester.getRect(find.byKey(const Key('calendarTotals')));
    expect(month.right, lessThan(deliveries.left));
    expect(top(tester, 'My subscriptions'), greaterThan(month.bottom - 1));
    expect(find.byKey(const Key('newSubscription')), findsOneWidget);
    // Milk bills beside New subscription at the top, then the line of
    // what the customer has (owner 25 Dec 2026).
    final bills = tester.getRect(find.byKey(const Key('openMilkBills')));
    final add = tester.getRect(find.byKey(const Key('newSubscription')));
    expect(bills.right, lessThan(add.left));
    expect((bills.center.dy - add.center.dy).abs(), lessThan(2));
    final strip = tester.getRect(find.byKey(const Key('subscriptionsStrip')));
    expect(strip.top, greaterThan(add.bottom));
    expect(strip.bottom, lessThan(month.top));
    expect(tester.takeException(), isNull);
    await finish(tester);
  });

  testWidgets('no subscription, or only cancelled ones: as before', (
    tester,
  ) async {
    sudhamrtamMilkBills = api();
    await show(tester, const Size(412, 4000), [
      plan('p1', status: MilkSubscriptionStatus.cancelled),
    ]);
    expect(find.byKey(const Key('myDeliveries')), findsNothing);
    // No button: the product tiles are on the page.
    expect(find.byKey(const Key('newSubscription')), findsNothing);
    expect(
      top(tester, 'Start a new subscription'),
      lessThan(top(tester, 'My subscriptions')),
    );
    await finish(tester);
  });

  testWidgets('not signed in to Sudhamrtam: no deliveries', (tester) async {
    await show(tester, const Size(412, 4000), [plan('p1')]);
    expect(find.byKey(const Key('myDeliveries')), findsNothing);
    await finish(tester);
  });
}
