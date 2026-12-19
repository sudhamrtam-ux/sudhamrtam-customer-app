import 'dart:convert';

import 'package:http/http.dart' as http;

/// One more number that logs in to the account.
class LoginNumber {
  const LoginNumber({required this.phone, this.label});

  factory LoginNumber.fromJson(Map<String, dynamic> json) => LoginNumber(
    phone: json['phone'] as String,
    label: json['label'] as String?,
  );

  final String phone;

  /// Whose it is, as the customer typed it (e.g. "Wife").
  final String? label;
}

/// The numbers that log in to the account.
class LoginNumbers {
  const LoginNumbers({
    required this.mainPhone,
    required this.loginPhone,
    required this.canManage,
    required this.maxOthers,
    required this.others,
  });

  factory LoginNumbers.fromJson(Map<String, dynamic> json) => LoginNumbers(
    mainPhone: json['main_phone'] as String,
    loginPhone: json['login_phone'] as String,
    canManage: json['can_manage'] as bool,
    maxOthers: (json['max_others'] as num).toInt(),
    others: [
      for (final o in json['others'] as List)
        LoginNumber.fromJson(o as Map<String, dynamic>),
    ],
  );

  /// On bills and payments.
  final String mainPhone;

  /// The number this phone signed in with.
  final String loginPhone;

  /// Only the main number adds and removes numbers.
  final bool canManage;
  final int maxOthers;
  final List<LoginNumber> others;

  bool get isFull => others.length >= maxOthers;
}

class LoginNumbersException implements Exception {
  const LoginNumbersException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Login numbers (`/v1/me/login-numbers`, owner decision 2026-12-19).
class LoginNumbersClient {
  LoginNumbersClient({
    required String baseUrl,
    required this.token,
    http.Client? httpClient,
    this.timeout = const Duration(seconds: 20),
  }) : _base = Uri.parse(baseUrl.endsWith('/') ? baseUrl : '$baseUrl/'),
       _http = httpClient ?? http.Client();

  final Uri _base;
  final String? Function() token;
  final http.Client _http;
  final Duration timeout;

  Future<LoginNumbers> list() async => LoginNumbers.fromJson(await _send(''));

  /// Sends a code to [phone]; returns the id to give with the code.
  Future<String> requestCode(String phone) async =>
      (await _send('/request', {'phone': phone}))['challenge_id'] as String;

  /// Adds the number the code was sent to.
  Future<LoginNumbers> add(
    String challengeId,
    String code, {
    String? label,
  }) async => LoginNumbers.fromJson(
    await _send('/verify', {
      'challenge_id': challengeId,
      'code': code,
      'label': ?label,
    }),
  );

  Future<LoginNumbers> remove(String phone) async =>
      LoginNumbers.fromJson(await _send('/remove', {'phone': phone}));

  /// GET without a [body], else POST.
  Future<Map<String, dynamic>> _send(
    String path, [
    Map<String, Object?>? body,
  ]) async {
    final uri = _base.resolve('v1/me/login-numbers$path');
    final headers = {
      'authorization': 'Bearer ${token() ?? ''}',
      if (body != null) 'content-type': 'application/json',
    };
    final http.Response response;
    try {
      response =
          await (body == null
                  ? _http.get(uri, headers: headers)
                  : _http.post(uri, headers: headers, body: jsonEncode(body)))
              .timeout(timeout);
    } catch (_) {
      throw const LoginNumbersException(
        'Could not reach Sudhamrtam. Check your connection and try again.',
      );
    }
    Object? json;
    try {
      json = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      json = null;
    }
    if (response.statusCode == 200 && json is Map<String, dynamic>) return json;
    // The server's messages are written for customers.
    final message = json is Map ? json['message'] : null;
    throw LoginNumbersException(
      response.statusCode != 404 && message is String && message.isNotEmpty
          ? message
          : 'Something went wrong. Please try again, or call us.',
    );
  }
}
