import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:folio_agent/domain/ai/entities/chat_models.dart';
import 'package:folio_agent/domain/ai/contracts/i_tool_executor.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/i_file_system_adapter.dart';
import 'package:folio_agent/domain/platform/i_hardware_detector.dart';
import 'package:folio_agent/domain/platform/i_local_model_runtime.dart';
import 'package:folio_agent/domain/platform_info.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:folio_agent/services/models/inspectors/gguf_inspector.dart';
import 'package:folio_agent/services/models/inspectors/litert_lm_inspector.dart';
import 'package:folio_agent/services/platform/runtimes/llama/gpu_safe_mode_store.dart';
import 'package:folio_agent/services/platform/runtimes/llama/windows_cuda_pack_manager.dart';
import 'package:llamadart/llamadart.dart' as llama show ModelFormat;
import 'package:llamadart/llamadart.dart' hide ModelFormat;
import 'package:path/path.dart' as p;

/// Production in-app local runtime implementing [ILocalModelRuntime] via
/// `llamadart` (`llama.cpp` for `.gguf` and `LiteRT-LM` for `.litertlm`).
///
/// Key guarantees:
/// - Executes strictly inside `llamadart`'s native worker isolate (never blocks UI/search).
/// - Inspects GGUF/LiteRT-LM header metadata and evaluates [ModelMemoryGuard.evaluateModelLoad]
/// to surface a non-blocking memory warning when a model exceeds recommended RAM.
/// - Persists an accelerator crash sentinel before GPU/NPU offload initialization;
/// automatically falls back to pure CPU on failure or unclean crash recovery.
/// - Streams tokens incrementally with immediate cancellation and context-window
/// trimming.
/// - Releases native memory cleanly on [unloadModel], [handleMemoryPressure], or [dispose].
class LlamadartLocalRuntime implements ILocalModelRuntime {
  final IHardwareDetector _hardwareDetector;
  final IFileSystemAdapter? _fileSystem;
  final INativeFileDescriptorAdapter? _fdAdapter;
  final GgufInspector _ggufInspector;
  final LiteRtLmInspector _liteRtLmInspector;
  final IGpuSafeModeStore _gpuSafeModeStore;
  final LlamaBackend Function() _backendFactory;
  final bool _isMobile;
  final bool _strictMemoryHeadroomGuard;
  final String? _liteRtLmCacheDir;
  final String? _openVinoCacheDir;
  final String? _hexagonAssetsDir;
  final Future<Directory> Function()? _cacheRootProvider;
  final void Function(String warningMessage)? _onCpuFallbackWarning;
  final void Function(String warningMessage)? _onMemoryWarning;

  final StreamController<LocalRuntimeState> _stateController = StreamController<LocalRuntimeState>.broadcast();

  LlamaEngine? _engine;
  String? _engineBackendModuleDir;
  String? _retainedSafFdHandleId;
  LocalRuntimeState _state = const LocalRuntimeState();
  LocalModelConfig? _loadedConfig;
  ModelAsset? _loadedAsset;
  bool _gpuInferenceVerified = false;
  Completer<void>? _activeGeneration;
  bool _disposed = false;
  Future<void> _lifecycleChain = Future<void>.value();

  LlamadartLocalRuntime({
    required IHardwareDetector hardwareDetector,
    IFileSystemAdapter? fileSystem,
    INativeFileDescriptorAdapter? fdAdapter,
    GgufInspector ggufInspector = const GgufInspector(),
    LiteRtLmInspector liteRtLmInspector = const LiteRtLmInspector(),
    IGpuSafeModeStore? gpuSafeModeStore,
    LlamaBackend Function()? backendFactory,
    bool? isMobile,
    bool? strictMemoryHeadroomGuard,
    String? liteRtLmCacheDir,
    String? openVinoCacheDir,
    String? hexagonAssetsDir,
    Future<Directory> Function()? cacheRootProvider,
    void Function(String warningMessage)? onCpuFallbackWarning,
    void Function(String warningMessage)? onMemoryWarning,
  }) : _hardwareDetector = hardwareDetector,
       _fileSystem = fileSystem,
       _fdAdapter = fdAdapter ?? (fileSystem is INativeFileDescriptorAdapter ? fileSystem as INativeFileDescriptorAdapter : null),
       _ggufInspector = ggufInspector,
       _liteRtLmInspector = liteRtLmInspector,
       _gpuSafeModeStore = gpuSafeModeStore ?? const SharedPreferencesGpuSafeModeStore(),
       _backendFactory = backendFactory ?? LlamaBackend.new,
       _isMobile = isMobile ?? (isAndroid || isIOS),
       _strictMemoryHeadroomGuard = strictMemoryHeadroomGuard ?? isIOS,
       _liteRtLmCacheDir = liteRtLmCacheDir,
       _openVinoCacheDir = openVinoCacheDir,
       _hexagonAssetsDir = hexagonAssetsDir,
       _cacheRootProvider = cacheRootProvider,
       _onCpuFallbackWarning = onCpuFallbackWarning,
       _onMemoryWarning = onMemoryWarning;

  @override
  Stream<LocalRuntimeState> get stateStream => _stateController.stream;

  @override
  LocalRuntimeState get currentState => _state;

  @override
  bool get isModelLoaded => _state.isLoaded && _engine != null && _engine!.isReady;

  @override
  String? get loadedModelId => _state.loadedModelId;

  /// Checks for a leftover GPU crash sentinel from a previous terminated session.
  Future<String?> checkStartupSafeModeRecovery() async {
    final crashReason = await _gpuSafeModeStore.consumeUncleanCrashIfAny();
    if (crashReason != null) {
      Log.w(crashReason);
      _onCpuFallbackWarning?.call(crashReason);
    }
    return crashReason;
  }

