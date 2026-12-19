import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:sudhamrtam_customer_app/database/customer_address_database_service.dart';
import 'package:sudhamrtam_customer_app/database/milk_database_service.dart';
import 'package:sudhamrtam_customer_app/features/account/address_numbers_screen.dart';
import 'package:sudhamrtam_customer_app/services/account_api_client.dart';
import 'package:sudhamrtam_customer_app/services/account_sync_service.dart';
import 'package:sudhamrtam_customer_app/services/phone_auth_service.dart';

/// The server: a named customer and their addresses; a PUT keeps the
/// tower and flat as the real server does (numbers in a society).
class _Server {
  final addresses = <String, Map<String, Object?>>{};
  final puts = <Map<String, Object?>>[];
  bool refuse = false;

  static Map<String, Object?> flora(
    String id, {
    required String? block,
    required String? flat,
    bool isDefault = true,
    bool isHouse = false,
  }) => {
    'id': id,
    'area_id': 'praneeth_pranav_flora',
    'label': isDefault ? 'Home' : 'Office',
    'recipient_name': 'Asha',
    'phone_e164': '+919999900001',
    'address_line1': 'Road 1',
    'address_line2': null,
    'landmark': '',
    'city': 'Hyderabad',
    'state': 'Telangana',
    'postal_code': '500090',
    'latitude': 17.5,
    'longitude': 78.4,
    'is_default': isDefault,
    'is_billing': false,
    'created_at': '2026-12-01T00:00:00.000Z',
    'updated_at': '2026-12-01T00:00:00.000Z',
    'society_id': isHouse ? null : 'flora',
    'society_name': isHouse ? null : 'Praneeth Pranav Flora',
    'society_other': null,
    'block': block,
    'flat': flat,
    'is_house': isHouse,
    'delivery_note': null,
  };

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path;
    if (path == '/v1/me') {
      return http.Response(
        jsonEncode({
          'customer': {
            'id': 'cust-1',
            'phone_e164': '+919999900001',
            'full_name': 'Asha',
            'email': null,
            'reg_no': null,
          },
        }),
        200,
      );
    }
    if (path == '/v1/addresses') {
      return http.Response(
        jsonEncode({'addresses': addresses.values.toList()}),
        200,
      );
    }
    if (path.startsWith('/v1/addresses/') && request.method == 'PUT') {
      final id = path.substring('/v1/addresses/'.length);
      final body = jsonDecode(request.body) as Map<String, Object?>;
      puts.add(body);
      if (refuse) {
        return http.Response(
          jsonEncode({
            'error': {
              'code': 'INVALID_ADDRESS',
              'message': 'Enter the flat number only.',
            },
          }),
          422,
        );
      }
      final kept = {
        ...addresses[id]!,
        'block': body['block'],
        'flat': body['flat'],
      };
      addresses[id] = kept;
      return http.Response(jsonEncode({'address': kept}), 200);
    }
    return http.Response('{}', 404);
  }
}

class _Auth implements PhoneAuthGateway {
  final _changes = StreamController<AuthUser?>.broadcast();
  AuthUser? user = const AuthUser(uid: 'cust-1', phoneNumber: '+919999900001');

  @override
  AuthUser? get currentUser => user;

  @override
  Stream<AuthUser?> authStateChanges() => _changes.stream;

  @override
  Future<void> signOut() async {
    user = null;
    _changes.add(null);
  }

  @override
  Future<PhoneCodeRequest> requestCode(String p, {int? resendToken}) =>
      throw UnimplementedError();

  @override
  Future<AuthUser> confirmCode(String v, String c) =>
      throw UnimplementedError();
}

