import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sudhamrtam_customer_app/app/app_version.dart';
import 'package:sudhamrtam_customer_app/services/error_reporter.dart';

/// Errors the app meets reach Sudhamrtam (owner request 2026-12-25).
void main() {
  late List<http.Request> sent;
  late DateTime clock;

  ErrorReporter reporter({bool enabled = true, bool offline = false}) =>
      ErrorReporter(
        baseUrl: 'https://api.test/',
        enabled: enabled,
        platform: 'android',
        now: () => clock,
        httpClient: MockClient((request) async {
          if (offline) throw http.ClientException('No internet');
          sent.add(request);
          return http.Response('', 204);
        }),
      );

  setUp(() {
    sent = [];
    clock = DateTime(2026, 12, 25, 10);
  });

  test('sends the app, platform, version and the error', () async {
    await reporter().report(
      StateError('Bad state: no element'),
      StackTrace.fromString('#0 main (a.dart:1)'),
      screen: 'checkout',
    );
    expect(sent, hasLength(1));
    expect(sent.single.url.toString(), 'https://api.test/v1/app-errors');
    expect(jsonDecode(sent.single.body), {
      'app': 'customer',
      'platform': 'android',
      'version': appVersion,
      'screen': 'checkout',
      'message': 'Bad state: Bad state: no element',
      'stack': '#0 main (a.dart:1)',
    });
  });

  test('the same error at most every 10 minutes; at most 30 a run', () async {
    final r = reporter();
    await r.report(StateError('x'), null);
    await r.report(StateError('x'), null);
    expect(sent, hasLength(1));
    clock = clock.add(const Duration(minutes: 11));
    await r.report(StateError('x'), null);
    expect(sent, hasLength(2));
    for (var i = 0; i < 40; i++) {
      await r.report(StateError('e$i'), null);
    }
    expect(sent, hasLength(ErrorReporter.maxPerRun));
  });

  test('off outside release builds; no internet does not fail', () async {
    await reporter(enabled: false).report(StateError('x'), null);
    expect(sent, isEmpty);
    await reporter(offline: true).report(StateError('x'), null);
  });
}