  @override
  Future<void> loadModel({required ModelAsset asset, required LocalModelConfig config, GgufModelMetadata? metadata}) {
    return _serialized(() async {
      if (_disposed) {
        throw const ModelCompatibilityException('Local model runtime has already been disposed.');
      }
      if (!asset.format.isChatLlmFormat) {
        throw ModelCompatibilityException(
          'Only GGUF and LiteRT-LM models can run in the in-app local LLM runtime (received ${asset.format.displayLabel}).',
          modelId: asset.id,
          architecture: asset.modelArchitecture,
        );
      }

      final GgufModelMetadata inspected;
      if (asset.isAndroidSafModel) {
        final locator = DocumentLocator.androidSafDocument(asset.modelPath);
        if (_fileSystem != null) {
          final availability = await _fileSystem.checkFileAvailability(locator);
          if (availability != FileAvailabilityStatus.accessible) {
            throw StorageAccessException(
              availability == FileAvailabilityStatus.permissionRevoked
                  ? 'Read permission for "${asset.name}" was revoked. Re-import the file from Android Files.'
                  : 'Linked local model file is missing from storage: ${asset.modelPath}',
              locator: asset.modelPath,
            );
          }
        }
        inspected =
            metadata ??
            asset.ggufMetadata ??
            (_fileSystem != null
                ? (asset.format == ModelFormat.litertlm
                      ? await _liteRtLmInspector.inspectLocator(locator, _fileSystem, fileName: asset.name, knownSizeBytes: asset.modelSize)
                      : await _ggufInspector.inspectLocator(locator, _fileSystem, fileName: asset.name, knownSizeBytes: asset.modelSize))
                : GgufModelMetadata(
                    ggufVersion: 3,
                    tensorCount: 0,
                    kvCount: 0,
                    architecture: asset.modelArchitecture,
                    modelName: asset.name,
                    quantization: asset.quantization ?? asset.format.displayLabel,
                    fileSizeBytes: asset.modelSize,
                    maxContextLength: asset.maxSequenceLength ?? GgufModelMetadata.defaultContextFallback,
                  ));
      } else {
        final modelFile = File(asset.modelPath);
        if (!await modelFile.exists()) {
          throw StorageAccessException('Local model file is missing from storage: ${asset.modelPath}', locator: asset.modelPath);
        }

        // 1. Inspect header metadata BEFORE attempting native load.
        inspected =
            metadata ??
            asset.ggufMetadata ??
            (asset.format == ModelFormat.litertlm
                ? await _liteRtLmInspector.inspectFile(modelFile)
                : await _ggufInspector.inspectFile(modelFile));
      }
      final effectiveMaxContext =
          asset.format == ModelFormat.litertlm && inspected.maxContextLength <= GgufModelMetadata.defaultContextFallback
          ? LiteRtLmInspector.defaultMaxContextLength
          : inspected.maxContextLength;
      final clampedContext = config.contextSize.clamp(512, effectiveMaxContext > 0 ? effectiveMaxContext : 32768);
      final effectiveConfig = config.copyWith(contextSize: clampedContext);

      // If the exact same model and effective runtime config are already loaded, keep it warm
      // (ignore prompt-only fields such as `reasoningProfile` so toggling it never reloads weights).
      bool matchesLoaded(LocalModelConfig candidate) {
        final loaded = _loadedConfig;
        if (loaded == null) return false;
        return loaded.copyWith(reasoningProfile: candidate.reasoningProfile) == candidate;
      }

      if (isModelLoaded &&
          _state.loadedModelId == asset.id &&
          (matchesLoaded(effectiveConfig) || (_state.usedCpuFallback && matchesLoaded(effectiveConfig.forceCpuOnly())))) {
        return;
      }

      // 2. Inspect live host memory & record a non-blocking warning if RAM is tight/exceeded.
      final hardware = await _hardwareDetector.detect(storagePath: asset.isAndroidSafModel ? null : p.dirname(asset.modelPath));
      final assessment = ModelMemoryGuard.evaluateModelLoad(
        hardware: hardware,
        fileSizeBytes: inspected.fileSizeBytes > 0 ? inspected.fileSizeBytes : asset.modelSize,
        metadata: inspected,
        contextLength: effectiveConfig.contextSize,
        batchSize: effectiveConfig.batchSize,
        isMobile: _isMobile,
        format: asset.format,
      );
      String? memoryWarning;
      if (!assessment.canLoadSafely) {
        // Strict iOS/iPadOS Jetsam memory-headroom guard:
        // iOS terminates processes immediately when exceeding `os_proc_available_memory()`,
        // so refuse unsafe GGUF/LiteRT-LM loads upfront with an actionable error instead of
        // letting Jetsam crash the app.
        if (_strictMemoryHeadroomGuard) {
          Log.w('Blocked unsafe iOS local model load "${asset.name}" to protect Jetsam headroom: ${assessment.summaryMessage}');
          throw InsufficientMemoryException(
            'Blocked loading "${asset.name}" to prevent an iOS Jetsam out-of-memory termination: ${assessment.summaryMessage}',
            requiredBytes: assessment.estimatedRequiredRamBytes,
            availableBytes: hardware.availableRamBytes,
          );
        }
        memoryWarning = 'Warning: ${assessment.summaryMessage} Loading anyway.';
        Log.w('Loading "${asset.name}" beyond recommended RAM budget: ${assessment.summaryMessage}');
        _onMemoryWarning?.call(memoryWarning);
      }

      // 3. Unload any previously loaded model so we never hold two LLMs in RAM simultaneously.
      await _unloadInternal(emitUnloaded: false);
      if (_engine != null && _engineBackendModuleDir != Platform.environment[WindowsCudaPackManager.envVarName]) {
        await _disposeEngine();
      }

      // 4. Evaluate accelerator safe mode & hardware availability.
      final crashReason = await _gpuSafeModeStore.consumeUncleanCrashIfAny();
      var safeModeCpuOnly = await _gpuSafeModeStore.isSafeModeCpuOnly();
      var priorSafeReason = crashReason ?? await _gpuSafeModeStore.getSafeModeReason();

      // Clear stale safe mode triggered solely by an unbundled backend module
      // (not a native driver crash) so builds bundling the backend—or another
      // available GPU backend—recover automatically without manual reset.
      if (safeModeCpuOnly && crashReason == null && _isUnbundledBackendMessage(priorSafeReason)) {
        Log.d('Clearing stale GPU safe mode from previously unbundled backend: $priorSafeReason');
        await _gpuSafeModeStore.clearSafeMode();
        safeModeCpuOnly = false;
        priorSafeReason = null;
      }

      final requestedDevice = effectiveConfig.computeDevice;
      final wantsNpu = requestedDevice == LocalComputeDevice.npu;
      final wantsExplicitGpu = requestedDevice == LocalComputeDevice.gpu;
      final wantsAuto = requestedDevice == LocalComputeDevice.auto;
      final requestedGgufGpu = effectiveConfig.gpuOffloadLayers > 0 && effectiveConfig.preferredGpuBackend != GpuBackendType.none;
      final hasLiteRtAccelerator =
          asset.format == ModelFormat.litertlm && (hardware.hasNpuForFormat(ModelFormat.litertlm) || hardware.hasGpuAcceleration);

      var usedFallback = false;
      String? fallbackReason;
      var canTryAccelerator = false;

      if (wantsNpu) {
        if (safeModeCpuOnly) {
          usedFallback = true;
          fallbackReason = priorSafeReason ?? 'Accelerator safe mode active — running on CPU.';
        } else if (!hardware.hasNpuForFormat(asset.format)) {
          usedFallback = true;
          fallbackReason = 'No supported NPU backend detected for ${asset.format.displayLabel} — running on CPU.';
        } else {
          canTryAccelerator = true;
        }
      } else if (wantsExplicitGpu) {
        if (safeModeCpuOnly) {
          usedFallback = true;
          fallbackReason = priorSafeReason ?? 'GPU safe mode active — running on CPU.';
        } else if (!hardware.hasGpuAcceleration) {
          usedFallback = true;
          fallbackReason = 'No supported GPU backend detected — running on CPU.';
        } else {
          canTryAccelerator = true;
        }
      } else if (wantsAuto) {
        if (asset.format == ModelFormat.litertlm) {
          if (hasLiteRtAccelerator && !safeModeCpuOnly) {
            canTryAccelerator = true;
          } else if (safeModeCpuOnly && hasLiteRtAccelerator) {
            usedFallback = true;
            fallbackReason = priorSafeReason ?? 'Accelerator safe mode active — running on CPU.';
          }
        } else if (requestedGgufGpu) {
          if (hardware.hasGpuAcceleration && !safeModeCpuOnly) {
            canTryAccelerator = true;
          } else {
            usedFallback = true;
            fallbackReason = safeModeCpuOnly
                ? (priorSafeReason ?? 'GPU safe mode active — running on CPU.')
                : 'No supported GPU backend detected — running on CPU.';
          }
        }
      }

      _emitState(
        LocalRuntimeState(
          status: LocalRuntimeStatus.loading,
          loadedModelId: asset.id,
          loadedModelName: asset.name,
          activeRuntimeName: asset.format == ModelFormat.litertlm ? 'LiteRT-LM' : 'llama.cpp',
          activeContextSize: effectiveConfig.contextSize,
          estimatedMemoryBytes: assessment.estimatedRequiredRamBytes,
          usedCpuFallback: usedFallback,
          cpuFallbackReason: fallbackReason,
          memoryWarning: memoryWarning,
        ),
      );

      if (canTryAccelerator) {
        final candidates = _buildAcceleratorCandidates(asset: asset, config: effectiveConfig, hardware: hardware, wantsNpu: wantsNpu);
        Object? lastAccelError;
        StackTrace? lastAccelStackTrace;

        for (var i = 0; i < candidates.length; i++) {
          final candidateConfig = candidates[i];
          try {
            await _gpuSafeModeStore.markGpuInitStarted();
            await _loadWithParams(asset: asset, config: candidateConfig, forceCpu: false);
            await _gpuSafeModeStore.markGpuInitCompleted();
            await _publishLoadedState(
              asset: asset,
              config: candidateConfig,
              estimatedMemoryBytes: assessment.estimatedRequiredRamBytes,
              usedCpuFallback: false,
              cpuFallbackReason: null,
              memoryWarning: memoryWarning,
            );
            return;
          } catch (accelError, st) {
            lastAccelError = accelError;
            lastAccelStackTrace = st;
            await _gpuSafeModeStore.markGpuInitCompleted();
            await _disposeEngine();

            if (i + 1 < candidates.length) {
              final nextBackend = candidates[i + 1].preferredGpuBackend.displayName;
              Log.w(
                'GPU backend ${candidateConfig.preferredGpuBackend.displayName} failed for "${asset.name}" '
                '($accelError); retrying on $nextBackend.',
              );
            }
          }
        }

        final accelError = lastAccelError!;
        final targetLabel = wantsNpu ? 'NPU' : 'GPU';
        Log.w('$targetLabel model initialization failed for "${asset.name}", falling back to CPU: $accelError');
        Log.d('$targetLabel init stack trace: $lastAccelStackTrace');
        final reason = '$targetLabel initialization failed (${_shortError(accelError)}). Switched automatically to CPU fallback.';
        if (!_isUnbundledBackendMessage(accelError.toString())) {
          await _gpuSafeModeStore.enableSafeModeCpuOnly(reason);
        }

        usedFallback = true;
        fallbackReason = reason;
        _onCpuFallbackWarning?.call(reason);
      }

      // CPU path (primary or automatic graceful fallback).
      try {
        final cpuConfig = effectiveConfig.forceCpuOnly();
        await _loadWithParams(asset: asset, config: cpuConfig, forceCpu: true);
        await _publishLoadedState(
          asset: asset,
          config: cpuConfig,
          estimatedMemoryBytes: assessment.estimatedRequiredRamBytes,
          usedCpuFallback: usedFallback,
          cpuFallbackReason: fallbackReason,
          memoryWarning: memoryWarning,
        );
      } catch (e, st) {
        Log.e('Failed to load local model "${asset.name}" on CPU', error: e, stackTrace: st);
        await _disposeEngine();
        final message = 'Could not load "${asset.name}": ${_shortError(e)}';
        _emitState(LocalRuntimeState(status: LocalRuntimeStatus.error, errorMessage: message));
        if (e is UserFacingException) rethrow;
        throw ModelCompatibilityException(message, modelId: asset.id, architecture: asset.modelArchitecture);
      }
    });
  }

