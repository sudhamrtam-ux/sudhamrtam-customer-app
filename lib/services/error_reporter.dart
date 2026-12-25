import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../app/app_version.dart';

/// Tells Sudhamrtam about errors the app meets (owner request
/// 2026-12-25), so the owner hears of a problem before customers
/// complain: the server counts each kind and alerts the owner.
///
/// Only in release builds with a server. Nothing personal is sent: the
/// app, its version, phone / website / Windows, and the error itself
/// (the server also masks long numbers). The same error is sent at most
/// every 10 minutes, and at most [maxPerRun] errors per run of the app.
/// Sending never fails the app.
class ErrorReporter {
  ErrorReporter({
    required String baseUrl,
    http.Client? httpClient,
    DateTime Function()? now,
    bool? enabled,
    String? platform,
  }) : _uri = Uri.parse(baseUrl).resolve('v1/app-errors'),
       _http = httpClient ?? http.Client(),
       _now = now ?? DateTime.now,
       _enabled = enabled ?? kReleaseMode,
       _platform = platform ?? _platformName();

  static const maxPerRun = 30;
  static const sameErrorEvery = Duration(minutes: 10);

  final Uri _uri;
  final http.Client _http;
  final DateTime Function() _now;
  final bool _enabled;
  final String _platform;
  final _lastSent = <String, DateTime>{};
  var _sent = 0;

  static String _platformName() {
    if (kIsWeb) return 'web';
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => 'android',
      TargetPlatform.iOS => 'ios',
      TargetPlatform.windows => 'windows',
      _ => 'other',
    };
  }

  /// Catches errors from Flutter (building screens) and from the rest
  /// of the app (async code), and reports them.
  void install() {
    if (!_enabled) return;
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      previous?.call(details);
      unawaited(report(details.exception, details.stack));
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      unawaited(report(error, stack));
      return true;
    };
  }

  /// Sends one error, unless the same one went just now.
  Future<void> report(Object error, StackTrace? stack, {String? screen}) async {
    if (!_enabled || _sent >= maxPerRun) return;
    final message = error.toString().trim();
    final key = message.length > 200 ? message.substring(0, 200) : message;
    final now = _now();
    final last = _lastSent[key];
    if (last != null && now.difference(last) < sameErrorEvery) return;
    _lastSent[key] = now;
    _sent++;
    final stackText = stack?.toString();
    try {
      await _http
          .post(
            _uri,
            headers: const {'content-type': 'application/json'},
            body: jsonEncode({
              'app': 'customer',
              'platform': _platform,
              'version': appVersion,
              'screen': ?screen,
              'message': message.isEmpty
                  ? error.runtimeType.toString()
                  : (message.length > 4000
                        ? message.substring(0, 4000)
                        : message),
              if (stackText != null && stackText.isNotEmpty)
                'stack': stackText.length > 8000
                    ? stackText.substring(0, 8000)
                    : stackText,
            }),
          )
          .timeout(const Duration(seconds: 10));
    } catch (_) {
      // Not sent (no internet): the app goes on.
    }
  }
}
