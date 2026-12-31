import 'package:dio/dio.dart';
import 'package:folio_agent/domain/errors.dart';

/// Turns failed HTTP responses into typed [ApiException] instances.
///
/// Expects standard HTTP status codes with RFC 7807 `ProblemDetails` or JSON
/// error bodies — see [ApiException.fromJson].
class ErrorInterceptor extends QueuedInterceptor {
  final Dio dio;

  ErrorInterceptor(this.dio);

  @override
  Future onError(DioException err, ErrorInterceptorHandler handler) async {
    final response = err.response;
    // Timeouts, DNS failures, cancellations: no body to read, nothing to type.
    if (response == null) return handler.next(err);

    final retryAfterHeader = response.headers.value('retry-after');
    final retryAfter = retryAfterHeader == null ? null : Duration(seconds: int.tryParse(retryAfterHeader) ?? 60);
    final error = ApiException.fromJson(response.data, statusCode: response.statusCode, retryAfter: retryAfter);

    throw error;
  }
}
