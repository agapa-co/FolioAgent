import 'dart:convert';

import 'package:folio_agent/domain/models/gguf_metadata.dart';
import 'package:folio_agent/domain/models/model_reasoning_profile.dart';
import 'package:folio_agent/domain/models/model_role.dart';
import 'package:folio_agent/domain/platform/i_hardware_detector.dart';

/// Target compute accelerator for an in-app local Chat LLM (`GGUF` or `.litertlm`).
enum LocalComputeDevice {
  auto,
  cpu,
  gpu,
  npu;

  String get storageKey => name;

  String get displayName => switch (this) {
    LocalComputeDevice.auto => 'Auto',
    LocalComputeDevice.cpu => 'CPU only',
    LocalComputeDevice.gpu => 'GPU',
    LocalComputeDevice.npu => 'NPU',
  };

  static LocalComputeDevice fromStorageKey(String? raw) {
    for (final value in values) {
      if (value.name == raw) return value;
    }
    return LocalComputeDevice.auto;
  }
}

/// One-tap configuration presets for in-app local Chat LLMs.
enum LocalModelPreset {
  lowMemory,
  balanced,
  highPerformance,
  custom;

  String get storageKey => name;

  String get displayName => switch (this) {
    LocalModelPreset.lowMemory => 'Low memory',
    LocalModelPreset.balanced => 'Balanced',
    LocalModelPreset.highPerformance => 'High performance',
    LocalModelPreset.custom => 'Custom',
  };

  String get summary => switch (this) {
    LocalModelPreset.lowMemory => 'CPU-only, smaller 2K context & conservative batching to minimize RAM usage.',
    LocalModelPreset.balanced => '4K context, safe multi-core CPU threads, and moderate GPU/accelerator offload when available.',
    LocalModelPreset.highPerformance => 'Larger 8K context, higher batch size, and full GPU or NPU acceleration when supported.',
    LocalModelPreset.custom => 'Custom manually tuned compute device, context, threading, sampling, and offload settings.',
  };

  static LocalModelPreset fromStorageKey(String? raw) {
    for (final value in values) {
      if (value.name == raw) return value;
    }
    return LocalModelPreset.balanced;
  }
}

/// Per-model runtime configuration persisted inside `ModelConfiguration.configurationJson`
///.
class LocalModelConfig {
  static const int allGpuLayersSentinel = 999;

  final LocalModelPreset preset;
  final LocalComputeDevice computeDevice;
  final int contextSize;
  final int cpuThreads;
  final int batchSize;
  final double temperature;
  final double topP;
  final int maxOutputTokens;

  /// Number of transformer layers offloaded to GPU (`0` = pure CPU; `999` = all layers).
  final int gpuOffloadLayers;

  /// Preferred GPU acceleration backend (`GpuBackendType.none` forces CPU-only).
  final GpuBackendType preferredGpuBackend;

  /// Whether this model is a reasoning or non-reasoning model (`auto` infers
  /// from GGUF metadata / model name when possible).
  final ModelReasoningProfile reasoningProfile;

  const LocalModelConfig({
    this.preset = LocalModelPreset.balanced,
    this.computeDevice = LocalComputeDevice.auto,
    this.contextSize = 4096,
    this.cpuThreads = 4,
    this.batchSize = 256,
    this.temperature = 0.7,
    this.topP = 0.9,
    this.maxOutputTokens = 1024,
    this.gpuOffloadLayers = 0,
    this.preferredGpuBackend = GpuBackendType.none,
    this.reasoningProfile = ModelReasoningProfile.auto,
  });

