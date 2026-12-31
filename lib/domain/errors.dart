import 'dart:convert';

/// Exception whose [message] is safe to show directly to the user, e.g. in a toast.
class UserFacingException implements Exception {
  final String message;

  const UserFacingException(this.message);

  @override
  String toString() => message;
}

/// An RFC 7807 `ProblemDetails` error body from the API.
///
/// The server no longer answers "200 OK with an error code inside" — the HTTP
/// status is the error, and the body carries the human-readable text. Its
/// messages are written for end users, so this is a [UserFacingException] and
/// the global handler toasts it without any per-call-site plumbing.
///
/// Branch on [errorCode], never on [detail]: the latter is an English sentence
/// the server is free to reword. Two 403s (not-approved and pending-deletion)
/// are distinguishable only by the code.
class ApiException extends UserFacingException {
  final int? status;

  /// The failing error's class name with the `Error` suffix stripped
  /// (`UserNotApprovedError` -> `"UserNotApproved"`), falling back to the
  /// `ErrorType` name (`"Forbidden"`, `"Validation"`) for framework errors.
  final String? errorCode;

  /// The `ErrorType` name (`"Conflict"`, `"NotFound"`, …), not user copy.
  final String? title;

  final String? detail;

  /// Field name -> messages, present only on 400 validation failures.
  final Map<String, List<String>> errors;

  /// Lockout end time on a 423 (`UserLockedOutError`'s `lockedDownTill` fact).
  /// Null on every other status, and also null on a 423 triggered by an admin
  /// lockout rather than failed-password attempts — that one has no scheduled
  /// end, so there is nothing to count down to.
  final DateTime? lockedDownTill;

  /// How long to wait before retrying, from the `Retry-After` header on a 429.
  /// Not part of the JSON body — [ErrorInterceptor] fills this in separately.
  final Duration? retryAfter;

  const ApiException({
    this.status,
    this.errorCode,
    this.title,
    this.detail,
    this.errors = const {},
    this.lockedDownTill,
    this.retryAfter,
    required String message,
  }) : super(message);

  /// Parses [body] defensively: extracts any human-readable error text sent by the
  /// server (RFC 7807 detail/errorMessages, ASP.NET validation error maps, standard
  /// JSON message/error fields, or plain non-HTML text). Falls back to
  /// `'Request failed'` only when no message was provided.
  factory ApiException.fromJson(Object? body, {int? statusCode, Duration? retryAfter}) {
    Map<String, dynamic> json = const <String, dynamic>{};
    String? plainTextMessage;

    if (body is Map) {
      json = body.map((k, v) => MapEntry(k.toString(), v));
    } else if (body is String) {
      final trimmed = body.trim();
      if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
        try {
          final decoded = jsonDecode(trimmed);
          if (decoded is Map) {
            json = decoded.map((k, v) => MapEntry(k.toString(), v));
          } else if (decoded is List && decoded.isNotEmpty) {
            final first = decoded.first;
            if (first is Map) {
              json = first.map((k, v) => MapEntry(k.toString(), v));
            } else if (first != null) {
              plainTextMessage = '$first';
            }
          }
        } catch (_) {
          if (!_isHtml(trimmed) && trimmed.isNotEmpty) {
            plainTextMessage = trimmed;
          }
        }
      } else if (!_isHtml(trimmed) && trimmed.isNotEmpty) {
        plainTextMessage = trimmed;
      }
    } else if (body is List && body.isNotEmpty) {
      final first = body.first;
      if (first is Map) {
        json = first.map((k, v) => MapEntry(k.toString(), v));
      } else if (first != null) {
        plainTextMessage = '$first';
      }
    }

    final errors = <String, List<String>>{};
    final fieldMessages = <String>[];
    final rawErrors = json['errors'];
    if (rawErrors is Map) {
      rawErrors.forEach((key, value) {
        if (value is List) {
          final list = value.map((e) => '$e').toList();
          errors['$key'] = list;
          fieldMessages.addAll(list);
        } else if (value != null) {
          final str = '$value';
          errors['$key'] = [str];
          fieldMessages.add(str);
        }
      });
    } else if (rawErrors is List) {
      fieldMessages.addAll(rawErrors.map((e) => '$e'));
    }

    final rawMessages = json['errorMessages'];
    final messages = rawMessages is List ? rawMessages.map((e) => '$e').toList() : const <String>[];
    final detail = json['detail'] as String?;
    final msg = json['message'] is String
        ? json['message'] as String
        : (json['message'] is List && (json['message'] as List).isNotEmpty ? '${(json['message'] as List).first}' : null);
    final errMsg = json['errorMessage'] as String?;
    final desc = json['description'] as String?;
    final rawError = json['error'];
    final errString = rawError is String ? rawError : (rawError is Map ? (rawError['message'] as String?) : null);
    final title = json['title'] as String?;