  Future<void> _loadWithParams({required ModelAsset asset, required LocalModelConfig config, required bool forceCpu}) async {
    final engine = _ensureEngine();
    final batch = config.batchSize.clamp(32, config.contextSize);
    final microBatch = batch.clamp(32, 512);

    final ComputeDevice targetDevice;
    final GpuBackend targetGpuBackend;
    final int targetGpuLayers;

    if (forceCpu || config.computeDevice == LocalComputeDevice.cpu) {
      targetDevice = ComputeDevice.cpu;
      targetGpuBackend = GpuBackend.cpu;
      targetGpuLayers = 0;
    } else if (config.computeDevice == LocalComputeDevice.npu) {
      // llamadart enforces preferredBackend == GpuBackend.auto and gpuLayers > 0 for ComputeDevice.npu.
      targetDevice = ComputeDevice.npu;
      targetGpuBackend = GpuBackend.auto;
      targetGpuLayers = ModelParams.maxGpuLayers;
    } else if (config.computeDevice == LocalComputeDevice.gpu || (isAndroid && config.gpuOffloadLayers > 0)) {
      targetDevice = ComputeDevice.gpu;
      targetGpuBackend = config.preferredGpuBackend == GpuBackendType.none
          ? GpuBackend.auto
          : _toLlamaGpuBackend(config.preferredGpuBackend);
      targetGpuLayers = config.gpuOffloadLayers > 0 ? config.gpuOffloadLayers : ModelParams.maxGpuLayers;
    } else {
      targetDevice = ComputeDevice.auto;
      targetGpuBackend = config.preferredGpuBackend == GpuBackendType.none
          ? GpuBackend.auto
          : _toLlamaGpuBackend(config.preferredGpuBackend);
      targetGpuLayers = asset.format == ModelFormat.litertlm
          ? (config.gpuOffloadLayers > 0 ? config.gpuOffloadLayers : ModelParams.maxGpuLayers)
          : config.gpuOffloadLayers;
    }

    final resolvedLiteRtCacheDir = await _resolveRuntimeCacheDir(_liteRtLmCacheDir, 'litert_lm');
    final resolvedOpenVinoCacheDir = targetDevice == ComputeDevice.npu && asset.format == ModelFormat.gguf
        ? await _resolveRuntimeCacheDir(_openVinoCacheDir, 'openvino')
        : _openVinoCacheDir;

    final ModelParams params = asset.format == ModelFormat.litertlm
        ? LiteRtLmModelParams(
            contextSize: config.contextSize,
            device: targetDevice,
            gpuLayers: targetGpuLayers,
            preferredBackend: targetGpuBackend,
            numberOfThreads: config.cpuThreads,
            cacheDir: resolvedLiteRtCacheDir,
          )
        : LlamaCppModelParams(
            contextSize: config.contextSize,
            device: targetDevice,
            gpuLayers: targetGpuLayers,
            preferredBackend: targetGpuBackend,
            numberOfThreads: config.cpuThreads,
            numberOfThreadsBatch: config.cpuThreads,
            batchSize: batch,
            microBatchSize: microBatch,
            useMmap: true,
            useMlock: false,
            openVinoCacheDir: resolvedOpenVinoCacheDir,
            hexagonAssetsDir: _hexagonAssetsDir,
          );

    if (asset.isAndroidSafModel) {
      final fdAdapter = _fdAdapter;
      if (fdAdapter == null) {
        throw StorageAccessException(
          'Zero-copy Android SAF file descriptor adapter is unavailable for "${asset.name}".',
          locator: asset.modelPath,
        );
      }
      final locator = DocumentLocator.androidSafDocument(asset.modelPath);
      final handle = await fdAdapter.openFileDescriptor(locator);
      if (handle == null) {
        throw StorageAccessException(
          'Could not open a direct file descriptor for "${asset.name}". Re-import the model from Android Files.',
          locator: asset.modelPath,
        );
      }

      if (asset.format == ModelFormat.litertlm) {
        await _closeRetainedSafFdHandle();
        _retainedSafFdHandleId = handle.handleId;
        try {
          await engine.setModel(
            LlamaModel(ModelSource.path('/proc/self/fd/${handle.fd}', format: llama.ModelFormat.liteRtLm)),
            params: params,
          );
        } catch (e) {
          await _closeRetainedSafFdHandle();
          rethrow;
        }
      } else {
        try {
          await engine.setModelFromFileDescriptor(handle.fd, size: handle.lengthBytes > 0 ? handle.lengthBytes : null, params: params);
        } finally {
          // llamadart duplicates the descriptor and mmaps it before returning.
          await fdAdapter.closeFileDescriptor(handle.handleId);
        }
      }
    } else {
      await engine.setModel(LlamaModel(ModelSource.path(asset.modelPath)), params: params);
    }
    _loadedConfig = config;
    _loadedAsset = asset;
    _gpuInferenceVerified = false;
  }

