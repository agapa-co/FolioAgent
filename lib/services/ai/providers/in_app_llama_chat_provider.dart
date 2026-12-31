import 'dart:async';
import 'dart:math' as math;

import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/i_hardware_detector.dart';
import 'package:folio_agent/domain/platform/i_local_model_runtime.dart';
import 'package:folio_agent/domain/platform_info.dart';

/// In-app `llama.cpp` GGUF implementation of [IChatProvider] and
/// [IStreamingResponseProvider].
///
/// Runs 100% offline with zero network calls and zero external server.
/// The Chat UI and Agent interact with local GGUF models
/// through the exact same streaming provider contract as Ollama / external APIs.
///
/// Important lifecycle detail: [dispose] intentionally leaves the shared
/// [ILocalModelRuntime] loaded so consecutive chat turns do not repeatedly reload
/// gigabytes of weights from disk; unloading is triggered explicitly by the user,
/// on model switch/delete, on OS memory pressure, or on app shutdown.
class InAppLlamaChatProvider implements IStreamingResponseProvider {
  /// Stable built-in provider ID created/synced when a local GGUF chat model is active.
  static const String builtInProviderId = 'in_app_local_llama';
  static const String builtInEndpoint = 'local://in-app-llama';

  final ProviderConfiguration config;
  final ILocalModelRuntime runtime;
  final IModelRepository modelRepository;
  final IHardwareDetector hardwareDetector;
  final bool _isMobile;

  InAppLlamaChatProvider({
    required this.config,
    required this.runtime,
    required this.modelRepository,
    required this.hardwareDetector,
    bool? isMobile,
  }) : _isMobile = isMobile ?? (isAndroid || isIOS);

  @override
  String get providerId => config.id;

  @override
  AiProviderType get providerType => AiProviderType.inAppLlama;

  @override
  String get displayName => config.name;

  @override
  bool get isExternal => false;

  @override
  Future<ChatCompletionResponse> complete(ChatCompletionRequest request, {ChatCancellationToken? cancelToken}) async {
    final buffer = StringBuffer();
    String? finishReason;
    TokenUsage? usage;

    await for (final event in streamCompletion(request, cancelToken: cancelToken)) {
      if (event.textDelta.isNotEmpty) {
        buffer.write(event.textDelta);
      }
      if (event.finishReason != null) {
        finishReason = event.finishReason;
      }
      if (event.usage != null) {
        usage = event.usage;
      }
    }

    return ChatCompletionResponse(
      content: buffer.toString(),
      modelId: request.modelId.isEmpty ? config.modelIdentifier : request.modelId,
      finishReason: finishReason,
      usage: usage,
    );
  }

  @override
  Stream<ChatStreamEvent> streamCompletion(ChatCompletionRequest request, {ChatCancellationToken? cancelToken}) async* {
    final targetModel = await _resolveTargetModel(request.modelId);
    final modelConfig = await _resolveConfigForModel(targetModel);

    // Ensure the native runtime is loaded with the latest saved modelConfig
    // (LlamadartLocalRuntime.loadModel is a fast no-op when the exact same
    // model and effective configuration are already active).
    await runtime.loadModel(asset: targetModel, config: modelConfig, metadata: targetModel.ggufMetadata);

    final effectiveMaxOutput = request.maxOutputTokens > 0
        ? math.min(request.maxOutputTokens, modelConfig.maxOutputTokens)
        : modelConfig.maxOutputTokens;

    yield* runtime.generateStream(
      messages: request.messages,
      config: modelConfig,
      maxOutputTokens: effectiveMaxOutput,
      temperature: request.temperature,
      topP: modelConfig.topP,
      tools: request.tools,
      cancelToken: cancelToken,
    );
  }

  @override
  Future<List<DiscoveredModel>> listModels({ChatCancellationToken? cancelToken}) async {
    final installed = await modelRepository.getModels(role: ModelRole.chatLlm);
    return [
      for (final asset in installed)
        if (asset.format.isChatLlmFormat)
          DiscoveredModel(
            id: asset.id,
            displayName: asset.name,
            sizeBytes: asset.modelSize,
            family: asset.modelArchitecture,
            quantization: asset.quantization,
          ),
    ];
  }

  @override
  Future<ProviderConnectionTestResult> testConnection({ChatCancellationToken? cancelToken}) async {
    final sw = Stopwatch()..start();
    final models = await listModels(cancelToken: cancelToken);
    sw.stop();

    if (models.isEmpty) {
      return ProviderConnectionTestResult(
        isConnected: false,
        message: 'No local Chat LLM installed yet. Download or import a .gguf or .litertlm model in Models.',
        latency: sw.elapsed,
      );
    }

    final rt = runtime.currentState;
    final detail = rt.isLoaded
        ? 'Loaded "${rt.loadedModelName}" on ${rt.activeBackendName ?? 'CPU'} (${models.length} local installed)'
        : '${models.length} local Chat LLM${models.length == 1 ? '' : 's'} ready offline';

    return ProviderConnectionTestResult(isConnected: true, message: detail, latency: sw.elapsed, discoveredModels: models);
  }

  @override
  Future<void> dispose() async {
    // Intentionally keep the shared singleton ILocalModelRuntime warm across turns.
  }

  Future<ModelAsset> _resolveTargetModel(String requestedModelId) async {
    final trimmed = requestedModelId.trim();
    if (trimmed.isNotEmpty) {
      final byId = await modelRepository.getModelById(trimmed);
      if (byId != null && byId.role == ModelRole.chatLlm && byId.format.isChatLlmFormat) {
        return byId;
      }
      final all = await modelRepository.getModels(role: ModelRole.chatLlm);
      for (final asset in all) {
        if (asset.format.isChatLlmFormat && (asset.id == trimmed || asset.name.toLowerCase() == trimmed.toLowerCase())) {
          return asset;
        }
      }
    }

    final active = await modelRepository.getActiveModelForRole(ModelRole.chatLlm);
    if (active != null && active.format.isChatLlmFormat) {
      return active;
    }

    final all = await modelRepository.getModels(role: ModelRole.chatLlm);
    for (final asset in all) {
      if (asset.format.isChatLlmFormat) return asset;
    }

    throw const UserFacingException('No local Chat LLM is installed. Download or import a .gguf or .litertlm model in Models first.');
  }

  Future<LocalModelConfig> _resolveConfigForModel(ModelAsset asset) async {
    final saved = await modelRepository.getConfigurationForModel(asset.id, ModelRole.chatLlm);
    final parsed = LocalModelConfig.tryParseJsonString(saved?.configurationJson);
    if (parsed != null) return parsed;

    final hardware = await hardwareDetector.detect();
    return LocalModelConfig.forPreset(
      _isMobile ? LocalModelPreset.lowMemory : LocalModelPreset.balanced,
      hardware: hardware,
      metadata: asset.ggufMetadata,
      format: asset.format,
      isMobile: _isMobile,
    );
  }
}
