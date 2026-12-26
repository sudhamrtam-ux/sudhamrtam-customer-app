import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:sudhamrtam_customer_app/features/orders/return_request_screen.dart';
import 'package:sudhamrtam_customer_app/services/returns_api_client.dart';

/// "Return or replace items" (owner decisions 2026-12-26): choose the
/// items, refund or replacement, what was wrong, 1-3 photos. Fresh Dairy
/// is not offered. Names and prices are SAMPLE data.
void main() {
  const orderId = 'aaaa0000aaaa0000aaaa0000aaaa0001';
  final photo = Uint8List.fromList(List.filled(200, 7));

  Map<String, Object?> line(
    int no,
    String name, {
    int quantity = 1,
    int returnable = 1,
    String? why,
  }) => {
    'line_no': no,
    'product_id': 'p$no',
    'product_name': name,
    'unit_label': '1 kg',
    'quantity': quantity,
    'returnable_qty': why == null ? returnable : 0,
    'returnable_until': why == null ? '2026-11-09T01:00:00.000Z' : null,
    'not_returnable': why,
  };

  late List<http.Request> requests;
  late List<Map<String, Object?>> lines;
  late ReturnsApiClient api;

  setUp(() {
    requests = [];
    lines = [
      line(1, 'Curd', quantity: 2, why: 'fresh_dairy'),
      line(2, 'Buffalo Ghee', quantity: 2, returnable: 2),
    ];
    api = ReturnsApiClient(
      baseUrl: 'http://api.test',
      token: () => 'tok',
      httpClient: MockClient((request) async {
        requests.add(request);
        if (request.method == 'POST') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'return': {
                'id': 'r1',
                'order_id': orderId,
                'order_ref': 'SUD0000001',
                'wants': body['wants'],
                'problem': body['problem'],
                'items': [
                  {
                    'line_no': 2,
                    'product_id': 'p2',
                    'product_name': 'Buffalo Ghee',
                    'unit_label': '1 kg',
                    'quantity': 2,
                    'amount_paise': 176000,
                  },
                ],
                'value_paise': 176000,
                'photos': 1,
                'status': 'pending',
                'created_at': '2026-11-08T02:00:00.000Z',
              },
            }),
            201,
          );
        }
        return http.Response(
          jsonEncode({'order_ref': 'SUD0000001', 'items': lines}),
          200,
        );
      }),
    );
    pickReturnPhoto = (_) async => photo;
  });

  Future<List<bool?>> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final results = <bool?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async => results.add(
                await Navigator.of(context).push<bool>(
                  MaterialPageRoute(
                    builder: (_) => ReturnRequestScreen(
                      orderId: orderId,
                      orderRef: 'SUD0000001',
                      api: api,
                    ),
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    for (var i = 0; i < 100; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
      if (find.text('Buffalo Ghee').evaluate().isNotEmpty) break;
    }
    await tester.pumpAndSettle();
    return results;
  }

  Future<void> tapSend(WidgetTester tester) async {
    await tester.ensureVisible(find.byKey(const Key('return-send')));
    await tester.tap(find.byKey(const Key('return-send')));
    for (var i = 0; i < 30; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
  }

  testWidgets('Fresh Dairy is not offered; the reply time is said', (
    tester,
  ) async {
    await open(tester);
    expect(requests.single.url.path, '/v1/orders/$orderId/returnable');
    expect(
      find.text(
        "Fresh Dairy items can't be returned in the app. Please message us "
        'in Help & Support.',
      ),
      findsOneWidget,
    );
    final curd = tester.widget<Checkbox>(
      find.byKey(const Key('return-item-1')),
    );
    expect(curd.onChanged, isNull);
    expect(
      find.textContaining("We'll reply within 24–48 hours."),
      findsOneWidget,
    );
    // The one item that can be asked about is chosen already.
    expect(
      tester.widget<Checkbox>(find.byKey(const Key('return-item-2'))).value,
      isTrue,
    );
  });

  testWidgets('asks what is missing, then sends it with the photo', (
    tester,
  ) async {
    final results = await open(tester);
    await tapSend(tester);
    expect(find.text('Say what was wrong.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('return-problem-damaged')));
    await tester.pump();
    await tapSend(tester);
    expect(find.text('Add at least one photo.'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('return-choose-photo')));
    await tester.tap(find.byKey(const Key('return-choose-photo')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('return-photo-0')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('return-more-2')));
    await tester.tap(find.byKey(const Key('return-more-2')));
    await tester.tap(find.text('Replacement'));
    await tester.enterText(find.byKey(const Key('return-note')), 'Jar cracked');
    await tester.pump();

    await tapSend(tester);
    final sent = requests.last;
    expect(sent.method, 'POST');
    expect(jsonDecode(sent.body), {
      'items': [
        {'line_no': 2, 'quantity': 2},
      ],
      'wants': 'replacement',
      'problem': 'damaged',
      'note': 'Jar cracked',
      'photos_base64': [base64Encode(photo)],
    });
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('return-sent')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('return-sent')),
        matching: find.textContaining("We'll reply within 24–48 hours."),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('return-sent-ok')));
    await tester.pumpAndSettle();
    expect(results, [true]);
  });

  testWidgets('"Something else" needs a few words; at most three photos', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('return-problem-other')));
    for (var i = 0; i < 3; i++) {
      await tester.ensureVisible(find.byKey(const Key('return-choose-photo')));
      await tester.tap(find.byKey(const Key('return-choose-photo')));
      await tester.pumpAndSettle();
    }
    final choose = tester.widget<OutlinedButton>(
      find.byKey(const Key('return-choose-photo')),
    );
    expect(choose.onPressed, isNull);
    await tester.tap(find.byKey(const Key('return-photo-remove-2')));
    await tester.pump();
    expect(find.byKey(const Key('return-photo-2')), findsNothing);
    await tapSend(tester);
    expect(find.text('Please type what was wrong.'), findsOneWidget);
    expect(requests.where((r) => r.method == 'POST'), isEmpty);
  });

  testWidgets('a refusal from the server is shown; nothing to ask about', (
    tester,
  ) async {
    lines = [
      line(1, 'Curd', why: 'fresh_dairy'),
      line(2, 'Ghee', why: 'too_late'),
    ];
    await open(tester);
    expect(find.byKey(const Key('return-none')), findsOneWidget);
    expect(find.byKey(const Key('return-send')), findsNothing);
    expect(
      find.text('More than 24 hours since it was delivered.'),
      findsOneWidget,
    );
  });
}