  Future<String?> _resolveRuntimeCacheDir(String? explicit, String subfolder) async {
    if (explicit != null && explicit.trim().isNotEmpty) {
      return explicit;
    }
    final rootProvider = _cacheRootProvider;
    if (rootProvider == null) return null;
    try {
      final root = await rootProvider();
      final dir = Directory(p.join(root.path, 'runtime_cache', subfolder));
      await dir.create(recursive: true);
      return dir.path;
    } catch (e) {
      Log.d('Could not prepare runtime cache dir ($subfolder): $e');
      return null;
    }
  }

  Future<void> _publishLoadedState({
    required ModelAsset asset,
    required LocalModelConfig config,
    required int estimatedMemoryBytes,
    required bool usedCpuFallback,
    required String? cpuFallbackReason,
    String? memoryWarning,
  }) async {
    final engine = _engine;
    var runtimeName = asset.format == ModelFormat.litertlm ? 'LiteRT-LM' : 'llama.cpp';
    String backendName = usedCpuFallback || config.computeDevice == LocalComputeDevice.cpu
        ? 'CPU'
        : (config.computeDevice == LocalComputeDevice.npu
              ? 'NPU'
              : (config.gpuOffloadLayers == 0 ? 'CPU' : config.preferredGpuBackend.displayName));
    int resolvedGpuLayers = config.gpuOffloadLayers;
    int resolvedContext = config.contextSize;
    ComputeDevice? reportedDevice;

    var supportsNativeTools = false;
    if (engine != null && engine.isReady) {
      try {
        final loadReport = await engine.getLoadReport();
        if (loadReport != null) {
          if (loadReport.runtime != null) {
            runtimeName = loadReport.runtime == LlamaRuntime.liteRtLm ? 'LiteRT-LM' : 'llama.cpp';
          }
          if (loadReport.backendName.trim().isNotEmpty) {
            backendName = loadReport.backendName.trim();
          }
          reportedDevice = loadReport.device;
          resolvedGpuLayers = loadReport.gpuLayers;
        }
      } catch (_) {}
      try {
        final reportedBackend = await engine.getBackendName();
        if (reportedBackend.trim().isNotEmpty) backendName = reportedBackend.trim();
      } catch (_) {}
      try {
        final layers = await engine.getResolvedGpuLayers();
        if (layers != null) resolvedGpuLayers = layers;
      } catch (_) {}
      try {
        final ctx = await engine.getContextSize();
        if (ctx > 0) resolvedContext = ctx;
      } catch (_) {}
      try {
        final caps = await engine.capabilities;
        supportsNativeTools = caps.isSupported && caps.supportsToolCalling;
      } catch (_) {}
    }

    final resolvedNpuType = _inferNpuBackendType(
      backendName: backendName,
      format: asset.format,
      reportedDevice: reportedDevice,
      requestedDevice: usedCpuFallback ? LocalComputeDevice.cpu : config.computeDevice,
    );
    final resolvedGpuType = resolvedNpuType != NpuBackendType.none
        ? GpuBackendType.none
        : _inferGpuBackendType(backendName, resolvedGpuLayers);

    _emitState(
      LocalRuntimeState(
        status: LocalRuntimeStatus.loaded,
        loadedModelId: asset.id,
        loadedModelName: asset.name,
        activeRuntimeName: runtimeName,
        activeBackendName: backendName,
        activeGpuBackend: resolvedGpuType,
        activeNpuBackend: resolvedNpuType,
        offloadedGpuLayers: resolvedGpuLayers,
        activeContextSize: resolvedContext,
        estimatedMemoryBytes: estimatedMemoryBytes,
        usedCpuFallback: usedCpuFallback,
        cpuFallbackReason: cpuFallbackReason,
        memoryWarning: memoryWarning,
        supportsNativeToolCalling: supportsNativeTools,
      ),
    );
  }

  @override
  Future<void> unloadModel() {
    return _serialized(() => _unloadInternal(emitUnloaded: true));
  }

  Future<void> _waitForActiveGeneration({bool cancelFirst = false}) async {
    final active = _activeGeneration;
    if (active == null || active.isCompleted) return;
    if (cancelFirst) {
      try {
        _engine?.cancelGeneration();
      } catch (_) {}
    }
    try {
      await active.future.timeout(const Duration(seconds: 10));
    } catch (_) {}
  }

  Future<void> _unloadInternal({required bool emitUnloaded}) async {
    await _waitForActiveGeneration(cancelFirst: true);
    final engine = _engine;
    if (engine == null && _state.status == LocalRuntimeStatus.unloaded) return;

    if (emitUnloaded) {
      _emitState(_state.copyWith(status: LocalRuntimeStatus.unloading));
    }

    try {
      engine?.cancelGeneration();
      if (engine != null && engine.isReady) {
        await engine.unloadModel();
      }
    } catch (e) {
      Log.w('Error unloading local GGUF model: $e');
      await _disposeEngine();
    } finally {
      await _closeRetainedSafFdHandle();
      _loadedConfig = null;
      _loadedAsset = null;
      if (emitUnloaded) {
        _emitState(const LocalRuntimeState(status: LocalRuntimeStatus.unloaded));
      }
    }
  }

