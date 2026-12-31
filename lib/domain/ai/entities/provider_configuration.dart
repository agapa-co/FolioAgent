import 'dart:convert';

import 'package:folio_agent/domain/ai/entities/endpoint_validator.dart';
import 'package:folio_agent/domain/models/model_reasoning_profile.dart';

/// Broad privacy/runtime category of an AI provider.
enum AiProviderCategory { localServer, inAppLocal, externalApi }

/// Supported AI chat provider adapter types.
enum AiProviderType {
  openaiCompatible,
  anthropicCompatible,
  ollama,
  llamaCppServer,
  localOpenAiCompatible,
  inAppLlama;

  String get storageKey => switch (this) {
    AiProviderType.openaiCompatible => 'openai_compatible',
    AiProviderType.anthropicCompatible => 'anthropic_compatible',
    AiProviderType.ollama => 'ollama',
    AiProviderType.llamaCppServer => 'llama_cpp_server',
    AiProviderType.localOpenAiCompatible => 'local_openai_compatible',
    AiProviderType.inAppLlama => 'in_app_llama',
  };

  static AiProviderType fromStorageKey(String raw) {
    for (final value in AiProviderType.values) {
      if (value.storageKey == raw) return value;
    }
    return AiProviderType.localOpenAiCompatible;
  }

  String get displayName => switch (this) {
    AiProviderType.openaiCompatible => 'OpenAI-compatible API',
    AiProviderType.anthropicCompatible => 'Anthropic-compatible API',
    AiProviderType.ollama => 'Ollama (local server)',
    AiProviderType.llamaCppServer => 'llama.cpp server (local)',
    AiProviderType.localOpenAiCompatible => 'Local OpenAI-compatible server',
    AiProviderType.inAppLlama => 'In-app local model (GGUF)',
  };

  String get shortLabel => switch (this) {
    AiProviderType.openaiCompatible => 'OpenAI API',
    AiProviderType.anthropicCompatible => 'Anthropic API',
    AiProviderType.ollama => 'Ollama',
    AiProviderType.llamaCppServer => 'llama.cpp',
    AiProviderType.localOpenAiCompatible => 'Local API',
    AiProviderType.inAppLlama => 'On-device',
  };

  AiProviderCategory get category => switch (this) {
    AiProviderType.openaiCompatible || AiProviderType.anthropicCompatible => AiProviderCategory.externalApi,
    AiProviderType.ollama || AiProviderType.llamaCppServer || AiProviderType.localOpenAiCompatible => AiProviderCategory.localServer,
    AiProviderType.inAppLlama => AiProviderCategory.inAppLocal,
  };

  bool get isExternal => category == AiProviderCategory.externalApi;

  bool get isLocalServer => category == AiProviderCategory.localServer;

  bool get isInAppLocal => category == AiProviderCategory.inAppLocal;

  bool get requiresApiKey => isExternal;

  bool get supportsModelDiscovery => true;

  String get defaultEndpoint => switch (this) {
    AiProviderType.openaiCompatible => 'https://api.openai.com/v1',
    AiProviderType.anthropicCompatible => 'https://api.anthropic.com/v1',
    AiProviderType.ollama => 'http://127.0.0.1:11434',
    AiProviderType.llamaCppServer => 'http://127.0.0.1:8080/v1',
    AiProviderType.localOpenAiCompatible => 'http://127.0.0.1:1234/v1',
    AiProviderType.inAppLlama => '',
  };

  String get defaultModelId => switch (this) {
    AiProviderType.openaiCompatible => 'gpt-4o-mini',
    AiProviderType.anthropicCompatible => 'claude-sonnet-4-20250514',
    AiProviderType.ollama => 'llama3.2',
    AiProviderType.llamaCppServer => 'local-model',
    AiProviderType.localOpenAiCompatible => 'local-model',
    AiProviderType.inAppLlama => '',
  };

  /// Provider types configurable via HTTP endpoints (in-app local models are managed separately).
  static const List<AiProviderType> configurableHttpTypes = [
    AiProviderType.ollama,
    AiProviderType.llamaCppServer,
    AiProviderType.localOpenAiCompatible,
    AiProviderType.openaiCompatible,
    AiProviderType.anthropicCompatible,
  ];
}

/// Persisted user consent record required before any external API provider can
/// be enabled or invoked.
class ProviderConsentRecord {
  static const String defaultScope = 'prompts_and_minimal_selected_excerpts';

  final DateTime consentedAt;
  final String consentedEndpoint;
  final String scope;

