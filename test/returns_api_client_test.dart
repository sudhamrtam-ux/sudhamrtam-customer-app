import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:sudhamrtam_customer_app/features/orders/track_order_sheet.dart';
import 'package:sudhamrtam_customer_app/services/order_api_client.dart';
import 'package:sudhamrtam_customer_app/services/returns_api_client.dart';

/// Track order and returns as the server sends them (backend
/// returns step 1, 2026-12-26).
void main() {
  test('track lines: done steps, then what is still to come', () {
    final placed = TrackStep(step: 'placed', at: DateTime.utc(2026, 11, 7, 10));
    expect(
      trackLines([placed], deliveryDate: '2026-11-08').map((l) => l.title),
      ['Order placed', 'Out for delivery', 'Delivered'],
    );
    final lines = trackLines([
      placed,
      const TrackStep(
        step: 'on_list',
        deliveryDate: '2026-11-08',
        shift: 'morning',
      ),
      TrackStep(
        step: 'delivered',
        at: DateTime.utc(2026, 11, 8, 1),
        deliveryDate: '2026-11-08',
        shift: 'morning',
      ),
    ]);
    expect(lines.map((l) => l.title), [
      'Order placed',
      'Out for delivery',
      'Delivered',
    ]);
    expect(lines.every((l) => l.done), isTrue);
    expect(lines[1].detail, 'Sun 8 Nov, morning');
    final cancelled = trackLines([
      placed,
      TrackStep(step: 'cancelled', at: DateTime.utc(2026, 11, 7, 12)),
    ]);
    expect(cancelled.map((l) => l.title), ['Order placed', 'Cancelled']);
    expect(cancelled.last.bad, isTrue);
  });

  test('reads requests and sends one with photos', () async {
    final sent = <Map<String, dynamic>>[];
    final api = ReturnsApiClient(
      baseUrl: 'http://api.test',
      token: () => 'tok',
      httpClient: MockClient((request) async {
        expect(request.headers['authorization'], 'Bearer tok');
        if (request.method == 'POST') {
          sent.add(jsonDecode(request.body) as Map<String, dynamic>);
          return http.Response(
            jsonEncode({
              'return': {
                'id': 'r1',
                'order_id': 'o1',
                'order_ref': 'SUD0000001',
                'wants': 'refund',
                'problem': 'damaged',
                'items': [
                  {
                    'line_no': 2,
                    'product_id': 'buffalo_ghee',
                    'product_name': 'Buffalo Ghee',
                    'unit_label': '1 kg',
                    'quantity': 1,
                    'amount_paise': 88000,
                  },
                ],
                'value_paise': 88000,
                'photos': 1,
                'status': 'pending',
                'created_at': '2026-11-08T02:00:00.000Z',
              },
            }),
            201,
          );
        }
        return http.Response(
          jsonEncode({
            'order_ref': 'SUD0000001',
            'items': [
              {
                'line_no': 1,
                'product_id': 'curd',
                'product_name': 'Curd',
                'unit_label': '500 g',
                'quantity': 2,
                'returnable_qty': 0,
                'returnable_until': null,
                'not_returnable': 'fresh_dairy',
              },
            ],
          }),
          200,
        );
      }),
    );
    final lines = await api.returnable('o1');
    expect(lines.single.canAsk, isFalse);
    expect(lines.single.notReturnable, 'fresh_dairy');
    final r = await api.ask(
      'o1',
      items: {2: 1},
      wants: 'refund',
      problem: 'damaged',
      note: '  Jar cracked ',
      photos: [utf8.encode('photo')],
    );
    expect(sent.single, {
      'items': [
        {'line_no': 2, 'quantity': 1},
      ],
      'wants': 'refund',
      'problem': 'damaged',
      'note': 'Jar cracked',
      'photos_base64': [base64Encode(utf8.encode('photo'))],
    });
    expect(r.isPending, isTrue);
    expect(r.items.single.amountPaise, 88000);
  });

  test('a refusal keeps the server code', () async {
    final api = ReturnsApiClient(
      baseUrl: 'http://api.test',
      token: () => 'tok',
      httpClient: MockClient(
        (_) async => http.Response(
          jsonEncode({'error': 'TOO_LATE', 'message': 'Too late.'}),
          409,
        ),
      ),
    );
    await expectLater(
      api.track('o1'),
      throwsA(
        isA<ReturnsException>().having((e) => e.code, 'code', 'TOO_LATE'),
      ),
    );
    final signedOut = ReturnsApiClient(
      baseUrl: 'http://api.test',
      token: () => null,
    );
    expect(signedOut.isSignedIn, isFalse);
  });

  test('orders say until when they can be returned, and what they replace', () {
    final s = OrderPaymentStatus.fromOrderJson({
      'payment_method': 'cash_on_delivery',
      'status': 'delivered',
      'return_until': '2026-11-09T01:00:00.000Z',
      'replacement_for_ref': 'SUD0000001',
    });
    expect(s.returnUntil, DateTime.utc(2026, 11, 9, 1));
    expect(s.replacementForRef, 'SUD0000001');
    final plain = OrderPaymentStatus.fromOrderJson({
      'payment_method': 'cash_on_delivery',
      'status': 'pending',
    });
    expect(plain.returnUntil, isNull);
    expect(plain.replacementForRef, isNull);
  });
}