  @override
  Stream<ChatStreamEvent> generateStream({
    required List<ChatMessagePayload> messages,
    required LocalModelConfig config,
    int? maxOutputTokens,
    double? temperature,
    double? topP,
    List<AgentToolDefinition> tools = const [],
    ChatCancellationToken? cancelToken,
  }) async* {
    // Serialize generation so concurrent calls (e.g. background tasks or rapid retries)
    // never touch the single native llama.cpp / LiteRT-LM worker simultaneously.
    await _lifecycleChain;
    await _waitForActiveGeneration();

    final engine = _engine;
    if (_disposed || engine == null || !engine.isReady || _state.loadedModelId == null) {
      throw const UserFacingException('No local GGUF model is currently loaded. Load a model in Models first.');
    }

    final generationGate = Completer<void>();
    _activeGeneration = generationGate;

    void onCancel() {
      try {
        engine.cancelGeneration();
      } catch (_) {}
    }

    cancelToken?.addListener(onCancel);
    _emitState(_state.copyWith(status: LocalRuntimeStatus.generating, clearError: true));

    final isUsingAccelerator =
        !_state.usedCpuFallback && (_state.activeGpuBackend != GpuBackendType.none || _state.activeNpuBackend != NpuBackendType.none);
    var armedGpuInferenceSentinel = false;
    var accumulatedText = StringBuffer();
    final collectedToolCalls = <AgentToolInvocation>[];
    LlamaGenerationUsage? lastUsage;
    String? lastFinishReason;

    try {
      if (cancelToken?.isCancelled ?? false) {
        yield const ChatStreamEvent(isDone: true, finishReason: 'cancelled');
        return;
      }

      final effectiveMaxTokens = (maxOutputTokens ?? config.maxOutputTokens).clamp(32, 16384);
      final effectiveTemp = (temperature ?? config.temperature).clamp(0.0, 2.0);
      final effectiveTopP = (topP ?? config.topP).clamp(0.05, 1.0);
      final contextWindow = _state.activeContextSize ?? config.contextSize;

      final reservedForFit = math.min(effectiveMaxTokens, math.max(128, contextWindow ~/ 4));
      final safetyMargin = math.max(48, (contextWindow * 0.03).round().clamp(48, 128));
      final targetMaxInputTokens = math.max(256, contextWindow - reservedForFit - safetyMargin);

      var activeTools = (tools.isNotEmpty && _state.supportsNativeToolCalling) ? _mapToolsToLlama(tools) : null;
      var promptBudget = targetMaxInputTokens;
      var trimmedMessages = trimMessagesToPromptTokenBudget(messages: messages, maxPromptBudget: promptBudget);

      // Only invoke exact native chatTemplate tokenization when the prompt + tools
      // could plausibly approach the model's context window (avoiding unnecessary
      // native tokenizer/grammar overhead on short prompts).
      final roughPromptTokens =
          trimmedMessages.fold<int>(0, (sum, m) => sum + _estimateConservativeTokens(m.content) + 12) +
          (activeTools != null ? activeTools.length * 65 : 0);
      int? measuredTokens;
      if (roughPromptTokens > (targetMaxInputTokens * 0.55).floor()) {
        measuredTokens = await _measureRenderedPromptTokens(engine, trimmedMessages, tools: activeTools);
        for (var pass = 0; pass < 2 && measuredTokens != null && measuredTokens > targetMaxInputTokens; pass++) {
          final scale = ((targetMaxInputTokens * 0.86) / measuredTokens).clamp(0.28, 0.85);
          final nextBudget = (promptBudget * scale).floor().clamp(160, targetMaxInputTokens);
          if (nextBudget >= promptBudget && promptBudget <= 160) break;
          promptBudget = nextBudget < promptBudget ? nextBudget : math.max(160, (promptBudget * 0.72).floor());
          trimmedMessages = trimMessagesToPromptTokenBudget(messages: messages, maxPromptBudget: promptBudget);
          measuredTokens = await _measureRenderedPromptTokens(engine, trimmedMessages, tools: activeTools);
        }

        // If native tool schemas alone saturate a tight context window (e.g. 2048/4096),
        // drop native tool schemas for this call and refit the prompt so generation succeeds cleanly.
        if (activeTools != null && activeTools.isNotEmpty && measuredTokens != null && measuredTokens > targetMaxInputTokens) {
          Log.d(
            'Native tool schemas ($measuredTokens tok) exceeded local input limit ($targetMaxInputTokens tok); '
            'fitting prompt without native tool schema.',
          );
          activeTools = null;
          promptBudget = targetMaxInputTokens;
          trimmedMessages = trimMessagesToPromptTokenBudget(messages: messages, maxPromptBudget: promptBudget);
          measuredTokens = await _measureRenderedPromptTokens(engine, trimmedMessages, tools: null);
          if (measuredTokens != null && measuredTokens > targetMaxInputTokens) {
            final scale = ((targetMaxInputTokens * 0.86) / measuredTokens).clamp(0.30, 0.85);
            promptBudget = (promptBudget * scale).floor().clamp(160, targetMaxInputTokens);
            trimmedMessages = trimMessagesToPromptTokenBudget(messages: messages, maxPromptBudget: promptBudget);
          }
        }
      }

      if (cancelToken?.isCancelled ?? false) {
        yield const ChatStreamEvent(isDone: true, finishReason: 'cancelled');
        return;
      }

      // Arm the crash sentinel on the first GPU/NPU generation so if a native Vulkan/CUDA
      // driver aborts during prompt prefill (`llama_decode`), the next launch automatically
      // recovers in CPU safe mode instead of crash-looping.
      if (isUsingAccelerator && !_gpuInferenceVerified) {
        await _gpuSafeModeStore.markGpuInitStarted();
        armedGpuInferenceSentinel = true;
      }

      var attemptMaxTokens = effectiveMaxTokens;
      var retriedWithoutTools = false;
      var overflowRetries = 0;

      while (true) {
        final llamaMessages = [for (final msg in trimmedMessages) _toLlamaChatMessage(msg)];
        final genParams = GenerationParams(maxTokens: attemptMaxTokens, temp: effectiveTemp, topP: effectiveTopP);
        final useToolsThisAttempt = !retriedWithoutTools && activeTools != null && activeTools.isNotEmpty;

        final stream = engine.create(
          llamaMessages,
          params: genParams,
          tools: useToolsThisAttempt ? activeTools : null,
          toolChoice: useToolsThisAttempt ? ToolChoice.auto : null,
          enableThinking: false,
        );

        try {
          await for (final chunk in stream) {
            if (cancelToken?.isCancelled ?? false) {
              onCancel();
              break;
            }
            final delta = chunk.text;
            if (delta.isNotEmpty) {
              accumulatedText.write(delta);
              yield ChatStreamEvent(textDelta: delta);
            }
            final chunkToolCalls = chunk.choices.firstOrNull?.delta.toolCalls;
            if (chunkToolCalls != null && chunkToolCalls.isNotEmpty) {
              for (final tc in chunkToolCalls) {
                final name = tc.function?.name?.trim() ?? '';
                if (name.isEmpty) continue;
                final parsedArgs = _decodeToolArgs(tc.function?.arguments);
                collectedToolCalls.add(
                  AgentToolInvocation(
                    callId: (tc.id != null && tc.id!.trim().isNotEmpty) ? tc.id!.trim() : 'llama_call_${tc.index}',
                    toolName: name,
                    arguments: parsedArgs,
                  ),
                );
              }
            }
            if (chunk.usage != null) {
              lastUsage = chunk.usage;
            }
            final choiceFinish = chunk.choices.firstOrNull?.finishReason;
            if (choiceFinish != null && choiceFinish.isNotEmpty) {
              lastFinishReason = choiceFinish;
            }
          }
          break;
        } on LlamaUnsupportedException {
          if (!retriedWithoutTools && activeTools != null && activeTools.isNotEmpty && accumulatedText.isEmpty) {
            retriedWithoutTools = true;
            Log.d('Model template rejected native tool schema; retrying generation without native tools.');
            continue;
          }
          rethrow;
        } on LlamaException catch (e) {
          if (accumulatedText.isEmpty && overflowRetries < 3 && isContextOverflowError(e)) {
            overflowRetries += 1;
            final counts = parseOverflowTokenCounts(e);
            final effectiveLimit = (counts.maxTokens != null && counts.maxTokens! > 256)
                ? math.min(contextWindow, counts.maxTokens!)
                : contextWindow;
            final safeTarget = math.max(192, effectiveLimit - math.max(192, effectiveLimit ~/ 5) - 64);

            // Drop native tools first if they were contributing to the overflow.
            if (useToolsThisAttempt) {
              retriedWithoutTools = true;
              activeTools = null;
            }

            if (counts.actualTokens != null && counts.actualTokens! > safeTarget) {
              final ratio = (safeTarget / counts.actualTokens!).clamp(0.30, 0.85);
              promptBudget = (promptBudget * ratio * 0.90).floor().clamp(160, safeTarget).toInt();
            } else {
              promptBudget = (promptBudget * 0.72).floor().clamp(160, safeTarget).toInt();
            }
            attemptMaxTokens = math.min(effectiveMaxTokens, math.max(128, effectiveLimit ~/ 4));
            trimmedMessages = trimMessagesToPromptTokenBudget(messages: messages, maxPromptBudget: promptBudget);
            Log.w(
              'Local model input exceeded context window (${_shortError(e)}); '
              'auto-shrinking prompt to ~$promptBudget tokens (retry $overflowRetries/3).',
            );
            continue;
          }
          rethrow;
        }
      }

      if (armedGpuInferenceSentinel) {
        await _gpuSafeModeStore.markGpuInitCompleted();
        armedGpuInferenceSentinel = false;
        _gpuInferenceVerified = true;
      }

      final wasCancelled = cancelToken?.isCancelled ?? false;
      final usage = lastUsage != null
          ? TokenUsage(
              promptTokens: lastUsage.promptTokens,
              completionTokens: lastUsage.completionTokens,
              totalTokens: lastUsage.totalTokens,
              contextWindowTokens: contextWindow,
              isEstimated: false,
            )
          : TokenUsage(
              promptTokens: measuredTokens ?? trimmedMessages.fold<int>(0, (sum, m) => sum + TokenUsage.estimateTokens(m.content)),
              completionTokens: TokenUsage.estimateTokens(accumulatedText.toString()),
              contextWindowTokens: contextWindow,
              isEstimated: measuredTokens == null,
            );

      yield ChatStreamEvent(
        isDone: true,
        finishReason: wasCancelled ? 'cancelled' : (lastFinishReason ?? (collectedToolCalls.isNotEmpty ? 'tool_calls' : 'stop')),
        usage: usage,
        toolCalls: collectedToolCalls.isEmpty ? const [] : List.unmodifiable(collectedToolCalls),
      );
    } on LlamaException catch (e) {
      if (armedGpuInferenceSentinel) {
        await _gpuSafeModeStore.markGpuInitCompleted();
        armedGpuInferenceSentinel = false;
      }
      if (cancelToken?.isCancelled ?? false) {
        yield const ChatStreamEvent(isDone: true, finishReason: 'cancelled');
        return;
      }
      if (accumulatedText.isEmpty &&
          !isContextOverflowError(e) &&
          (_loadedAsset?.format == ModelFormat.litertlm || e is LlamaUnsupportedException) &&
          !_state.usedCpuFallback &&
          (_state.activeGpuBackend != GpuBackendType.none || _state.activeNpuBackend != NpuBackendType.none)) {
        final reason = 'Hardware accelerator failed during inference (${_shortError(e)}). Next load will use CPU safe mode.';
        await _gpuSafeModeStore.enableSafeModeCpuOnly(reason);
      }
      throw UserFacingException('Local model generation failed: ${e.message}');
    } finally {
      if (armedGpuInferenceSentinel) {
        try {
          await _gpuSafeModeStore.markGpuInitCompleted();
        } catch (_) {}
      }
      cancelToken?.removeListener(onCancel);
      if (!generationGate.isCompleted) {
        generationGate.complete();
      }
      if (identical(_activeGeneration, generationGate)) {
        _activeGeneration = null;
      }
      if (!_disposed && _state.status == LocalRuntimeStatus.generating) {
        _emitState(_state.copyWith(status: isModelLoaded ? LocalRuntimeStatus.loaded : LocalRuntimeStatus.unloaded));
      }
    }
  }