  /// Builds safe platform-tuned defaults for [preset] given current [hardware],
  /// optional GGUF [metadata], and target [format].
  factory LocalModelConfig.forPreset(
    LocalModelPreset preset, {
    required HardwareCapabilities hardware,
    GgufModelMetadata? metadata,
    ModelFormat format = ModelFormat.gguf,
    bool isMobile = false,
    bool gpuSafeModeCpuOnly = false,
  }) {
    final effectivePreset = preset == LocalModelPreset.custom ? LocalModelPreset.balanced : preset;
    final cores = hardware.cpuCores.clamp(1, 64);
    final preferredGpu = (!gpuSafeModeCpuOnly && hardware.hasGpuAcceleration) ? hardware.preferredGpuBackend : null;
    final hasFormatNpu = !gpuSafeModeCpuOnly && hardware.hasNpuForFormat(format);
    final modelLayers = metadata?.blockCount;

    int clampCtx(int target) {
      if (metadata != null && metadata.maxContextLength > 0) {
        return target.clamp(512, metadata.maxContextLength);
      }
      return target.clamp(512, 32768);
    }

    switch (effectivePreset) {
      case LocalModelPreset.lowMemory:
        final threads = isMobile ? (cores >= 4 ? 2 : 1) : (cores ~/ 2).clamp(2, 4);
        return LocalModelConfig(
          preset: LocalModelPreset.lowMemory,
          computeDevice: LocalComputeDevice.cpu,
          contextSize: clampCtx(2048),
          cpuThreads: threads,
          batchSize: 128,
          temperature: 0.7,
          topP: 0.9,
          maxOutputTokens: 512,
          gpuOffloadLayers: 0,
          preferredGpuBackend: GpuBackendType.none,
        );
      case LocalModelPreset.balanced:
        final threads = isMobile ? (cores >= 6 ? 4 : (cores ~/ 2).clamp(2, 4)) : (cores - 2).clamp(2, 8);
        if (format == ModelFormat.litertlm) {
          final useGpu = preferredGpu != null;
          final useNpu = !useGpu && hasFormatNpu;
          return LocalModelConfig(
            preset: LocalModelPreset.balanced,
            computeDevice: useGpu ? LocalComputeDevice.gpu : (useNpu ? LocalComputeDevice.npu : LocalComputeDevice.cpu),
            contextSize: clampCtx(isMobile ? 2048 : 4096),
            cpuThreads: threads,
            batchSize: isMobile ? 128 : 256,
            temperature: 0.7,
            topP: 0.9,
            maxOutputTokens: isMobile ? 768 : 1024,
            gpuOffloadLayers: (useGpu || useNpu) ? allGpuLayersSentinel : 0,
            preferredGpuBackend: useGpu ? preferredGpu.type : GpuBackendType.none,
          );
        }
        // On Android keep GGUF GPU offload opt-in (0 by default) unless user raises it explicitly.
        final allowGpu = preferredGpu != null && !isMobile;
        final offloadLayers = allowGpu ? (modelLayers != null ? (modelLayers * 0.6).round().clamp(1, modelLayers) : 20) : 0;
        return LocalModelConfig(
          preset: LocalModelPreset.balanced,
          computeDevice: allowGpu ? LocalComputeDevice.gpu : LocalComputeDevice.cpu,
          contextSize: clampCtx(isMobile ? 2048 : 4096),
          cpuThreads: threads,
          batchSize: isMobile ? 128 : 256,
          temperature: 0.7,
          topP: 0.9,
          maxOutputTokens: isMobile ? 768 : 1024,
          gpuOffloadLayers: offloadLayers,
          preferredGpuBackend: allowGpu ? preferredGpu.type : GpuBackendType.none,
        );
      case LocalModelPreset.highPerformance:
        final threads = isMobile ? (cores >= 8 ? 6 : (cores - 1).clamp(2, 6)) : (cores - 1).clamp(4, 16);
        if (format == ModelFormat.litertlm) {
          final useNpu = hasFormatNpu && isMobile;
          final useGpu = !useNpu && preferredGpu != null;
          final useAnyNpu = useNpu || (!useGpu && hasFormatNpu);
          return LocalModelConfig(
            preset: LocalModelPreset.highPerformance,
            computeDevice: useAnyNpu ? LocalComputeDevice.npu : (useGpu ? LocalComputeDevice.gpu : LocalComputeDevice.cpu),
            contextSize: clampCtx(isMobile ? 4096 : 8192),
            cpuThreads: threads,
            batchSize: isMobile ? 256 : 512,
            temperature: 0.7,
            topP: 0.9,
            maxOutputTokens: 2048,
            gpuOffloadLayers: (useAnyNpu || useGpu) ? allGpuLayersSentinel : 0,
            preferredGpuBackend: useGpu ? preferredGpu.type : GpuBackendType.none,
          );
        }
        final allowGpu = preferredGpu != null;
        final useNpu = !allowGpu && hasFormatNpu;
        final offloadLayers = allowGpu ? (modelLayers ?? allGpuLayersSentinel) : (useNpu ? allGpuLayersSentinel : 0);
        return LocalModelConfig(
          preset: LocalModelPreset.highPerformance,
          computeDevice: allowGpu ? LocalComputeDevice.gpu : (useNpu ? LocalComputeDevice.npu : LocalComputeDevice.cpu),
          contextSize: clampCtx(isMobile ? 4096 : 8192),
          cpuThreads: threads,
          batchSize: isMobile ? 256 : 512,
          temperature: 0.7,
          topP: 0.9,
          maxOutputTokens: 2048,
          gpuOffloadLayers: offloadLayers,
          preferredGpuBackend: allowGpu ? preferredGpu.type : GpuBackendType.none,
        );
      case LocalModelPreset.custom:
        return LocalModelConfig.forPreset(
          LocalModelPreset.balanced,
          hardware: hardware,
          metadata: metadata,
          format: format,
          isMobile: isMobile,
          gpuSafeModeCpuOnly: gpuSafeModeCpuOnly,
        );
    }
  }

