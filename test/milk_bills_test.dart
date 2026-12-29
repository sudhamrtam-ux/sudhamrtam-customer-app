import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:sudhamrtam_customer_app/features/milk_bills/bill_pdf.dart';
import 'package:sudhamrtam_customer_app/features/milk_bills/milk_bills_screen.dart';
import 'package:sudhamrtam_customer_app/features/milk_bills/milk_calendar.dart';
import 'package:sudhamrtam_customer_app/features/payment/payment_launcher.dart';
import 'package:sudhamrtam_customer_app/models/milk_subscription.dart';
import 'package:sudhamrtam_customer_app/models/milk_subscription_manager.dart';
import 'package:sudhamrtam_customer_app/services/milk_bill_api_client.dart';
import 'package:sudhamrtam_customer_app/services/milk_tomorrow_client.dart';
import 'package:sudhamrtam_customer_app/services/order_api_client.dart';

Map<String, dynamic> billJson({
  String id = 'b1',
  String month = '2026-10',
  String status = 'issued',
  int total = 23000,
  String due = '2026-11-08',
  String? method,
  bool overdue = false,
  bool withLines = true,
}) => {
  'id': id,
  'month': month,
  'status': status,
  'total_paise': total,
  'total_ml': 2500,
  'due_date': due,
  'payment_method': method,
  'overdue': overdue,
  'milk': [
    {
      'product_id': 'buffalo_milk',
      'product_name': 'Buffalo Milk',
      'quantity_ml': 1500,
      'amount_paise': 13500,
    },
    {
      'product_id': 'cow_milk',
      'product_name': 'Cow Milk',
      'quantity_ml': 1000,
      'amount_paise': 9500,
    },
  ],
  if (withLines)
    'lines': [
      {
        'delivery_date': '2026-10-05',
        'shift': 'morning',
        'product_id': 'buffalo_milk',
        'product_name': 'Buffalo Milk',
        'quantity_ml': 1500,
        'unit_price_paise': 9000,
        'amount_paise': 13500,
      },
      {
        'delivery_date': '2026-10-05',
        'shift': 'evening',
        'product_id': 'cow_milk',
        'product_name': 'Cow Milk',
        'quantity_ml': 1000,
        'unit_price_paise': 9500,
        'amount_paise': 9500,
      },
    ],
};

/// One delivery in the milk history: 0.50 L buffalo at ₹90 by default.
Map<String, dynamic> deliveryJson(
  String date, {
  String shift = 'morning',
  String? outcome = 'delivered',
  String? reason,
  int ml = 500,
}) => {
  'date': date,
  'shift': shift,
  'outcome': outcome,
  'reason': reason,
  'items': [
    {
      'product_id': 'buffalo_milk',
      'name': 'Buffalo Milk',
      'quantity_ml': ml,
      'unit_price_paise': 9000,
      'amount_paise': outcome == 'delivered' ? ml * 9 : 0,
    },
  ],
};

Map<String, dynamic> historyJson(
  String month,
  List<Map<String, dynamic>> deliveries, {
  Map<String, dynamic>? bill,
}) {
  final delivered = deliveries.where((d) => d['outcome'] == 'delivered');
  int sum(Iterable<Map<String, dynamic>> list, String key) => list.fold(
    0,
    (s, d) => s + ((d['items'] as List).first as Map)[key] as int,
  );
  return {
    'month': month,
    'deliveries': deliveries,
    'totals': {
      'delivered': delivered.length,
      'not_delivered': deliveries
          .where((d) => d['outcome'] == 'not_delivered')
          .length,
      'paused': deliveries.where((d) => d['outcome'] == 'paused').length,
      'not_marked': deliveries.where((d) => d['outcome'] == null).length,
      'delivered_ml': sum(delivered, 'quantity_ml'),
      'amount_paise': sum(delivered, 'amount_paise'),
    },
    'bill': bill,
  };
}

class FakeBillServer {
  List<Map<String, dynamic>> bills = [billJson()];

  /// Milk history by month; months not listed have none.
  final history = <String, Map<String, dynamic>>{};
  bool down = false;
  bool expired = false;

  /// How many checks answer "not paid" before [paid] takes effect.
  bool paid = false;
  int checksUntilPaid = 0;
  int checks = 0;
  Map<String, dynamic>? startError;

  /// Why bill payments failed, as the app told it (2026-12-25).
  final failures = <String>[];
  final requests = <String>[];

  /// Where each payment start said it came from (2026-12-22).
  final startClients = <String?>[];

