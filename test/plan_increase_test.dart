import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:sudhamrtam_customer_app/app/sudhamrtam_app.dart';
import 'package:sudhamrtam_customer_app/database/milk_database_service.dart';
import 'package:sudhamrtam_customer_app/database/milk_subscription_repository.dart';
import 'package:sudhamrtam_customer_app/features/milk_plan/milk_plan_screen.dart';
import 'package:sudhamrtam_customer_app/models/milk_subscription.dart';
import 'package:sudhamrtam_customer_app/services/milk_plan_api_client.dart';

/// More milk (1 L or more a day extra) waits for Sudhamrtam's approval;
/// the current quantity comes meanwhile (owner decision 2026-12-02).
void main() {
  final start = DateTime(2026, 11, 8);
  MilkSubscription plan(String id, {int? increaseMl, String? reason}) =>
      MilkSubscription(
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
        approval: 'approved',
        increaseMl: increaseMl,
        increaseRejectReason: reason,
      );

  test('from the server: the asked-for daily total; never sent back', () {
    final json = MilkPlanApiClient.planToJson(plan('p1'));
    expect(json.containsKey('increase_shifts'), isFalse);
    final asked = MilkPlanApiClient.planFromJson({
      ...json,
      'approval': 'approved',
      'increase_shifts': [
        {...(json['shifts'] as List).first as Map, 'quantity_ml': 1500},
        {
          ...(json['shifts'] as List).first as Map,
          'shift': 'evening',
          'quantity_ml': 500,
        },
      ],
      'increase_reject_reason': null,
    });
    expect(asked.increaseMl, 2000);
    expect(asked.combinedQuantityMl, 1000);
    final refused = MilkPlanApiClient.planFromJson({
      ...json,
      'increase_shifts': null,
      'increase_reject_reason': 'Only 1 L for now.',
    });
    expect(refused.increaseMl, isNull);
    expect(refused.increaseRejectReason, 'Only 1 L for now.');
    // Kept when the customer changes something else.
    expect(
      asked.copyWith(status: MilkSubscriptionStatus.paused).increaseMl,
      2000,
    );
  });

  test('a reason ends its sentence before "You get" (2026-12-03)', () {
    expect(
      endSentence(' Will try from next month '),
      'Will try from next month.',
    );
    expect(endSentence('Only 1 L for now.'), 'Only 1 L for now.');
    expect(endSentence('Sorry!'), 'Sorry!');
  });

  group('on the phone', () {
    late Directory directory;
    late String path;

    setUpAll(sqfliteFfiInit);
    setUp(() async {
      directory = await Directory.systemTemp.createTemp('sudhamrtam_more_');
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

    test('saved and read back; v24 to v25 keeps plans', () async {
      final repository = MilkSubscriptionRepository();
      await repository.saveSubscription(plan('p1', increaseMl: 2000));
      await repository.saveSubscription(plan('p2', reason: 'Not yet.'));
      var saved = await repository.loadSubscriptions();
      expect(saved.firstWhere((p) => p.id == 'p1').increaseMl, 2000);
      expect(
        saved.firstWhere((p) => p.id == 'p2').increaseRejectReason,
        'Not yet.',
      );

      // A v24 database (no such columns) with a plan in it.
      await MilkDatabaseService.instance.close();
      final old = await databaseFactoryFfi.openDatabase(path);
      await old.execute(
        'ALTER TABLE milk_subscriptions DROP COLUMN increase_ml',
      );
      await old.execute(
        'ALTER TABLE milk_subscriptions DROP COLUMN increase_reject_reason',
      );
      await old.setVersion(24);
      await old.close();

      final db = await MilkDatabaseService.instance.database;
      expect(await db.getVersion(), MilkDatabaseService.databaseVersion);
      saved = await repository.loadSubscriptions();
      expect(saved.map((p) => p.id), containsAll(['p1', 'p2']));
      expect(saved.every((p) => p.increaseMl == null), isTrue);
    });

    testWidgets('not approved: the reason, a full stop, then the quantity', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1600, 6000);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.runAsync(() => MilkDatabaseService.instance.database);
      await sudhamrtamMilkSubscriptions.loadSavedSubscriptions([
        plan('p2', reason: 'Will try to accommodate from next month'),
      ]);
      await tester.pumpWidget(const MaterialApp(home: MilkPlanScreen()));
      await tester.pump();
      expect(
        find.text(
          'More milk not approved: Will try to accommodate from next month. '
          'You get 1.00 L a day.',
        ),
        findsOneWidget,
      );
      // The app's one plan list, empty again for the next test.
      await tester.runAsync(sudhamrtamMilkSubscriptions.forgetAll);
    });

    testWidgets('the card says more milk waits; until then 1 L', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1600, 6000);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.runAsync(() => MilkDatabaseService.instance.database);
      await sudhamrtamMilkSubscriptions.loadSavedSubscriptions([
        plan('p1', increaseMl: 2000),
      ]);
      await tester.pumpWidget(const MaterialApp(home: MilkPlanScreen()));
      await tester.pump();
      expect(find.byKey(const Key('increaseWaiting_p1')), findsOneWidget);
      expect(
        find.text(
          'More milk asked: 2.00 L a day · waiting for approval. Until '
          'Sudhamrtam approves it, you get 1.00 L a day.',
        ),
        findsOneWidget,
      );
    });
  });
}
