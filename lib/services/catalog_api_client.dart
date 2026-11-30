import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../database/catalog_cache_service.dart';
import '../models/milk_subscription.dart';

/// Base URL of the Sudhamrtam API, set at build time:
///
///   flutter run --dart-define=API_BASE_URL=http://127.0.0.1:3000
///
/// Empty (the default, including release builds) means the
/// app does not contact any server.
const String apiBaseUrl = String.fromEnvironment('API_BASE_URL');

/// The delivery shifts the server switched on (owner decision
/// 2026-11-30, docs/SHIFT_SWITCHES.md), e.g. `["morning"]`. Null when
/// the server sends none, or none this app knows: every shift is on.
Set<MilkDeliveryShift>? parseOfferedShifts(Object? raw) {
  if (raw is! List) return null;
  final shifts = <MilkDeliveryShift>{
    for (final name in raw)
      if (name is String)
        if (MilkDeliveryShift.values.any((s) => s.apiName == name))
          MilkDeliveryShift.fromApi(name),
  };
  return shifts.isEmpty ? null : shifts;
}

/// A delivery area served by Sudhamrtam (e.g. Nizampet).
class DeliveryArea {
  final String id;
  final String name;

  /// Shifts on for independent houses and unlisted societies here;
  /// null: all.
  final Set<MilkDeliveryShift>? shifts;

  const DeliveryArea({required this.id, required this.name, this.shifts});
}

/// One of Sudhamrtam's societies; with its own address (owner
/// decision 2026-11-14), picking it fills in the customer's address.
class SocietyChoice {
  final String id;
  final String name;
  final String? addressLine1;
  final String? city;
  final String? state;
  final String? postalCode;

  /// Shifts on at this society; null: all.
  final Set<MilkDeliveryShift>? shifts;

  const SocietyChoice({
    required this.id,
    required this.name,
    this.addressLine1,
    this.city,
    this.state,
    this.postalCode,
    this.shifts,
  });

  /// The society gives the street, city, state and PIN code.
  bool get hasAddress =>
      addressLine1 != null &&
      city != null &&
      state != null &&
      postalCode != null;

  /// "Road 4, Nizampet, Hyderabad, Telangana, 500090".
  String get addressText => '$addressLine1, $city, $state, $postalCode';
}

class CatalogApiException implements Exception {
  final String message;
  const CatalogApiException(this.message);

  @override
  String toString() => 'CatalogApiException: $message';
}

/// Reads the public catalog endpoint of the backend.
///
/// Every customer sees the same products at the same prices
/// (owner decision, 6 November 2026), so there is no area.
class CatalogApiClient {
  CatalogApiClient({
    required String baseUrl,
    http.Client? httpClient,
    this.timeout = const Duration(seconds: 10),
  }) : _baseUri = Uri.parse(baseUrl.endsWith('/') ? baseUrl : '$baseUrl/'),
       _http = httpClient ?? http.Client();

  final Uri _baseUri;
  final http.Client _http;
  final Duration timeout;

  /// Returns a client for [apiBaseUrl], or null when no
  /// server is configured for this build.
  static CatalogApiClient? fromEnvironment() {
    return apiBaseUrl.isEmpty ? null : CatalogApiClient(baseUrl: apiBaseUrl);
  }

  Future<List<CatalogProductData>> fetchCatalog() async {
    final json = await _getJson(_baseUri.resolve('v1/catalog'));

    final products = json['products'];

    if (products is! List) {
      throw const CatalogApiException('Malformed catalog response.');
    }

    try {
      return [
        for (final product in products)
          CatalogProductData.fromJson(
            Map<String, Object?>.from(product as Map),
          ),
      ];
    } on FormatException catch (error) {
      throw CatalogApiException('Invalid product data: ${error.message}');
    } on TypeError {
      throw const CatalogApiException('Invalid product data.');
    }
  }

  /// Delivery areas, for choosing an address's area.
  Future<List<DeliveryArea>> fetchAreas() async {
    final json = await _getJson(_baseUri.resolve('v1/areas'));
    final areas = json['areas'];

    if (areas is! List) {
      throw const CatalogApiException('Malformed areas response.');
    }

    try {
      return [
        for (final area in areas)
          DeliveryArea(
            id: (area as Map)['id'] as String,
            name: area['name'] as String,
            shifts: parseOfferedShifts(area['shifts']),
          ),
      ];
    } on TypeError {
      throw const CatalogApiException('Invalid area data.');
    }
  }

  /// An area's societies (Sudhamrtam's list), for the address form.
  Future<List<SocietyChoice>> fetchSocieties(String areaId) async {
    final json = await _getJson(
      _baseUri.resolve('v1/areas/${Uri.encodeComponent(areaId)}/societies'),
    );
    final societies = json['societies'];
    if (societies is! List) {
      throw const CatalogApiException('Malformed societies response.');
    }
    try {
      return [
        for (final s in societies)
          SocietyChoice(
            id: (s as Map)['id'] as String,
            name: s['name'] as String,
            addressLine1: s['address_line1'] as String?,
            city: s['city'] as String?,
            state: s['state'] as String?,
            postalCode: s['postal_code'] as String?,
            shifts: parseOfferedShifts(s['shifts']),
          ),
      ];
    } on TypeError {
      throw const CatalogApiException('Invalid society data.');
    }
  }

  Future<Map<String, Object?>> _getJson(Uri uri) async {
    final http.Response response;

    try {
      response = await _http.get(uri).timeout(timeout);
    } on TimeoutException {
      throw const CatalogApiException('The server did not respond in time.');
    } catch (error) {
      throw CatalogApiException('Could not reach the server: $error');
    }

    if (response.statusCode != 200) {
      throw CatalogApiException('Server returned ${response.statusCode}.');
    }

    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map) return Map<String, Object?>.from(decoded);
    } on FormatException {
      // Fall through.
    }

    throw const CatalogApiException('Server response was not valid JSON.');
  }
}
