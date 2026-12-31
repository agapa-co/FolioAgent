import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/services/logging/secret_redactor.dart';

/// Maps Dio HTTP/network/streaming failures into typed domain exceptions
/// ([UnauthorizedException], [ApiException]) with `Retry-After` parsing and
/// secret redaction.
abstract final class AiHttpErrorMapper {
  static const int _maxErrorBodyBytes = 16 * 1024;

  /// Parses an HTTP `Retry-After` header (delta-seconds or RFC 7231 HTTP-date).
  static Duration? parseRetryAfter(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final trimmed = raw.trim();
    final seconds = int.tryParse(trimmed);
    if (seconds != null) {
      return Duration(seconds: seconds.clamp(1, 3600));
    }
    try {
      final date = HttpDate.parse(trimmed);
      final diff = date.difference(DateTime.now().toUtc());
      if (diff.inSeconds > 0) {
        return Duration(seconds: diff.inSeconds.clamp(1, 3600));
      }
    } catch (_) {
      // Ignore malformed Retry-After header values.
    }
    return null;
  }

  /// Converts [error] from a Dio request against [providerName] into a typed
  /// [UserFacingException] (`UnauthorizedException` or `ApiException`).
  static Future<UserFacingException> mapDioError(DioException error, {required String providerName}) async {
    if (error.error is UnauthorizedException) {
      return error.error! as UnauthorizedException;
    }
    if (error.error is ApiException) {
      final existing = error.error! as ApiException;
      if (existing.status == 401 || existing.status == 403) {
        return UnauthorizedException(SecretRedactor.redact(existing.message));
      }
      return ApiException(
        status: existing.status,
        errorCode: existing.errorCode,
        title: existing.title,
        detail: existing.detail == null ? null : SecretRedactor.redact(existing.detail!),
        errors: existing.errors,
        lockedDownTill: existing.lockedDownTill,
        retryAfter: existing.retryAfter,
        message: SecretRedactor.redact(existing.message),
      );
    }

    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.transformTimeout:
        return ApiException(
          status: 408,
          errorCode: 'Timeout',
          message: 'Request to "$providerName" timed out. Check endpoint reachability or increase the provider timeout.',
        );
      case DioExceptionType.connectionError:
        return ApiException(
          errorCode: 'ConnectionError',
          message: 'Could not reach "$providerName". Verify the server is running and the endpoint URL is correct.',
        );
      case DioExceptionType.badCertificate:
        return ApiException(errorCode: 'BadCertificate', message: 'TLS certificate verification failed for "$providerName".');
      case DioExceptionType.cancel:
        return const ApiException(errorCode: 'Cancelled', message: 'Request was cancelled.');
      case DioExceptionType.badResponse:
      case DioExceptionType.unknown:
        break;
    }

    final response = error.response;
    if (response == null) {
      final safeMsg = SecretRedactor.redact(error.message ?? 'Network request to "$providerName" failed.');
      return ApiException(errorCode: 'NetworkError', message: safeMsg);
    }

    final status = response.statusCode;
    final retryAfter = parseRetryAfter(response.headers.value('retry-after'));
    final rawBody = await _readResponseBodySafely(response.data);
    final parsed = ApiException.fromJson(rawBody, statusCode: status, retryAfter: retryAfter);
    final safeMessage = SecretRedactor.redact(parsed.message);

    if (status == 401 || status == 403) {
      final hint = safeMessage == 'Request failed'
          ? 'Authentication failed for "$providerName". Verify your API key in Settings.'
          : safeMessage;
      return UnauthorizedException(hint);
    }

    if (status == 429) {
      final retryHint = retryAfter != null ? ' Retry after ${retryAfter.inSeconds}s.' : '';
      final msg = safeMessage == 'Request failed'
          ? 'Rate limit exceeded by "$providerName" (HTTP 429).$retryHint'
          : (retryHint.isNotEmpty && !safeMessage.contains('Retry') ? '$safeMessage$retryHint' : safeMessage);
      return ApiException(
        status: 429,
        errorCode: parsed.errorCode ?? 'RateLimitExceeded',
        title: parsed.title,
        detail: parsed.detail == null ? null : SecretRedactor.redact(parsed.detail!),
        retryAfter: retryAfter,
        message: msg,
      );
    }

    return ApiException(
      status: status,
      errorCode: parsed.errorCode,
      title: parsed.title,
      detail: parsed.detail == null ? null : SecretRedactor.redact(parsed.detail!),
      errors: parsed.errors,
      retryAfter: retryAfter,
      message: safeMessage == 'Request failed' ? '"$providerName" returned HTTP ${status ?? 'error'}.' : safeMessage,
    );
  }

  static Future<Object?> _readResponseBodySafely(Object? data) async {
    if (data == null) return null;
    if (data is ResponseBody) {
      final bytes = <int>[];
      try {
        await for (final chunk in data.stream) {
          final remaining = _maxErrorBodyBytes - bytes.length;
          if (remaining <= 0) break;
          if (chunk.length <= remaining) {
            bytes.addAll(chunk);
          } else {
            bytes.addAll(chunk.sublist(0, remaining));
            break;
          }
        }
      } catch (_) {
        // Ignore truncated error stream reads.
      }
      return utf8.decode(bytes, allowMalformed: true);
    }
    return data;
  }

  /// Creates a [Dio] instance suitable for AI HTTP calls (without ErrorInterceptor
  /// throwing synchronously on streamed `ResponseBody` errors so [mapDioError] can
  /// read and decode both JSON and streamed error payloads uniformly).
  static Dio createAiDio({required Duration timeout, Map<String, String>? defaultHeaders}) {
    return Dio(BaseOptions(connectTimeout: timeout, sendTimeout: timeout, receiveTimeout: timeout, headers: defaultHeaders));
  }

  /// Merges user-supplied non-secret custom headers without letting them clobber
  /// required protocol headers like `content-type`.
  static Map<String, String> buildHeaders({required Map<String, String> baseHeaders, required Map<String, String> customHeaders}) {
    final result = <String, String>{};
    for (final entry in customHeaders.entries) {
      final k = entry.key.trim();
      final v = entry.value.trim();
      if (k.isEmpty || v.isEmpty) continue;
      if (k.toLowerCase() == 'content-type') continue;
      result[k] = v;
    }
    result.addAll(baseHeaders);
    return result;
  }
}
