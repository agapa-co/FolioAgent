import 'package:dio/dio.dart';
import 'package:folio_agent/client/interceptors/error_interceptor.dart';
import 'package:folio_agent/domain/globals.dart';

/// Opt-in HTTP client factory for user-configured AI endpoints (external APIs
/// and local inference servers) and user-initiated model downloads.
///
/// Constructing [DioClient] never initiates network traffic.
class DioClient {
  final Dio dio;

  DioClient._internal() : dio = createDio() {
    Globals.onUrlChanged = (newUrl) {
      dio.options.baseUrl = newUrl;
    };
  }

  static final _singleton = DioClient._internal();

  factory DioClient() => _singleton;

  /// Creates an isolated [Dio] instance configured with [ErrorInterceptor] for
  /// a specific opt-in [baseUrl], custom [headers], and timeouts.
  static Dio createDio({
    String? baseUrl,
    Duration connectTimeout = const Duration(seconds: 30),
    Duration receiveTimeout = const Duration(seconds: 30),
    Map<String, dynamic>? headers,
  }) {
    final dio = Dio(
      BaseOptions(baseUrl: baseUrl ?? Globals().url, connectTimeout: connectTimeout, receiveTimeout: receiveTimeout, headers: headers),
    );

    dio.interceptors.add(ErrorInterceptor(dio));
    return dio;
  }
}
