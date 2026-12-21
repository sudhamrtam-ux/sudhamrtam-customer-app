# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository. Feature details live in `docs/` (see "Where to read more"); read the one for the area you are changing.

## Project

Sudhamrtam customer app: a Flutter (Android first, iOS later) shopping app for a premium organic dairy/oil brand. Android package: `com.sudhamrtam.customer`. Data lives on the phone in SQLite (`sqflite`). A build can optionally talk to the Sudhamrtam backend (`../sudhamrtam_backend`, Node/PostgreSQL) for the catalog, phone login, the profile and saved addresses, placing orders (Cash on Delivery or online with Cashfree), milk plans and monthly milk bills; order history is still kept on the phone. Brand primary green is `#82B440` (premium, organic, pastoral style).

Separate product from Ayyappa Diksha (`../AyyappaDiksha`, `../ayyappa_diksha_backend`): own repository (`github.com/sudhamrtam-ux/sudhamrtam-customer-app`), own backend, own Firebase project and signing key. Never share code by path, copy files across, or push one project's commits to the other's remote. A session working on this app never touches Ayyappa Diksha.

Sudhamrtam is one business and one project (owner, 2026-11-30): this customer app, the staff app (`../sudhamrtam_staff_app`), procurement app (`../sudhamrtam_procurement_app`), counter app (`../sudhamrtam_counter_app`) and their backend (`../sudhamrtam_backend`). A session here may check and change those apps when a feature spans them (inspect first, confirm before changing); each keeps its own git repository, so commit in each one and never copy files between repositories. Pushing the backend to GitHub deploys it live (Hostinger), so push it only when the owner says so.

## Working agreement

- The user is on Windows + VS Code, is new to Flutter, and tests on an Android tablet over USB (the moto g85 is no longer used, user decision 2026-11-30).
- Work one step at a time and wait for explicit user confirmation between steps. Inspect before modifying.
- Make small, targeted changes. Don't refactor unrelated code. Keep the five-tab shell (Home, Shop, Milk Plan, Cart, Account) working.
- Clearly label UI placeholders vs. real functionality. Never invent real prices, stock, photos, or claim payment/backend integrations exist.
- Never claim something was verified unless you actually ran or inspected it.

## Commands

```bash
flutter analyze                                   # run after every code change; expected: "No issues found!"
flutter test                                      # all unit/widget tests (SQLite via sqflite_common_ffi, runs on host)
flutter test test/checkout_validator_test.dart    # single file
flutter test --plain-name "substring of test name" test/some_test.dart   # single test
flutter test integration_test/order_restart_test.dart -d <device-id>     # on-device integration tests
flutter devices                                   # find the tablet's device id
flutter run -d <device-id>
flutter pub get; flutter build apk --release --dart-define=API_BASE_URL=https://api.sudhamrtam.in   # build for customers (bump `version:` in pubspec.yaml first)
python tool/build_web.py --zip                    # the sudhamrtam.in website: D:\Sudhamrtam\website_upload.zip
```

- Release builds are signed through `android/key.properties` (key in `D:\Sudhamrtam\signing`). Without that file they fall back to the debug key and cannot update installed apps. The address-map Google Maps key is read from `android/maps-key.txt`; without it the map is blank. `android/app/google-services.json` (Firebase) is also needed. All three are git-ignored and must be on the build machine.
- Run `flutter pub get` before `flutter build apk` after any `pubspec.yaml` change (e.g. the version bump). Otherwise the build refreshes packages itself, writes `GeneratedPluginRegistrant.java` with the test-only `integration_test` plugin, and fails with "package dev.flutter.plugins.integration_test does not exist"; a second build then works (Flutter 3.47.9, found 2 Dec 2026).
- Kotlin "this and base files have different roots": the user env var `PUB_CACHE=D:\PubCache` keeps packages on the project's drive; an older terminal lacks it (`$env:PUB_CACHE='D:\PubCache'` or open a new one).
- Widget tests that use the phone database must wait for a result, not a fixed time: loop `runAsync` + `pump` until what you expect shows (or is saved), with a cap of several seconds, and let background saves finish before the test ends (else "A Timer is still pending"). Fixed waits made `order_list_view_test.dart` and `saved_addresses_billing_test.dart` fail under the full run's load (fixed 2 Dec 2026). `milk_plan_early_morning_test.dart` "early morning: closes at 9 PM…" failed once (30 Nov) but not in 4 later full runs; if it fails again, rerun it alone and read its error before changing it.

The root-level `verify_*.dart` / `verify_*.py` scripts are one-off manual checks against backup DB files at hard-coded `D:\Sudhamrtam\backups\...` paths. They are not part of the test suite.

