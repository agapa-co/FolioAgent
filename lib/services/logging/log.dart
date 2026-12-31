import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:folio_agent/services/logging/production_error_logger.dart';

/// Thin logging facade: always debug-prints via [debugPrint] in debug builds;
/// [e] additionally persists to [ProductionErrorLogger] so errors survive in
/// exportable production logs.
class Log {
  const Log._();

  static void d(String message) {
    if (kDebugMode) debugPrint(message);
  }

  static void w(String message) {
    if (kDebugMode) debugPrint('WARN: $message');
  }

  static void e(String message, {Object? error, StackTrace? stackTrace}) {
    String extra = '';
    if (error is DioException) {
      // Privacy invariant: never persist request/response bodies — they can contain private
      // document excerpts or prompts. Only log status, host/path (no query) and cause type.
      final status = error.response?.statusCode;
      final uri = error.requestOptions.uri;
      final safeUri = '${uri.scheme}://${uri.authority}${uri.path}';
      extra = ' [HTTP $status on $safeUri | type: ${error.type.name} | cause: ${error.error.runtimeType}]';
    }
    final full = error != null ? '$message: $error$extra' : message;
    if (kDebugMode) debugPrint('ERROR: $full');
    unawaited(ProductionErrorLogger().logError('App', full, stackTrace: stackTrace?.toString()));
  }
}
