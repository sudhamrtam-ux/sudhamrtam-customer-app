import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:sudhamrtam_customer_app/features/milk_bills/bill_pdf.dart';
import 'package:sudhamrtam_customer_app/features/orders/order_receipt_pdf.dart';
import 'package:sudhamrtam_customer_app/models/customer_order.dart';
import 'package:sudhamrtam_customer_app/models/order_item.dart';
import 'package:sudhamrtam_customer_app/services/order_api_client.dart';

/// Bill messages (owner request 2026-12-29): wishes or offers set on the
/// staff app, shown just above "Thank you" on milk bills and receipts.
void main() {
  int pages(Uint8List bytes) =>
      RegExp(r'/Type\s*/Page[^s]')
          .allMatches(String.fromCharCodes(bytes))
          .length;

  final long = ('Happy New Year from Sudhamrtam! ' * 8)
      .substring(0, 200)
      .trim();

  test('only non-empty texts, cut to letters the PDF fonts have', () {
    expect(billMessagesOf(null), isEmpty);
    expect(billMessagesOf('not a list'), isEmpty);
    expect(billMessagesOf([' Happy Sankranti! ', '', '  ', 7, 'Rs. 50 off']), [
      'Happy Sankranti!',
      'Rs. 50 off',
    ]);
  });

  test(
    'the fullest milk bill still fits on one page with two long messages',
    () async {
      final data = {
        'bill': {
          'id': 'b1',
          'month': '2026-10',
          'status': 'issued',
          'total_paise': 279000,
          'subtotal_paise': 279000,
          'total_ml': 31000,
          'due_date': '2026-11-07',
          'issued_at': '2026-11-01T01:30:00.000Z',
          'lines': [
            for (var d = 1; d <= 31; d++)
              {
                'delivery_date': '2026-10-${d.toString().padLeft(2, '0')}',
                'shift': 'morning',
                'product_id': 'buffalo_milk',
                'product_name': 'Buffalo Milk',
                'quantity_ml': 1000,
                'unit_price_paise': 9000,
                'amount_paise': 9000,
                'gst_rate_bp': 0,
              },
          ],
        },
        'customer': {
          'name': 'Asha Reddy (sample)',
          'phone': '+919876543210',
          'address': 'Flat 101, Green Towers, Hyderabad (sample)',
        },
        'plans': <Object>[],
        'deliveries': <Object>[],
        'settings': {
          'account_name': 'Sudhamrtam',
          'account_number': '123456789012',
          'bank_name': 'Sample Bank',
          'ifsc': 'SAMP0001234',
          'payee_phone': '9876500000',
          'upi_id': 'sudhamrtam@upi',
        },
      };
      final without = await buildBillPdf(data);
      final bytes = await buildBillPdf({
        ...data,
        'messages': [long, 'Sankranti offer from 10 Jan.'],
      });
      expect(pages(without), 1);
      expect(pages(bytes), 1);
      expect(bytes.length, greaterThan(without.length));
      // A copy to look at when BILL_PDF_OUT is set.
      final out = Platform.environment['BILL_PDF_OUT'];
      if (out != null) File(out).writeAsBytesSync(bytes);
    },
  );

  test('the order receipt shows them and stays one page', () async {
    final order = CustomerOrder(
      id: 'a' * 32,
      createdAt: DateTime(2026, 12, 29, 7, 9),
      deliveryDate: '2026-12-30',
      items: const [
        OrderItem(
          productId: 'curd',
          productName: 'Curd',
          unit: '500 g',
          quantity: 2,
          unitPrice: 60,
        ),
      ],
      fulfillmentMethod: FulfillmentMethod.delivery,
      paymentMethod: OrderPaymentMethod.cashOnDelivery,
      deliveryAddress: 'Flat 101, Green Towers, Hyderabad (sample)',
      recipientName: 'Asha (sample)',
      recipientPhone: '9876543210',
    );
    Future<Uint8List> receipt(List<String> messages) => buildOrderReceiptPdf(
      order,
      orderRef: 'SUD0000027',
      payment: 'Cash on Delivery',
      status: 'Delivery pending',
      messages: messages,
    );
    final without = await receipt(const []);
    final bytes = await receipt([long, 'Sankranti offer from 10 Jan.']);
    expect(pages(bytes), 1);
    expect(bytes.length, greaterThan(without.length));
    final out = Platform.environment['RECEIPT_PDF_OUT'];
    if (out != null) File(out).writeAsBytesSync(bytes);
  });

  test('asks the server for the receipt messages of an order', () async {
    final asked = <String>[];
    final api = OrderApiClient(
      baseUrl: 'http://api.test',
      token: () => 'tok',
      httpClient: MockClient((request) async {
        asked.add('${request.method} ${request.url.path}');
        expect(request.headers['authorization'], 'Bearer tok');
        return http.Response(
          jsonEncode({
            'messages': ['Happy New Year!', 'Sankranti offer'],
          }),
          200,
        );
      }),
    );
    expect(await api.fetchReceiptMessages('o1'), [
      'Happy New Year!',
      'Sankranti offer',
    ]);
    expect(asked, ['GET /v1/orders/o1/receipt-messages']);
  });
}