  @override
  Future<void> cancelGeneration() async {
    try {
      _engine?.cancelGeneration();
    } catch (_) {}
  }

  @override
  Future<void> handleMemoryPressure() async {
    if (_disposed || !isModelLoaded) return;
    Log.w('OS memory pressure signal received — unloading local GGUF model "${_state.loadedModelName}" to reclaim RAM.');
    await unloadModel();
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _disposeEngine();
    if (!_stateController.isClosed) {
      await _stateController.close();
    }
  }

  LlamaEngine _ensureEngine() {
    final existing = _engine;
    if (existing != null && !existing.isDisposed) return existing;
    final created = LlamaEngine(_backendFactory());
    _engine = created;
    _engineBackendModuleDir = Platform.environment[WindowsCudaPackManager.envVarName];
    return created;
  }

  Future<void> _closeRetainedSafFdHandle() async {
    final handleId = _retainedSafFdHandleId;
    _retainedSafFdHandleId = null;
    if (handleId != null && _fdAdapter != null) {
      await _fdAdapter.closeFileDescriptor(handleId);
    }
  }

  Future<void> _disposeEngine() async {
    final engine = _engine;
    _engine = null;
    _engineBackendModuleDir = null;
    _loadedConfig = null;
    _loadedAsset = null;
    if (engine != null && !engine.isDisposed) {
      try {
        engine.cancelGeneration();
        await engine.dispose().timeout(const Duration(seconds: 5));
      } catch (e) {
        Log.d('Ignored error during LlamaEngine disposal: $e');
      }
    }
    await _closeRetainedSafFdHandle();
  }

  Future<T> _serialized<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _lifecycleChain = _lifecycleChain.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  void _emitState(LocalRuntimeState next) {
    _state = next;
    if (!_disposed && !_stateController.isClosed) {
      _stateController.add(next);
    }
  }

  /// Returns `true` when [error] indicates the rendered input exceeded the local
  /// model's context/token window (such as LiteRT-LM's `INVALID_ARGUMENT: Input
  /// token ids are too long: Exceeding the maximum number of tokens allowed: 4371 >= 4096`).
  ///
  /// These errors must trigger automatic prompt compaction/retry and NEVER trip
  /// GPU/NPU hardware safe mode.
  static bool isContextOverflowError(Object error) {
    final lower = error.toString().toLowerCase();
    return lower.contains('input token ids are too long') ||
        lower.contains('exceeding the maximum number of tokens') ||
        lower.contains('context_length_exceeded') ||
        lower.contains('context window') ||
        lower.contains('prompt is too long') ||
        lower.contains('too many tokens') ||
        lower.contains('maximum context length') ||
        lower.contains('n_ctx');
  }

