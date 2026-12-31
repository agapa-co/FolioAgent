import 'package:dio/dio.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/i_model_repository.dart';
import 'package:folio_agent/domain/platform/i_hardware_detector.dart';
import 'package:folio_agent/domain/platform/i_local_model_runtime.dart';
import 'package:folio_agent/domain/platform/i_secure_storage.dart';
import 'package:folio_agent/services/ai/providers/ai_privacy_guard.dart';
import 'package:folio_agent/services/ai/providers/anthropic_chat_provider.dart';
import 'package:folio_agent/services/ai/providers/in_app_llama_chat_provider.dart';
import 'package:folio_agent/services/ai/providers/ollama_chat_provider.dart';
import 'package:folio_agent/services/ai/providers/openai_compatible_chat_provider.dart';

/// Factory signature for extensible AI provider adapters.
typedef ChatProviderAdapterFactory =
    IStreamingResponseProvider Function({
      required ProviderConfiguration config,
      required ISecureStorage secureStorage,
      required AiPrivacyGuard privacyGuard,
      Dio Function(Duration timeout)? dioFactory,
    });

/// Extensible multi-provider adapter registry resolving [ProviderConfiguration]
/// entries into live [IStreamingResponseProvider] instances while strictly
/// enforcing [AiPrivacyGuard].
class AiProviderRegistry {
  final ISecureStorage secureStorage;
  final AiPrivacyGuard privacyGuard;
  final Dio Function(Duration timeout)? dioFactory;
  final ILocalModelRuntime? localModelRuntime;
  final IModelRepository? modelRepository;
  final IHardwareDetector? hardwareDetector;
  final Map<AiProviderType, ChatProviderAdapterFactory> _factories = {};

  AiProviderRegistry({
    required this.secureStorage,
    this.privacyGuard = const AiPrivacyGuard(),
    this.dioFactory,
    this.localModelRuntime,
    this.modelRepository,
    this.hardwareDetector,
  }) {
    registerAdapter(
      AiProviderType.openaiCompatible,
      ({required config, required secureStorage, required privacyGuard, dioFactory}) =>
          OpenAiCompatibleChatProvider(config: config, secureStorage: secureStorage, privacyGuard: privacyGuard, dioFactory: dioFactory),
    );
    registerAdapter(
      AiProviderType.localOpenAiCompatible,
      ({required config, required secureStorage, required privacyGuard, dioFactory}) =>
          OpenAiCompatibleChatProvider(config: config, secureStorage: secureStorage, privacyGuard: privacyGuard, dioFactory: dioFactory),
    );
    registerAdapter(
      AiProviderType.llamaCppServer,
      ({required config, required secureStorage, required privacyGuard, dioFactory}) =>
          OpenAiCompatibleChatProvider(config: config, secureStorage: secureStorage, privacyGuard: privacyGuard, dioFactory: dioFactory),
    );
    registerAdapter(
      AiProviderType.anthropicCompatible,
      ({required config, required secureStorage, required privacyGuard, dioFactory}) =>
          AnthropicChatProvider(config: config, secureStorage: secureStorage, privacyGuard: privacyGuard, dioFactory: dioFactory),
    );
    registerAdapter(
      AiProviderType.ollama,
      ({required config, required secureStorage, required privacyGuard, dioFactory}) =>
          OllamaChatProvider(config: config, secureStorage: secureStorage, privacyGuard: privacyGuard, dioFactory: dioFactory),
    );
    if (localModelRuntime != null && modelRepository != null && hardwareDetector != null) {
      final rt = localModelRuntime!;
      final repo = modelRepository!;
      final hw = hardwareDetector!;
      registerAdapter(
        AiProviderType.inAppLlama,
        ({required config, required secureStorage, required privacyGuard, dioFactory}) =>
            InAppLlamaChatProvider(config: config, runtime: rt, modelRepository: repo, hardwareDetector: hw),
      );
    }
  }

  /// Registers or overrides an adapter factory for [providerType].
  void registerAdapter(AiProviderType providerType, ChatProviderAdapterFactory factory) {
    _factories[providerType] = factory;
  }

  bool supports(AiProviderType providerType) => _factories.containsKey(providerType);

  /// Instantiates the matching [IStreamingResponseProvider] for [config] after
  /// running [AiPrivacyGuard.assertAllowed].
  IStreamingResponseProvider createProvider(ProviderConfiguration config, {bool requireProviderEnabled = true}) {
    privacyGuard.assertAllowed(config, requireProviderEnabled: requireProviderEnabled);
    final factory = _factories[config.providerType];
    if (factory == null) {
      throw UserFacingException('Provider type "${config.providerType.displayName}" is not available yet.');
    }
    return factory(config: config, secureStorage: secureStorage, privacyGuard: privacyGuard, dioFactory: dioFactory);
  }

  /// Tests connectivity and discovers models for [config] cleanly, disposing the
  /// ephemeral adapter instance immediately afterward.
  Future<ProviderConnectionTestResult> testConnection(ProviderConfiguration config, {ChatCancellationToken? cancelToken}) async {
    final adapter = createProvider(config, requireProviderEnabled: false);
    try {
      return await adapter.testConnection(cancelToken: cancelToken);
    } finally {
      await adapter.dispose();
    }
  }

  /// Discovers available models for [config], disposing the adapter afterward.
  Future<List<DiscoveredModel>> listModels(ProviderConfiguration config, {ChatCancellationToken? cancelToken}) async {
    final adapter = createProvider(config, requireProviderEnabled: false);
    try {
      return await adapter.listModels(cancelToken: cancelToken);
    } finally {
      await adapter.dispose();
    }
  }
}
