import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:sudhamrtam_customer_app/features/home/tomorrow_milk_card.dart';
import 'package:sudhamrtam_customer_app/services/milk_tomorrow_client.dart';

void main() {
  // 3:30 PM on Saturday 7 November (India).
  final now = DateTime(2026, 11, 7, 15, 30);
  late List<Map<String, dynamic>> shifts;
  late List<String> calls;
  late int refreshed;

  Map<String, dynamic> shift(
    String name,
    int usual, {
    int? ml,
    bool open = true,
    String closes = '2026-11-08T00:30:00.000Z',
    String plan = 'a1',
    String productId = 'buffalo_milk',
    String product = 'Buffalo Milk',
  }) => {
    'plan_id': plan,
    'product_id': productId,
    'product_name': product,
    'shift': name,
    'usual_ml': usual,
    'quantity_ml': ml ?? usual,
    'skipped': false,
    'closes_at': closes,
    'open': open,
  };

  MilkTomorrowClient client() => MilkTomorrowClient(
    baseUrl: 'https://api.test',
    token: () => 'tok',
    httpClient: MockClient((request) async {
      calls.add('${request.method} ${request.url.path} ${request.body}');
      if (request.method == 'PUT') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        if (request.url.path.endsWith('/skip')) {
          final plan = request.url.pathSegments[2];
          for (final s in shifts) {
            if (s['plan_id'] == plan) s['skipped'] = body['skip'];
          }
        } else {
          final s = shifts.firstWhere((s) => s['shift'] == body['shift']);
          s['quantity_ml'] = body['quantity_ml'] ?? s['usual_ml'];
        }
      }
      return http.Response(
        jsonEncode({'date': '2026-11-08', 'shifts': shifts}),
        200,
      );
    }),
  );

  setUp(() {
    calls = [];
    refreshed = 0;
    shifts = [
      shift('morning', 1000),
      shift('evening', 500, closes: '2026-11-08T12:30:00.000Z'),
    ];
  });

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: TomorrowMilkCard(
              client: client(),
              now: () => now,
              onChanged: () async => refreshed++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows tomorrow; + makes one day more; back to usual', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text("Tomorrow's milk"), findsOneWidget);
    expect(find.text('Sun, 8 Nov'), findsOneWidget);
    expect(find.text('Buffalo Milk'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('tomorrowQty-a1-morning'))).data,
      '1.00 L',
    );

    await tester.tap(find.byKey(const Key('tomorrowMore-a1-morning')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const Key('tomorrowQty-a1-morning'))).data,
      '1.50 L',
    );
    expect(find.textContaining('Usually 1.00 L'), findsOneWidget);

    await tester.tap(find.byKey(const Key('tomorrowUsual-a1-morning')));
    await tester.pumpAndSettle();
    expect(calls.last, contains('"quantity_ml":null'));
    expect(
      tester.widget<Text>(find.byKey(const Key('tomorrowQty-a1-morning'))).data,
      '1.00 L',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('skip tomorrow and undo; subscriptions refreshed', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byKey(const Key('tomorrowSkip-a1')));
    await tester.pumpAndSettle();
    expect(find.text('No milk tomorrow on this subscription.'), findsOneWidget);
    expect(find.text('Undo skip'), findsOneWidget);
    expect(refreshed, 1);
    await tester.tap(find.byKey(const Key('tomorrowSkip-a1')));
    await tester.pumpAndSettle();
    expect(find.text('Skip tomorrow'), findsOneWidget);
  });

  // Owner decision 2026-12-25: nobody may be at home, so with more
  // milk tomorrow a skip asks whether all of it stops.
  group('two subscriptions tomorrow', () {
    setUp(() {
      shifts = [
        shift('morning', 1000),
        shift(
          'morning',
          500,
          plan: 'c1',
          productId: 'cow_milk',
          product: 'Cow Milk',
        ),
      ];
    });

    int skips() => calls.where((c) => c.contains('/skip')).length;

    testWidgets('Skip all skips both, Bring all brings both back', (
      tester,
    ) async {
      await pump(tester);
      await tester.tap(find.byKey(const Key('tomorrowSkip-a1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('askAllSubscriptions')), findsOneWidget);
      expect(
        find.text(
          'You also get Cow Milk tomorrow. Skip all your milk '
          'tomorrow?',
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('allSubscriptions')));
      await tester.pumpAndSettle();
      expect(skips(), 2);
      expect(shifts.every((s) => s['skipped'] == true), isTrue);
      expect(
        find.text('No milk tomorrow on this subscription.'),
        findsNWidgets(2),
      );

      await tester.tap(find.byKey(const Key('tomorrowSkip-c1')));
      await tester.pumpAndSettle();
      expect(find.text('Bring all'), findsOneWidget);
      await tester.tap(find.byKey(const Key('allSubscriptions')));
      await tester.pumpAndSettle();
      expect(skips(), 4);
      expect(shifts.every((s) => s['skipped'] == false), isTrue);
    });

    testWidgets('Only this one skips one', (tester) async {
      await pump(tester);
      await tester.tap(find.byKey(const Key('tomorrowSkip-a1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('onlyThisSubscription')));
      await tester.pumpAndSettle();
      expect(skips(), 1);
      expect(shifts[0]['skipped'], isTrue);
      expect(shifts[1]['skipped'], isFalse);
      expect(
        find.text('No milk tomorrow on this subscription.'),
        findsOneWidget,
      );
    });
  });

  testWidgets('a closed shift cannot change', (tester) async {
    shifts = [shift('early_morning', 1000, open: false)];
    await pump(tester);
    expect(find.text('Changes closed'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tomorrowMore-a1-early_morning')));
    await tester.pumpAndSettle();
    expect(calls.where((c) => c.startsWith('PUT')), isEmpty);
  });

  testWidgets('Home: a line per delivery time with - and +; Skip / more '
      'opens the full card', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TomorrowMilkCard(
            client: client(),
            now: () => now,
            onChanged: () async => refreshed++,
            compact: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tomorrowStrip')), findsOneWidget);
    expect(find.text('Tomorrow · Sun, 8 Nov'), findsOneWidget);
    // Morning, then Evening, each with its amount.
    final morning = find.byKey(const Key('tomorrowLine-a1-morning'));
    final evening = find.byKey(const Key('tomorrowLine-a1-evening'));
    expect(
      tester.getTopLeft(morning).dy,
      lessThan(tester.getTopLeft(evening).dy),
    );
    expect(
      find.descendant(of: morning, matching: find.text('Morning')),
      findsOne,
    );
    expect(
      find.descendant(of: evening, matching: find.text('Evening')),
      findsOne,
    );
    String qty(String shift) =>
        tester.widget<Text>(find.byKey(Key('tomorrowQty-a1-$shift'))).data!;
    expect(qty('morning'), '1.00 L');
    expect(qty('evening'), '0.50 L');

    // + on the line: tomorrow only.
    await tester.tap(find.byKey(const Key('tomorrowMoreLine-a1-morning')));
    await tester.pumpAndSettle();
    expect(qty('morning'), '1.50 L');
    expect(calls.last, contains('"quantity_ml":1500'));
    await tester.tap(find.byKey(const Key('tomorrowLess-a1-morning')));
    await tester.pumpAndSettle();
    expect(qty('morning'), '1.00 L');
    // 0.50 L is the least: the evening − does nothing.
    expect(
      tester
          .widget<InkWell>(
            find.descendant(
              of: find.byKey(const Key('tomorrowLess-a1-evening')),
              matching: find.byType(InkWell),
            ),
          )
          .onTap,
      isNull,
    );

    // Skip / more: the full card, with Skip.
    await tester.tap(find.byKey(const Key('tomorrowChange')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tomorrowSkip-a1')), findsOneWidget);
  });

  testWidgets('no milk tomorrow: nothing shown', (tester) async {
    shifts = [];
    await pump(tester);
    expect(find.byKey(const Key('tomorrowMilk')), findsNothing);
  });

  test('closing times read naturally', () {
    expect(
      closesText(DateTime.utc(2026, 11, 7, 15, 30).toLocal(), now),
      contains('until'),
    );
  });
}
