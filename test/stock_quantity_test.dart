import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:sudhamrtam_customer_app/app/sudhamrtam_app.dart';
import 'package:sudhamrtam_customer_app/database/catalog_cache_service.dart';
import 'package:sudhamrtam_customer_app/database/milk_database_service.dart';
import 'package:sudhamrtam_customer_app/features/shop/product_details_screen.dart';
import 'package:sudhamrtam_customer_app/models/catalog_repository.dart';

/// The product page never offers more than the stock left (owner,
/// 2026-12-02: 5 left, yet the counter went to 10 and said "maximum 10").
void main() {
  late Directory directory;

  setUpAll(sqfliteFfiInit);
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('sudhamrtam_stock_');
    MilkDatabaseService.instance.configureForTesting(
      factory: databaseFactoryFfi,
      databasePath: '${directory.path}${Platform.pathSeparator}x.db',
    );
  });
  tearDown(() async {
    await MilkDatabaseService.instance.close();
    MilkDatabaseService.instance.resetTestingConfiguration();
    await directory.delete(recursive: true);
  });

  testWidgets('5 left: the counter stops at 5 and says "Only 5 left."', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(
      () => CatalogCacheService.instance.saveCatalog(
        CachedCatalog(
          areaId: CatalogRepository.cacheKey,
          areaName: 'All areas',
          fetchedAt: DateTime.now().toUtc(),
          products: const [
            CatalogProductData(
              id: 'raw_honey',
              name: 'Honey (Multi Flower)',
              category: 'Natural Goodness',
              description: '',
              unitLabel: '1 kg',
              pricePaise: 55000,
              isAvailable: true,
              stockLeft: 5,
            ),
          ],
        ),
      ),
    );
    await tester.runAsync(sudhamrtamCatalog.initialize);
    await tester.runAsync(sudhamrtamCart.initialize);
    final honey = sudhamrtamCatalog.productById('raw_honey')!;
    expect(honey.maxQuantity, 5);

    await tester.pumpWidget(
      MaterialApp(
        home: ProductDetailsScreen(
          productId: honey.id,
          productName: honey.name,
          category: honey.category,
          productIcon: honey.icon,
          description: honey.description,
          unit: honey.unit,
          price: honey.price,
        ),
      ),
    );
    int shown() => int.parse(
      tester.widget<Text>(find.byKey(const Key('qty-value'))).data!,
    );

    for (var i = 0; i < 8; i++) {
      await tester.tap(find.byKey(const Key('qty-plus')));
      await tester.pump();
    }
    expect(shown(), 5);
    expect(find.text('Only 5 left.'), findsOneWidget);
    expect(find.textContaining('10'), findsNothing);

    await tester.tap(find.byKey(const Key('add-to-cart')));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();
    expect(sudhamrtamCart.quantityFor('raw_honey'), 5);
    expect(
      find.text('Honey (Multi Flower) added to cart (Quantity: 5)'),
      findsOneWidget,
    );
    // It closes by itself, despite its VIEW CART button (2026-12-02).
    expect(tester.widget<SnackBar>(find.byType(SnackBar)).persist, isFalse);

    // All 5 in the cart: nothing more to add, and it says so.
    await tester.tap(find.byKey(const Key('add-to-cart')));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();
    expect(sudhamrtamCart.quantityFor('raw_honey'), 5);
    expect(
      find.text(
        'Only 5 left of Honey (Multi Flower), and they are already in '
        'your cart.',
      ),
      findsOneWidget,
    );
    // Let the message bar close before the test ends.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