  /// Extracts `(actualTokens, maxTokens)` from native overflow messages such as
  /// `Exceeding the maximum number of tokens allowed: 4371 >= 4096`.
  static ({int? actualTokens, int? maxTokens}) parseOverflowTokenCounts(Object error) {
    final match = RegExp(r'(\d+)\s*(?:>=|>|/|of)\s*(\d+)').firstMatch(error.toString());
    if (match == null) return (actualTokens: null, maxTokens: null);
    final a = int.tryParse(match.group(1) ?? '');
    final b = int.tryParse(match.group(2) ?? '');
    if (a == null || b == null || a <= 0 || b <= 0) return (actualTokens: null, maxTokens: null);
    return (actualTokens: a, maxTokens: b);
  }

  Future<int?> _measureRenderedPromptTokens(
    LlamaEngine engine,
    List<ChatMessagePayload> messages, {
    required List<ToolDefinition>? tools,
  }) async {
    try {
      final llamaMessages = [for (final msg in messages) _toLlamaChatMessage(msg)];
      final rendered = await engine.chatTemplate(
        llamaMessages,
        tools: (tools != null && tools.isNotEmpty) ? tools : null,
        toolChoice: (tools != null && tools.isNotEmpty) ? ToolChoice.auto : ToolChoice.none,
        enableThinking: false,
        includeTokenCount: true,
      );
      if (rendered.tokenCount != null && rendered.tokenCount! > 0) {
        return rendered.tokenCount!;
      }
      if (rendered.prompt.isNotEmpty) {
        final count = await engine.getTokenCount(rendered.prompt);
        if (count > 0) return count;
      }
    } catch (_) {
      // Backends without template tokenization support gracefully fall back to heuristic trimming.
    }
    return null;
  }

  /// Trims conversation messages so prompts stay safely within the loaded local
  /// GGUF/LiteRT-LM model's context window while keeping leading system
  /// instructions and the latest turns intact.
  static List<ChatMessagePayload> trimMessagesToContextWindow({
    required List<ChatMessagePayload> messages,
    required int contextWindowTokens,
    required int reservedOutputTokens,
  }) {
    if (messages.isEmpty) return const [];
    final maxPromptBudget = (contextWindowTokens - reservedOutputTokens.clamp(64, contextWindowTokens ~/ 2)).clamp(
      256,
      contextWindowTokens,
    );
    return trimMessagesToPromptTokenBudget(messages: messages, maxPromptBudget: maxPromptBudget);
  }

  /// Trims [messages] directly to a specific [maxPromptBudget] in tokens.
  static List<ChatMessagePayload> trimMessagesToPromptTokenBudget({
    required List<ChatMessagePayload> messages,
    required int maxPromptBudget,
  }) {
    if (messages.isEmpty) return const [];
    final budget = math.max(128, maxPromptBudget);

    final systemMessages = <ChatMessagePayload>[];
    final nonSystem = <ChatMessagePayload>[];
    for (final msg in messages) {
      if (msg.role == ChatMessageRole.system) {
        systemMessages.add(msg);
      } else {
        nonSystem.add(msg);
      }
    }

    // Reserve room for the newest non-system turn so it is never starved by large RAG system prompts.
    final latestNonSystem = nonSystem.isNotEmpty ? nonSystem.last : null;
    final latestCost = latestNonSystem == null
        ? 0
        : math.min(_estimateConservativeTokens(latestNonSystem.content) + 12, math.max(96, budget ~/ 2));
    final systemBudget = math.max(96, budget - latestCost);

    final fittedSystems = <ChatMessagePayload>[];
    var usedTokens = 0;
    for (final sys in systemMessages) {
      final remainingForSys = systemBudget - usedTokens;
      if (remainingForSys < 48) break;
      final sysCost = _estimateConservativeTokens(sys.content) + 12;
      if (sysCost <= remainingForSys) {
        fittedSystems.add(sys);
        usedTokens += sysCost;
      } else {
        final trimmedSys = _truncateTextToTokenBudget(sys.content, remainingForSys - 12);
        if (trimmedSys.isNotEmpty) {
          fittedSystems.add(ChatMessagePayload(role: ChatMessageRole.system, content: trimmedSys));
          usedTokens += _estimateConservativeTokens(trimmedSys) + 12;
        }
        break;
      }
    }

    final keptReversed = <ChatMessagePayload>[];
    for (var i = nonSystem.length - 1; i >= 0; i--) {
      final msg = nonSystem[i];
      final cost = _estimateConservativeTokens(msg.content) + 12;
      if (keptReversed.isEmpty) {
        final remainingForLatest = math.max(64, budget - usedTokens);
        if (cost <= remainingForLatest) {
          keptReversed.add(msg);
          usedTokens += cost;
        } else {
          final trimmedMsg = _truncateTextToTokenBudget(msg.content, remainingForLatest - 12);
          keptReversed.add(
            ChatMessagePayload(
              role: msg.role,
              content: trimmedMsg.isEmpty ? msg.content : trimmedMsg,
              toolCallId: msg.toolCallId,
              toolName: msg.toolName,
              toolCalls: msg.toolCalls,
            ),
          );
          usedTokens += _estimateConservativeTokens(keptReversed.last.content) + 12;
        }
      } else if (usedTokens + cost <= budget) {
        keptReversed.add(msg);
        usedTokens += cost;
      } else {
        break;
      }
    }

    return [...fittedSystems, ...keptReversed.reversed];
  }

  /// Conservative token estimator accounting for dense JSON/code and non-ASCII
  /// scripts (which often tokenize at 1.5–2.5 chars/token rather than 4).
  static int _estimateConservativeTokens(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return 0;
    var ascii = 0;
    var nonAscii = 0;
    for (final rune in trimmed.runes) {
      if (rune <= 0x7F) {
        ascii += 1;
      } else {
        nonAscii += 1;
      }
    }
    final est = (ascii / 3.4).ceil() + (nonAscii / 1.5).ceil();
    return math.max(TokenUsage.estimateTokens(trimmed), est);
  }

  static String _truncateTextToTokenBudget(String text, int maxTokens) {
    if (maxTokens <= 16) return '';
    final maxChars = _maxCharsForTokenBudget(text, maxTokens);
    if (text.length <= maxChars) return text;
    const marker = '\n[... context trimmed to fit model window ...]';

    // If this user message combines dynamic turn context with a trailing
    // `## USER REQUEST`, trim the dynamic prefix first so the user's question
    // itself is preserved intact.
    const requestMarker = '\n\n## USER REQUEST\n';
    final requestIdx = text.lastIndexOf(requestMarker);
    if (requestIdx > 0) {
      final tail = text.substring(requestIdx);
      final prefixBudget = maxChars - tail.length - marker.length;
      if (prefixBudget >= 64) {
        final slice = text.substring(0, prefixBudget);
        final lastNewline = slice.lastIndexOf('\n');
        final cut = lastNewline > (prefixBudget * 0.5).floor() ? slice.substring(0, lastNewline) : slice;
        return '${cut.trimRight()}$marker$tail';
      }
      if (tail.length <= maxChars) {
        return tail.trimLeft();
      }
    }

    final cutTarget = math.max(0, maxChars - marker.length);
    if (cutTarget <= 0) return '';
    final slice = text.substring(0, cutTarget);
    final lastNewline = slice.lastIndexOf('\n');
    final cut = lastNewline > (cutTarget * 0.5).floor() ? slice.substring(0, lastNewline) : slice;
    return '${cut.trimRight()}$marker';
  }

