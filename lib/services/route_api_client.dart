import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/milk_subscription.dart';

/// A problem talking to the route API, with a message fit to show.
class RouteApiException implements Exception {
  final String message;
  final bool unauthorized;
  final String? code;

  const RouteApiException(
    this.message, {
    this.unauthorized = false,
    this.code,
  });

  @override
  String toString() => message;
}

/// The Sudhamrtam server's route shift availability API (`/v1/routes`).
class RouteApiClient {
  RouteApiClient({
    required String baseUrl,
    required this._token,
    http.Client? httpClient,
    this.timeout = const Duration(seconds: 15),
  }) : _baseUri = Uri.parse(baseUrl.endsWith('/') ? baseUrl : '$baseUrl/'),
       _http = httpClient ?? http.Client();

  final Uri _baseUri;
  final String? Function() _token;
  final http.Client _http;
  final Duration timeout;

  /// Fetches shift availability for all routes.
  Future<List<RouteShiftAvailability>> fetchAllRouteAvailabilities() async {
    final json = await _sendAndParse('GET', 'v1/routes/availabilities');
    final list = json['availabilities'] as List?;
    if (list == null) {
      throw const RouteApiException('Unexpected reply from the server.');
    }
    return [
      for (final item in list)
        RouteShiftAvailability.fromJson(item as Map<String, dynamic>),
    ];
  }

  /// Fetches shift availability for a specific route/area.
  Future<RouteShiftAvailability?> fetchRouteAvailability(String routeId) async {
    final json = await _sendAndParse(
      'GET',
      'v1/routes/${Uri.encodeComponent(routeId)}/availability',
      alsoOk: {404},
    );
    if (json.isEmpty) return null;
    return RouteShiftAvailability.fromJson(json['availability'] as Map<String, dynamic>);
  }

  /// Updates shift availability for a route (owner/admin only).
  Future<RouteShiftAvailability> updateRouteAvailability(
    String routeId,
    Set<MilkDeliveryShift> enabledShifts,
  ) async {
    final json = await _sendAndParse(
      'PUT',
      'v1/routes/${Uri.encodeComponent(routeId)}/availability',
      body: {
        'enabled_shifts': [for (final s in enabledShifts) s.apiName],
      },
    );
    return RouteShiftAvailability.fromJson(json['availability'] as Map<String, dynamic>);
  }

  /// Creates a new route with shift availability.
  Future<RouteShiftAvailability> createRoute({
    required String routeId,
    required String routeName,
    Set<MilkDeliveryShift>? enabledShifts,
  }) async {
    final json = await _sendAndParse(
      'POST',
      'v1/routes',
      body: {
        'route_id': routeId,
        'route_name': routeName,
        if (enabledShifts != null)
          'enabled_shifts': [for (final s in enabledShifts) s.apiName],
      },
    );
    return RouteShiftAvailability.fromJson(json['availability'] as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> _sendAndParse(
    String method,
    String path, {
    Map<String, Object?>? body,
    Set<int> alsoOk = const {},
  }) async {
    final token = _token();
    if (token == null) {
      throw const RouteApiException(
        'Please sign in to manage routes.',
        unauthorized: true,
      );
    }

    final request = http.Request(method, _baseUri.resolve(path))
      ..headers['authorization'] = 'Bearer $token';
    if (body != null) {
      request.headers['content-type'] = 'application/json';
      request.body = jsonEncode(body);
    }

    try {
      final httpResponse = await http.Response.fromStream(
        await _http.send(request).timeout(timeout),
      ).timeout(timeout);
      return _parseResponse(httpResponse, alsoOk);
    } on TimeoutException {
      throw const RouteApiException(
        'Sudhamrtam did not respond. Please try again.',
      );
    } catch (_) {
      throw const RouteApiException(
        'No internet connection. Please check and try again.',
      );
    }
  }

  /// Parses the response body and handles errors.
  Map<String, dynamic> _parseResponse(http.Response response, Set<int> alsoOk) {
    Map<String, dynamic>? json;
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map<String, dynamic>) json = decoded;
    } catch (_) {
      // Not JSON.
    }

    final status = response.statusCode;
    if (status == 200 || status == 201) {
      if (json != null) return json;
    }
    if (alsoOk.contains(status)) {
      return const {};
    }
    if (status == 401) {
      throw const RouteApiException(
        'Please sign in again.',
        unauthorized: true,
      );
    }
    final code = json?['error'] as String?;
    final message = json?['message'] as String? ??
        'Could not complete request (server error $status).';
    throw RouteApiException(
      message,
      code: code,
    );
  }
}