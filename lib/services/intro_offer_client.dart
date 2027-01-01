import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/milk_subscription.dart' show MilkDeliveryShift;

/// The introductory milk offer (owner request 2026-12-19): pay for 4
/// days, get 7, for new customers where the owner switches it on. The
/// server decides who sees it, the prices and which days are free.

DateTime _date(String value) {
  final p = value.split('-').map(int.parse).toList();
  return DateTime(p[0], p[1], p[2]);
}

String _dateKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// A quantity a day and what the offer comes to, GST included.
class IntroQuantity {
  const IntroQuantity({
    required this.quantityMl,
    required this.payPaise,
    required this.savePaise,
  });

  final int quantityMl;

  /// For all the days to pay.
  final int payPaise;

  /// What the free days are worth.
  final int savePaise;
}

class IntroShift {
  const IntroShift({required this.shift, required this.earliestStart});

  final MilkDeliveryShift shift;
  final DateTime earliestStart;
}

class IntroMilk {
  const IntroMilk({
    required this.productId,
    required this.name,
    required this.shifts,
    required this.quantities,
  });

  final String productId;
  final String name;
  final List<IntroShift> shifts;
  final List<IntroQuantity> quantities;
}

/// An offer this customer can start.
class IntroOffer {
  const IntroOffer({
    required this.id,
    required this.title,
    required this.payDays,
    required this.freeDays,
    required this.endsOn,
    required this.milks,
    this.openEnded = false,
  });

  factory IntroOffer.fromJson(Map<String, dynamic> json) => IntroOffer(
    id: json['id'] as String,
    title: json['title'] as String,
    payDays: json['pay_days'] as int,
    freeDays: json['free_days'] as int,
    endsOn: _date(json['ends_on'] as String),
    openEnded: json['open_ended'] == true,
    milks: [
      for (final m in (json['milks'] as List).cast<Map<String, dynamic>>())
        IntroMilk(
          productId: m['product_id'] as String,
          name: m['name'] as String,
          shifts: [
            for (final s in (m['shifts'] as List).cast<Map<String, dynamic>>())
              IntroShift(
                shift: MilkDeliveryShift.fromApi(s['shift'] as String),
                earliestStart: _date(s['earliest_start'] as String),
              ),
          ],
          quantities: [
            for (final q
                in (m['quantities'] as List).cast<Map<String, dynamic>>())
              IntroQuantity(
                quantityMl: q['quantity_ml'] as int,
                payPaise: q['pay_paise'] as int,
                savePaise: q['save_paise'] as int,
              ),
          ],
        ),
    ],
  );

  final String id;
  final String title;
  final int payDays;
  final int freeDays;

  /// The last day to start it.
  final DateTime endsOn;

  /// No end date: on until Sudhamrtam pauses or ends it (owner decisions
  /// 2027-01-01); [endsOn] is then only a day some weeks ahead.
  final bool openEnded;
  final List<IntroMilk> milks;

  int get days => payDays + freeDays;
}

/// The offer this customer has taken.
class MyIntroOffer {
  const MyIntroOffer({
    required this.planId,
    required this.productName,
    required this.payDays,
    required this.freeDays,
    required this.state,
    required this.startsOn,
    required this.endsOn,
    required this.deliveredDays,
    required this.freeDaysUsed,
  });

  factory MyIntroOffer.fromJson(Map<String, dynamic> json) => MyIntroOffer(
    planId: json['plan_id'] as String,
    productName: json['product_name'] as String,
    payDays: json['pay_days'] as int,
    freeDays: json['free_days'] as int,
    state: json['state'] as String,
    startsOn: _date(json['starts_on'] as String),
    endsOn: json['ends_on'] == null ? null : _date(json['ends_on'] as String),
    deliveredDays: json['delivered_days'] as int,
    freeDaysUsed: json['free_days_used'] as int,
  );

  final String planId;
  final String productName;
  final int payDays;
  final int freeDays;

  /// waiting (for approval), running or over.
  final String state;
  final DateTime startsOn;

  /// Null once the customer chose to keep it going.
  final DateTime? endsOn;
  final int deliveredDays;
  final int freeDaysUsed;

  bool get isWaiting => state == 'waiting';
  bool get isOver => state == 'over';
  int get days => payDays + freeDays;
  int get freeDaysLeft => freeDays - freeDaysUsed;
}

class IntroOfferException implements Exception {
  const IntroOfferException(this.message, {this.code});

  final String message;

