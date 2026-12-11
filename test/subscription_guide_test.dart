import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:sudhamrtam_customer_app/database/milk_database_service.dart';
import 'package:sudhamrtam_customer_app/features/milk_plan/milk_subscription_setup_screen.dart';
import 'package:sudhamrtam_customer_app/features/tour/subscription_guide.dart';
import 'package:sudhamrtam_customer_app/models/milk_subscription.dart';
import 'package:sudhamrtam_customer_app/models/milk_subscription_manager.dart';
import 'package:sudhamrtam_customer_app/models/subscription_products.dart';

/// New customers are shown how to set up a subscription (owner request
/// and decisions 2026-12-11): a Home card for customers without one,
/// and the form's parts lit up in turn.
MilkSubscription plan(MilkSubscriptionStatus status) => MilkSubscription(
  id: 'p1',
  productId: 'buffalo_milk',
  shiftSchedules: [
    MilkShiftSchedule(
      shift: MilkDeliveryShift.morning,
      quantityMl: 1000,
      frequency: MilkDeliveryFrequency.daily,
      startDate: DateTime(2026, 11, 1),
    ),
  ],
  quantity: 1,
  frequency: MilkDeliveryFrequency.daily,
  startDate: DateTime(2026, 11, 1),
  status: status,
);

void main() {
  late Directory directory;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('sudhamrtam_guide_');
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

  Future<void> waitFor(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 300 && finder.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
  }

  /// The guide's card: its title and "n of 5".
  Future<void> expectStep(
    WidgetTester tester,
    String title,
    String count,
  ) async {
    await waitFor(tester, find.text(title));
    await tester.pumpAndSettle();
    expect(find.text(title), findsOneWidget, reason: title);
    expect(find.text(count), findsOneWidget, reason: title);
  }

  testWidgets('the form lights up each part in turn, then remembers it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() => MilkDatabaseService.instance.database);

    await tester.pumpWidget(
      const MaterialApp(
        home: MilkSubscriptionSetupScreen(
          productId: 'buffalo_milk',
          showGuide: true,
        ),
      ),
    );
    await waitFor(tester, find.byKey(const Key('subscription-guide')));
    await expectStep(tester, 'Delivery time', '1 of 5');
    expect(find.textContaining('Morning is on already'), findsOneWidget);

    for (final (title, count) in const [
      ('How much', '2 of 5'),
      ('How often', '3 of 5'),
      ('Start date', '4 of 5'),
      ('Save', '5 of 5'),
    ]) {
      await tester.tap(find.byKey(const Key('tour-next')));
      await tester.pump();
      await expectStep(tester, title, count);
    }
    // The last part is on screen: the form scrolled to it.
    final save = find.widgetWithText(FilledButton, 'Save Milk Subscription');
    expect(tester.getRect(save).bottom, lessThan(800));
    expect(find.text('Got it'), findsOneWidget);

    await tester.tap(find.byKey(const Key('tour-next')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('subscription-guide')), findsNothing);
    final seen = await tester.runAsync(subscriptionGuideSeen);
    expect(seen, isTrue);
  });

  testWidgets('"How it works" plays it again; Skip ends it', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() => MilkDatabaseService.instance.database);

    await tester.pumpWidget(
      const MaterialApp(
        home: MilkSubscriptionSetupScreen(productId: 'buffalo_milk'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('subscription-guide')), findsNothing);

    await tester.tap(find.byKey(const Key('setup-guide')));
    await tester.pump();
    await expectStep(tester, 'Delivery time', '1 of 5');
    await tester.tap(find.byKey(const Key('tour-skip')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('subscription-guide')), findsNothing);
    // The form works as before.
    expect(find.byKey(const Key('shift-morning')), findsOneWidget);
  });

  testWidgets('Home: a card for customers without a subscription', (
    tester,
  ) async {
    await tester.runAsync(() => MilkDatabaseService.instance.database);
    final plans = MilkSubscriptionManager();
    final products = SubscriptionProducts();
    final opened = <(String, bool)>[];
    Future<void> openSetup(
      BuildContext context,
      String productId, {
      bool guide = false,
    }) async => opened.add((productId, guide));

    Widget card() => MaterialApp(
      home: Scaffold(
        body: StartSubscriptionCard(
          plans: plans,
          products: products,
          openSetup: openSetup,
        ),
      ),
    );
    await tester.pumpWidget(card());
    await waitFor(tester, find.byKey(const Key('start-subscription-card')));
    expect(find.text('Get fresh milk every day'), findsOneWidget);

    // A button per milk; it opens the form with the guide.
    await tester.tap(
      find.byKey(const Key('start-subscription-buffalo_milk')),
    );
    expect(opened, [('buffalo_milk', true)]);
    expect(
      find.byKey(const Key('start-subscription-cow_milk')),
      findsOneWidget,
    );

    // A stopped plan still counts as none; a running one hides the card.
    await tester.runAsync(
      () => plans.addSubscription(plan(MilkSubscriptionStatus.cancelled)),
    );
    await tester.pump();
    expect(hasSubscription(plans), isFalse);
    expect(find.byKey(const Key('start-subscription-card')), findsOneWidget);
  });

  testWidgets('Home: gone with a subscription, and after Not now', (
    tester,
  ) async {
    await tester.runAsync(() => MilkDatabaseService.instance.database);
    final products = SubscriptionProducts();

    final withPlan = MilkSubscriptionManager();
    await tester.runAsync(
      () => withPlan.addSubscription(plan(MilkSubscriptionStatus.active)),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StartSubscriptionCard(plans: withPlan, products: products),
        ),
      ),
    );
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(find.byKey(const Key('start-subscription-card')), findsNothing);

    final none = MilkSubscriptionManager();
    Widget card() => MaterialApp(
      home: Scaffold(
        body: StartSubscriptionCard(
          key: UniqueKey(),
          plans: none,
          products: products,
        ),
      ),
    );
    await tester.pumpWidget(card());
    await waitFor(tester, find.byKey(const Key('start-subscription-card')));
    await tester.tap(find.byKey(const Key('start-subscription-not-now')));
    await tester.pump();
    expect(find.byKey(const Key('start-subscription-card')), findsNothing);

    // Still hidden next time.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpWidget(card());
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(find.byKey(const Key('start-subscription-card')), findsNothing);
  });
}