  late final client = MockClient((request) async {
    requests.add('${request.method} ${request.url.path}');
    if (down) throw http.ClientException('down');
    http.Response json(int status, Object body) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );
    if (expired) return json(401, {'error': 'UNAUTHORIZED'});

    if (request.url.path == '/v1/milk-bills') {
      return json(200, {'bills': bills});
    }
    if (request.url.path == '/v1/milk-deliveries') {
      final month = request.url.queryParameters['month']!;
      return json(200, history[month] ?? historyJson(month, []));
    }
    if (request.url.path.endsWith('/print')) {
      return json(200, {
        'bill': bills.first,
        'customer': {
          'name': 'Asha',
          'phone': '+919876543210',
          'address': 'Flat 101, Hyderabad',
        },
        'plans': <Object>[],
        'deliveries': <Object>[],
        'settings': {
          'account_name': 'Test Account',
          'account_number': '12345678901',
          'bank_name': 'Test Bank',
          'ifsc': 'ABCD0123456',
          'payee_phone': '9876500000',
          'upi_id': 'test.payee@ybl',
          'gstin': null,
        },
      });
    }
    if (request.url.path.endsWith('/payment/failure')) {
      failures.add(
        (jsonDecode(request.body) as Map<String, dynamic>)['message'] as String,
      );
      return json(200, {'category': 'cancelled'});
    }
    if (request.url.path.endsWith('/payment')) {
      startClients.add(request.headers['x-sudhamrtam-client']);
      if (startError != null) return json(409, startError!);
      return json(200, {
        'order_id': 'bill_b1_1',
        'payment_session_id': 'session_1',
        'environment': 'sandbox',
      });
    }
    if (request.url.path.endsWith('/payment/check')) {
      checks++;
      final done = paid && checks > checksUntilPaid;
      if (done) {
        bills = [billJson(status: 'paid', method: 'online')];
      }
      return json(200, {
        'bill': done
            ? billJson(status: 'paid', method: 'online', withLines: false)
            : billJson(withLines: false),
      });
    }
    return json(404, {'error': 'NOT_FOUND', 'message': 'Not found'});
  });
}

class FakeLauncher implements PaymentLauncher {
  FakeLauncher(this.result);

  final PaymentLaunchResult result;
  final sessions = <PaymentSession>[];

  @override
  Future<PaymentLaunchResult> launch(PaymentSession session) async {
    sessions.add(session);
    return result;
  }
}

