import 'package:flutter/foundation.dart';

/// The header that tells the server where a payment was started (owner
/// request 2026-12-22: the Online payments page shows the app or the
/// website).
const paymentClientHeader = 'x-sudhamrtam-client';

/// 'web' on the website, 'android' or 'ios' in the app; null elsewhere
/// (e.g. the Windows build), which the server shows as not known.
String? paymentClientName({bool? web, TargetPlatform? platform}) {
  if (web ?? kIsWeb) return 'web';
  return switch (platform ?? defaultTargetPlatform) {
    TargetPlatform.android => 'android',
    TargetPlatform.iOS => 'ios',
    _ => null,
  };
}

/// The header for starting a payment, empty when [paymentClientName]
/// is null.
Map<String, String> paymentClientHeaders() {
  final name = paymentClientName();
  return name == null ? const {} : {paymentClientHeader: name};
}

/// A failed payment's message as the server takes it: not empty, at
/// most 2000 characters.
String failureReportText(String message) {
  final text = message.trim();
  if (text.isEmpty) return 'No message';
  return text.length > 2000 ? text.substring(0, 2000) : text;
}
