import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sudhamrtam_customer_app/models/catalog_repository.dart';
import 'package:sudhamrtam_customer_app/models/product_catalog.dart';
import 'package:sudhamrtam_customer_app/services/route_price_client.dart';

/// Vegetable prices per delivery route (owner decision 2026-12-21).
void main() {
  final curdMain = ProductCatalog.products
      .firstWhere((p) => p.id == 'curd')
      .price;

  group('RoutePriceClient', () {
    test('reads the prices for an address', () async {
      late Uri asked;
      String? auth;
      final client = RoutePriceClient(
        baseUrl: 'https://api.example',
        token: () => 'tok',
        httpClient: MockClient((request) async {
          asked = request.url;
          auth = request.headers['authorization'];
          return http.Response(
            jsonEncode({
              'route_id': 'r1',
              'prices': [
                {'product_id': 'tomato_1kg', 'price_paise': 4500},
              ],
            }),
            200,
          );
        }),
      );

      expect(await client.fetch('addr 1'), {'tomato_1kg': 4500});
      expect(asked.path, '/v1/me/route-prices');
      expect(asked.queryParameters['address_id'], 'addr 1');
      expect(auth, 'Bearer tok');

      await client.fetch();
      expect(asked.query, isEmpty);
    });

    test('signed out, or an older server: the main prices', () async {
      var calls = 0;
      final signedOut = RoutePriceClient(
        baseUrl: 'https://api.example',
        token: () => null,
        httpClient: MockClient((_) async {
          calls++;
          return http.Response('{}', 200);
        }),
      );
      expect(await signedOut.fetch(), isEmpty);
      expect(calls, 0);

      final older = RoutePriceClient(
        baseUrl: 'https://api.example',
        token: () => 'tok',
        httpClient: MockClient((_) async => http.Response('{}', 404)),
      );
      expect(await older.fetch(), isEmpty);
    });

    test('a server error is thrown, so known prices stay', () async {
      final client = RoutePriceClient(
        baseUrl: 'https://api.example',
        token: () => 'tok',
        httpClient: MockClient((_) async => http.Response('oops', 500)),
      );
      await expectLater(client.fetch(), throwsA(isA<http.ClientException>()));
    });
  });

  group('CatalogRepository route prices', () {
    test('shows the route price on top of the main price', () async {
      final asked = <String?>[];
      final catalog = CatalogRepository()
        ..routePriceLoader = (address) async {
          asked.add(address);
          return {'curd': 9900};
        };
      var notified = 0;
      catalog.addListener(() => notified++);

      await catalog.loadRoutePrices();

      expect(asked, [null]);
      expect(catalog.productById('curd')!.price, 99);
      expect(catalog.products.firstWhere((p) => p.id == 'curd').price, 99);
      // Other products keep their one price.
      expect(
        catalog.productById('cow_milk')!.price,
        ProductCatalog.products.firstWhere((p) => p.id == 'cow_milk').price,
      );
      expect(notified, 1);

      // The same answer again changes nothing.
      await catalog.loadRoutePrices();
      expect(notified, 1);
    });

    test('checkout switches to the delivery address and back', () async {
      final catalog = CatalogRepository()
        ..routePriceLoader = (address) async =>
            address == 'far' ? {'curd': 12000} : const <String, int>{};

      await catalog.useRouteAddress('far');
      expect(catalog.productById('curd')!.price, 120);

      await catalog.useRouteAddress(null);
      expect(catalog.productById('curd')!.price, curdMain);
      expect(catalog.routePrices, isEmpty);
    });

    test('offline keeps what is known; signed out clears it', () async {
      Map<String, int>? answer = {'curd': 9900};
      final catalog = CatalogRepository()
        ..routePriceLoader = (_) async =>
            answer ?? (throw http.ClientException('offline'));

      await catalog.loadRoutePrices();
      answer = null;
      await catalog.loadRoutePrices();
      expect(catalog.productById('curd')!.price, 99);

      answer = const {};
      await catalog.loadRoutePrices();
      expect(catalog.productById('curd')!.price, curdMain);
    });

    test('asks again when asked during a load, ends with the latest', () async {
      final first = Completer<Map<String, int>>();
      var calls = 0;
      final catalog = CatalogRepository()
        ..routePriceLoader = (_) {
          calls++;
          return calls == 1 ? first.future : Future.value({'curd': 8000});
        };

      final a = catalog.loadRoutePrices();
      await Future<void>.delayed(Duration.zero);
      final b = catalog.loadRoutePrices();
      first.complete({'curd': 9900});
      await Future.wait([a, b]);

      expect(calls, 2);
      expect(catalog.productById('curd')!.price, 80);
    });

    test('without a loader nothing happens', () async {
      final catalog = CatalogRepository();
      await catalog.useRouteAddress('x');
      await catalog.loadRoutePrices();
      expect(catalog.productById('curd')!.price, curdMain);
    });
  });
}