void main() {
  test('PDF text: Telugu is left out, not printed as ? (2026-12-24)', () {
    expect(billPdfText('Tomato (టమాటా), whole'), 'Tomato, whole');
    expect(billPdfText('₹50 × 2'), 'Rs. 50 x 2');
    expect(billPdfText('Plain'), 'Plain');
    expect(billPdfText('రామ'), '???');
  });

  late FakeBillServer server;
  late MilkBillApiClient api;
  String? token;

  setUp(() {
    server = FakeBillServer();
    token = 'tok';
    api = MilkBillApiClient(
      baseUrl: 'https://api.test',
      token: () => token,
      httpClient: server.client,
    );
  });

  /// Tall enough for the calendar and the bills below it.
  void tall(WidgetTester tester) {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  Future<void> show(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: child)));
    await tester.pumpAndSettle();
  }

  Future<void> openBill(WidgetTester tester, PaymentLauncher launcher) async {
    final bill = (await api.fetchBills()).first;
    await tester.pumpWidget(
      MaterialApp(
        home: MilkBillScreen(
          bill: bill,
          api: api,
          launcher: launcher,
          confirmDelay: Duration.zero,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('labels', () {
    test('months, dates, money and litres', () {
      expect(billMonthLabel('2026-10'), 'October 2026');
      expect(billDateLabel('2026-11-08'), '8 Nov 2026');
      expect(billRupees(23000), '₹230');
      expect(billRupees(23050), '₹230.50');
      expect(billRupees(23005), '₹230.05');
      expect(billRupees(139500), '₹1,395');
      expect(billRupees(12345650), '₹1,23,456.50');
      expect(billRupees(99900), '₹999');
      expect(billLitres(1500), '1.50 L');
      expect(billLitres(2000), '2.00 L');
    });
  });

  group('reminder on the Subscription tab', () {
    testWidgets('shows nothing when signed out or with no bills', (
      tester,
    ) async {
      token = null;
      await show(tester, MilkBillsReminder(api: api));
      expect(find.byKey(const Key('milkBillsReminder')), findsNothing);
      expect(server.requests, isEmpty);

      token = 'tok';
      server.bills = [];
      await tester.pumpWidget(const SizedBox());
      await show(tester, MilkBillsReminder(api: api));
      expect(find.byKey(const Key('milkBillsReminder')), findsNothing);
    });

    testWidgets('a connection problem shows no error here', (tester) async {
      server.down = true;
      await show(tester, MilkBillsReminder(api: api));
      expect(find.byKey(const Key('milkBillsReminder')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('one unpaid bill: amount and due date', (tester) async {
      await show(tester, MilkBillsReminder(api: api));
      expect(find.text('October 2026 milk bill: ₹230'), findsOneWidget);
      expect(find.text('Due by 8 Nov 2026. Tap to pay.'), findsOneWidget);
    });

    testWidgets('part paid or under review (2026-12-29)', (tester) async {
      server.bills = [
        {...billJson(), 'part_paid_paise': 8000, 'balance_paise': 15000},
      ];
      await show(tester, MilkBillsReminder(api: api));
      expect(find.text('October 2026 milk bill: ₹150'), findsOneWidget);

      server.bills = [
        {...billJson(), 'disputed': true},
      ];
      await tester.pumpWidget(const SizedBox());
      await show(tester, MilkBillsReminder(api: api));
      expect(find.text('Under review. Tap to see the bill.'), findsOneWidget);
    });

    testWidgets('overdue says so; milk is not mentioned as stopped', (
      tester,
    ) async {
      server.bills = [billJson(overdue: true)];
      await show(tester, MilkBillsReminder(api: api));
      expect(find.text('Was due by 8 Nov 2026. Tap to pay.'), findsOneWidget);
    });

    testWidgets('several unpaid bills are added up', (tester) async {
      server.bills = [
        billJson(),
        billJson(id: 'b2', month: '2026-09', total: 10000),
      ];
      await show(tester, MilkBillsReminder(api: api));
      expect(find.text('2 unpaid milk bills: ₹330'), findsOneWidget);
    });

    testWidgets('all paid is a quiet link', (tester) async {
      server.bills = [billJson(status: 'paid', method: 'cash')];
      await show(tester, MilkBillsReminder(api: api));
      expect(find.text('All paid. Tap to see your bills.'), findsOneWidget);
    });

    testWidgets('opens the bills and refreshes on return', (tester) async {
      tall(tester);
      await show(
        tester,
        MilkBillsReminder(
          api: api,
          launcher: FakeLauncher(const PaymentLaunchFinished()),
        ),
      );
      await tester.tap(find.byKey(const Key('milkBillsReminder')));
      await tester.pumpAndSettle();
      expect(find.text('Milk Bills'), findsOneWidget);
      expect(find.text('October 2026 · ₹230'), findsOneWidget);

      server.bills = [billJson(status: 'paid', method: 'online')];
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('All paid. Tap to see your bills.'), findsOneWidget);
    });
  });

  group('milk calendar', () {
    /// 10 November 2026, a Tuesday.
    DateTime today() => DateTime(2026, 11, 10, 9);

    void november() {
      server.history['2026-11'] = historyJson('2026-11', [
        deliveryJson('2026-11-01'),
        deliveryJson('2026-11-02', ml: 1000),
        deliveryJson('2026-11-02', shift: 'evening'),
        deliveryJson(
          '2026-11-03',
          outcome: 'not_delivered',
          reason: 'customer_refused',
        ),
        deliveryJson('2026-11-05', outcome: 'paused'),
        deliveryJson(
          '2026-11-06',
          outcome: 'not_delivered',
          reason: 'not_marked',
        ),
        deliveryJson('2026-11-10', outcome: null),
      ]);
    }

    Future<void> open(
      WidgetTester tester, {
      Size size = const Size(400, 1800),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: MilkBillsScreen(api: api, today: today),
        ),
      );
      await tester.pumpAndSettle();
    }

    String cell(WidgetTester tester, String date) => tester
        .widgetList<Text>(
          find.descendant(
            of: find.byKey(Key('day-$date')),
            matching: find.byType(Text),
          ),
        )
        .map((t) => t.data)
        .join(' ');

    testWidgets(
      'each date shows litres (the amount on tap); totals like the bill',
      (tester) async {
        november();
        await open(tester);

        expect(find.text('November 2026'), findsOneWidget);
        expect(cell(tester, '2026-11-01'), '1 0.50 L');
        // Two deliveries on the 2nd: added up.
        expect(cell(tester, '2026-11-02'), '2 1.50 L');
        expect(cell(tester, '2026-11-03'), '3 Missed');
        expect(cell(tester, '2026-11-10'), '10 Pending');
        expect(cell(tester, '2026-11-04'), '4');
        expect(cell(tester, '2026-11-05'), '5 Paused');
        // Nobody marked the 6th: not delivered, not charged.
        expect(cell(tester, '2026-11-06'), '6 Missed');

        // The month strip (owner redesign 2026-12-25).
        String stat(String key) => tester
            .widgetList<Text>(
              find.descendant(
                of: find.byKey(Key('stat-$key')),
                matching: find.byType(Text),
              ),
            )
            .map((t) => t.data)
            .join(' ');
        expect(stat('delivered'), '3 Delivered');
        expect(stat('missed'), '2 Missed');
        expect(stat('litres'), '2.00 L Litres');
        expect(stat('amount'), '₹180 Amount so far');
        expect(find.text('1 paused · 1 not marked yet'), findsOneWidget);
        expect(find.text('2.00 L'), findsOneWidget);
        expect(find.text('₹90 per litre'), findsOneWidget);
        expect(find.text('Amount so far'), findsOneWidget);
        expect(find.text('₹180'), findsOneWidget);
        // The bills follow.
        expect(find.text('October 2026 · ₹230'), findsOneWidget);

        // A missed date says why.
        await tester.tap(find.byKey(const Key('day-2026-11-03')));
        await tester.pumpAndSettle();
        expect(find.text('3 Nov 2026'), findsOneWidget);
        expect(find.text('Refused at the door'), findsOneWidget);
        await tester.tapAt(const Offset(200, 50));
        await tester.pumpAndSettle();

        // Not marked that day: not delivered.
        await tester.tap(find.byKey(const Key('day-2026-11-06')));
        await tester.pumpAndSettle();
        expect(find.text('Not delivered'), findsOneWidget);
        await tester.tapAt(const Offset(200, 50));
        await tester.pumpAndSettle();

        // The 2nd: each delivery with its rate.
        await tester.tap(find.byKey(const Key('day-2026-11-02')));
        await tester.pumpAndSettle();
        expect(find.text('Buffalo Milk 1.00 L × ₹90/L = ₹90'), findsOneWidget);
        expect(find.text('Buffalo Milk 0.50 L × ₹90/L = ₹45'), findsOneWidget);
        expect(find.text('Evening'), findsOneWidget);
      },
    );

    testWidgets('earlier months, up to a year; the bill once sent', (
      tester,
    ) async {
      server.history['2026-10'] = historyJson(
        '2026-10',
        [deliveryJson('2026-10-31', shift: 'evening')],
        bill: {'id': 'b1', 'status': 'issued', 'total_paise': 4500},
      );
      await open(tester);
      expect(find.text('No milk deliveries this month.'), findsOneWidget);
      // Two months ahead show what is coming (owner request 2026-11-25).
      expect(
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.chevron_right).first,
            )
            .onPressed,
        isNotNull,
      );

      await tester.tap(find.byTooltip('Previous month'));
      await tester.pumpAndSettle();
      expect(find.text('October 2026'), findsWidgets);
      expect(cell(tester, '2026-10-31'), '31 0.50 L');
      expect(find.text('Amount'), findsOneWidget);
      expect(
        find.text('Your bill for October 2026 has been sent: ₹45.'),
        findsOneWidget,
      );

      for (var i = 0; i < 10; i++) {
        await tester.tap(find.byTooltip('Previous month'));
        await tester.pumpAndSettle();
      }
      expect(find.text('December 2025'), findsOneWidget);
      expect(
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.chevron_left),
            )
            .onPressed,
        isNull,
      );
      expect(
        server.requests.where((r) => r == 'GET /v1/milk-deliveries').length,
        12,
      );
    });

    testWidgets('vacation days show, this month and the months ahead', (
      tester,
    ) async {
      november();
      final plans = MilkSubscriptionManager();
      await plans.loadSavedSubscriptions([
        MilkSubscription(
          id: 'p1',
          productId: 'cow_milk',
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
          // A past day (the server's history shows it), two days
          // ahead and one in December.
          vacationDates: [
            DateTime(2026, 11, 5),
            DateTime(2026, 11, 14),
            DateTime(2026, 11, 15),
            DateTime(2026, 12, 2),
          ],
        ),
      ]);
      tester.view.physicalSize = const Size(400, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: MilkBillsScreen(api: api, today: today, plans: plans),
        ),
      );
      await tester.pumpAndSettle();

      expect(cell(tester, '2026-11-14'), '14 Vacation');
      expect(cell(tester, '2026-11-15'), '15 Vacation');
      expect(cell(tester, '2026-11-05'), '5 Paused');
      expect(find.text('Vacation: no milk on 14–15 Nov.'), findsOneWidget);
      await tester.tap(find.byKey(const Key('day-2026-11-14')));
      await tester.pumpAndSettle();
      expect(find.text('Vacation: no Cow Milk this day.'), findsOneWidget);
      await tester.tapAt(const Offset(200, 50));
      await tester.pumpAndSettle();

      // December: only the vacation, nothing asked of the server.
      final asked = server.requests.length;
      await tester.tap(find.byTooltip('Next month'));
      await tester.pumpAndSettle();
      expect(find.text('December 2026'), findsOneWidget);
      expect(cell(tester, '2026-12-02'), '2 Vacation');
      expect(find.text('Vacation: no milk on 2 Dec.'), findsOneWidget);
      expect(server.requests.length, asked);
      // What is coming shows two months ahead.
      expect(cell(tester, '2026-12-01'), '1 Coming 1.00 L');
      expect(find.byKey(const Key('calendarComing')), findsOneWidget);
      expect(find.textContaining('Cow Milk: 30.00 L'), findsOneWidget);
      await tester.tap(find.byKey(const Key('day-2026-12-01')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('coming-2026-12-01-cow_milk-morning')),
        findsOneWidget,
      );
      expect(find.text('Morning · Cow Milk 1.00 L'), findsOneWidget);
      await tester.tapAt(const Offset(200, 50));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Next month'));
      await tester.pumpAndSettle();
      expect(find.text('January 2027'), findsOneWidget);
      // No further than two months ahead.
      expect(
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.chevron_right).first,
            )
            .onPressed,
        isNull,
      );
      expect(tester.takeException(), isNull);
    });

    MilkSubscription dailyPlan(
      String id,
      String productId,
      int ml, {
      List<DateTime> vacation = const [],
    }) => MilkSubscription(
      id: id,
      productId: productId,
      shiftSchedules: [
        MilkShiftSchedule(
          shift: MilkDeliveryShift.morning,
          quantityMl: ml,
          frequency: MilkDeliveryFrequency.daily,
          startDate: DateTime(2026, 11, 1),
        ),
      ],
      quantity: 1,
      frequency: MilkDeliveryFrequency.daily,
      startDate: DateTime(2026, 11, 1),
      vacationDates: vacation,
    );

    // Owner 2026-12-25: a day said "Vacation" while milk from another
    // subscription still came, and the coming days did not add up.
    testWidgets('one subscription away, the other still comes: shown so', (
      tester,
    ) async {
      november();
      final plans = MilkSubscriptionManager();
      await plans.loadSavedSubscriptions([
        dailyPlan(
          'p1',
          'cow_milk',
          1000,
          vacation: [DateTime(2026, 11, 10), DateTime(2026, 11, 14)],
        ),
        dailyPlan('p2', 'buffalo_milk', 500),
      ]);
      tester.view.physicalSize = const Size(400, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: MilkBillsScreen(api: api, today: today, plans: plans),
        ),
      );
      await tester.pumpAndSettle();

      // Buffalo milk still comes on the 14th; today's is not marked yet.
      expect(cell(tester, '2026-11-14'), '14 Coming 0.50 L');
      expect(cell(tester, '2026-11-10'), '10 Pending');
      expect(find.byKey(const Key('legend-partly-away')), findsOneWidget);
      // The subscriptions in one line at the top of the page (owner
      // 2026-12-25), not inside the calendar.
      final line = subscriptionsLine(plans.subscriptions, today())!;
      expect(line, startsWith('Cow Milk · Morning '));
      expect(line, contains(' · Daily  |  Buffalo Milk · Morning '));
      expect(find.byKey(const Key('subscriptionsStrip')), findsOneWidget);
      expect(
        tester.getRect(find.byKey(const Key('subscriptionsStrip'))).bottom,
        lessThan(tester.getRect(find.byKey(const Key('calendarTile'))).top),
      );
      expect(find.textContaining('Vacation: no milk'), findsNothing);
      // Named (owner 2026-12-27), not "one subscription".
      expect(find.textContaining('Vacation for Cow Milk on'), findsOneWidget);
      expect(
        find.text('Buffalo Milk still comes on these days.'),
        findsOneWidget,
      );
      // And at the top, next to "Your subscriptions".
      expect(find.byKey(const Key('subscriptionsHighlight')), findsOneWidget);
      expect(
        find.textContaining('Cow Milk is on vacation on 10 Nov, 14 Nov.'),
        findsOneWidget,
      );
      // 11–30 Nov: 20 days; cow milk away on the 14th.
      expect(find.text('Still coming: 20 days'), findsOneWidget);
      expect(
        find.text('Cow Milk: 19.00 L · Buffalo Milk: 10.00 L'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    // Owner 2026-12-27: the vacation was saved on a subscription that
    // had not started, so the other milk still came and the calendar
    // said "Vacation for one subscription".
    testWidgets(
      'vacation on a plan that starts later: says it changes nothing',
      (tester) async {
        november();
        final plans = MilkSubscriptionManager();
        final cowStart = DateTime(2026, 12, 1);
        await plans.loadSavedSubscriptions([
          dailyPlan('p2', 'buffalo_milk', 500),
          MilkSubscription(
            id: 'p1',
            productId: 'cow_milk',
            shiftSchedules: [
              MilkShiftSchedule(
                shift: MilkDeliveryShift.morning,
                quantityMl: 1000,
                frequency: MilkDeliveryFrequency.alternateDays,
                startDate: cowStart,
              ),
            ],
            quantity: 1,
            frequency: MilkDeliveryFrequency.alternateDays,
            startDate: cowStart,
            vacationDates: [
              for (var d = 12; d <= 14; d++) DateTime(2026, 11, d),
            ],
          ),
        ]);
        tester.view.physicalSize = const Size(400, 1800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            home: MilkBillsScreen(api: api, today: today, plans: plans),
          ),
        );
        await tester.pumpAndSettle();

        // Buffalo milk comes as usual; the days are not marked away.
        expect(cell(tester, '2026-11-13'), '13 Coming 0.50 L');
        expect(find.byKey(const Key('legend-partly-away')), findsNothing);
        expect(find.byKey(const Key('calendarPartlyAway')), findsNothing);
        expect(
          find.byKey(const Key('calendarIdleVacation-Cow Milk')),
          findsOneWidget,
        );
        expect(find.text('Vacation for Cow Milk on 12–14 Nov'), findsOneWidget);
        expect(
          find.textContaining('There is no Cow Milk on these days anyway'),
          findsOneWidget,
        );
        expect(
          find.text(
            'Cow Milk starts on 1 Dec, so a vacation on 12–14 Nov changes '
            'nothing. Buffalo Milk still comes on these days.',
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    test('the highlight: paused, away, or nothing to say', () {
      final day = DateTime(2026, 11, 10);
      final buffalo = dailyPlan('p2', 'buffalo_milk', 500);
      final cow = dailyPlan('p1', 'cow_milk', 1000);
      // One subscription: nothing to explain.
      expect(subscriptionsHighlight([cow], day), isEmpty);
      // Both coming: nothing either.
      expect(subscriptionsHighlight([cow, buffalo], day), isEmpty);
      final paused = cow.copyWith(status: MilkSubscriptionStatus.paused);
      expect(subscriptionsHighlight([paused, buffalo], day), [
        'Cow Milk is paused. Buffalo Milk is still active, so that milk '
            'keeps coming.',
      ]);
      final back = cow.copyWith(
        status: MilkSubscriptionStatus.paused,
        resumeOn: DateTime(2026, 11, 20),
      );
      expect(subscriptionsHighlight([back, buffalo], day), [
        'Cow Milk is paused, milk again from 20 Nov. Buffalo Milk is still '
            'active, so that milk keeps coming.',
      ]);
      // Both away on the same days: no milk at all, nothing still comes.
      final away = [DateTime(2026, 11, 12)];
      expect(
        subscriptionsHighlight([
          cow.copyWith(vacationDates: away),
          buffalo.copyWith(vacationDates: away),
        ], day),
        isEmpty,
      );
    });

    test('the line says when a subscription starts later', () {
      final later = MilkSubscription(
        id: 'p3',
        productId: 'cow_milk',
        shiftSchedules: [
          MilkShiftSchedule(
            shift: MilkDeliveryShift.morning,
            quantityMl: 1000,
            frequency: MilkDeliveryFrequency.alternateDays,
            startDate: DateTime(2027, 1, 1),
          ),
        ],
        quantity: 1,
        frequency: MilkDeliveryFrequency.alternateDays,
        startDate: DateTime(2027, 1, 1),
      );
      final line = subscriptionsLine([later], today())!;
      expect(line, startsWith('Cow Milk · Morning '));
      expect(line, endsWith(' · Alternate days · from 1 Jan'));
      expect(
        subscriptionsLine([later], DateTime(2027, 1, 2)),
        endsWith(' · Alternate days'),
      );
    });

    testWidgets('tomorrow as the server has it, with its one-day change', (
      tester,
    ) async {
      final plans = MilkSubscriptionManager();
      await plans.loadSavedSubscriptions([
        dailyPlan('p2', 'buffalo_milk', 500),
      ]);
      final tomorrow = MilkTomorrowClient(
        baseUrl: 'https://api.test',
        token: () => 'tok',
        httpClient: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'date': '2026-11-11',
              'shifts': [
                {
                  'plan_id': 'p2',
                  'product_id': 'buffalo_milk',
                  'product_name': 'Buffalo Milk',
                  'shift': 'morning',
                  'usual_ml': 500,
                  'quantity_ml': 1000,
                  'skipped': false,
                  'closes_at': '2026-11-10T15:30:00Z',
                  'open': true,
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          ),
        ),
      );
      tester.view.physicalSize = const Size(400, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                MilkCalendar(
                  api: api,
                  today: today,
                  plans: plans,
                  tomorrow: tomorrow,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(cell(tester, '2026-11-11'), '11 Coming 1.00 L');
      expect(cell(tester, '2026-11-12'), '12 Coming 0.50 L');
      // 20 days: 19 × 0.50 L + 1.00 L.
      expect(find.text('Buffalo Milk: 10.50 L'), findsOneWidget);
    });

    testWidgets('a computer: the month beside the calendar (2026-11-29)', (
      tester,
    ) async {
      november();
      await open(tester, size: const Size(1300, 1400));
      expect(tester.takeException(), isNull);
      final calendar = tester.getRect(find.byKey(const Key('calendarTile')));
      final totals = tester.getRect(find.byKey(const Key('calendarTotals')));
      expect(totals.left, greaterThan(calendar.right));
      expect(find.text('This month so far'), findsOneWidget);
    });

    testWidgets('fits a phone', (tester) async {
      november();
      await open(tester, size: const Size(320, 1400));
      expect(tester.takeException(), isNull);
      expect(cell(tester, '2026-11-02'), '2 1.50 L');
    });
  });

  group('bills list', () {
    testWidgets('shows each bill with its status', (tester) async {
      tall(tester);
      server.bills = [
        billJson(),
        billJson(id: 'b2', month: '2026-09', status: 'paid', method: 'cash'),
        billJson(id: 'b3', month: '2026-08', status: 'paid', method: 'online'),
        billJson(id: 'b4', month: '2026-07', overdue: true),
      ];
      await tester.pumpWidget(MaterialApp(home: MilkBillsScreen(api: api)));
      await tester.pumpAndSettle();
      expect(find.text('Payment due'), findsOneWidget);
      expect(find.text('Paid in cash'), findsOneWidget);
      expect(find.text('Paid online'), findsOneWidget);
      expect(find.text('Overdue'), findsOneWidget);
      expect(
        find.text('Buffalo Milk 1.50 L, Cow Milk 1.00 L'),
        findsNWidgets(4),
      );
    });

    testWidgets('explains an empty list', (tester) async {
      tall(tester);
      server.bills = [];
      await tester.pumpWidget(MaterialApp(home: MilkBillsScreen(api: api)));
      await tester.pumpAndSettle();
      expect(find.textContaining('No bills yet.'), findsOneWidget);
    });

    testWidgets('a failure can be retried', (tester) async {
      tall(tester);
      server.down = true;
      await tester.pumpWidget(MaterialApp(home: MilkBillsScreen(api: api)));
      await tester.pumpAndSettle();
      expect(find.textContaining('Could not reach Sudhamrtam'), findsOneWidget);

      server.down = false;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('October 2026 · ₹230'), findsOneWidget);
    });

    testWidgets('asks to sign in', (tester) async {
      token = null;
      await tester.pumpWidget(MaterialApp(home: MilkBillsScreen(api: api)));
      await tester.pumpAndSettle();
      expect(
        find.text('Please sign in to see your milk bills.'),
        findsOneWidget,
      );

      token = 'old';
      server.expired = true;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(
        find.text('Please sign in again to see your milk bills.'),
        findsOneWidget,
      );
    });

    testWidgets('no server in this build', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: MilkBillsScreen()));
      await tester.pumpAndSettle();
      expect(
        find.text('Milk bills need a connection to Sudhamrtam.'),
        findsOneWidget,
      );
    });
  });

  group('one bill', () {
    testWidgets('downloads the bill as a PDF', (tester) async {
      final outputs = <(int, String, bool)>[];
      outputBillPdf = (bytes, name, {required share}) async =>
          outputs.add((bytes.length, name, share));
      await openBill(tester, FakeLauncher(const PaymentLaunchFinished()));
      await tester.tap(find.byKey(const Key('downloadBill')));
      await tester.pumpAndSettle();
      expect(server.requests, contains('GET /v1/milk-bills/b1/print'));
      expect(outputs.single.$2, 'Sudhamrtam milk bill 2026-10');
      expect(outputs.single.$3, isTrue);
      expect(outputs.single.$1, greaterThan(5000));
    });

    testWidgets('actual amount, discount, GST and total', (tester) async {
      server.bills = [
        {
          ...billJson(total: 21180),
          'subtotal_paise': 23000,
          'discount_paise': 2300,
          'discount_percent_bp': 1000,
          'gst_paise': 480,
        },
      ];
      await openBill(tester, FakeLauncher(const PaymentLaunchFinished()));
      final amounts = find.byKey(const Key('billAmounts'));
      String text() => tester
          .widgetList<Text>(
            find.descendant(of: amounts, matching: find.byType(Text)),
          )
          .map((t) => t.data)
          .join(' | ');
      expect(
        text(),
        'Actual amount | ₹230 | Discount (10%) | − ₹23 | GST | + ₹4.80 | '
        'Total | ₹211.80',
      );
      expect(find.text('Pay ₹211.80 online'), findsOneWidget);
    });

    testWidgets('spoiled milk and returned items are credited apart', (
      tester,
    ) async {
      server.bills = [
        {
          ...billJson(total: 15500),
          'subtotal_paise': 23000,
          'discount_paise': 7500,
          'credit_paise': 7500,
          'return_credit_paise': 4500,
          'gst_paise': 0,
        },
      ];
      await openBill(tester, FakeLauncher(const PaymentLaunchFinished()));
      final amounts = find.byKey(const Key('billAmounts'));
      String text() => tester
          .widgetList<Text>(
            find.descendant(of: amounts, matching: find.byType(Text)),
          )
          .map((t) => t.data)
          .join(' | ');
      expect(
        text(),
        'Actual amount | ₹230 | Spoiled milk credit | − ₹30 | '
        'Refund for returned items | − ₹45 | GST | + ₹0 | Total | ₹155',
      );
    });

    testWidgets('a bill from before GST shows its total as the actual amount', (
      tester,
    ) async {
      await openBill(tester, FakeLauncher(const PaymentLaunchFinished()));
      expect(find.text('Actual amount'), findsOneWidget);
      expect(find.text('+ ₹0'), findsOneWidget);
      expect(find.text('Discount (10%)'), findsNothing);
    });

    testWidgets('shows the bill day by day', (tester) async {
      await openBill(tester, FakeLauncher(const PaymentLaunchFinished()));
      expect(find.text('Bill for October 2026'), findsOneWidget);
      // The amount due, the actual amount and the total.
      expect(find.text('₹230'), findsNWidgets(3));
      expect(find.text('Due by 8 Nov 2026'), findsOneWidget);
      expect(find.text('Buffalo Milk: 1.50 L · ₹135'), findsOneWidget);
      expect(
        find.textContaining('Buffalo Milk 1.50 L at ₹90 per litre'),
        findsOneWidget,
      );
      expect(find.textContaining('5 Oct 2026 · Evening'), findsOneWidget);
      expect(
        find.text('You can also pay in cash to Sudhamrtam staff.'),
        findsOneWidget,
      );
    });

    testWidgets('part paid to staff: what is left, and Pay asks only that '
        '(2026-12-29)', (tester) async {
      server.bills = [
        {...billJson(), 'part_paid_paise': 8000, 'balance_paise': 15000},
      ];
      await openBill(tester, FakeLauncher(const PaymentLaunchFinished()));
      expect(find.text('₹150'), findsOneWidget);
      expect(
        find.text('₹80 paid so far of ₹230. ₹150 left to pay.'),
        findsOneWidget,
      );
      expect(find.text('Part paid'), findsOneWidget);
      expect(find.text('Pay ₹150 online'), findsOneWidget);
      expect(find.byKey(const Key('billUnderReview')), findsNothing);
    });

    testWidgets('disputed: under review, still payable', (tester) async {
      server.bills = [
        {...billJson(overdue: true), 'disputed': true},
      ];
      await openBill(tester, FakeLauncher(const PaymentLaunchFinished()));
      expect(find.text('Under review'), findsOneWidget);
      expect(find.text('Overdue'), findsNothing);
      expect(find.byKey(const Key('billUnderReview')), findsOneWidget);
      expect(find.text('Pay ₹230 online'), findsOneWidget);
    });

    testWidgets('pays online; only the server says it is paid', (tester) async {
      final launcher = FakeLauncher(const PaymentLaunchFinished());
      server.paid = true;
      server.checksUntilPaid = 2; // Cashfree needs a moment.
      await openBill(tester, launcher);

      await tester.tap(find.byKey(const Key('payBillOnline')));
      await tester.pumpAndSettle();
      expect(launcher.sessions.single.orderId, 'bill_b1_1');
      // Tests run as Android: the server notes the app (2026-12-22).
      expect(server.startClients, ['android']);
      expect(server.checks, 3);
      expect(find.byKey(const Key('billPaid')), findsOneWidget);
      expect(find.byKey(const Key('payBillOnline')), findsNothing);
      expect(find.text('Paid online'), findsOneWidget);
      // The lines stay, though the check leaves them out.
      expect(find.textContaining('at ₹90 per litre'), findsOneWidget);
      expect(find.byKey(const Key('billSandboxBanner')), findsOneWidget);
    });

    testWidgets('reported success without the server stays unpaid', (
      tester,
    ) async {
      await openBill(tester, FakeLauncher(const PaymentLaunchFinished()));
      await tester.tap(find.byKey(const Key('payBillOnline')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('billPaid')), findsNothing);
      expect(
        find.textContaining('We have not received the payment'),
        findsOneWidget,
      );

      // It arrives later.
      server.paid = true;
      await tester.tap(find.text('Check Payment'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('billPaid')), findsOneWidget);
    });

    testWidgets('a failed payment can be tried again', (tester) async {
      await openBill(
        tester,
        FakeLauncher(const PaymentLaunchFailed('Cancelled by you.')),
      );
      await tester.tap(find.byKey(const Key('payBillOnline')));
      await tester.pumpAndSettle();
      expect(find.text('Cancelled by you.'), findsOneWidget);
      expect(find.byKey(const Key('payBillOnline')), findsOneWidget);
      // Told to Sudhamrtam too (2026-12-25).
      for (var i = 0; i < 50 && server.failures.isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
      }
      expect(server.failures, ['Cancelled by you.']);
    });

    testWidgets('already paid: shows it paid', (tester) async {
      server.startError = {
        'error': 'ALREADY_PAID',
        'message': 'This bill is already paid.',
      };
      server.paid = true;
      final launcher = FakeLauncher(const PaymentLaunchFinished());
      await openBill(tester, launcher);
      await tester.tap(find.byKey(const Key('payBillOnline')));
      await tester.pumpAndSettle();
      expect(launcher.sessions, isEmpty);
      expect(find.byKey(const Key('billPaid')), findsOneWidget);
    });

    testWidgets('online payment off: says so', (tester) async {
      server.startError = {
        'error': 'PAYMENT_NOT_OFFERED',
        'message': 'Online payment is not available right now.',
      };
      await openBill(tester, FakeLauncher(const PaymentLaunchFinished()));
      await tester.tap(find.byKey(const Key('payBillOnline')));
      await tester.pumpAndSettle();
      expect(
        find.text('Online payment is not available right now.'),
        findsOneWidget,
      );
    });

    testWidgets('a paid bill has no pay button', (tester) async {
      server.bills = [billJson(status: 'paid', method: 'cash')];
      await openBill(tester, FakeLauncher(const PaymentLaunchFinished()));
      expect(find.byKey(const Key('payBillOnline')), findsNothing);
      expect(find.text('Paid in cash'), findsOneWidget);
    });
  });

  test(
    'extra items from phone orders: read from the bill and printed',
    () async {
      final json = {
        ...billJson(),
        'items': [
          {
            'order_id': 'o1',
            'delivery_date': '2026-10-06',
            'shift': 'evening',
            'product_id': 'curd',
            'product_name': 'Curd',
            'unit_label': '500 g',
            'quantity': 2,
            'unit_price_paise': 6000,
            'amount_paise': 12000,
            'gst_rate_bp': 0,
          },
        ],
      };
      final bill = MilkBill.fromJson(json);
      expect(bill.items.single.productName, 'Curd');
      expect(bill.items.single.amountPaise, 12000);
      // A bill without items (older servers) reads as none.
      expect(MilkBill.fromJson(billJson()).items, isEmpty);

      final pdf = await buildBillPdf({
        'bill': json,
        'customer': {'name': 'Asha', 'phone': '+919876543210', 'address': null},
        'plans': <Object>[],
        'deliveries': <Object>[],
        'settings': <String, Object?>{},
      });
      expect(pdf.length, greaterThan(5000));
    },
  );

  test('a bill made early says up to which day', () {
    final bill = MilkBill.fromJson({...billJson(), 'period_end': '2026-10-15'});
    expect(bill.periodEnd, '2026-10-15');
    expect(MilkBill.fromJson(billJson()).periodEnd, isNull);
  });
}
