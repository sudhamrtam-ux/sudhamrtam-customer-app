import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:sudhamrtam_customer_app/app/sudhamrtam_app.dart';
import 'package:sudhamrtam_customer_app/core/widgets/site_layout.dart';
import 'package:sudhamrtam_customer_app/database/catalog_cache_service.dart';
import 'package:sudhamrtam_customer_app/database/milk_database_service.dart';
import 'package:sudhamrtam_customer_app/features/cart/cart_cutoff_notice.dart';
import 'package:sudhamrtam_customer_app/features/cart/cart_screen.dart';
import 'package:sudhamrtam_customer_app/features/home/home_screen.dart';
import 'package:sudhamrtam_customer_app/features/shop/shop_screen.dart';
import 'package:sudhamrtam_customer_app/models/cart_item.dart';
import 'package:sudhamrtam_customer_app/models/catalog_repository.dart';
import 'package:sudhamrtam_customer_app/models/order_cutoff.dart';
import 'package:sudhamrtam_customer_app/models/product.dart';
import 'package:sudhamrtam_customer_app/models/product_catalog.dart';
import 'package:sudhamrtam_customer_app/services/order_api_client.dart';

/// Vegetables close at 7 PM, the rest at 9 PM (owner decisions
/// 2026-12-20). Prices are SAMPLE data.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// [hour] o'clock India time on Saturday 7 November 2026.
  DateTime india(int hour, [int minute = 0]) => DateTime.utc(
    2026,
    11,
    7,
    hour,
    minute,
  ).subtract(const Duration(hours: 5, minutes: 30));

  final tomato = CatalogProductData.fromJson({
    'id': 'tomato_500_g',
    'name': 'Tomato',
    'category': 'Vegetables',
    'unit_label': '500 g',
    'price_paise': 2000,
    'cutoff_hour_ist': 19,
  }).toProduct();
  final curd = CatalogProductData.fromJson({
    'id': 'curd',
    'name': 'Curd',
    'category': 'Fresh Dairy',
    'unit_label': '1 kg',
    'price_paise': 12000,
  }).toProduct();

  final databaseService = MilkDatabaseService.instance;
  late Directory directory;

  setUpAll(() async {
    sqfliteFfiInit();
    directory = await Directory.systemTemp.createTemp('sudhamrtam_veg_');
    databaseService.configureForTesting(
      factory: databaseFactoryFfi,
      databasePath: '${directory.path}${Platform.pathSeparator}veg.db',
    );
    await sudhamrtamCart.initialize();
  });

  tearDownAll(() async {
    await sudhamrtamCart.waitForPendingSaves();
    await databaseService.close();
    databaseService.resetTestingConfiguration();
    await directory.delete(recursive: true);
  });

  // Outside the widget test's fake clock, so the SQLite save finishes.
  setUp(() async {
    sudhamrtamCart.clearCart();
    expect(sudhamrtamCart.addProduct(tomato), isTrue);
    expect(sudhamrtamCart.addProduct(curd), isTrue);
    await sudhamrtamCart.waitForPendingSaves();
  });

  test('the closing hour and the icon come from the server’s product', () {
    expect(tomato.cutoffHourIst, 19);
    expect(tomato.icon, Icons.eco_outlined);
    expect(tomato.copyWith(isAvailable: false).cutoffHourIst, 19);
    expect(curd.cutoffHourIst, isNull);
    // Kept in the phone's copy of the catalog.
    final data = CatalogProductData.fromJson({
      'id': 'okra',
      'name': 'Okra',
      'category': 'Vegetables',
      'unit_label': '250 g',
      'price_paise': 1500,
      'cutoff_hour_ist': 19,
    });
    expect(CatalogProductData.fromJson(data.toJson()).cutoffHourIst, 19);
    // The type too (2026-12-22); none: left out, as before.
    final cut = CatalogProductData.fromJson({
      ...data.toJson(),
      'vegetable_type': 'cut',
    });
    expect(CatalogProductData.fromJson(cut.toJson()).vegetableType, 'cut');
    expect(cut.toProduct().copyWith(price: 10).vegetableType, 'cut');
    expect(data.toJson().containsKey('vegetable_type'), isFalse);
  });

  test('delivery dates: 7 PM with vegetables, 9 PM without', () {
    const rules = OrderRules(
      minimumOrderPaise: 20000,
      deliveryFeePaise: 0,
      cutoffHourIst: 21,
      maxDaysAhead: 30,
    );
    final sunday = DateTime(2026, 11, 8);
    final monday = DateTime(2026, 11, 9);
    expect(rules.deliveryDateFor(india(18, 59), cutoffHour: 19), sunday);
    expect(rules.deliveryDateFor(india(19), cutoffHour: 19), monday);
    expect(rules.deliveryDateFor(india(19)), sunday);
    expect(rules.deliveryDateFor(india(21)), monday);
    final dates = rules.deliveryDatesFor(india(20), cutoffHour: 19);
    expect(dates.first, monday);
    expect(dates.last, DateTime(2026, 12, 7));
    // Never later than the shop itself allows.
    expect(rules.deliveryDateFor(india(21), cutoffHour: 23), monday);
  });

  test('what is said on a product', () {
    expect(productCutoffText(tomato, india(10)), 'Order by 7 PM for tomorrow');
    expect(productCutoffText(tomato, india(19)), 'Comes Mon, 9 Nov');
    expect(productCutoffText(curd, india(10)), isNull);
    expect([cutoffHourText(19), cutoffHourText(12)], ['7 PM', '12 PM']);
  });

  test('what is said about the cart', () {
    String? say(List<Product> products, DateTime now) => CartCutoff.of([
      for (final p in products) CartItem(product: p, quantity: 1),
    ])?.text(now);
    expect(say([curd], india(19)), isNull);
    expect(say([tomato, curd], india(10)), contains('order by 7 PM today'));
    // Only between 7 and 9 PM would the rest come sooner on its own.
    final moved = say([tomato, curd], india(20))!;
    expect(moved, contains('the whole order comes on Mon, 9 Nov'));
    expect(moved, contains('remove the vegetables'));
    expect(say([tomato], india(20)), isNot(contains('remove')));
    expect(say([tomato, curd], india(22)), isNot(contains('remove')));
    expect(say([tomato, curd], india(22)), contains('Mon, 9 Nov'));
    // A combo with vegetables.
    expect(
      CartCutoff.of([
        CartItem(product: curd, quantity: 1),
      ], comboHour: (_) => 19)?.hour,
      19,
    );
  });

  testWidgets('the cart tells it, and not once the vegetables are out', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: CartCutoffNotice(now: india(20))),
      ),
    );
    expect(find.textContaining('the whole order comes on'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: CartScreen())),
    );
    await tester.pump();
    expect(find.byKey(const Key('cart-cutoff-notice')), findsOneWidget);
    await tester.runAsync(() async {
      sudhamrtamCart.removeProduct('tomato_500_g');
      await sudhamrtamCart.waitForPendingSaves();
    });
    await tester.pump();
    expect(find.byKey(const Key('cart-cutoff-notice')), findsNothing);
  });

  testWidgets('the wide cart does not say 9 PM with vegetables', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: CartScreen())),
    );
    await tester.pump();
    expect(find.byKey(const Key('cart-cutoff-notice')), findsOneWidget);
    expect(find.textContaining('9 PM'), findsNothing);
    await tester.runAsync(() async {
      sudhamrtamCart.removeProduct('tomato_500_g');
      await sudhamrtamCart.waitForPendingSaves();
    });
    await tester.pump();
    expect(find.textContaining('Orders placed by 9 PM'), findsOneWidget);
  });

  testWidgets('Shuddham: the vegetables have their own heading in the Shop', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Future<void> shop(List<Product> products, {String? category}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ShopScreen(
              key: UniqueKey(),
              catalog: CatalogRepository(builtInProducts: products),
              category: category,
            ),
          ),
        ),
      );
      await tester.pump();
    }

    final heading = find.byKey(const Key('shuddham-heading'));
    await shop([tomato, curd]);
    expect(find.text('Shuddham'), findsOneWidget);
    expect(find.text('Washed. Cut. Delivered.'), findsOneWidget);
    expect(
      find.textContaining('All our vegetables come cleaned. Some come ready cut'),
      findsOneWidget,
    );
    final y = tester.getTopLeft(heading).dy;
    expect(tester.getTopLeft(find.text('Curd')).dy, lessThan(y));
    expect(tester.getTopLeft(find.text('Tomato')).dy, greaterThan(y));
    // Only vegetables, then none.
    await shop([tomato, curd], category: 'Vegetables');
    expect(heading, findsOneWidget);
    expect(find.text('Curd'), findsNothing);
    await shop([curd]);
    expect(heading, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Shuddham: Ready cut, Whole, Leafy greens (owner decision '
      '2026-12-22)', (tester) async {
    tester.view.physicalSize = const Size(360, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Product veg(String id, String name, String? type) =>
        CatalogProductData.fromJson({
          'id': id,
          'name': name,
          'category': 'Vegetables',
          'unit_label': '250 g',
          'price_paise': 2500,
          'cutoff_hour_ist': 19,
          'vegetable_type': ?type,
        }).toProduct();
    final products = [
      curd,
      veg('cabbage_cut', 'Cabbage, cut', 'cut'),
      veg('beans_cut', 'Beans, cut', 'cut'),
      veg('cabbage_whole', 'Cabbage, whole', 'whole'),
      veg('spinach', 'Spinach', 'bunch'),
      veg('okra', 'Okra', null),
      // Piece (2026-12-23): the server says whole for older apps.
      CatalogProductData.fromJson(const {
        'id': 'banana_flower',
        'name': 'Banana Flower',
        'category': 'Vegetables',
        'unit_label': '1 piece',
        'price_paise': 3000,
        'cutoff_hour_ist': 19,
        'vegetable_type': 'whole',
        'vegetable_kind': 'piece',
      }).toProduct(),
      // A type this app does not know: under More vegetables.
      veg('mystery', 'Mystery Root', 'sliced'),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ShopScreen(
            catalog: CatalogRepository(builtInProducts: products),
          ),
        ),
      ),
    );
    await tester.pump();

    // Buttons for the types there are, with counts.
    expect(find.text('All'), findsOneWidget);
    expect(find.text('Ready cut (2)'), findsOneWidget);
    expect(find.text('Whole (1)'), findsOneWidget);
    expect(find.text('Leafy greens (1)'), findsOneWidget);
    expect(find.text('By piece (1)'), findsOneWidget);
    // Under All: a heading for each, in order; one without a type last.
    double top(Finder f) => tester.getTopLeft(f).dy;
    final cut = find.byKey(const Key('shuddhamHeading_cut'));
    final whole = find.byKey(const Key('shuddhamHeading_whole'));
    final bunch = find.byKey(const Key('shuddhamHeading_bunch'));
    final more = find.byKey(const Key('shuddhamHeading_none'));
    expect(top(cut), lessThan(top(find.text('Cabbage, cut'))));
    expect(top(find.text('Beans, cut')), lessThan(top(whole)));
    expect(top(whole), lessThan(top(find.text('Cabbage, whole'))));
    expect(top(find.text('Cabbage, whole')), lessThan(top(bunch)));
    expect(top(bunch), lessThan(top(find.text('Spinach'))));
    final piece = find.byKey(const Key('shuddhamHeading_piece'));
    expect(top(find.text('Spinach')), lessThan(top(piece)));
    expect(top(piece), lessThan(top(find.text('Banana Flower'))));
    expect(top(find.text('Banana Flower')), lessThan(top(more)));
    expect(top(more), lessThan(top(find.text('Okra'))));
    expect(top(more), lessThan(top(find.text('Mystery Root'))));
    expect(find.text('More vegetables'), findsOneWidget);
    expect(top(find.text('Curd')), lessThan(top(cut)));

    // One button shows only that type, without headings.
    await tester.ensureVisible(find.byKey(const Key('shuddhamType_cut')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('shuddhamType_cut')));
    await tester.pump();
    expect(find.text('Cabbage, cut'), findsOneWidget);
    expect(find.text('Beans, cut'), findsOneWidget);
    expect(find.text('Cabbage, whole'), findsNothing);
    expect(find.text('Spinach'), findsNothing);
    expect(cut, findsNothing);
    expect(find.text('Curd'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('shuddhamType_bunch')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('shuddhamType_bunch')));
    await tester.pump();
    expect(find.text('Spinach'), findsOneWidget);
    expect(find.text('Cabbage, cut'), findsNothing);
    await tester.ensureVisible(find.byKey(const Key('shuddhamType_all')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('shuddhamType_all')));
    await tester.pump();
    expect(find.text('Okra'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Shuddham without types yet: as before, no buttons', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ShopScreen(
            catalog: CatalogRepository(builtInProducts: [tomato, curd]),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const Key('shuddhamType_all')), findsNothing);
    expect(find.text('More vegetables'), findsNothing);
    expect(find.text('Tomato'), findsOneWidget);
  });

  testWidgets('Shuddham on Home: quick add, and See all opens the Shop', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final opened = <String?>[];
    Future<void> home(List<Product> products) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HomeScreen(
              key: UniqueKey(),
              catalog: CatalogRepository(builtInProducts: products),
              cart: sudhamrtamCart,
              onOpenShop: opened.add,
              loadCustomerName: () async => null,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }

    await home([tomato, curd]);
    expect(find.text('Washed. Cut. Delivered.'), findsOneWidget);
    expect(find.byKey(const Key('quickAdd_tomato_500_g')), findsOneWidget);
    await tester.tap(find.byKey(const Key('shuddham-see-all')));
    expect(opened, ['Vegetables']);
    // The category card shows the vegetables picture; others their own.
    final photo = find.byKey(const Key('vegetables-category-photo'));
    expect(photo, findsOneWidget);
    expect(
      find.ancestor(
        of: photo,
        matching: find.byKey(const Key('homeCategory_Vegetables')),
      ),
      findsOneWidget,
    );
    await tester.tap(photo);
    expect(opened, ['Vegetables', 'Vegetables']);
    // A website keeps all five categories in one row.
    tester.view.physicalSize = const Size(1280, 4000);
    await home([...ProductCatalog.products, tomato]);
    final cards = find.byWidgetPredicate(
      (w) => w.key.toString().contains('homeCategory_'),
    );
    expect(cards, findsNWidgets(5));
    expect({
      for (var i = 0; i < 5; i++) tester.getTopLeft(cards.at(i)).dy,
    }, hasLength(1));
    expect(tester.takeException(), isNull);
    tester.view.physicalSize = const Size(360, 4000);
    await home([tomato.copyWith(isAvailable: false), curd]);
    expect(find.byKey(const Key('shuddham-heading')), findsNothing);
    expect(tester.takeException(), isNull);
    // Home's own loading (SQLite) ends before the test does.
    await tester.pumpWidget(const SizedBox());
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(seconds: 11));
    }
  });

  testWidgets('a small Shop card has room for it', (tester) async {
    tester.view.physicalSize = const Size(320, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ShopScreen(
            catalog: CatalogRepository(builtInProducts: [tomato, curd]),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const Key('cutoff-tomato_500_g')), findsOneWidget);
    expect(find.byKey(const Key('cutoff-curd')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the footer names 7 PM once vegetables are in the Shop', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final (categories, shown) in [
      (['Ghee'], findsNothing),
      (['Ghee', 'Vegetables'], findsOneWidget),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: SiteFooter(categories: categories)),
        ),
      );
      expect(find.textContaining('vegetables by 7 PM'), shown);
    }
  });
}