## Rules that apply to most changes

- **Startup:** `main()` runs `CheckoutStartupController.start()` **before** `runApp`; the global cart (`sudhamrtamCart.initialize`) is initialized only after checkout recovery returns `canContinueNormalStartup`, else a restricted `SudhamrtamRecoveryApp` shows `CheckoutRecoveryGateScreen`. Cart initialization must never happen before recovery succeeds.
- **State:** global singletons in `lib/app/sudhamrtam_app.dart` (`sudhamrtamCart`, `sudhamrtamMilkSubscriptions`, …) are `ChangeNotifier`s that screens listen to directly. There is no state-management package.
- **One database:** `MilkDatabaseService.instance` (`lib/database/milk_database_service.dart`) owns the one app database (`sudhamrtam_milk.db`) for all tables, currently **v26** (history in the class doc comment). A schema change means bumping `databaseVersion`, adding to both `_createTables` and `_upgradeDatabase` (cumulative `if (oldVersion < N)` blocks that must never drop customer data), and adding tests (example: `sqlite_v8_order_recipient_test.dart`). `CustomerOrder.toMap()` omits optional keys when null, because durable pending payloads are compared byte-for-byte; keep new optional order fields backward-compatible the same way.
- **Checkout invariants** (signed off in `docs/CHECKOUT_SAFETY_SIGNOFF.md`): never generate a new order ID on retry; never clear the cart without a matching reconciliation snapshot; unresolved checkouts keep the cart recovery lock held. Any inconsistency yields `blocked` and leaves the cart untouched. Details: `docs/CHECKOUT.md`.
- **Server:** used only when the build sets `--dart-define=API_BASE_URL=...`; without it the app makes no network calls and each server feature's client (`lib/services/`) is null or unused. On the phone in development: `adb reverse tcp:3000 tcp:3000`, then `flutter run -d <device-id> --dart-define=API_BASE_URL=http://127.0.0.1:3000`. Screens save the profile and addresses through `sudhamrtamAccount` (`AccountSyncService`), never the DB services directly. Details: `docs/SERVER_AND_ACCOUNT.md`.
- **Catalog and prices:** products come from `CatalogRepository` (cached `/v1/catalog`, static `ProductCatalog` offline). Every customer gets the same price in every area (owner decision), except vegetables: a delivery route can have its own vegetable prices (2026-12-21), loaded from `/v1/me/route-prices` by `RoutePriceClient` and shown on top of the main prices; checkout uses the delivery address's route. Product IDs are stored in cart and order rows, so they must stay stable.
- **UI:** feature folders under `lib/features/`; `CustomerShell` switches tab bodies by `_selectedIndex`; theme in `lib/core/theme/app_theme.dart` (Material 3, seeded from `#82B440`).

## Testing conventions

DB tests run on the host using `sqflite_common_ffi`, with an isolated temp-file database per test:

```dart
setUpAll(sqfliteFfiInit);
setUp(() async {
  directory = await Directory.systemTemp.createTemp('sudhamrtam_...');
  MilkDatabaseService.instance.configureForTesting(
    factory: databaseFactoryFfi,
    databasePath: '${directory.path}${Platform.pathSeparator}x.db');
});
tearDown(() async {
  await MilkDatabaseService.instance.close();
  MilkDatabaseService.instance.resetTestingConfiguration();
  await directory.delete(recursive: true);
});
```

`configureForTesting` throws if a connection is still open, so always close it in `tearDown`. Startup and recovery logic takes injected callbacks (e.g. `CheckoutStartupController(recover:, initializeCart:)`, `CheckoutRecoveryGateScreen`'s optional recovery callback) so it can be tested without the production DB. Only one test file may start the whole `CustomerShell` (`test/site_layout_test.dart`): a second such file made other database tests fail in the full run.

## Where to read more

- `docs/ARCHITECTURE.md`: startup gating, the one SQLite database (tables, thin `*DatabaseService` singletons), the UI feature folders.
- `docs/CHECKOUT.md`: the durable checkout pipeline, the Unfinished Order screen, where orders go, Place Order rules.
- `docs/SERVER_AND_ACCOUNT.md`: backend connection, phone login, notifications, profile and address sync.
- `docs/WEBSITE_BUILD.md`: the sudhamrtam.in web build (IndexedDB, Maps key, Cashfree pop-up, browser tests); going live in `docs/DEPLOY_WEBSITE.md`.
- `docs/MILK_PLANS.md`: milk plan shifts and quantities, approval and Not approved, vacation, Reg No, addresses with societies, milk bills and their calendar, shift switches, the first-login app tour.
- `docs/SHIFT_SWITCHES.md`: the shift switches plan shared with the backend and staff app.
