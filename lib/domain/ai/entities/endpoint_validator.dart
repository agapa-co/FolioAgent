/// Result of validating and classifying an AI provider HTTP endpoint.
class EndpointValidationResult {
  final bool isValid;
  final String? normalizedEndpoint;
  final String? host;
  final bool isLoopback;
  final bool isHttps;
  final String? errorMessage;
  final String? warningMessage;

  const EndpointValidationResult({
    required this.isValid,
    this.normalizedEndpoint,
    this.host,
    this.isLoopback = false,
    this.isHttps = false,
    this.errorMessage,
    this.warningMessage,
  });
}

/// Pure-Dart endpoint validation & loopback detection utilities for external APIs
/// and local inference servers.
abstract final class EndpointValidator {
  /// Returns `true` when [host] strictly addresses the local loopback interface
  /// (`localhost`, `127.0.0.0/8`, or IPv6 `::1`).
  static bool isLoopbackHost(String host) {
    final normalized = host.trim().toLowerCase().replaceAll('[', '').replaceAll(']', '');
    if (normalized.isEmpty) return false;
    if (normalized == 'localhost' || normalized == '::1' || normalized == '0:0:0:0:0:0:0:1') {
      return true;
    }
    final ipv4Parts = normalized.split('.');
    if (ipv4Parts.length == 4) {
      final octets = ipv4Parts.map(int.tryParse).toList();
      if (octets.every((o) => o != null && o >= 0 && o <= 255)) {
        return octets.first == 127;
      }
    }
    return false;
  }

  /// Normalizes a candidate provider endpoint (trimming whitespace and trailing
  /// slashes, preserving explicit scheme and path). Returns `null` if invalid.
  static String? normalizeEndpoint(String rawEndpoint, {bool defaultHttps = true}) {
    var trimmed = rawEndpoint.trim();
    if (trimmed.isEmpty) return null;

    if (!trimmed.contains('://')) {
      final scheme = defaultHttps ? 'https' : 'http';
      trimmed = '$scheme://$trimmed';
    }

    final uri = Uri.tryParse(trimmed);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https') || uri.host.trim().isEmpty) {
      return null;
    }
    if (uri.hasAuthority && uri.userInfo.isNotEmpty) {
      // Never permit embedded credentials inside endpoint URLs.
      return null;
    }

    var normalized = uri.toString();
    while (normalized.endsWith('/')) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return normalized;
  }

  /// Validates [rawEndpoint] for either an external cloud API ([isExternal] = `true`)
  /// or a local inference server ([isExternal] = `false`).
  static EndpointValidationResult validate(String rawEndpoint, {required bool isExternal}) {
    final trimmed = rawEndpoint.trim();
    if (trimmed.isEmpty) {
      return const EndpointValidationResult(isValid: false, errorMessage: 'Enter a valid HTTP or HTTPS endpoint URL.');
    }

    final candidate = trimmed.contains('://') ? trimmed : '${isExternal ? 'https' : 'http'}://$trimmed';
    final uri = Uri.tryParse(candidate);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https') || uri.host.trim().isEmpty) {
      return const EndpointValidationResult(
        isValid: false,
        errorMessage: 'Endpoint must be a valid http:// or https:// URL with a host name.',
      );
    }
    if (uri.userInfo.isNotEmpty) {
      return const EndpointValidationResult(
        isValid: false,
        errorMessage: 'Do not embed usernames or API keys in the endpoint URL. Use the secure API key field instead.',
      );
    }

    final normalized = normalizeEndpoint(candidate, defaultHttps: isExternal)!;
    final loopback = isLoopbackHost(uri.host);
    final https = uri.scheme == 'https';

    String? warning;
    if (!isExternal && !loopback) {
      warning =
          'This local server URL points to "${uri.host}" instead of localhost (127.0.0.1 / ::1). '
          'Prompts sent here will leave this device over your network.';
    } else if (isExternal && !https && !loopback) {
      warning = 'This external endpoint uses unencrypted HTTP instead of HTTPS. Use HTTPS to protect API keys and prompts in transit.';
    }

    return EndpointValidationResult(
      isValid: true,
      normalizedEndpoint: normalized,
      host: uri.host,
      isLoopback: loopback,
      isHttps: https,
      warningMessage: warning,
    );
  }
}
