import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:sudhamrtam_customer_app/app/sudhamrtam_app.dart';
import 'package:sudhamrtam_customer_app/features/home/intro_offer_card.dart';
import 'package:sudhamrtam_customer_app/features/milk_bills/bill_pdf.dart';
import 'package:sudhamrtam_customer_app/features/milk_bills/milk_bills_screen.dart';
import 'package:sudhamrtam_customer_app/features/milk_plan/intro_offer_screen.dart';
import 'package:sudhamrtam_customer_app/features/milk_plan/milk_subscription_setup_screen.dart';
import 'package:sudhamrtam_customer_app/models/milk_subscription.dart';
import 'package:sudhamrtam_customer_app/models/milk_subscription_manager.dart';
import 'package:sudhamrtam_customer_app/services/intro_offer_client.dart';
import 'package:sudhamrtam_customer_app/services/milk_bill_api_client.dart';

/// One running subscription, kept in memory.
class _Plans extends MilkSubscriptionManager {
  _Plans(this.plan);

  MilkSubscription plan;

  @override
  List<MilkSubscription> get subscriptions => [plan];

  @override
  Future<bool> updateSubscription(MilkSubscription updated) async {
    plan = updated;
    return true;
  }
}

/// The introductory offer (owner request 2026-12-19): pay for 4 days,
/// get 7.
void main() {
  late Map<String, Object?> answer;
  late List<Map<String, dynamic>> started;
  (int, Map<String, Object?>)? refuse;
  var offline = false;
  String? token;
  late IntroOfferStore store;

  String key(DateTime d) => d.toIso8601String().substring(0, 10);
  final tomorrow = DateUtils.dateOnly(DateTime.now())
      .add(const Duration(days: 1));
  final dayAfter = tomorrow.add(const Duration(days: 1));

  Map<String, Object?> quantity(int ml, int day) => {
    'quantity_ml': ml,
    'day_paise': day,
    'pay_paise': day * 4,
    'save_paise': day * 3,
  };
  Map<String, Object?> offer() => {
    'id': 'intro_first',
    'title': 'Pay for 4 days, get 7',
    'pay_days': 4,
    'free_days': 3,
    'ends_on': '2027-01-31',
    'milks': [
      {
        'product_id': 'buffalo_milk',
        'name': 'Buffalo Milk',
        'shifts': [
          {'shift': 'morning', 'earliest_start': key(dayAfter)},
          {'shift': 'evening', 'earliest_start': key(tomorrow)},
        ],
        'quantities': [quantity(500, 4500), quantity(1000, 9000)],
      },
      {
        'product_id': 'cow_milk',
        'name': 'Cow Milk',
        'shifts': [
          {'shift': 'evening', 'earliest_start': key(tomorrow)},
        ],
        'quantities': [quantity(500, 4000)],
      },
    ],
  };
  Map<String, Object?> mine(String state, {Object? ends = '2026-12-27'}) => {
    'plan_id': 'p1',
    'title': 'Pay for 4 days, get 7',
    'product_name': 'Buffalo Milk',
    'pay_days': 4,
    'free_days': 3,
    'state': state,
    'starts_on': '2026-12-21',
    'ends_on': ends,
    'delivered_days': state == 'waiting' ? 0 : 5,
    'free_days_used': state == 'waiting' ? 0 : 1,
  };
  Map<String, Object?> say({
    Object? offer,
    Object? mine,
    bool address = false,
  }) => {'offer': offer, 'mine': mine, 'needs_address': address};

  setUp(() {
    answer = say(offer: offer());
    started = [];
    refuse = null;
    offline = false;
    token = 'tok';
    store = IntroOfferStore(
      IntroOfferClient(
        baseUrl: 'https://api.test',
        token: () => token,
        httpClient: MockClient((request) async {
          if (offline) throw http.ClientException('offline');
          expect(request.headers['authorization'], 'Bearer tok');
          http.Response json(Object body, [int status = 200]) => http.Response(
            jsonEncode(body),
            status,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
          if (request.method == 'GET') return json(answer);
          started.add({
            'path': request.url.path,
            ...jsonDecode(request.body) as Map<String, dynamic>,
          });
          if (refuse case (final status, final body)) return json(body, status);
          answer = say(mine: mine('waiting'));
          return json({'plans': <Object>[]});
        }),
      ),
    );
  });

  Future<void> show(WidgetTester tester, Widget home) async {
    tester.view.physicalSize = const Size(360, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: home));
    await tester.pumpAndSettle();
  }

  Widget card({
    MilkSubscriptionManager? plans,
    Future<bool> Function(BuildContext)? addAddress,
  }) => Scaffold(
    body: SingleChildScrollView(
      child: IntroOfferCard(
        store: store,
        plans: plans,
        otherwise: const Text('ordinary card'),
        addAddress: addAddress ?? (_) async => true,
      ),
    ),
  );

  Future<void> tap(WidgetTester tester, String key) async {
    final found = find.byKey(Key(key));
    await tester.ensureVisible(found);
    await tester.tap(found);
    await tester.pumpAndSettle();
  }

  testWidgets('Home shows the offer instead of the ordinary card', (
    tester,
  ) async {
    await show(tester, card());
    // Nothing until the server answered.
    expect(find.text('ordinary card'), findsNothing);
    await store.load();
    await tester.pumpAndSettle();
    expect(find.text('Pay for 4 days, get 7'), findsOneWidget);
    expect(find.textContaining('From ₹160'), findsOneWidget);
    expect(find.text('ordinary card'), findsNothing);

    answer = say();
    await store.load();
    await tester.pumpAndSettle();
    expect(find.text('ordinary card'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // Owner decisions 2027-01-01: an offer with no end date shows no day.
  testWidgets('an offer with no end date shows no "Until" day', (tester) async {
    await show(tester, card());
    await store.load();
    await tester.pumpAndSettle();
    expect(find.textContaining('Until'), findsOneWidget);

    answer = say(offer: {...offer(), 'open_ended': true});
    await store.load();
    await tester.pumpAndSettle();
    expect(find.textContaining('Until'), findsNothing);
    expect(
      find.text('For your first subscription, once per home'),
      findsOneWidget,
    );
  });

  testWidgets('offline or signed out: the ordinary card', (tester) async {
    offline = true;
    await show(tester, card());
    await store.load();
    await tester.pumpAndSettle();
    expect(find.text('ordinary card'), findsOneWidget);

    offline = false;
    await store.load();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('intro-offer-card')), findsOneWidget);
    // Offline later: what is known stays.
    offline = true;
    await store.load();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('intro-offer-card')), findsOneWidget);
    // The next person on this phone does not see it.
    token = null;
    await store.load();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('intro-offer-card')), findsNothing);
    // Signed in again: asked again.
    token = 'tok';
    offline = false;
    await store.load();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('intro-offer-card')), findsOneWidget);
  });

  testWidgets('a new customer without an address is asked for it', (
    tester,
  ) async {
    answer = say(address: true);
    await store.load();
    await show(
      tester,
      card(
        addAddress: (_) async {
          answer = say(offer: offer());
          return true;
        },
      ),
    );
    await tap(tester, 'intro-add-address');
    expect(find.byKey(const Key('intro-offer-card')), findsOneWidget);
  });

  testWidgets('one page: choose, see the price, start', (tester) async {
    await store.load();
    var synced = 0;
    await show(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<bool>(
                builder: (_) => IntroOfferScreen(
                  store: store,
                  offer: store.offer!,
                  checkAddress: (_) async => true,
                  onStarted: () async => synced++,
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('You pay ₹180 for 4 days'), findsOneWidget);
    expect(find.text('3 days free: you save ₹135'), findsOneWidget);
    await tap(tester, 'intro-quantity-1000');
    expect(find.text('You pay ₹360 for 4 days'), findsOneWidget);
    // Cow milk has no 1 L and no morning: the nearest is chosen.
    await tap(tester, 'intro-milk-cow_milk');
    expect(find.text('You pay ₹160 for 4 days'), findsOneWidget);
    expect(find.byKey(const Key('intro-shift-morning')), findsNothing);
    await tap(tester, 'intro-milk-buffalo_milk');
    await tap(tester, 'intro-shift-morning');
    expect(tester.takeException(), isNull);

    await tap(tester, 'intro-start');
    expect(started.single, {
      'path': '/v1/intro-offer/intro_first/start',
      'plan_id': isA<String>(),
      'product_id': 'buffalo_milk',
      'quantity_ml': 500,
      'shift': 'morning',
      'start_date': key(dayAfter),
    });
    expect(synced, 1);
    expect(find.text('open'), findsOneWidget);
    expect(find.textContaining('Your offer is booked'), findsOneWidget);
    expect(store.mine!.isWaiting, isTrue);
  });

  testWidgets('a refusal is shown, and trying again is the same start', (
    tester,
  ) async {
    await store.load();
    refuse = (
      409,
      {
        'error': 'HOME_TAKEN',
        'message': 'Your home already has milk from us, or had this offer.',
      },
    );
    await show(
      tester,
      IntroOfferScreen(
        store: store,
        offer: store.offer!,
        checkAddress: (_) async => true,
        onStarted: () async {},
      ),
    );
    await tap(tester, 'intro-start');
    expect(
      find.text('Your home already has milk from us, or had this offer.'),
      findsOneWidget,
    );
    offline = true;
    await tap(tester, 'intro-start');
    expect(find.textContaining('Could not reach'), findsOneWidget);
    offline = false;
    await tap(tester, 'intro-start');
    expect(started, hasLength(2));
    expect(started[0]['plan_id'], started[1]['plan_id']);
  });

  testWidgets('no address on the map: nothing is started', (tester) async {
    await store.load();
    await show(
      tester,
      IntroOfferScreen(
        store: store,
        offer: store.offer!,
        checkAddress: (_) async => false,
      ),
    );
    await tap(tester, 'intro-start');
    expect(started, isEmpty);
    expect(find.text('Get 7 days of milk'), findsOneWidget);
  });

  testWidgets('waiting, running, over; keep it going removes the end', (
    tester,
  ) async {
    final plans = _Plans(
      MilkSubscription(
        id: 'p1',
        productId: 'buffalo_milk',
        shiftSchedules: [
          MilkShiftSchedule(
            shift: MilkDeliveryShift.morning,
            quantityMl: 500,
            frequency: MilkDeliveryFrequency.daily,
            startDate: DateTime(2026, 12, 21),
            endDate: DateTime(2026, 12, 27),
          ),
        ],
        quantity: 1,
        frequency: MilkDeliveryFrequency.daily,
        startDate: DateTime(2026, 12, 21),
      ),
    );
    answer = say(mine: mine('waiting'));
    await store.load();
    await show(tester, card(plans: plans));
    expect(find.text('Your 7 days of milk are booked'), findsOneWidget);
    expect(find.byKey(const Key('intro-keep')), findsNothing);

    answer = say(mine: mine('over'));
    await store.load();
    await tester.pumpAndSettle();
    expect(find.textContaining('You still have 2 days free'), findsOneWidget);

    answer = say(mine: mine('running'));
    await store.load();
    await tester.pumpAndSettle();
    expect(find.text('5 of 7 days delivered · 1 of 3 free'), findsOneWidget);
    await tap(tester, 'intro-keep');
    expect(plans.plan.shiftSchedules.single.endDate, isNotNull);
    answer = say(mine: mine('running', ends: null));
    await tap(tester, 'intro-keep-confirm');
    expect(plans.plan.shiftSchedules.single.endDate, isNull);
    expect(find.text('Your milk keeps coming every day.'), findsOneWidget);
    expect(find.text('Done: Buffalo Milk keeps coming.'), findsOneWidget);
  });

  testWidgets('the subscription form points to the offer, not a paid week', (
    tester,
  ) async {
    await store.load();
    sudhamrtamIntroOffer = store;
    addTearDown(() => sudhamrtamIntroOffer = null);
    await show(
      tester,
      const MilkSubscriptionSetupScreen(productId: 'buffalo_milk'),
    );
    expect(find.byKey(const Key('try-7-days')), findsNothing);
    await tap(tester, 'setup-intro-offer');
    expect(find.byType(IntroOfferScreen), findsOneWidget);
  });

  testWidgets('the bill says what was free', (tester) async {
    const day = {
      'date': '2026-11-10',
      'shift': 'morning',
      'outcome': 'delivered',
      'reason': null,
      'items': [
        {
          'product_id': 'buffalo_milk',
          'name': 'Buffalo Milk',
          'quantity_ml': 1000,
          'unit_price_paise': 9000,
          'amount_paise': 0,
          'free_ml': 1000,
        },
      ],
    };
    const bill = {
      'id': 'b1',
      'month': '2026-10',
      'status': 'issued',
      'subtotal_paise': 36000,
      'total_paise': 36000,
      'free_days': 3,
      'free_paise': 27000,
      'milk': <Object>[],
      'lines': <Object>[],
    };
    final api = MilkBillApiClient(
      baseUrl: 'https://api.test',
      token: () => 'tok',
      httpClient: MockClient((request) async {
        final body = switch (request.url.path) {
          '/v1/milk-deliveries' => {
            'month': '2026-11',
            'deliveries': [day],
            'totals': {
              'delivered': 1,
              'not_delivered': 0,
              'not_marked': 0,
              'delivered_ml': 1000,
              'amount_paise': 0,
            },
            'bill': null,
          },
          '/v1/milk-bills' => {
            'bills': [bill],
          },
          _ => null,
        };
        if (body == null) return http.Response('{}', 404);
        return http.Response(
          jsonEncode(body),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    await show(
      tester,
      MilkBillsScreen(api: api, today: () => DateTime(2026, 11, 12)),
    );
    expect(find.text('Free with your offer'), findsOneWidget);
    await tester.tap(find.text('10').first);
    await tester.pumpAndSettle();
    expect(find.text('Free with your offer: ₹90 not charged'), findsOneWidget);

    final print = {
      'bill': {...bill, 'month': '2026-11'},
      'customer': {'name': 'Asha', 'phone': '+919876543210', 'address': 'Hyd'},
      'settings': <String, dynamic>{},
      'deliveries': [day],
    };
    expect(
      billPdfDays(print).firstWhere((d) => d.date == '2026-11-10').text,
      'Free',
    );
    expect(await tester.runAsync(() => buildBillPdf(print)), isNotEmpty);

    final found = MilkBill.fromJson(bill);
    expect((found.freeDays, found.freePaise), (3, 27000));
  });

  test('asks again when the account or subscriptions change', () async {
    final changes = ValueNotifier(0);
    addTearDown(changes.dispose);
    store.follow(changes);
    changes.value++;
    await store.load();
    expect(store.offer, isNotNull);
    answer = say(mine: mine('waiting'));
    changes.value++;
    await store.load();
    expect(store.offer, isNull);
    expect(store.mine, isNotNull);
  });
}
