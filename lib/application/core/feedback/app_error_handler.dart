import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:folio_agent/services/logging/production_error_logger.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Forwards framework build-phase errors (failed assertions, bad widget trees)
/// to [Log] and [ProductionErrorLogger].
///
/// `FlutterError.onError` is a separate channel from `runZonedGuarded`'s
/// `onError` (which only catches uncaught *async* errors).
void installFlutterErrorHandler(ProductionErrorLogger errorLogger) {
  final defaultOnError = FlutterError.onError;
  FlutterError.onError = (details) {
    defaultOnError?.call(details);
    Log.d('FlutterError: ${details.exceptionAsString()}\n${details.stack}');
    unawaited(
      errorLogger.logError(
        'FlutterError',
        details.exceptionAsString(),
        stackTrace: details.stack.toString(),
        context: {'library': details.library ?? '', 'context': details.context?.toString() ?? ''},
      ),
    );
  };
}

/// Global `runZonedGuarded` sink: logs uncaught async errors and surfaces
/// [UserFacingException] messages (including domain and opt-in [ApiException]
/// errors) as error toasts.
Future<void> handleUncaughtError(Object error, StackTrace stackTrace) async {
  final errorLogger = ProductionErrorLogger();

  Log.d('GlobalErrorHandler: $error\n$stackTrace');

  await errorLogger.logError(
    'GlobalErrorHandler',
    error.toString(),
    stackTrace: stackTrace.toString(),
    context: {'error_type': error.runtimeType.toString(), 'is_dio_exception': error is DioException},
  );

  final cause = error is DioException ? error.error : error;

  UserFacingException? userFacing;
  if (cause is UserFacingException) {
    userFacing = cause;
  } else if (error is DioException && error.response?.data != null) {
    userFacing = ApiException.fromJson(error.response?.data, statusCode: error.response?.statusCode);
  }

  if (userFacing != null) {
    showAppToast(userFacing.message, type: ToastificationType.error);
  }
}

/// Logs Riverpod provider failures locally without enforcing login redirects
/// (FolioAgent has no mandatory backend or user session).
base class AppProviderErrorObserver extends ProviderObserver {
  @override
  void providerDidFail(ProviderObserverContext context, Object error, StackTrace stackTrace) {
    final cause = error is DioException ? error.error : error;
    Log.e('Provider failed (${context.provider.name ?? context.provider.runtimeType})', error: cause, stackTrace: stackTrace);
    if (cause is UserFacingException) {
      showAppToast(cause.message, type: ToastificationType.error);
    }
  }
}
