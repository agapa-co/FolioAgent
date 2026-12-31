/// Numeric error codes mirroring `folio_core::FolioErrorCode`.
enum RustErrorCode {
  ok(0),
  invalidArgument(1),
  cancelled(2),
  storageAccess(3),
  documentParse(4),
  ocr(5),
  modelCompatibility(6),
  insufficientMemory(7),
  powerConstraint(8),
  zipBombOrSecurity(9),
  internalPanic(99),
  unknown(100);

  final int code;
  const RustErrorCode(this.code);

  static RustErrorCode fromCode(int code) {
    for (final value in values) {
      if (value.code == code) return value;
    }
    return RustErrorCode.unknown;
  }
}

/// Structured exception raised by `packages/folio_rust` before translation into
/// FolioAgent's domain exception hierarchy (`lib/domain/errors.dart`).
class RustFfiException implements Exception {
  final RustErrorCode code;
  final String kind;
  final String message;
  final String? locator;
  final String? format;
  final String? modelId;
  final String? architecture;
  final int? requiredBytes;
  final int? availableBytes;
  final String? operationName;

  const RustFfiException({
    required this.code,
    required this.kind,
    required this.message,
    this.locator,
    this.format,
    this.modelId,
    this.architecture,
    this.requiredBytes,
    this.availableBytes,
    this.operationName,
  });

  factory RustFfiException.fromJson(Map<String, dynamic> json, {int? fallbackCode}) {
    final numericCode = (json['code'] as num?)?.toInt() ?? fallbackCode ?? RustErrorCode.unknown.code;
    return RustFfiException(
      code: RustErrorCode.fromCode(numericCode),
      kind: json['kind'] as String? ?? 'unknown',
      message: json['message'] as String? ?? 'Rust engine error ($numericCode)',
      locator: json['locator'] as String?,
      format: json['format'] as String?,
      modelId: json['model_id'] as String?,
      architecture: json['architecture'] as String?,
      requiredBytes: (json['required_bytes'] as num?)?.toInt(),
      availableBytes: (json['available_bytes'] as num?)?.toInt(),
      operationName: json['operation_name'] as String?,
    );
  }

  @override
  String toString() => 'RustFfiException(${code.name}, $kind): $message';
}
