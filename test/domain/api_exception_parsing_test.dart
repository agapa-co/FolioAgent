import 'package:folio_agent/domain/errors.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ApiException.fromJson parsing coverage', () {
    test('extracts detail from RFC 7807 problem details', () {
      final error = ApiException.fromJson({'title': 'Conflict', 'status': 409, 'detail': 'User already exists.'});
      expect(error.message, 'User already exists.');
      expect(error.status, 409);
    });

    test('extracts first message from errorMessages list', () {
      final error = ApiException.fromJson({
        'status': 400,
        'errorMessages': ['First error message', 'Second error message'],
      });
      expect(error.message, 'First error message');
    });

    test('extracts message from ASP.NET ModelState errors map when errorMessages is absent', () {
      final error = ApiException.fromJson({
        'title': 'One or more validation errors occurred.',
        'status': 400,
        'errors': {
          'Password': ['Password must be at least 8 characters.', 'Must have special char.'],
          'Email': ['Invalid email.'],
        },
      });
      expect(error.message, 'Password must be at least 8 characters.');
      expect(error.errors['Password']?.length, 2);
    });

    test('extracts message from JSON message field', () {
      final error = ApiException.fromJson({'status': 400, 'message': 'Invalid username or password.'});
      expect(error.message, 'Invalid username or password.');
    });

    test('extracts message from JSON error string field', () {
      final error = ApiException.fromJson({'status': 400, 'error': 'Access denied.'});
      expect(error.message, 'Access denied.');
    });

    test('extracts message from JSON error map object', () {
      final error = ApiException.fromJson({
        'status': 400,
        'error': {'message': 'Session expired.'},
      });
      expect(error.message, 'Session expired.');
    });

    test('extracts message from raw plain text string', () {
      final error = ApiException.fromJson('Username is taken.', statusCode: 400);
      expect(error.message, 'Username is taken.');
      expect(error.status, 400);
    });

    test('extracts message from JSON string body', () {
      final error = ApiException.fromJson('{"message": "Incorrect password."}', statusCode: 400);
      expect(error.message, 'Incorrect password.');
    });

    test('falls back to default message when body is HTML', () {
      final error = ApiException.fromJson('<!DOCTYPE html><html><body>502 Bad Gateway</body></html>', statusCode: 502);
      expect(error.message, 'Request failed');
    });

    test('falls back to default message when body is empty', () {
      final error = ApiException.fromJson({}, statusCode: 500);
      expect(error.message, 'Request failed');
    });

    test('uses non-generic title as fallback message if specific', () {
      final error = ApiException.fromJson({'status': 400, 'title': 'Invalid invite code format'});
      expect(error.message, 'Invalid invite code format');
    });

    test('does not use generic HTTP titles like Bad Request as message', () {
      final error = ApiException.fromJson({'status': 400, 'title': 'Bad Request'});
      expect(error.message, 'Request failed');
    });
  });
}
