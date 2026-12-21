import 'dart:convert';

import 'package:http/http.dart' as http;

/// Vegetable prices per route (owner decision 2026-12-21): a route can
/// pay more or less than the main price for vegetables only. The server
/// says which products cost differently for an address's route; the
/// catalog keeps the main prices.
class RoutePriceClient {
  RoutePriceClient({
    required String baseUrl,
    required this.token,
    http.Client? httpClient,
    this.timeout = const Duration(seconds: 20),
  }) : _baseUri = Uri.parse(baseUrl.endsWith('/') ? baseUrl : '$baseUrl/'),
       _http = httpClient ?? http.Client();

  final Uri _baseUri;
  final String? Function() token;
  final http.Client _http;
  final Duration timeout;

  bool get isSignedIn => token() != null;

  /// Product ID → price in paise, for the products that differ on the
  /// route of [addressId] (null: the default address). Empty when not
  /// signed in, or when every price is the main one. Throws when the
  /// server cannot be reached.
  Future<Map<String, int>> fetch([String? addressId]) async {
    final session = token();
    if (session == null) return const {};
    final uri = _baseUri.resolve(
      addressId == null
          ? 'v1/me/route-prices'
          : 'v1/me/route-prices?address_id=${Uri.encodeQueryComponent(addressId)}',
    );
    final response = await _http
        .get(uri, headers: {'authorization': 'Bearer $session'})
        .timeout(timeout);
    // An older server, or signed out meanwhile: the main prices.
    if (response.statusCode == 404 || response.statusCode == 401) {
      return const {};
    }
    if (response.statusCode != 200) {
      throw http.ClientException('Route prices: ${response.statusCode}', uri);
    }
    final json = jsonDecode(utf8.decode(response.bodyBytes));
    return {
      for (final p in (json as Map<String, dynamic>)['prices'] as List)
        (p as Map<String, dynamic>)['product_id'] as String:
            p['price_paise'] as int,
    };
  }
}