  const ProviderConsentRecord({required this.consentedAt, required this.consentedEndpoint, this.scope = defaultScope});

  Map<String, Object?> toJson() => {
    'consentedAt': consentedAt.toUtc().toIso8601String(),
    'consentedEndpoint': consentedEndpoint,
    'scope': scope,
  };

  static ProviderConsentRecord? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final atRaw = raw['consentedAt']?.toString();
    final endpoint = raw['consentedEndpoint']?.toString();
    if (atRaw == null || endpoint == null || endpoint.trim().isEmpty) return null;
    final parsedAt = DateTime.tryParse(atRaw);
    if (parsedAt == null) return null;
    final scope = raw['scope']?.toString();
    return ProviderConsentRecord(
      consentedAt: parsedAt.toUtc(),
      consentedEndpoint: endpoint,
      scope: (scope == null || scope.isEmpty) ? defaultScope : scope,
    );
  }
}

/// Extended per-provider runtime parameters stored in `ProviderConfiguration.ConfigurationJson`.
class ProviderSettings {
  static const int defaultTimeoutSeconds = 60;
  static const int defaultMaxOutputTokens = 2048;
  static const int defaultContextLength = 8192;
  static const double defaultTemperature = 0.7;

  final int timeoutSeconds;
  final int maxOutputTokens;
  final int contextLength;
  final bool streamingEnabled;
  final double temperature;

  /// Optional non-secret custom HTTP headers (e.g. `HTTP-Referer`, `X-Title`, organization ID).
  final Map<String, String> customHeaders;

  /// Explicit consent record bound to the provider's normalized external endpoint.
  final ProviderConsentRecord? consent;

  /// Explicit user acknowledgment when pointing a local server adapter at a non-loopback address.
  final bool allowNonLoopbackLocalServer;

  /// Whether this provider's active model is reasoning or non-reasoning
  /// (`auto` infers from the model identifier when recognizable).
  final ModelReasoningProfile reasoningProfile;

  const ProviderSettings({
    this.timeoutSeconds = defaultTimeoutSeconds,
    this.maxOutputTokens = defaultMaxOutputTokens,
    this.contextLength = defaultContextLength,
    this.streamingEnabled = true,
    this.temperature = defaultTemperature,
    this.customHeaders = const {},
    this.consent,
    this.allowNonLoopbackLocalServer = false,
    this.reasoningProfile = ModelReasoningProfile.auto,
  });

  ProviderSettings copyWith({
    int? timeoutSeconds,
    int? maxOutputTokens,
    int? contextLength,
    bool? streamingEnabled,
    double? temperature,
    Map<String, String>? customHeaders,
    ProviderConsentRecord? consent,
    bool clearConsent = false,
    bool? allowNonLoopbackLocalServer,
    ModelReasoningProfile? reasoningProfile,
  }) {
    return ProviderSettings(
      timeoutSeconds: timeoutSeconds ?? this.timeoutSeconds,
      maxOutputTokens: maxOutputTokens ?? this.maxOutputTokens,
      contextLength: contextLength ?? this.contextLength,
      streamingEnabled: streamingEnabled ?? this.streamingEnabled,
      temperature: temperature ?? this.temperature,
      customHeaders: customHeaders ?? this.customHeaders,
      consent: clearConsent ? null : (consent ?? this.consent),
      allowNonLoopbackLocalServer: allowNonLoopbackLocalServer ?? this.allowNonLoopbackLocalServer,
      reasoningProfile: reasoningProfile ?? this.reasoningProfile,
    );
  }

  Map<String, Object?> toJson() => {
    'timeoutSeconds': timeoutSeconds,
    'maxOutputTokens': maxOutputTokens,
    'contextLength': contextLength,
    'streamingEnabled': streamingEnabled,
    'temperature': temperature,
    if (customHeaders.isNotEmpty) 'customHeaders': customHeaders,
    if (consent != null) 'consent': consent!.toJson(),
    if (allowNonLoopbackLocalServer) 'allowNonLoopbackLocalServer': true,
    if (reasoningProfile != ModelReasoningProfile.auto) 'reasoningProfile': reasoningProfile.storageKey,
  };

  String toJsonString() => jsonEncode(toJson());

