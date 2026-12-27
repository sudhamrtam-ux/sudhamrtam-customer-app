import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../core/lang.dart';

/// Asking for a return failed. [code] is the server's stable code when
/// it refused (TOO_LATE, NOT_RETURNABLE...), null for connection
/// problems.
class ReturnsException implements Exception {
  final String message;
  final String? code;

  const ReturnsException(this.message, {this.code});

  @override
  String toString() => message;
}

/// A step of "Track order", oldest first; [at] null: not yet.
class TrackStep {
  const TrackStep({required this.step, this.at, this.deliveryDate, this.shift});

  /// placed, packed, on_list, delivered, not_delivered or cancelled.
  final String step;
  final DateTime? at;

  /// on_list, delivered, not_delivered: the day (YYYY-MM-DD) and shift.
  final String? deliveryDate;
  final String? shift;

  factory TrackStep.fromJson(Map<String, dynamic> json) => TrackStep(
    step: json['step'] as String,
    at: json['at'] == null ? null : DateTime.parse(json['at'] as String),
    deliveryDate: json['delivery_date'] as String?,
    shift: json['shift'] as String?,
  );
}

/// An item of a delivered order and whether it can be asked about.
class ReturnableLine {
  const ReturnableLine({
    required this.lineNo,
    required this.productId,
    required this.productName,
    required this.unitLabel,
    required this.quantity,
    required this.returnableQty,
    this.returnableUntil,
    this.notReturnable,
  });

  final int lineNo;
  final String productId;
  final String productName;
  final String unitLabel;
  final int quantity;

  /// How many may still be asked about (0 when [notReturnable]).
  final int returnableQty;

  /// 24 hours after the item was delivered.
  final DateTime? returnableUntil;

  /// fresh_dairy, not_delivered, too_late, already_asked, or null.
  final String? notReturnable;

  bool get canAsk => notReturnable == null && returnableQty > 0;

  factory ReturnableLine.fromJson(Map<String, dynamic> json) => ReturnableLine(
    lineNo: (json['line_no'] as num).toInt(),
    productId: json['product_id'] as String,
    productName: json['product_name'] as String,
    unitLabel: json['unit_label'] as String,
    quantity: (json['quantity'] as num).toInt(),
    returnableQty: (json['returnable_qty'] as num).toInt(),
    returnableUntil: json['returnable_until'] == null
        ? null
        : DateTime.parse(json['returnable_until'] as String),
    notReturnable: json['not_returnable'] as String?,
  );
}

/// An item of a return request.
class ReturnItem {
  const ReturnItem({
    required this.lineNo,
    required this.productId,
    required this.productName,
    required this.unitLabel,
    required this.quantity,
    required this.amountPaise,
  });

  final int lineNo;
  final String productId;
  final String productName;
  final String unitLabel;
  final int quantity;

  /// What it cost on the order, after the order's discount.
  final int amountPaise;

  factory ReturnItem.fromJson(Map<String, dynamic> json) => ReturnItem(
    lineNo: (json['line_no'] as num).toInt(),
    productId: json['product_id'] as String,
    productName: json['product_name'] as String,
    unitLabel: json['unit_label'] as String,
    quantity: (json['quantity'] as num).toInt(),
    amountPaise: (json['amount_paise'] as num).toInt(),
  );
}

/// A return or replacement request, as the server keeps it.
class CustomerReturn {
  const CustomerReturn({
    required this.id,
    required this.orderId,
    required this.orderRef,
    required this.wants,
    required this.problem,
    required this.items,
    required this.valuePaise,
    required this.photos,
    required this.status,
    required this.createdAt,
    this.askedBy = 'customer',
    this.note,
    this.decision,
    this.amountPaise,
    this.refundWay,
    this.refundedAt,
    this.creditedMonth,
    this.replacementDate,
    this.replacementOrderRef,
    this.collectBack = false,
    this.collected,
    this.decisionNote,
    this.decidedAt,
  });

  final String id;
  final String orderId;
  final String orderRef;

  /// customer, or staff (recorded for the customer).
  final String askedBy;

  /// replacement or refund.
  final String wants;

  /// damaged, bad_quality, wrong_item, missing_item, expired or other.
  final String problem;
  final String? note;
  final List<ReturnItem> items;
  final int valuePaise;
  final int photos;

  /// pending, approved or rejected.
  final String status;
  final String? decision;
  final int? amountPaise;

  /// cashfree, bill or cash_upi.
  final String? refundWay;
  final DateTime? refundedAt;

  /// A refund that came off a milk bill: that bill's month ("2026-12").
  final String? creditedMonth;
  final String? replacementDate;
  final String? replacementOrderRef;
  final bool collectBack;

  /// collected or not_given, once the delivery partner marks it.
  final String? collected;

  /// The reason when not approved.
  final String? decisionNote;
  final DateTime? decidedAt;
  final DateTime createdAt;

  bool get isPending => status == 'pending';