  static int _maxCharsForTokenBudget(String text, int maxTokens) {
    if (text.isEmpty) return 0;
    final estimated = _estimateConservativeTokens(text);
    if (estimated <= maxTokens) return text.length;
    final charsPerToken = (text.length / estimated).clamp(1.2, 4.0);
    return (maxTokens * charsPerToken).floor();
  }

  static LlamaChatRole _toLlamaRole(ChatMessageRole role) => switch (role) {
    ChatMessageRole.system => LlamaChatRole.system,
    ChatMessageRole.user => LlamaChatRole.user,
    ChatMessageRole.assistant => LlamaChatRole.assistant,
    ChatMessageRole.tool => LlamaChatRole.tool,
  };

  static GpuBackend _toLlamaGpuBackend(GpuBackendType type) => switch (type) {
    GpuBackendType.none => GpuBackend.cpu,
    GpuBackendType.vulkan => GpuBackend.vulkan,
    GpuBackendType.cuda => GpuBackend.cuda,
    GpuBackendType.metal => GpuBackend.metal,
    GpuBackendType.opencl => GpuBackend.opencl,
    GpuBackendType.hip => GpuBackend.hip,
  };

  static NpuBackendType _inferNpuBackendType({
    required String backendName,
    required ModelFormat format,
    ComputeDevice? reportedDevice,
    LocalComputeDevice? requestedDevice,
  }) {
    final lower = backendName.toLowerCase();
    if (lower.contains('openvino')) return NpuBackendType.openvino;
    if (lower.contains('hexagon') || lower.contains('htp')) return NpuBackendType.hexagon;
    if (reportedDevice == ComputeDevice.npu || lower.contains('npu')) {
      return format == ModelFormat.litertlm ? NpuBackendType.liteRtLmDispatch : NpuBackendType.openvino;
    }
    if (requestedDevice == LocalComputeDevice.npu && !lower.contains('cpu')) {
      return format == ModelFormat.litertlm ? NpuBackendType.liteRtLmDispatch : NpuBackendType.openvino;
    }
    return NpuBackendType.none;
  }

  static GpuBackendType _inferGpuBackendType(String backendName, int gpuLayers) {
    if (gpuLayers <= 0) return GpuBackendType.none;
    final lower = backendName.toLowerCase();
    if (lower.contains('cuda')) return GpuBackendType.cuda;
    if (lower.contains('vulkan')) return GpuBackendType.vulkan;
    if (lower.contains('metal')) return GpuBackendType.metal;
    if (lower.contains('hip') || lower.contains('rocm')) return GpuBackendType.hip;
    if (lower.contains('opencl') || lower.contains('gpu')) return GpuBackendType.opencl;
    return GpuBackendType.none;
  }

  static List<LocalModelConfig> _buildAcceleratorCandidates({
    required ModelAsset asset,
    required LocalModelConfig config,
    required HardwareCapabilities hardware,
    required bool wantsNpu,
  }) {
    if (wantsNpu || asset.format != ModelFormat.gguf || config.preferredGpuBackend == GpuBackendType.none) {
      return [config];
    }

    final candidates = <LocalModelConfig>[config];
    final seen = <GpuBackendType>{config.preferredGpuBackend};
    final fallbackOrder = [
      ...hardware.availableGpuBackends.where((g) => g.type == GpuBackendType.vulkan),
      ...hardware.availableGpuBackends.where((g) => g.type != GpuBackendType.vulkan),
    ];
    for (final gpu in fallbackOrder) {
      if (gpu.type == GpuBackendType.none || !seen.add(gpu.type)) continue;
      candidates.add(config.copyWith(preferredGpuBackend: gpu.type));
    }
    return candidates;
  }

  static bool _isUnbundledBackendMessage(String? message) {
    if (message == null || message.isEmpty) return false;
    final lower = message.toLowerCase();
    return lower.contains('not bundled') || lower.contains('llamadart_native_backends');
  }

  static String _shortError(Object error) {
    final raw = error.toString().trim();
    return raw.length <= 180 ? raw : '${raw.substring(0, 177)}...';
  }

  static LlamaChatMessage _toLlamaChatMessage(ChatMessagePayload msg) {
    if (msg.role == ChatMessageRole.tool) {
      return LlamaChatMessage.withContent(
        role: LlamaChatRole.tool,
        content: [LlamaToolResultContent(id: msg.toolCallId, name: msg.toolName ?? 'tool', result: msg.content)],
      );
    }
    if (msg.role == ChatMessageRole.assistant && msg.toolCalls.isNotEmpty) {
      final parts = <LlamaContentPart>[
        if (msg.content.trim().isNotEmpty) LlamaTextContent(msg.content),
        for (final tc in msg.toolCalls)
          LlamaToolCallContent(id: tc.callId, name: tc.toolName, arguments: tc.arguments, rawJson: jsonEncode(tc.arguments)),
      ];
      return LlamaChatMessage.withContent(role: LlamaChatRole.assistant, content: parts);
    }
    return LlamaChatMessage.fromText(role: _toLlamaRole(msg.role), text: msg.content);
  }

  static List<ToolDefinition> _mapToolsToLlama(List<AgentToolDefinition> tools) {
    final mapped = <ToolDefinition>[];
    for (final tool in tools) {
      final params = _mapSchemaToToolParams(tool.inputSchema);
      mapped.add(ToolDefinition(name: tool.name, description: tool.description, parameters: params));
    }
    return mapped;
  }

  static List<ToolParam> _mapSchemaToToolParams(Map<String, Object?> schema) {
    final props = schema['properties'];
    if (props is! Map) return const [];
    final requiredSet = <String>{
      if (schema['required'] is List)
        for (final r in schema['required']! as List) r.toString(),
    };

    final params = <ToolParam>[];
    for (final entry in props.entries) {
      final name = entry.key.toString();
      final def = entry.value;
      if (def is! Map) continue;
      final isReq = requiredSet.contains(name);
      final desc = def['description']?.toString();
      final rawEnum = def['enum'];
      if (rawEnum is List && rawEnum.isNotEmpty) {
        params.add(ToolParam.enumType(name, values: [for (final v in rawEnum) v.toString()], description: desc, required: isReq));
        continue;
      }
      final type = def['type']?.toString() ?? 'string';
      switch (type) {
        case 'integer':
          params.add(ToolParam.integer(name, description: desc, required: isReq));
        case 'number':
          params.add(ToolParam.number(name, description: desc, required: isReq));
        case 'boolean':
          params.add(ToolParam.boolean(name, description: desc, required: isReq));
        case 'array':
          final items = def['items'];
          final itemTypeStr = items is Map ? (items['type']?.toString() ?? 'string') : 'string';
          final itemParam = switch (itemTypeStr) {
            'integer' => ToolParam.integer('item'),
            'number' => ToolParam.number('item'),
            'boolean' => ToolParam.boolean('item'),
            _ => ToolParam.string('item'),
          };
          params.add(ToolParam.array(name, itemType: itemParam, description: desc, required: isReq));
        default:
          params.add(ToolParam.string(name, description: desc, required: isReq));
      }
    }
    return params;
  }

  static Map<String, Object?> _decodeToolArgs(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return const {};
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is Map) {
        return decoded.map((k, v) => MapEntry(k.toString(), v));
      }
    } catch (_) {}
    return const {};
  }
}