  /// Returns a sanitized CPU-only copy used during graceful CPU fallback or safe mode.
  LocalModelConfig forceCpuOnly() =>
      copyWith(computeDevice: LocalComputeDevice.cpu, gpuOffloadLayers: 0, preferredGpuBackend: GpuBackendType.none);

  LocalModelConfig copyWith({
    LocalModelPreset? preset,
    LocalComputeDevice? computeDevice,
    int? contextSize,
    int? cpuThreads,
    int? batchSize,
    double? temperature,
    double? topP,
    int? maxOutputTokens,
    int? gpuOffloadLayers,
    GpuBackendType? preferredGpuBackend,
    ModelReasoningProfile? reasoningProfile,
  }) {
    return LocalModelConfig(
      preset: preset ?? this.preset,
      computeDevice: computeDevice ?? this.computeDevice,
      contextSize: (contextSize ?? this.contextSize).clamp(512, 65536),
      cpuThreads: (cpuThreads ?? this.cpuThreads).clamp(1, 64),
      batchSize: (batchSize ?? this.batchSize).clamp(32, 2048),
      temperature: (temperature ?? this.temperature).clamp(0.0, 2.0),
      topP: (topP ?? this.topP).clamp(0.05, 1.0),
      maxOutputTokens: (maxOutputTokens ?? this.maxOutputTokens).clamp(64, 16384),
      gpuOffloadLayers: (gpuOffloadLayers ?? this.gpuOffloadLayers).clamp(0, allGpuLayersSentinel),
      preferredGpuBackend: preferredGpuBackend ?? this.preferredGpuBackend,
      reasoningProfile: reasoningProfile ?? this.reasoningProfile,
    );
  }

  Map<String, Object?> toJson() => {
    'preset': preset.storageKey,
    'computeDevice': computeDevice.storageKey,
    'contextSize': contextSize,
    'cpuThreads': cpuThreads,
    'batchSize': batchSize,
    'temperature': temperature,
    'topP': topP,
    'maxOutputTokens': maxOutputTokens,
    'gpuOffloadLayers': gpuOffloadLayers,
    'preferredGpuBackend': preferredGpuBackend.storageKey,
    if (reasoningProfile != ModelReasoningProfile.auto) 'reasoningProfile': reasoningProfile.storageKey,
  };

  String toJsonString() => jsonEncode(toJson());

  static LocalModelConfig? tryParseJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty || raw.trim() == '{}') return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map || !decoded.containsKey('contextSize')) return null;
      return LocalModelConfig(
        preset: LocalModelPreset.fromStorageKey(decoded['preset']?.toString()),
        computeDevice: LocalComputeDevice.fromStorageKey(decoded['computeDevice']?.toString()),
        contextSize: ((decoded['contextSize'] as num?)?.toInt() ?? 4096).clamp(512, 65536),
        cpuThreads: ((decoded['cpuThreads'] as num?)?.toInt() ?? 4).clamp(1, 64),
        batchSize: ((decoded['batchSize'] as num?)?.toInt() ?? 256).clamp(32, 2048),
        temperature: ((decoded['temperature'] as num?)?.toDouble() ?? 0.7).clamp(0.0, 2.0),
        topP: ((decoded['topP'] as num?)?.toDouble() ?? 0.9).clamp(0.05, 1.0),
        maxOutputTokens: ((decoded['maxOutputTokens'] as num?)?.toInt() ?? 1024).clamp(64, 16384),
        gpuOffloadLayers: ((decoded['gpuOffloadLayers'] as num?)?.toInt() ?? 0).clamp(0, allGpuLayersSentinel),
        preferredGpuBackend: GpuBackendType.fromStorageKey(decoded['preferredGpuBackend']?.toString()),
        reasoningProfile: ModelReasoningProfile.fromStorageKey(decoded['reasoningProfile']?.toString()),
      );
    } catch (_) {
      return null;
    }
  }

  factory LocalModelConfig.fromJsonString(String? raw, {LocalModelConfig fallback = const LocalModelConfig()}) {
    return tryParseJsonString(raw) ?? fallback;
  }

  @override
  bool operator ==(Object other) {
    return other is LocalModelConfig &&
        other.preset == preset &&
        other.computeDevice == computeDevice &&
        other.contextSize == contextSize &&
        other.cpuThreads == cpuThreads &&
        other.batchSize == batchSize &&
        other.temperature == temperature &&
        other.topP == topP &&
        other.maxOutputTokens == maxOutputTokens &&
        other.gpuOffloadLayers == gpuOffloadLayers &&
        other.preferredGpuBackend == preferredGpuBackend &&
        other.reasoningProfile == reasoningProfile;
  }

  @override
  int get hashCode => Object.hash(
    preset,
    computeDevice,
    contextSize,
    cpuThreads,
    batchSize,
    temperature,
    topP,
    maxOutputTokens,
    gpuOffloadLayers,
    preferredGpuBackend,
    reasoningProfile,
  );
}
