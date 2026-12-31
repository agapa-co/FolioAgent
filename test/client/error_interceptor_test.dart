import 'package:dio/dio.dart';
import 'package:folio_agent/client/interceptors/error_interceptor.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:flutter_test/flutter_test.dart';

// Drives the interceptor exactly the way Dio does: onError throws, and the
// thrown object is what callers end up seeing as DioException.error.
// Every case below fails a response, which the interceptor answers by throwing;
// the response-less pass-through is deliberately not covered here, since
// handler.next() leaves an error on the handler's own future that only Dio
// itself consumes.
Future<Object?> caught(DioException err) async {
  try {
    await ErrorInterceptor(Dio()).onError(err, ErrorInterceptorHandler());
    return null;
  } catch (e) {
    return e;
  }
}

DioException failure(int status, {Object? body, Map<String, dynamic> headers = const {}}) {
  final options = RequestOptions(path: '/api/items');
  return DioException(
    requestOptions: options,
    response: Response(
      requestOptions: options,
      statusCode: status,
      data: body,
      headers: Headers.fromMap(headers.map((key, value) => MapEntry(key, [value.toString()]))),
    ),
    type: DioExceptionType.badResponse,
  );
}

void main() {
  group('ProblemDetails parsing', () {
    test('reads status, title and detail off a non-validation problem', () async {
      final error =
          await caught(
                failure(
                  409,
                  body: {
                    'type': 'https://…',
                    'title': 'Conflict',
                    'status': 409,
                    'detail': 'Device has been revoked.',
                    'errorCode': 'DeviceRevoked',
                    'errorMessages': ['Device has been revoked.'],
                  },
                ),
              )
              as ApiException;

      expect(error.status, 409);
      expect(error.errorCode, 'DeviceRevoked');
      expect(error.title, 'Conflict');
      expect(error.detail, 'Device has been revoked.');
      expect(error.message, 'Device has been revoked.');
      expect(error.errors, isEmpty);
    });

    test('reads the field map off a validation problem', () async {
      final error =
          await caught(
                failure(
                  400,
                  body: {
                    'title': 'Validation',
                    'status': 400,
                    'errors': {
                      'NewPassword': ['Password must be at least 8 characters.'],
                    },
                    'errorMessages': ['Password must be at least 8 characters.'],
                  },
                ),
              )
              as ApiException;

      expect(error.errors['NewPassword'], ['Password must be at least 8 characters.']);
      // No `detail` on validation problems — the flat list is the message source.
      expect(error.message, 'Password must be at least 8 characters.');
    });

    test('falls back on a body that is not ProblemDetails at all', () async {
      final error = await caught(failure(502, body: '<html>bad gateway</html>')) as ApiException;

      expect(error.status, 502);
      expect(error.message, 'Request failed');
    });

    test('is a UserFacingException so the global handler toasts it unaided', () async {
      expect(await caught(failure(404, body: {'detail': 'Resource not found.'})), isA<UserFacingException>());
    });

    test('reads lockedDownTill off a 423, serialized as a top-level extension member', () async {
      final error =
          await caught(
                failure(
                  423,
                  body: {'title': 'Locked', 'status': 423, 'errorCode': 'UserLockedOut', 'lockedDownTill': '2026-08-02T10:15:00.000Z'},
                ),
              )
              as ApiException;

      expect(error.lockedDownTill, DateTime.parse('2026-08-02T10:15:00.000Z'));
    });

    test('a 423 with no lockedDownTill (admin lockout) leaves it null', () async {
      final error = await caught(failure(423, body: {'status': 423, 'errorCode': 'UserLockedOut'})) as ApiException;

      expect(error.lockedDownTill, isNull);
    });

    test('reads Retry-After off a 429 response header, not the body', () async {
      final error =
          await caught(failure(429, body: {'status': 429, 'title': 'TooManyRequests'}, headers: {'retry-after': '42'})) as ApiException;

      expect(error.retryAfter, const Duration(seconds: 42));
    });

    test('a 429 with no Retry-After header leaves retryAfter null', () async {
      final error = await caught(failure(429, body: {'status': 429})) as ApiException;

      expect(error.retryAfter, isNull);
    });
  });

  group('401 handling', () {
    // No 401 ends a session here. An expired access token is the routine state
    // of a 5-minute token — TokenInterceptor rotates and retries before this
    // runs — and the one terminal 401, the refresh call's own, is recognised by
    // UserService. Throwing UnauthorizedException from this interceptor logged
    // the user out on every ordinary expiry.
    test('an expired access token is an ordinary error, not a logout', () async {
      final error = await caught(failure(401, body: {'errorCode': 'Unauthorized', 'detail': 'Unauthorized.'}));

      expect(error, isA<ApiException>());
      expect((error as ApiException).status, 401);
    });

    test('a refused refresh rotation is left for UserService to judge', () async {
      final error = await caught(failure(401, body: {'errorCode': 'InvalidRefreshToken', 'detail': 'Invalid or expired refresh token.'}));

      expect(error, isA<ApiException>());
      expect((error as ApiException).status, 401);
    });

    test('a wrong password keeps its message', () async {
      // Bouncing to /logout here would replace "Invalid username or password."
      // with a blank login screen and no explanation.
      final error = await caught(failure(401, body: {'errorCode': 'InvalidCredentials', 'detail': 'Invalid username or password.'}));

      expect(error, isA<ApiException>());
      expect((error as ApiException).message, 'Invalid username or password.');
    });

    test('an unreadable 401 body still carries the status', () async {
      final error = await caught(failure(401));

      expect(error, isA<ApiException>());
      expect((error as ApiException).status, 401);
    });
  });
}