  /// The server's reason (OFFER_ENDED, NOT_NEW, HOME_TAKEN...); null
  /// for connection problems.
  final String? code;

  @override
  String toString() => message;
}

typedef IntroOfferAnswer = ({
  IntroOffer? offer,
  MyIntroOffer? mine,
  bool needsAddress,
});

/// `/v1/intro-offer` on the Sudhamrtam server.
class IntroOfferClient {
  IntroOfferClient({
    required String baseUrl,
    required this.token,
    http.Client? httpClient,
    this.timeout = const Duration(seconds: 20),
  }) : _base = Uri.parse(baseUrl.endsWith('/') ? baseUrl : '$baseUrl/'),
       _http = httpClient ?? http.Client();

  final Uri _base;
  final String? Function() token;
  final http.Client _http;
  final Duration timeout;

  bool get isSignedIn => token() != null;

  Future<IntroOfferAnswer> fetch() async {
    final json = await _send('');
    final offer = json['offer'] as Map<String, dynamic>?;
    final mine = json['mine'] as Map<String, dynamic>?;
    return (
      offer: offer == null ? null : IntroOffer.fromJson(offer),
      mine: mine == null ? null : MyIntroOffer.fromJson(mine),
      needsAddress: json['needs_address'] as bool? ?? false,
    );
  }

  /// Starts it. The same [planId] again changes nothing, so a retry
  /// never makes a second subscription.
  Future<void> start(
    String offerId, {
    required String planId,
    required String productId,
    required int quantityMl,
    required MilkDeliveryShift shift,
    required DateTime startDate,
  }) => _send('/$offerId/start', {
    'plan_id': planId,
    'product_id': productId,
    'quantity_ml': quantityMl,
    'shift': shift.apiName,
    'start_date': _dateKey(startDate),
  });

  /// GET without a [body], else POST.
  Future<Map<String, dynamic>> _send(
    String path, [
    Map<String, Object?>? body,
  ]) async {
    final uri = _base.resolve('v1/intro-offer$path');
    final headers = {
      'authorization': 'Bearer ${token() ?? ''}',
      if (body != null) 'content-type': 'application/json',
    };
    final http.Response response;
    try {
      response =
          await (body == null
                  ? _http.get(uri, headers: headers)
                  : _http.post(uri, headers: headers, body: jsonEncode(body)))
              .timeout(timeout);
    } catch (_) {
      throw const IntroOfferException(
        'Could not reach Sudhamrtam. Check your connection and try again.',
      );
    }
    Object? json;
    try {
      json = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      json = null;
    }
    if (response.statusCode == 200 && json is Map<String, dynamic>) return json;
    // The server's messages are written for customers.
    final message = json is Map ? json['message'] : null;
    final code = json is Map ? json['error'] : null;
    throw IntroOfferException(
      response.statusCode < 500 && message is String && message.isNotEmpty
          ? message
          : 'Something went wrong. Please try again, or call us.',
      code: code is String ? code : 'HTTP_${response.statusCode}',
    );
  }
}

/// What the server last said about the offer for this customer. Asks
/// again whenever the account or its subscriptions change ([follow]).
class IntroOfferStore extends ChangeNotifier {
  IntroOfferStore(this.client);

  final IntroOfferClient client;

  IntroOffer? offer;
  MyIntroOffer? mine;
  bool needsAddress = false;

  /// The server was asked once (even if it did not answer).
  bool ready = false;

  bool _again = false;
  Future<void>? _running;

  void follow(Listenable changes) =>
      changes.addListener(() => unawaited(load()));

  /// Never throws; offline, what is known stays. Done when the latest
  /// answer is in, also when asked while another is on its way.
  Future<void> load() {
    _again = true;
    return _running ??= _run();
  }

  Future<void> _run() async {
    // Never done before [load] has kept it in [_running].
    await Future<void>.value();
    while (_again) {
      _again = false;
      if (!client.isSignedIn) {
        _set(null, null, false);
        continue;
      }
      try {
        final answer = await client.fetch();
        // Signed out while it was on its way.
        if (client.isSignedIn) {
          _set(answer.offer, answer.mine, answer.needsAddress);
        } else {
          _set(null, null, false);
        }
      } catch (_) {
        // A convenience: Subscriptions still works.
      }
    }
    _running = null;
    ready = true;
    notifyListeners();
  }

  void _set(IntroOffer? offer, MyIntroOffer? mine, bool needsAddress) {
    this.offer = offer;
    this.mine = mine;
    this.needsAddress = needsAddress;
  }
}
