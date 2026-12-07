import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:sudhamrtam_customer_app/database/customer_address_database_service.dart';
import 'package:sudhamrtam_customer_app/database/customer_profile_database_service.dart';
import 'package:sudhamrtam_customer_app/database/milk_database_service.dart';
import 'package:sudhamrtam_customer_app/features/milk_plan/early_morning_note.dart';
import 'package:sudhamrtam_customer_app/features/milk_plan/milk_subscription_setup_screen.dart';
import 'package:sudhamrtam_customer_app/models/customer_address.dart';
import 'package:sudhamrtam_customer_app/services/account_sync_service.dart';

/// Early morning delivery instructions (owner request 2026-12-02).
void main() {
  group('the note', () {
    test('choices and own words in, and back out', () {
      final note = joinDeliveryNote({
        'Leave at the door',
        "Don't ring the bell",
      }, ' Gate code 1234 ');
      // Choices in their fixed order, then the customer's words.
      expect(note, "Don't ring the bell. Leave at the door. Gate code 1234");
      final split = splitDeliveryNote(note);
      expect(split.choices, {"Don't ring the bell", 'Leave at the door'});
      expect(split.other, 'Gate code 1234');
      expect(joinDeliveryNote({}, '  '), isNull);
    });

    test('a note written in the address form keeps its words', () {
      final split = splitDeliveryNote('Second floor, blue door');
      expect(split.choices, isEmpty);
      expect(split.other, 'Second floor, blue door');
      // "Ring the bell" inside "Don't ring the bell" is not counted.
      expect(splitDeliveryNote("Don't ring the bell").choices, {
        "Don't ring the bell",
      });
    });

    test('never longer than the server takes', () {
      final note = joinDeliveryNote({'Ring the bell'}, 'x' * 300)!;
      expect(note.length, deliveryNoteMaxLength);
    });
  });

  testWidgets('the popup: pre-filled, one bell choice, Save and Skip', (
    tester,
  ) async {
    String? result = 'not closed';
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await showEarlyMorningNoteDialog(
              context,
              current: 'Ring the bell. Gate 2',
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Early morning delivery'), findsOneWidget);
    // Raw milk: boil it soon (owner request 2026-12-07).
    expect(find.byKey(const Key('raw-milk-note')), findsOneWidget);
    expect(
      find.textContaining('within 3 hours', findRichText: true),
      findsOneWidget,
    );
    FilterChip chip(int i) => tester.widget(find.byKey(Key('em-choice-$i')));
    expect(chip(1).selected, isTrue); // Ring the bell
    expect(find.text('Gate 2'), findsOneWidget);

    // "Don't ring the bell" replaces "Ring the bell".
    await tester.tap(find.byKey(const Key('em-choice-0')));
    await tester.tap(find.byKey(const Key('em-choice-2')));
    await tester.pump();
    expect(chip(0).selected, isTrue);
    expect(chip(1).selected, isFalse);
    await tester.tap(find.byKey(const Key('em-note-save')));
    await tester.pumpAndSettle();
    expect(result, "Don't ring the bell. Leave at the door. Gate 2");

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('em-note-skip')));
    await tester.pumpAndSettle();
    expect(result, isNull);
  });

  group('with the phone database', () {
    late Directory directory;
    final now = DateTime(2026, 12, 2);

    setUpAll(sqfliteFfiInit);
    setUp(() async {
      directory = await Directory.systemTemp.createTemp('sudhamrtam_em_');
      MilkDatabaseService.instance.configureForTesting(
        factory: databaseFactoryFfi,
        databasePath: '${directory.path}${Platform.pathSeparator}em.db',
      );
    });
    tearDown(() async {
      await MilkDatabaseService.instance.close();
      MilkDatabaseService.instance.resetTestingConfiguration();
      await directory.delete(recursive: true);
    });

    Future<void> waitFor(WidgetTester tester, bool Function() done) async {
      for (var i = 0; i < 1000 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
    }

    testWidgets('switching on Early morning asks; Morning does not', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 6000);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.runAsync(() => MilkDatabaseService.instance.database);
      var asked = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: MilkSubscriptionSetupScreen(
            productName: 'Buffalo Milk',
            earlyMorningNote: (_) async => asked++,
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('shift-evening')));
      await tester.pump();
      expect(asked, 0);
      expect(find.byKey(const Key('raw-milk-note')), findsNothing);
      await tester.tap(find.byKey(const Key('shift-earlyMorning')));
      await tester.pump();
      expect(asked, 1);
      // The raw-milk warning shows on the Early morning card (2026-12-07).
      expect(find.byKey(const Key('raw-milk-note')), findsOneWidget);
      // Switching it off asks nothing.
      await tester.tap(find.byKey(const Key('shift-earlyMorning')));
      await tester.pump();
      expect(asked, 1);
    });

    testWidgets("the answer is saved on the milk address's note", (
      tester,
    ) async {
      final home = CustomerAddress(
        id: 'home',
        customerId: AccountSyncService.localCustomerId,
        label: 'Home',
        recipientName: 'Asha',
        phoneNumber: '9876543210',
        addressLine1: 'Road 4',
        landmark: '',
        city: 'Hyderabad',
        state: 'Telangana',
        postalCode: '500090',
        isDefault: true,
        deliveryNote: 'Second floor',
        createdAt: now,
        updatedAt: now,
      );
      await tester.runAsync(
        () => CustomerProfileDatabaseService.instance.saveSyncedProfile(
          customerId: AccountSyncService.localCustomerId,
          fullName: 'Asha',
        ),
      );
      await tester.runAsync(
        () => CustomerAddressDatabaseService.instance.replaceAllAddresses(
          AccountSyncService.localCustomerId,
          [home],
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => askEarlyMorningNote(context),
                child: const Text('ask'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('ask'));
      await waitFor(
        tester,
        () => find.byKey(const Key('em-note-dialog')).evaluate().isNotEmpty,
      );
      expect(find.text('Second floor'), findsOneWidget);
      await tester.tap(find.byKey(const Key('em-choice-0')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('em-note-save')));

      Future<String?> saved() async =>
          (await CustomerAddressDatabaseService.instance
                  .getAddressesByCustomerId(AccountSyncService.localCustomerId))
              .single
              .deliveryNote;
      String? note;
      for (var i = 0; i < 500; i++) {
        note = await tester.runAsync<String?>(saved);
        if (note != 'Second floor') break;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(note, "Don't ring the bell. Second floor");
      await waitFor(
        tester,
        () => find.byKey(const Key('em-note-dialog')).evaluate().isEmpty,
      );
    });
  });
}
