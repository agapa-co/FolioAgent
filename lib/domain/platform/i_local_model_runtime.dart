import 'package:folio_agent/domain/ai/entities/chat_models.dart';
import 'package:folio_agent/domain/ai/contracts/i_tool_executor.dart';
import 'package:folio_agent/domain/models/gguf_metadata.dart';
import 'package:folio_agent/domain/models/local_model_config.dart';
import 'package:folio_agent/domain/models/model_asset.dart';
import 'package:folio_agent/domain/platform/i_hardware_detector.dart';

/// Lifecycle state of the in-app local `llama.cpp` runtime.
enum LocalRuntimeStatus {
  unloaded,
  loading,
  loaded,
  generating,
  unloading,
  error;

  String get displayLabel => switch (this) {
    LocalRuntimeStatus.unloaded => 'Unloaded',
    LocalRuntimeStatus.loading => 'Loading',
    LocalRuntimeStatus.loaded => 'Loaded',
    LocalRuntimeStatus.generating => 'Generating',
    LocalRuntimeStatus.unloading => 'Unloading',
    LocalRuntimeStatus.error => 'Error',
  };
}

/// Observable immutable snapshot of the in-app native runtime (`llama.cpp` / `LiteRT-LM`).
class LocalRuntimeState {
  final LocalRuntimeStatus status;
  final String? loadedModelId;
  final String? loadedModelName;
  final String? activeRuntimeName;
  final String? activeBackendName;
  final GpuBackendType activeGpuBackend;
  final NpuBackendType activeNpuBackend;
  final int offloadedGpuLayers;
  final int? activeContextSize;
  final int? estimatedMemoryBytes;
  final bool usedCpuFallback;
  final String? cpuFallbackReason;
  final String? memoryWarning;
  final String? errorMessage;
  final bool supportsNativeToolCalling;

  const LocalRuntimeState({
    this.status = LocalRuntimeStatus.unloaded,
    this.loadedModelId,
    this.loadedModelName,
    this.activeRuntimeName,
    this.activeBackendName,
    this.activeGpuBackend = GpuBackendType.none,
    this.activeNpuBackend = NpuBackendType.none,
    this.offloadedGpuLayers = 0,
    this.activeContextSize,
    this.estimatedMemoryBytes,
    this.usedCpuFallback = false,
    this.cpuFallbackReason,
    this.memoryWarning,
    this.errorMessage,
    this.supportsNativeToolCalling = false,
  });

  bool get isLoaded => loadedModelId != null && (status == LocalRuntimeStatus.loaded || status == LocalRuntimeStatus.generating);

  bool get isBusy =>
      status == LocalRuntimeStatus.loading || status == LocalRuntimeStatus.generating || status == LocalRuntimeStatus.unloading;

  LocalRuntimeState copyWith({
    LocalRuntimeStatus? status,
    String? loadedModelId,
    bool clearLoadedModel = false,
    String? loadedModelName,
    String? activeRuntimeName,
    String? activeBackendName,
    bool clearBackend = false,
    GpuBackendType? activeGpuBackend,
    NpuBackendType? activeNpuBackend,
    int? offloadedGpuLayers,
    int? activeContextSize,
    bool clearActiveContext = false,
    int? estimatedMemoryBytes,
    bool clearEstimatedMemory = false,
    bool? usedCpuFallback,
    String? cpuFallbackReason,
    bool clearFallbackReason = false,
    String? memoryWarning,
    bool clearMemoryWarning = false,
    String? errorMessage,
    bool clearError = false,
    bool? supportsNativeToolCalling,
  }) {
    return LocalRuntimeState(
      status: status ?? this.status,
      loadedModelId: clearLoadedModel ? null : (loadedModelId ?? this.loadedModelId),
      loadedModelName: clearLoadedModel ? null : (loadedModelName ?? this.loadedModelName),
      activeRuntimeName: clearBackend ? null : (activeRuntimeName ?? this.activeRuntimeName),
      activeBackendName: clearBackend ? null : (activeBackendName ?? this.activeBackendName),
      activeGpuBackend: activeGpuBackend ?? this.activeGpuBackend,
      activeNpuBackend: activeNpuBackend ?? this.activeNpuBackend,
      offloadedGpuLayers: offloadedGpuLayers ?? this.offloadedGpuLayers,
      activeContextSize: clearActiveContext ? null : (activeContextSize ?? this.activeContextSize),
      estimatedMemoryBytes: clearEstimatedMemory ? null : (estimatedMemoryBytes ?? this.estimatedMemoryBytes),
      usedCpuFallback: usedCpuFallback ?? this.usedCpuFallback,
      cpuFallbackReason: clearFallbackReason ? null : (cpuFallbackReason ?? this.cpuFallbackReason),
      memoryWarning: clearMemoryWarning ? null : (memoryWarning ?? this.memoryWarning),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      supportsNativeToolCalling: supportsNativeToolCalling ?? this.supportsNativeToolCalling,
    );
  }
}

/// Pure-Dart platform contract for in-process local LLM inference runtimes.
///
/// Runs GGUF (`llama.cpp`) and `.litertlm` (`LiteRT-LM`) models directly inside
/// FolioAgent with zero external server inside a dedicated native worker isolate,
/// with hardware memory guardrails, token streaming, immediate cancellation,
/// GPU/NPU safe-mode, graceful CPU fallback, and memory-pressure unloading.
abstract interface class ILocalModelRuntime {
  /// Broadcast stream of live runtime lifecycle & backend status changes.
  Stream<LocalRuntimeState> get stateStream;

  /// Latest immutable snapshot of the runtime state.
  LocalRuntimeState get currentState;

  /// Convenience check for whether a model is currently loaded and ready.
  bool get isModelLoaded;

  /// ID of the currently loaded [ModelAsset], or `null` when unloaded.
  String? get loadedModelId;

  /// Loads [asset] using [config], evaluating device memory (surfacing a
  /// non-blocking warning if estimated RAM exceeds the recommended budget)
  /// alongside GPU safe-mode / automatic CPU fallback.
  Future<void> loadModel({required ModelAsset asset, required LocalModelConfig config, GgufModelMetadata? metadata});

  /// Releases model weights and KV-cache memory cleanly back to the OS.
  Future<void> unloadModel();

  /// Streams token deltas for [messages] on the currently loaded model, honoring
  /// immediate [cancelToken] cancellation and reporting token usage telemetry.
  Stream<ChatStreamEvent> generateStream({
    required List<ChatMessagePayload> messages,
    required LocalModelConfig config,
    int? maxOutputTokens,
    double? temperature,
    double? topP,
    List<AgentToolDefinition> tools = const [],
    ChatCancellationToken? cancelToken,
  });

  /// Requests immediate cancellation of any active token generation loop.
  Future<void> cancelGeneration();

  /// Invoked when the OS signals memory pressure (`WidgetsBindingObserver.didHaveMemoryPressure`),
  /// releasing native model memory cleanly to avoid OOM kills.
  Future<void> handleMemoryPressure();

  /// Disposes the runtime and native worker isolate permanently.
  Future<void> dispose();
}