  factory CustomerReturn.fromJson(Map<String, dynamic> json) {
    DateTime? at(String key) =>
        json[key] == null ? null : DateTime.parse(json[key] as String);
    return CustomerReturn(
      id: json['id'] as String,
      orderId: json['order_id'] as String,
      orderRef: json['order_ref'] as String,
      askedBy: json['asked_by'] as String? ?? 'customer',
      wants: json['wants'] as String,
      problem: json['problem'] as String,
      note: json['note'] as String?,
      items: [
        for (final i in (json['items'] as List? ?? const []))
          ReturnItem.fromJson(i as Map<String, dynamic>),
      ],
      valuePaise: (json['value_paise'] as num?)?.toInt() ?? 0,
      photos: (json['photos'] as num?)?.toInt() ?? 0,
      status: json['status'] as String,
      decision: json['decision'] as String?,
      amountPaise: (json['amount_paise'] as num?)?.toInt(),
      refundWay: json['refund_way'] as String?,
      refundedAt: at('refunded_at'),
      creditedMonth: json['credited_month'] as String?,
      replacementDate: json['replacement_date'] as String?,
      replacementOrderRef: json['replacement_order_ref'] as String?,
      collectBack: json['collect_back'] as bool? ?? false,
      collected: json['collected'] as String?,
      decisionNote: json['decision_note'] as String?,
      decidedAt: at('decided_at'),
      createdAt: DateTime.parse(json['created_at'] as String),
    );
  }
}

/// Track order, and returns and replacements (owner decisions
/// 2026-12-26; `/v1/orders/{id}/track`, `/returnable`, `/returns`,
/// `/v1/returns`). Signed-in customers only.
class ReturnsApiClient {
  ReturnsApiClient({
    required String baseUrl,
    required this.token,
    http.Client? httpClient,
    this.timeout = const Duration(seconds: 30),
  }) : _baseUri = Uri.parse(baseUrl.endsWith('/') ? baseUrl : '$baseUrl/'),
       _http = httpClient ?? http.Client();

  final Uri _baseUri;

  /// The session token, or null when signed out.
  final String? Function() token;
  final http.Client _http;
  final Duration timeout;

  bool get isSignedIn => token() != null;

  /// Where the order is now.
  Future<List<TrackStep>> track(String orderId) async {
    final json = await _json('GET', 'v1/orders/$orderId/track');
    return [
      for (final s in json['steps'] as List)
        TrackStep.fromJson(s as Map<String, dynamic>),
    ];
  }

  /// The order's items and which may be asked about.
  Future<List<ReturnableLine>> returnable(String orderId) async {
    final json = await _json('GET', 'v1/orders/$orderId/returnable');
    return [
      for (final i in json['items'] as List)
        ReturnableLine.fromJson(i as Map<String, dynamic>),
    ];
  }

  /// Asks for a refund or a replacement of [items] (line number to
  /// quantity), with 1 to 3 photos (JPEG or PNG).
  Future<CustomerReturn> ask(
    String orderId, {
    required Map<int, int> items,
    required String wants,
    required String problem,
    String? note,
    required List<Uint8List> photos,
  }) async {
    final json = await _json('POST', 'v1/orders/$orderId/returns', {
      'items': [
        for (final e in items.entries) {'line_no': e.key, 'quantity': e.value},
      ],
      'wants': wants,
      'problem': problem,
      if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
      'photos_base64': [for (final p in photos) base64Encode(p)],
    });
    return CustomerReturn.fromJson(json['return'] as Map<String, dynamic>);
  }

  /// The customer's requests, newest first.
  Future<List<CustomerReturn>> mine() async {
    final json = await _json('GET', 'v1/returns');
    return [
      for (final r in json['returns'] as List)
        CustomerReturn.fromJson(r as Map<String, dynamic>),
    ];
  }

  /// Photo [n] (1-3) of request [id].
  Future<Uint8List> photo(String id, int n) async {
    final response = await _send('GET', 'v1/returns/$id/photos/$n');
    if (response.statusCode == 200) return response.bodyBytes;
    throw _failure(response, null);
  }

  Future<Map<String, dynamic>> _json(
    String method,
    String path, [
    Map<String, Object?>? body,
  ]) async {
    final response = await _send(method, path, body);
    Map<String, dynamic>? json;
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map<String, dynamic>) json = decoded;
    } catch (_) {
      // Not JSON.
    }
    final status = response.statusCode;
    if ((status == 200 || status == 201) && json != null) return json;
    throw _failure(response, json);
  }

  static ReturnsException _failure(
    http.Response response,
    Map<String, dynamic>? json,
  ) {
    final status = response.statusCode;
    if (status == 401) {
      return ReturnsException(tr('Please sign in again.'), code: 'SIGN_IN');
    }
    final code = json?['error'] as String?;
    if (code != null) {
      return ReturnsException(
        json?['message'] as String? ?? tr('Sudhamrtam could not take this.'),
        code: code,
      );
    }
    return ReturnsException(
      'Sudhamrtam could not answer right now ($status). Please try again.',
    );
  }

  Future<http.Response> _send(
    String method,
    String path, [
    Map<String, Object?>? body,
  ]) async {
    final session = token();
    if (session == null) {
      throw ReturnsException(tr('Please sign in first.'), code: 'SIGN_IN');
    }
    final request = http.Request(method, _baseUri.resolve(path))
      ..headers['authorization'] = 'Bearer $session';
    if (body != null) {
      request.headers['content-type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    try {
      return await http.Response.fromStream(
        await _http.send(request).timeout(timeout),
      ).timeout(timeout);
    } on Exception {
      throw ReturnsException(
        tr('Could not reach Sudhamrtam. Check your connection and try again.'),
      );
    }
  }
}