  factory ProviderSettings.fromJsonString(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const ProviderSettings();
      final headersRaw = decoded['customHeaders'];
      final headers = <String, String>{};
      if (headersRaw is Map) {
        for (final entry in headersRaw.entries) {
          final k = entry.key.toString().trim();
          final v = entry.value?.toString().trim() ?? '';
          if (k.isNotEmpty && v.isNotEmpty) {
            headers[k] = v;
          }
        }
      }
      return ProviderSettings(
        timeoutSeconds: ((decoded['timeoutSeconds'] as num?)?.toInt() ?? defaultTimeoutSeconds).clamp(5, 600),
        maxOutputTokens: ((decoded['maxOutputTokens'] as num?)?.toInt() ?? defaultMaxOutputTokens).clamp(64, 131072),
        contextLength: ((decoded['contextLength'] as num?)?.toInt() ?? defaultContextLength).clamp(512, 2000000),
        streamingEnabled: decoded['streamingEnabled'] as bool? ?? true,
        temperature: ((decoded['temperature'] as num?)?.toDouble() ?? defaultTemperature).clamp(0.0, 2.0),
        customHeaders: Map.unmodifiable(headers),
        consent: ProviderConsentRecord.fromJson(decoded['consent']),
        allowNonLoopbackLocalServer: decoded['allowNonLoopbackLocalServer'] as bool? ?? false,
        reasoningProfile: ModelReasoningProfile.fromStorageKey(decoded['reasoningProfile']?.toString()),
      );
    } catch (_) {
      return const ProviderSettings();
    }
  }
}

/// Persisted AI provider configuration (`ProviderConfigurations` table).
///
/// Stores ONLY an opaque [encryptedApiKeyReference] pointing to [ISecureStorage],
/// never plaintext API keys.
class ProviderConfiguration {
  final String id;
  final AiProviderType providerType;
  final String name;
  final String endpoint;

  /// Opaque lookup key in OS [ISecureStorage] (e.g. `folio_provider_key_<id>`).
  /// Never holds raw secret material.
  final String? encryptedApiKeyReference;

  final String modelIdentifier;
  final ProviderSettings settings;
  final bool enabled;
  final bool isDefault;
  final DateTime createdAt;
  final DateTime updatedAt;

  const ProviderConfiguration({
    required this.id,
    required this.providerType,
    required this.name,
    required this.endpoint,
    this.encryptedApiKeyReference,
    required this.modelIdentifier,
    this.settings = const ProviderSettings(),
    this.enabled = false,
    this.isDefault = false,
    required this.createdAt,
    required this.updatedAt,
  });

  /// Canonical opaque [ISecureStorage] key name for [providerId].
  static String secretReferenceFor(String providerId) => 'folio_provider_key_$providerId';

  bool get isExternal => providerType.isExternal;

  bool get isLocalServer => providerType.isLocalServer;

  bool get isInAppLocal => providerType.isInAppLocal;

  bool get hasStoredApiKeyReference => encryptedApiKeyReference != null && encryptedApiKeyReference!.trim().isNotEmpty;

  String get normalizedEndpoint => EndpointValidator.normalizeEndpoint(endpoint, defaultHttps: isExternal) ?? endpoint.trim();

  bool get isLoopbackEndpoint {
    final res = EndpointValidator.validate(endpoint, isExternal: isExternal);
    return res.isLoopback;
  }

  /// Returns `true` for local providers, or for external providers that hold an
  /// explicit user consent record matching the current [normalizedEndpoint].
  bool get hasValidConsent {
    if (!isExternal) return true;
    final consent = settings.consent;
    if (consent == null) return false;
    final consentedNorm =
        EndpointValidator.normalizeEndpoint(consent.consentedEndpoint, defaultHttps: true) ?? consent.consentedEndpoint.trim();
    return consentedNorm == normalizedEndpoint;
  }

  /// Returns `true` when a local server points to a non-loopback address without
  /// explicit user acknowledgment.
  bool get requiresNonLoopbackWarning => isLocalServer && !isLoopbackEndpoint && !settings.allowNonLoopbackLocalServer;

  ProviderConfiguration copyWith({
    String? id,
    AiProviderType? providerType,
    String? name,
    String? endpoint,
    String? encryptedApiKeyReference,
    bool clearApiKeyReference = false,
    String? modelIdentifier,
    ProviderSettings? settings,
    bool? enabled,
    bool? isDefault,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return ProviderConfiguration(
      id: id ?? this.id,
      providerType: providerType ?? this.providerType,
      name: name ?? this.name,
      endpoint: endpoint ?? this.endpoint,
      encryptedApiKeyReference: clearApiKeyReference ? null : (encryptedApiKeyReference ?? this.encryptedApiKeyReference),
      modelIdentifier: modelIdentifier ?? this.modelIdentifier,
      settings: settings ?? this.settings,
      enabled: enabled ?? this.enabled,
      isDefault: isDefault ?? this.isDefault,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}
