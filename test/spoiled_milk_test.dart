import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_picker/image_picker.dart';

import 'package:sudhamrtam_customer_app/features/milk_bills/bill_pdf.dart';
import 'package:sudhamrtam_customer_app/features/milk_bills/milk_bills_screen.dart';
import 'package:sudhamrtam_customer_app/features/milk_bills/spoiled_milk.dart';
import 'package:sudhamrtam_customer_app/services/milk_bill_api_client.dart';

/// A 1 × 1 PNG.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGA'
  'WjR9awAAAABJRU5ErkJggg==',
);

/// Spoiled milk (owner request 2026-12-18): reported with a photo, then
/// not charged.
void main() {
  late List<Map<String, dynamic>> claims;
  late List<Map<String, dynamic>> sent;
  late Map<String, dynamic> item;

  /// Another delivery in November, if any.
  Map<String, dynamic>? extra;
  Map<String, dynamic>? refuse;
  late MilkBillApiClient api;
  final original = pickClaimPhoto;

  DateTime today() => DateTime(2026, 11, 10, 9);

  setUp(() {
    claims = [];
    sent = [];
    refuse = null;
    extra = null;
    item = {
      'product_id': 'buffalo_milk',
      'name': 'Buffalo Milk',
      'quantity_ml': 1000,
      'unit_price_paise': 9000,
      'amount_paise': 9000,
      'can_claim': true,
    };
    pickClaimPhoto = (_) async => _png;
    api = MilkBillApiClient(
      baseUrl: 'https://api.test',
      token: () => 'tok',
      httpClient: MockClient((request) async {
        http.Response json(Object body, [int status = 200]) => http.Response(
          jsonEncode(body),
          status,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
        final path = request.url.path;
        if (path == '/v1/milk-bills') return json({'bills': <Object>[]});
        if (path == '/v1/milk-claims' && request.method == 'GET') {
          return json({'claims': claims});
        }
        if (path == '/v1/milk-claims') {
          if (refuse != null) return json(refuse!, 409);
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          sent.add(body);
          final claim = {
            'id': 'c1',
            'status': 'pending',
            'quantity': body['quantity'],
            'approved_qty': null,
            'amount_paise': null,
            'as_credit': false,
            'decision_note': null,
            'date': body['date'],
            'shift': body['shift'],
            'product_name': 'Buffalo Milk',
            'measure': 'litre',
            'unit_label': '1 L',
            'problem': body['problem'],
            'created_at': '2026-11-10T03:30:00.000Z',
          };
          claims = [claim];
          item = {...item, 'can_claim': null, 'claim': claim};
          return json({'claim': claim});
        }
        if (path != '/v1/milk-deliveries') {
          return json({'error': 'NOT_FOUND', 'message': 'Not found'}, 404);
        }
        final month = request.url.queryParameters['month'];
        return json({
          'month': month,
          'deliveries': [
            if (month == '2026-11')
              {
                'date': '2026-11-10',
                'shift': 'morning',
                'outcome': 'delivered',
                'reason': null,
                'items': [item],
              },
            if (month == '2026-11' && extra != null) extra!,
          ],
          'totals': {
            'delivered': 1,
            'not_delivered': 0,
            'not_marked': 0,
            'delivered_ml': 1000,
            'amount_paise': item['amount_paise'],
          },
          'bill': null,
        });
      }),
    );
  });
  tearDown(() => pickClaimPhoto = original);

  Future<void> show(WidgetTester tester, Widget home) async {
    tester.view.physicalSize = const Size(400, 1500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: home));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final found = find.byKey(Key(key));
    await tester.ensureVisible(found);
    await tester.tap(found);
    await tester.pumpAndSettle();
  }

  testWidgets('from Home: how much, what and a photo, then it waits', (
    tester,
  ) async {
    await show(
      tester,
      Scaffold(
        body: FreshPromiseCard(api: api, now: today),
      ),
    );
    await tap(tester, 'freshPromiseCard');
    await tap(tester, 'report-2026-11-10-morning-buffalo_milk');

    // Nothing is sent until it says what was wrong, with a photo.
    await tap(tester, 'spoiled-send');
    expect(find.text('Choose what was wrong.'), findsOneWidget);
    await tap(tester, 'problem-other');
    await tap(tester, 'spoiled-send');
    expect(find.text('Please type what was wrong.'), findsOneWidget);
    await tap(tester, 'problem-curdled');
    await tap(tester, 'spoiled-send');
    expect(find.textContaining('Please add a photo'), findsOneWidget);
    expect(sent, isEmpty);

    expect(find.text('1.00 L (all)'), findsOneWidget);
    expect(find.textContaining('you do not pay ₹90'), findsOneWidget);
    await tap(tester, 'spoiled-less');
    await tap(tester, 'spoiled-less');
    expect(find.text('0.50 L'), findsOneWidget);
    expect(find.textContaining('you do not pay ₹45'), findsOneWidget);
    await tap(tester, 'spoiled-camera');
    expect(find.byKey(const Key('spoiled-photo')), findsOneWidget);
    await tap(tester, 'spoiled-send');

    expect(sent.single, {
      'date': '2026-11-10',
      'shift': 'morning',
      'product_id': 'buffalo_milk',
      'quantity': 500,
      'problem': 'curdled',
      'image_base64': base64Encode(_png),
    });
    expect(find.text('Reported: we are checking'), findsOneWidget);
    expect(find.byKey(const Key('nothing-to-report')), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('freshPromiseCard')), findsNothing);
  });

  testWidgets('a refusal or a large picture is explained on the form', (
    tester,
  ) async {
    await show(tester, SpoiledMilkScreen(api: api, now: today));
    await tap(tester, 'report-2026-11-10-morning-buffalo_milk');
    pickClaimPhoto = (ImageSource _) async => Uint8List(maxClaimPhotoBytes + 1);
    await tap(tester, 'spoiled-gallery');
    expect(find.textContaining('This picture is too large'), findsOneWidget);
    pickClaimPhoto = (_) async => _png;
    await tap(tester, 'spoiled-gallery');
    await tap(tester, 'problem-leaked');
    refuse = {'error': 'TOO_LATE', 'message': 'Too late for this one.'};
    await tap(tester, 'spoiled-send');
    expect(find.text('Too late for this one.'), findsOneWidget);
    expect(find.byKey(const Key('spoiled-photo')), findsOneWidget);
  });

  testWidgets('from its day in the calendar; reimbursed is not charged', (
    tester,
  ) async {
    await show(tester, MilkBillsScreen(api: api, today: today));
    await tap(tester, 'day-2026-11-10');
    await tap(tester, 'report-2026-11-10-morning-buffalo_milk');
    expect(find.byType(ReportSpoiledScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    item = {
      ...item,
      'can_claim': null,
      'amount_paise': 4500,
      'reimbursed_ml': 500,
      'claim': {
        'id': 'c1',
        'status': 'approved',
        'quantity': 500,
        'approved_qty': 500,
        'amount_paise': 4500,
        'as_credit': false,
        'decision_note': null,
      },
    };
    await tester.pumpWidget(const SizedBox());
    await show(tester, MilkBillsScreen(api: api, today: today));
    expect(find.text('Reimbursed, not charged'), findsOneWidget);
    await tap(tester, 'day-2026-11-10');
    expect(find.text('Buffalo Milk 1.00 L × ₹90/L = ₹90'), findsOneWidget);
    expect(find.text('₹45 reimbursed'), findsOneWidget);
    expect(find.text('0.50 L is not charged on your bill.'), findsOneWidget);
  });

  testWidgets('the calendar day turns pink while checked and when '
      'reimbursed, not when refused (2026-12-21)', (tester) async {
    Finder inDay(String text) => find.descendant(
      of: find.byKey(const Key('day-2026-11-10')),
      matching: find.text(text),
    );
    Color fill() => tester
        .widget<Material>(
          find
              .descendant(
                of: find.byKey(const Key('day-2026-11-10')),
                matching: find.byType(Material),
              )
              .first,
        )
        .color!;
    Future<void> showWith(Map<String, dynamic>? claim) async {
      item = {...item, 'can_claim': null, 'claim': claim};
      await tester.pumpWidget(const SizedBox());
      await show(tester, MilkBillsScreen(api: api, today: today));
    }

    Map<String, dynamic> claim(String status) => {
      'id': 'c1',
      'status': status,
      'quantity': 1000,
      'approved_qty': status == 'approved' ? 1000 : null,
      'amount_paise': status == 'approved' ? 9000 : null,
      'as_credit': false,
      'decision_note': status == 'rejected' ? 'Another brand' : null,
    };

    // The month box's Spoiled figure (owner 2026-12-25).
    String? spoiledFigure() {
      final stat = find.byKey(const Key('stat-spoiled'));
      if (stat.evaluate().isEmpty) return null;
      return tester
          .widgetList<Text>(
            find.descendant(of: stat, matching: find.byType(Text)),
          )
          .map((t) => t.data)
          .join(' ');
    }

    await showWith(null);
    final delivered = fill();
    expect(inDay('Spoiled'), findsNothing);
    expect(spoiledFigure(), isNull);

    await showWith(claim('pending'));
    expect(inDay('Spoiled'), findsOneWidget);
    expect(inDay('Checking'), findsOneWidget);
    final pink = fill();
    expect(pink, isNot(delivered));
    // The key shows Spoiled only in a month with such a day.
    expect(find.text('Spoiled (reported)'), findsOneWidget);
    expect(spoiledFigure(), '1 Spoiled');
    expect(find.text('1 spoiled day being checked'), findsOneWidget);

    await showWith(claim('approved'));
    expect(inDay('Not charged'), findsOneWidget);
    expect(fill(), pink);
    expect(spoiledFigure(), '1 Spoiled');
    expect(find.text('1 spoiled day being checked'), findsNothing);

    await showWith(claim('rejected'));
    expect(inDay('Spoiled'), findsNothing);
    expect(fill(), delivered);
    expect(find.text('Spoiled (reported)'), findsNothing);
    expect(spoiledFigure(), isNull);
  });

  testWidgets('the key shows only what the month has; the red dot only '
      'when one of two deliveries was missed (2026-12-22)', (tester) async {
    await show(tester, MilkBillsScreen(api: api, today: today));
    // One morning delivery, delivered: only Delivered in the key (the
    // calendar's; the month strip has its own figures).
    Finder inCalendar(String text) => find.descendant(
      of: find.byKey(const Key('calendarTile')),
      matching: find.text(text),
    );
    expect(inCalendar('Delivered'), findsOneWidget);
    for (final text in [
      'Missed',
      'Paused',
      'Not marked yet',
      'Spoiled (reported)',
    ]) {
      expect(inCalendar(text), findsNothing, reason: text);
    }
    expect(find.byKey(const Key('legend-partly-missed')), findsNothing);

    // An evening delivery that did not come, the same day.
    extra = {
      'date': '2026-11-10',
      'shift': 'evening',
      'outcome': 'not_delivered',
      'reason': 'customer_not_available',
      'items': [
        {...item, 'can_claim': null, 'amount_paise': 0},
      ],
    };
    await tester.pumpWidget(const SizedBox());
    await show(tester, MilkBillsScreen(api: api, today: today));
    expect(find.byKey(const Key('legend-partly-missed')), findsOneWidget);
    expect(
      find.text("Red dot: one of the day's deliveries was missed"),
      findsOneWidget,
    );
  });

  testWidgets('every answer is in the list, with the reason', (tester) async {
    Map<String, dynamic> claim(String id, Map<String, dynamic> more) => {
      'id': id,
      'status': 'approved',
      'quantity': 1,
      'approved_qty': 1,
      'amount_paise': 6000,
      'as_credit': true,
      'decision_note': null,
      'date': '2026-10-31',
      'shift': 'evening',
      'product_name': 'Curd',
      'measure': 'pack',
      'unit_label': '500 g',
      'problem': 'leaked',
      'created_at': '2026-11-01T03:30:00.000Z',
      ...more,
    };
    claims = [
      claim('c1', {}),
      claim('c2', {
        'status': 'rejected',
        'amount_paise': null,
        'decision_note': 'The photo shows another brand',
      }),
    ];
    await show(tester, SpoiledMilkScreen(api: api, now: today));
    expect(find.text('₹60 reimbursed'), findsOneWidget);
    expect(find.text('1 × 500 g comes off your next bill.'), findsOneWidget);
    expect(find.text('Not reimbursed'), findsOneWidget);
    expect(find.text('The photo shows another brand'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test(
    'the bill PDF: a spoiled day, and a credit apart from discounts',
    () async {
      final print = {
        'bill': {
          'month': '2026-11',
          'status': 'issued',
          'subtotal_paise': 18000,
          'discount_paise': 5000,
          'credit_paise': 4500,
          'return_credit_paise': 1500,
          'gst_paise': 0,
          'total_paise': 13000,
          'lines': <Object>[],
        },
        'customer': {
          'name': 'Asha',
          'phone': '+919876543210',
          'address': 'Hyd',
        },
        'settings': <String, dynamic>{},
        'deliveries': [
          {
            'date': '2026-11-10',
            'outcome': 'delivered',
            'items': [
              {'reimbursed_ml': 500},
            ],
          },
        ],
      };
      expect(
        billPdfDays(print).firstWhere((d) => d.date == '2026-11-10').text,
        'Reimbursed',
      );
      expect(await buildBillPdf(print), isNotEmpty);
      final bill = MilkBill.fromJson({
        'id': 'b1',
        'month': '2026-11',
        'status': 'issued',
        'total_paise': 13000,
        'discount_paise': 5000,
        'credit_paise': 4500,
        'return_credit_paise': 1500,
        'milk': <Object>[],
      });
      expect(bill.creditPaise, 4500);
      expect(bill.returnCreditPaise, 1500);
    },
  );
}
