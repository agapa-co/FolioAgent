/// Scrubs API keys, Bearer tokens, and secret HTTP header values before text is
/// written to disk logs or crash diagnostics.
abstract final class SecretRedactor {
  static const String redactedMarker = '[REDACTED]';
  static String Function(String)? _nativeRedactor;

  /// Binds an optional native linear-time DFA redactor (`folio_analytics::redactor`).
  static void bindNativeRedactor(String Function(String)? redactor) {
    _nativeRedactor = redactor;
  }

  static final List<(RegExp, String Function(Match))> _rules = [
    // PEM private key blocks (must precede line-oriented HTTP header rules)
    (RegExp(r'-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(?:-----END [A-Z ]*PRIVATE KEY-----|$)'), (_) => redactedMarker),
    // Bearer / Basic authorization tokens (headers or prose)
    (RegExp(r'(Authorization\s*[:=]\s*Bearer\s+)([^\s,;\]}"\x27]+)', caseSensitive: false), (m) => '${m.group(1)}$redactedMarker'),
    (RegExp(r'(Bearer\s+)([A-Za-z0-9._\-~+/=]{8,})', caseSensitive: false), (m) => '${m.group(1)}$redactedMarker'),
    // Anthropic / OpenAI / common API-key HTTP headers
    (
      RegExp(r'((?:x-api-key|api-key|x-auth-token)\s*[:=]\s*["\x27]?)([^\s,;\]}"\x27]+)', caseSensitive: false),
      (m) => '${m.group(1)}$redactedMarker',
    ),
    // Cookie / Set-Cookie / Proxy-Authorization headers and HTTP Basic credentials
    (RegExp(r'((?:Set-Cookie|Cookie|Proxy-Authorization)\s*:\s*)([^\r\n|]+)', caseSensitive: false), (m) => '${m.group(1)}$redactedMarker'),
    // JSON / query key-value fields containing secrets
    (
      RegExp(
        r'(["\x27]?(?:api[_-]?key|secret[_-]?key|access[_-]?token|auth[_-]?token)["\x27]?\s*[:=]\s*["\x27]?)([^"\x27\s,&}]+)',
        caseSensitive: false,
      ),
      (m) => '${m.group(1)}$redactedMarker',
    ),
    (RegExp(r'(Basic\s+)([A-Za-z0-9+/=]{8,})', caseSensitive: false), (m) => '${m.group(1)}$redactedMarker'),
    // URL query-string credentials (?key=..., &token=..., &password=...)
    (
      RegExp(r'([?&](?:key|token|access_token|id_token|password|passwd|secret|signature|sig)=)([^&\s"\x27]+)', caseSensitive: false),
      (m) => '${m.group(1)}$redactedMarker',
    ),
    // Well-known provider API key prefixes (OpenAI sk-..., Anthropic sk-ant-..., Google AIza..., Groq gsk_..., xAI xai-...)
    (
      RegExp(
        r'\b(?:sk-ant-[A-Za-z0-9_\-]{6,}|sk-proj-[A-Za-z0-9_\-]{6,}|sk-[A-Za-z0-9_\-]{12,}|AIza[0-9A-Za-z_\-]{16,}|gsk_[A-Za-z0-9_\-]{12,}|xai-[A-Za-z0-9_\-]{12,})',
      ),
      (_) => redactedMarker,
    ),
  ];

  /// Returns [input] with recognized API keys and authorization tokens replaced by `[REDACTED]`.
  static String redact(String input) {
    if (input.isEmpty) return input;
    final native = _nativeRedactor;
    if (native != null) {
      try {
        return native(input);
      } catch (_) {
        // Fall back to pure-Dart regex rules below.
      }
    }
    var result = input;
    for (final (pattern, replacer) in _rules) {
      result = result.replaceAllMapped(pattern, replacer);
    }
    return result;
  }

  /// Deep-redacts a structured logging context map without mutating [context].
  static Map<String, dynamic> redactContext(Map<String, dynamic> context) {
    final sanitized = <String, dynamic>{};
    for (final entry in context.entries) {
      final lowerKey = entry.key.toLowerCase();
      if (_isSensitiveKeyName(lowerKey)) {
        sanitized[entry.key] = redactedMarker;
      } else {
        sanitized[entry.key] = _redactValue(entry.value);
      }
    }
    return sanitized;
  }

  static bool _isSensitiveKeyName(String lowerKey) {
    return lowerKey.contains('apikey') ||
        lowerKey.contains('api_key') ||
        lowerKey.contains('api-key') ||
        lowerKey == 'authorization' ||
        lowerKey == 'x-api-key' ||
        lowerKey.contains('secret') ||
        lowerKey.contains('password') ||
        lowerKey.contains('token');
  }

  static dynamic _redactValue(dynamic value) {
    if (value == null) return null;
    if (value is String) return redact(value);
    if (value is Map) {
      final out = <String, dynamic>{};
      for (final entry in value.entries) {
        final k = entry.key.toString();
        out[k] = _isSensitiveKeyName(k.toLowerCase()) ? redactedMarker : _redactValue(entry.value);
      }
      return out;
    }
    if (value is Iterable) {
      return [for (final item in value) _redactValue(item)];
    }
    return value;
  }
}