    final resolvedMessage =
        plainTextMessage ??
        (messages.isNotEmpty ? messages.first : null) ??
        (detail != null && detail.isNotEmpty ? detail : null) ??
        (msg != null && msg.isNotEmpty ? msg : null) ??
        (errMsg != null && errMsg.isNotEmpty ? errMsg : null) ??
        (desc != null && desc.isNotEmpty ? desc : null) ??
        (errString != null && errString.isNotEmpty ? errString : null) ??
        (fieldMessages.isNotEmpty ? fieldMessages.first : null) ??
        ((title != null && title.isNotEmpty && !_isGenericTitle(title)) ? title : null) ??
        'Request failed';

    return ApiException(
      status: (json['status'] as num?)?.toInt() ?? statusCode,
      errorCode: (json['errorCode'] ?? json['code']) as String?,
      title: title,
      detail: detail,
      errors: errors,
      lockedDownTill: DateTime.tryParse(json['lockedDownTill'] as String? ?? ''),
      retryAfter: retryAfter,
      message: resolvedMessage,
    );
  }

  static bool _isHtml(String s) {
    final lower = s.toLowerCase();
    return lower.startsWith('<!doctype') || lower.startsWith('<html') || lower.contains('</html>') || lower.contains('</body>');
  }

  static bool _isGenericTitle(String title) {
    const generic = {
      'bad request',
      'unauthorized',
      'forbidden',
      'not found',
      'method not allowed',
      'conflict',
      'internal server error',
      'bad gateway',
      'service unavailable',
      'gateway timeout',
    };
    return generic.contains(title.toLowerCase().trim());
  }
}

/// Signals that an opt-in external AI provider rejected the configured API key
/// or authentication credentials.
class UnauthorizedException extends UserFacingException {
  const UnauthorizedException([super.message = 'Authentication failed. Check your provider credentials.']);
}

/// Raised when a local file or folder cannot be accessed (missing path,
/// permission denied, or revoked Android SAF persistable URI permission).
class StorageAccessException extends UserFacingException {
  final String? locator;
  final Object? cause;
  final bool writePermissionRequired;

  const StorageAccessException(super.message, {this.locator, this.cause, this.writePermissionRequired = false});
}

/// Raised when a document parser cannot extract text from a file (corrupted
/// container, unsupported encoding, password-protected PDF, or size limit hit).
class DocumentParseException extends UserFacingException {
  final String? locator;
  final String? format;
  final Object? cause;

  const DocumentParseException(super.message, {this.locator, this.format, this.cause});
}

/// Raised when an offline OCR engine is unavailable, fails to decode an image,
/// times out, or encounters an execution failure.
class OcrException extends UserFacingException {
  final Object? cause;

  const OcrException(super.message, {this.cause});
}

/// Raised when a local model asset (GGUF or ONNX) is invalid, corrupted,
/// fails checksum validation, or uses an unsupported architecture/quantization.
class ModelCompatibilityException extends UserFacingException {
  final String? modelId;
  final String? architecture;

  const ModelCompatibilityException(super.message, {this.modelId, this.architecture});
}

/// Raised when loading a local model or executing inference would exceed the
/// safe memory budget available on the current device.
class InsufficientMemoryException extends UserFacingException {
  final int? requiredBytes;
  final int? availableBytes;

  const InsufficientMemoryException(super.message, {this.requiredBytes, this.availableBytes});
}

/// Raised when code attempts to invoke an external AI provider before the user
/// has granted explicit privacy consent.
class ProviderConsentRequiredException extends UserFacingException {
  final String? providerName;

  const ProviderConsentRequiredException(super.message, {this.providerName});
}

/// Raised when an AI agent tool call is rejected because the tool is not
/// allow-listed, violates scope constraints, or was declined by the user.
class ToolPermissionDeniedException extends UserFacingException {
  final String? toolName;

  const ToolPermissionDeniedException(super.message, {this.toolName});
}

/// Raised when indexing or local ML model execution is paused or guarded due to
/// low battery or active OS Power Saver / Low Power Mode.
class PowerConstraintException extends UserFacingException {
  final int? batteryPercent;
  final bool isPowerSaveMode;
  final bool isCharging;
  final String operationName;

  const PowerConstraintException(
    super.message, {
    required this.operationName,
    this.batteryPercent,
    this.isPowerSaveMode = false,
    this.isCharging = false,
  });
}
