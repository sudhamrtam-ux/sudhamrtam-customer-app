import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:sudhamrtam_customer_app/features/account/login_numbers_screen.dart';
import 'package:sudhamrtam_customer_app/services/login_numbers_client.dart';

const main_ = '+919999900001';
const wife = '+919999900002';
const son = '+919999900003';

/// Like the backend's /v1/me/login-numbers, with made-up numbers.
class FakeServer {
  String loginPhone = main_;
  List<Map<String, Object?>> others = [];
  final List<String> calls = [];
  bool offline = false;

  /// The next answer is this refusal.
  (int, String)? refuse;
  String? _asked;

  Map<String, Object?> _list() => {
    'main_phone': main_,
    'login_phone': loginPhone,
    'can_manage': loginPhone == main_,
    'max_others': 2,
    'others': others,
  };

  http.Response _json(int status, Object body) =>
      http.Response.bytes(utf8.encode(jsonEncode(body)), status);

  Future<http.Response> handle(http.Request request) async {
    if (offline) throw http.ClientException('offline');
    expect(request.headers['authorization'], 'Bearer tok');
    final what = request.url.path.replaceFirst('/v1/me/login-numbers', '');
    calls.add('${request.method} $what');
    final refused = refuse;
    if (refused != null) {
      refuse = null;
      return _json(refused.$1, {'error': 'X', 'message': refused.$2});
    }
    if (request.method == 'GET') return _json(200, _list());
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    switch (what) {
      case '/request':
        _asked = body['phone'] as String;
        return _json(200, {
          'challenge_id': 'c1',
          'expires_in_seconds': 300,
          'resend_after_seconds': 30,
        });
      case '/verify':
        expect(body['challenge_id'], 'c1');
        if (body['code'] != '123456') {
          return _json(400, {
            'error': 'INVALID_CODE',
            'message': 'The code is incorrect.',
          });
        }
        others = [
          ...others,
          {'phone': _asked, 'label': body['label'], 'added_at': 'x'},
        ];
        return _json(200, _list());
      case '/remove':
        others = [
          for (final o in others)
            if (o['phone'] != body['phone']) o,
        ];
        return _json(200, _list());
    }
    return _json(404, {'message': 'Route not found'});
  }
}

void main() {
  late FakeServer server;
  setUp(() => server = FakeServer());

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(420, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: LoginNumbersScreen(
          client: LoginNumbersClient(
            baseUrl: 'https://api.test',
            token: () => 'tok',
            httpClient: MockClient(server.handle),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> next(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('loginNumberNext')));
    await tester.pumpAndSettle();
  }

  testWidgets('the main number adds one with the code sent to it', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('+91 99999 00001'), findsOneWidget);
    expect(
      find.text('Main number, used on bills · This phone'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('loginNumberAdd')));
    await tester.pumpAndSettle();
    // Nothing is sent for a wrong number.
    await tester.enterText(find.byKey(const Key('loginNumberPhone')), '123');
    await next(tester);
    expect(
      find.text('Enter a valid 10-digit Indian mobile number.'),
      findsOneWidget,
    );
    expect(server.calls, ['GET ']);

    await tester.enterText(
      find.byKey(const Key('loginNumberPhone')),
      '99999 00002',
    );
    await tester.enterText(find.byKey(const Key('loginNumberLabel')), 'Wife');
    await next(tester);
    expect(
      find.text('Ask for the 6-digit code we sent to +91 99999 00002.'),
      findsOneWidget,
    );

    await tester.enterText(find.byKey(const Key('loginNumberCode')), '000000');
    await next(tester);
    expect(find.text('The code is incorrect.'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('loginNumberCode')), '123456');
    await next(tester);

    expect(find.byType(AddLoginNumberScreen), findsNothing);
    expect(find.text('Wife'), findsOneWidget);
    expect(find.text('+91 99999 00002'), findsOneWidget);
    expect(
      find.text('Added. They can now sign in with that number.'),
      findsOneWidget,
    );
  });

  testWidgets('a refusal is shown in the server\'s words', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('loginNumberAdd')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('loginNumberPhone')),
      '9999900002',
    );
    server.refuse = (409, 'This number already logs in to your account.');
    await next(tester);
    expect(
      find.text('This number already logs in to your account.'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('loginNumberCode')), findsNothing);
  });

  testWidgets('removing asks first; two added is the most', (tester) async {
    server.others = [
      {'phone': wife, 'label': 'Wife', 'added_at': 'x'},
      {'phone': son, 'label': null, 'added_at': 'x'},
    ];
    await open(tester);
    expect(find.byKey(const Key('loginNumbersFull')), findsOneWidget);
    expect(find.byKey(const Key('loginNumberAdd')), findsNothing);

    final remove = find.byKey(const Key('loginNumberRemove-$wife'));
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(find.text('Remove Wife?'), findsOneWidget);
    await tester.tap(find.text('Keep'));
    await tester.pumpAndSettle();
    expect(server.calls, ['GET ']);

    await tester.tap(remove);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('loginNumberRemoveYes')));
    await tester.pumpAndSettle();
    expect(find.text('Wife'), findsNothing);
    expect(find.text('+91 99999 00003'), findsOneWidget);
    expect(find.byKey(const Key('loginNumberAdd')), findsOneWidget);
  });

  testWidgets('an added number sees the list but cannot change it', (
    tester,
  ) async {
    server
      ..loginPhone = wife
      ..others = [
        {'phone': wife, 'label': 'Wife', 'added_at': 'x'},
      ];
    await open(tester, size: const Size(1440, 900));
    expect(find.text('+91 99999 00002 · This phone'), findsOneWidget);
    expect(find.byKey(const Key('loginNumbersMainOnly')), findsOneWidget);
    expect(find.byKey(const Key('loginNumberAdd')), findsNothing);
    expect(find.byKey(const Key('loginNumberRemove-$wife')), findsNothing);
  });

  testWidgets('offline: says so and tries again', (tester) async {
    server.offline = true;
    await open(tester);
    expect(find.textContaining('Could not reach Sudhamrtam'), findsOneWidget);
    server.offline = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('+91 99999 00001'), findsOneWidget);
    expect(find.textContaining('Could not reach'), findsNothing);
  });
}
