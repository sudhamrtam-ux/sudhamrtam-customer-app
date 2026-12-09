import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:sudhamrtam_customer_app/database/customer_profile_database_service.dart';
import 'package:sudhamrtam_customer_app/database/milk_database_service.dart';
import 'package:sudhamrtam_customer_app/features/account/profile_details_screen.dart';
import 'package:sudhamrtam_customer_app/services/account_api_client.dart';
import 'package:sudhamrtam_customer_app/services/account_sync_service.dart';
import 'package:sudhamrtam_customer_app/services/phone_auth_service.dart';

/// The server's profile only (`/v1/me` and an empty address list).
class _Server {
  String? fullName;
  String? email;
  bool offline = false;

  Map<String, Object?> get customer => {
    'id': 'cust-1',
    'phone_e164': '+919999900001',
    'full_name': fullName,
    'email': email,
    'reg_no': null,
  };

  Future<http.Response> handle(http.Request request) async {
    if (offline) throw const SocketException('offline');
    final path = request.url.path;
    if (path == '/v1/me' && request.method == 'PATCH') {
      final body = jsonDecode(request.body) as Map<String, Object?>;
      if (body.containsKey('full_name')) {
        fullName = body['full_name'] as String?;
      }
      if (body.containsKey('email')) {
        final value = body['email'] as String?;
        email = (value == null || value.isEmpty) ? null : value;
      }
    }
    if (path == '/v1/me') {
      return http.Response(jsonEncode({'customer': customer}), 200);
    }
    if (path == '/v1/addresses') {
      return http.Response(jsonEncode({'addresses': []}), 200);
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
    directory = await Directory.systemTemp.createTemp('sudhamrtam_details_');
    MilkDatabaseService.instance.configureForTesting(
      factory: databaseFactoryFfi,
      databasePath: '${directory.path}${Platform.pathSeparator}d.db',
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

  group('needsName (owner decision 2026-12-08)', () {
    test('not before the account was fetched', () async {
      expect(await sync.needsName(), isFalse);
    });

    test('a new account without a name needs one', () async {
      await sync.syncNow();
      expect(sync.isSynced, isTrue);
      expect(await sync.needsName(), isTrue);
    });

    test('a returning customer with a name does not', () async {
      server.fullName = 'Asha';
      await sync.syncNow();
      expect(await sync.needsName(), isFalse);
    });

    test('offline: nobody is asked wrongly', () async {
      server.offline = true;
      await sync.syncNow();
      expect(sync.isSynced, isFalse);
      expect(await sync.needsName(), isFalse);
    });

    test('signed out: not asked', () async {
      await sync.syncNow();
      await auth.signOut();
      expect(sync.isSignedIn, isFalse);
      expect(await sync.needsName(), isFalse);
    });
  });

  group('ensureProfileName', () {
    /// Runs [ensureProfileName] from a page; returns its result holder.
    Future<List<bool>> start(WidgetTester tester) async {
      final results = <bool>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async => results.add(
                  await ensureProfileName(context, account: sync),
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

    /// Lets the database and fake server work until [done].
    Future<void> waitFor(WidgetTester tester, bool Function() done) async {
      for (var i = 0; i < 400 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(done(), isTrue);
    }

    bool showing() => find.byType(ProfileDetailsScreen).evaluate().isNotEmpty;

    testWidgets('new account: asks the name; it is required', (tester) async {
      final results = await start(tester);
      await waitFor(tester, showing);

      expect(find.text('Your details'), findsOneWidget);
      expect(find.textContaining('+91 9999900001'), findsOneWidget);
      // No Back: the name is mandatory.
      expect(find.byType(BackButton), findsNothing);

      await tester.tap(find.byKey(const Key('detailsSave')));
      await tester.pump();
      expect(find.text('Please enter your name.'), findsOneWidget);
      expect(server.fullName, isNull);

      await tester.enterText(
        find.byKey(const Key('detailsNameField')),
        ' asha  RANI ',
      );
      await tester.enterText(
        find.byKey(const Key('detailsEmailField')),
        'asha@x.in',
      );
      await tester.tap(find.byKey(const Key('detailsSave')));
      await waitFor(tester, () => results.isNotEmpty);
      await tester.pumpAndSettle();

      expect(results, [true]);
      expect(showing(), isFalse);
      expect(server.fullName, 'Asha Rani');
      expect(server.email, 'asha@x.in');
      final profile = await tester.runAsync(
        () => CustomerProfileDatabaseService.instance.getProfileById(
          AccountSyncService.localCustomerId,
        ),
      );
      expect(profile?.fullName, 'Asha Rani');
    });

    testWidgets('a bad email is refused; email may stay empty', (tester) async {
      final results = await start(tester);
      await waitFor(tester, showing);

      await tester.enterText(find.byKey(const Key('detailsNameField')), 'Asha');
      await tester.enterText(
        find.byKey(const Key('detailsEmailField')),
        'asha@',
      );
      await tester.tap(find.byKey(const Key('detailsSave')));
      await tester.pump();
      expect(find.text('Enter a valid email address.'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('detailsEmailField')), '');
      await tester.tap(find.byKey(const Key('detailsSave')));
      await waitFor(tester, () => results.isNotEmpty);
      expect(results, [true]);
      expect(server.fullName, 'Asha');
      expect(server.email, isNull);
    });

    testWidgets('returning customer with a name is not asked', (tester) async {
      server.fullName = 'Asha';
      final results = await start(tester);
      await waitFor(tester, () => results.isNotEmpty);
      expect(results, [true]);
      expect(showing(), isFalse);
    });

    testWidgets('Sign out is the only other way out', (tester) async {
      final results = await start(tester);
      await waitFor(tester, showing);

      await tester.tap(find.byKey(const Key('detailsSignOut')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmSignOut')));
      await waitFor(tester, () => results.isNotEmpty);
      await tester.pumpAndSettle();

      expect(results, [false]);
      expect(auth.user, isNull);
      expect(showing(), isFalse);
      // Let the sign-out clean-up finish before the test ends.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
    });

    bool notLoaded() =>
        find.byType(AccountNotLoadedScreen).evaluate().isNotEmpty;

    testWidgets('offline at sign-in: waits; Try again then asks the name', (
      tester,
    ) async {
      server.offline = true;
      final results = await start(tester);
      await waitFor(tester, notLoaded);
      expect(find.text('Could not load your account'), findsOneWidget);
      expect(find.byType(BackButton), findsNothing);
      expect(showing(), isFalse);

      // Still offline: stays, says so.
      await tester.tap(find.byKey(const Key('accountRetry')));
      await waitFor(
        tester,
        () => find.textContaining('Still no connection').evaluate().isNotEmpty,
      );
      expect(notLoaded(), isTrue);
      expect(results, isEmpty);

      server.offline = false;
      await tester.tap(find.byKey(const Key('accountRetry')));
      await waitFor(tester, showing);
      expect(notLoaded(), isFalse);

      await tester.enterText(find.byKey(const Key('detailsNameField')), 'Asha');
      await tester.tap(find.byKey(const Key('detailsSave')));
      await waitFor(tester, () => results.isNotEmpty);
      expect(results, [true]);
      expect(server.fullName, 'Asha');
    });

    testWidgets('offline at sign-in, returning customer: not asked after', (
      tester,
    ) async {
      server.offline = true;
      server.fullName = 'Asha';
      final results = await start(tester);
      await waitFor(tester, notLoaded);
      server.offline = false;
      await tester.tap(find.byKey(const Key('accountRetry')));
      await waitFor(tester, () => results.isNotEmpty);
      await tester.pumpAndSettle();
      expect(results, [true]);
      expect(showing(), isFalse);
      expect(notLoaded(), isFalse);
    });

    testWidgets('offline at sign-in: Sign out ends it', (tester) async {
      server.offline = true;
      final results = await start(tester);
      await waitFor(tester, notLoaded);
      await tester.tap(find.byKey(const Key('accountSignOut')));
      await waitFor(tester, () => results.isNotEmpty);
      await tester.pumpAndSettle();
      expect(results, [false]);
      expect(auth.user, isNull);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
    });

    testWidgets('could not save offline: says so and stays', (tester) async {
      final results = await start(tester);
      await waitFor(tester, showing);

      server.offline = true;
      await tester.enterText(find.byKey(const Key('detailsNameField')), 'Asha');
      await tester.tap(find.byKey(const Key('detailsSave')));
      await waitFor(
        tester,
        () => find.byKey(const Key('detailsError')).evaluate().isNotEmpty,
      );
      expect(results, isEmpty);
      expect(showing(), isTrue);
    });
  });
}