void main() {
  late Directory directory;
  late _Server server;
  late _Auth auth;
  late AccountSyncService sync;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('sudhamrtam_numbers_');
    MilkDatabaseService.instance.configureForTesting(
      factory: databaseFactoryFfi,
      databasePath: '${directory.path}${Platform.pathSeparator}n.db',
    );
    server = _Server();
    auth = _Auth();
    sync = AccountSyncService(
      api: AccountApiClient(
        baseUrl: 'http://api.test',
        token: () => auth.user == null ? null : 'tok',
        httpClient: MockClient(server.handle),
      ),
      auth: auth,
    );
  });

  tearDown(() async {
    sync.dispose();
    await MilkDatabaseService.instance.close();
    MilkDatabaseService.instance.resetTestingConfiguration();
    await directory.delete(recursive: true);
  });

  /// Fetches the account, then runs [ensureAddressNumbers] from a page.
  Future<List<bool>> start(WidgetTester tester, {bool fetch = true}) async {
    if (fetch) await tester.runAsync(sync.syncNow);
    final results = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async => results.add(
                await ensureAddressNumbers(context, account: sync),
              ),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    return results;
  }

  /// Lets the database and fake server work until [done], 10 seconds at
  /// most (2 were too few at the start of a full run, 2026-12-19).
  Future<void> waitFor(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 500 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(done(), isTrue);
  }

  bool showing() => find.byType(AddressNumbersScreen).evaluate().isNotEmpty;

  group('tower and flat as numbers at app start (owner decisions 2026-12-08)', () {
    testWidgets('a wrong flat is asked; tower kept; saved to the server', (
      tester,
    ) async {
      server.addresses['home_1'] = _Server.flora(
        'home_1',
        block: '4',
        flat: '309, TOWER NO 4',
      );
      final results = await start(tester);
      await waitFor(tester, showing);

      expect(find.text('Your flat'), findsOneWidget);
      expect(find.byType(BackButton), findsNothing);
      expect(find.textContaining('in Praneeth Pranav Flora'), findsOneWidget);
      expect(
        find.text('You had typed: Tower: 4 · Flat: 309, TOWER NO 4'),
        findsOneWidget,
      );
      // The tower was a number: filled in. The flat was not: empty.
      String text(String key) => tester
          .widget<TextFormField>(find.byKey(Key(key)))
          .controller!
          .text;
      expect(text('numbersTowerField'), '4');
      expect(text('numbersFlatField'), '');

      await tester.tap(find.byKey(const Key('numbersSave')));
      await tester.pump();
      expect(
        find.text(
          'Enter your flat number only, like 101 (G04 on the ground floor)',
        ),
        findsOneWidget,
      );
      expect(server.puts, isEmpty);

      await tester.enterText(find.byKey(const Key('numbersFlatField')), 'g04');
      await tester.tap(find.byKey(const Key('numbersSave')));
      await waitFor(tester, () => results.isNotEmpty);
      await tester.pumpAndSettle();

      expect(results, [true]);
      expect(showing(), isFalse);
      expect(server.puts.single['block'], 'Tower 4');
      expect(server.puts.single['flat'], 'G04');
      expect(server.puts.single['society_id'], 'flora');
      final kept = await tester.runAsync(
        () => CustomerAddressDatabaseService.instance.getAddressById('home_1'),
      );
      expect([kept?.block, kept?.flat], ['Tower 4', 'G04']);
    });

    testWidgets('each wrong address in turn, the default first', (
      tester,
    ) async {
      server.addresses['office'] = _Server.flora(
        'office',
        block: 'A',
        flat: '12',
        isDefault: false,
      );
      server.addresses['home_1'] = _Server.flora(
        'home_1',
        block: 'Tower 2',
        flat: 'FLAT 101',
      );
      final results = await start(tester);
      await waitFor(tester, showing);
      expect(find.textContaining('your Home address'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('numbersFlatField')), '101');
      await tester.tap(find.byKey(const Key('numbersSave')));
      await waitFor(
        tester,
        () => find.textContaining('your Office address').evaluate().isNotEmpty,
      );
      // Letters cannot go into the tower box.
      await tester.enterText(find.byKey(const Key('numbersTowerField')), 'B3');
      await tester.tap(find.byKey(const Key('numbersSave')));
      await waitFor(tester, () => results.isNotEmpty);
      await tester.pumpAndSettle();

      expect(results, [true]);
      expect(
        [for (final p in server.puts) '${p['block']}/${p['flat']}'],
        ['Tower 2/101', 'Tower 3/12'],
      );
    });

    testWidgets('right numbers, houses and a not-fetched account: not asked', (
      tester,
    ) async {
      server.addresses['home_1'] = _Server.flora(
        'home_1',
        block: 'Tower 4',
        flat: 'G12',
      );
      server.addresses['house'] = _Server.flora(
        'house',
        block: null,
        flat: 'FLAT NO 217 TOWER 3',
        isHouse: true,
        isDefault: false,
      );
      final results = await start(tester);
      await waitFor(tester, () => results.isNotEmpty);
      expect(results, [true]);
      expect(showing(), isFalse);

      // Before the account is fetched, nobody is asked wrongly.
      server.addresses['home_1'] = _Server.flora(
        'home_1',
        block: 'A',
        flat: 'x',
      );
      sync.dispose();
      sync = AccountSyncService(
        api: AccountApiClient(
          baseUrl: 'http://api.test',
          token: () => 'tok',
          httpClient: MockClient(server.handle),
        ),
        auth: auth,
      );
      final again = await start(tester, fetch: false);
      await waitFor(tester, () => again.isNotEmpty);
      expect(again, [true]);
      expect(showing(), isFalse);
    });

    testWidgets('a refusal is shown; Sign out is the only other way out', (
      tester,
    ) async {
      server.addresses['home_1'] = _Server.flora(
        'home_1',
        block: 'A',
        flat: '101',
      );
      server.refuse = true;
      final results = await start(tester);
      await waitFor(tester, showing);
      expect(find.text('You had typed: Tower: A · Flat: 101'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('numbersTowerField')), '1');
      await tester.tap(find.byKey(const Key('numbersSave')));
      await waitFor(
        tester,
        () => find.byKey(const Key('numbersError')).evaluate().isNotEmpty,
      );
      expect(find.textContaining('Not saved:'), findsOneWidget);
      expect(showing(), isTrue);

      await tester.ensureVisible(find.byKey(const Key('numbersSignOut')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('numbersSignOut')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('numbersConfirmSignOut')));
      await waitFor(tester, () => results.isNotEmpty);
      await tester.pumpAndSettle();
      expect(results, [false]);
      expect(sync.isSignedIn, isFalse);
      expect(showing(), isFalse);
    });

    testWidgets('fits a phone', (tester) async {
      tester.view.physicalSize = const Size(720, 1280);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      server.addresses['home_1'] = _Server.flora(
        'home_1',
        block: 'Tower NO 4',
        flat: 'FLAT NUM 503,TOWER 4',
      );
      await start(tester);
      await waitFor(tester, showing);
      expect(tester.takeException(), isNull);
    });
  });
}
