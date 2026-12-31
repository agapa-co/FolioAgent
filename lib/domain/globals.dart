import 'package:folio_agent/services/platform/common/shared_preferences_service.dart';

/// App-wide offline-first runtime configuration.
///
/// FolioAgent has **no mandatory backend** and makes **zero** network
/// requests unless the user explicitly enables an external AI provider,
/// connects to a local inference server, or initiates a model download.
class Globals {
  static const String customApiUrlStorageKey = 'custom_api_url';
  static const String externalAiProvidersEnabledKey = 'external_ai_providers_enabled';

  /// No default remote backend URL — empty string enforces offline-first launch.
  static const String defaultApiUrl = '';

  static String? _customUrl;
  static bool _externalAiProvidersEnabled = false;
  static void Function(String newUrl)? onUrlChanged;

  static final SharedPreferencesService _prefsService = SharedPreferencesService();

  /// Loads persisted runtime preferences from [SharedPreferencesService] (or
  /// portable `settings.json` when Portable Mode is active) without making any
  /// network calls.
  static Future<void> init() async {
    final saved = await _prefsService.getData(customApiUrlStorageKey);
    if (saved != null && saved.trim().isNotEmpty) {
      _customUrl = normalizeUrl(saved);
    } else {
      _customUrl = null;
    }
    _externalAiProvidersEnabled = await _prefsService.getBool(externalAiProvidersEnabledKey) ?? false;
    if (_customUrl != null) {
      onUrlChanged?.call(_customUrl!);
    }
  }

  /// Whether an explicit opt-in endpoint override is configured.
  static bool get isCustom => _customUrl != null && _customUrl!.isNotEmpty;

  /// Whether any endpoint URL is configured.
  static bool get hasConfiguredUrl => _customUrl != null && _customUrl!.isNotEmpty;

  /// The active opt-in endpoint URL, or `null` in offline-only mode.
  static String? get customUrl => _customUrl;

  /// The compile-time default endpoint URL (empty by design; FolioAgent is offline-first).
  static String get defaultUrl => defaultApiUrl;

  /// Global privacy kill-switch for external AI providers.
  /// Always defaults to `false`.
  static bool get externalAiProvidersEnabled => _externalAiProvidersEnabled;

  /// Persists the global external AI provider toggle.
  static Future<void> setExternalAiProvidersEnabled(bool enabled) async {
    _externalAiProvidersEnabled = enabled;
    await _prefsService.saveBool(externalAiProvidersEnabledKey, enabled);
  }

  /// Normalizes and validates a candidate HTTP/HTTPS endpoint URL. Returns
  /// `null` if invalid.
  static String? normalizeUrl(String? input) {
    if (input == null) return null;
    var trimmed = input.trim();
    if (trimmed.isEmpty) return null;

    if (trimmed.contains('://')) {
      if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
        return null;
      }
    } else {
      trimmed = 'https://$trimmed';
    }

    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.host.isEmpty || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }

    if (!trimmed.endsWith('/')) {
      trimmed = '$trimmed/';
    }
    return trimmed;
  }

  /// Sets an opt-in custom endpoint address, or clears it when [url] is null or
  /// empty.
  static Future<void> setCustomUrl(String? url) async {
    final normalized = normalizeUrl(url);

    if (normalized == null || normalized == defaultApiUrl) {
      _customUrl = null;
      await _prefsService.removeData(customApiUrlStorageKey);
    } else {
      _customUrl = normalized;
      await _prefsService.saveData(customApiUrlStorageKey, normalized);
    }

    onUrlChanged?.call(Globals().url);
  }

  /// Clears any configured custom endpoint and returns to offline-only mode.
  static Future<void> resetToDefault() async {
    await setCustomUrl(null);
  }

  /// Resets in-memory state (for deterministic unit tests).
  static void resetForTesting() {
    _customUrl = null;
    _externalAiProvidersEnabled = false;
    onUrlChanged = null;
  }

  String get url => _customUrl ?? defaultApiUrl;
}
