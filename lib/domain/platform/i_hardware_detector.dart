import 'package:folio_agent/domain/models/model_role.dart';

/// GPU compute acceleration backend detected on the current host.
enum GpuBackendType {
  none,
  vulkan,
  cuda,
  metal,
  opencl,
  hip;

  String get storageKey => name;

  String get displayName => switch (this) {
    GpuBackendType.none => 'CPU only',
    GpuBackendType.vulkan => 'Vulkan',
    GpuBackendType.cuda => 'CUDA',
    GpuBackendType.metal => 'Metal',
    GpuBackendType.opencl => 'OpenCL',
    GpuBackendType.hip => 'ROCm / HIP',
  };

  static GpuBackendType fromStorageKey(String? raw) {
    for (final value in values) {
      if (value.name == raw) return value;
    }
    return GpuBackendType.none;
  }
}

/// Neural Processing Unit (NPU) acceleration backend detected on the host.
enum NpuBackendType {
  none,
  liteRtLmDispatch,
  hexagon,
  openvino,
  nnapi,
  qnn,
  coreMl;

  String get storageKey => name;

  String get displayName => switch (this) {
    NpuBackendType.none => 'No NPU',
    NpuBackendType.liteRtLmDispatch => 'LiteRT-LM NPU',
    NpuBackendType.hexagon => 'Hexagon HTP',
    NpuBackendType.openvino => 'OpenVINO NPU',
    NpuBackendType.nnapi => 'Android NNAPI',
    NpuBackendType.qnn => 'Qualcomm QNN',
    NpuBackendType.coreMl => 'Apple Neural Engine (CoreML)',
  };

  static NpuBackendType fromStorageKey(String? raw) {
    for (final value in values) {
      if (value.name == raw) return value;
    }
    return NpuBackendType.none;
  }
}

/// Information about a detected GPU acceleration backend on the host device.
class GpuBackendInfo {
  final GpuBackendType type;
  final String deviceName;
  final int? vramTotalBytes;
  final int? vramFreeBytes;
  final bool isDiscrete;
  final bool isAvailable;
  final String? unavailableReason;

  const GpuBackendInfo({
    required this.type,
    required this.deviceName,
    this.vramTotalBytes,
    this.vramFreeBytes,
    this.isDiscrete = false,
    this.isAvailable = true,
    this.unavailableReason,
  });
}

/// Information about a detected NPU acceleration backend on the host device.
class NpuBackendInfo {
  final NpuBackendType type;
  final String deviceName;
  final String? vendor;
  final bool isAvailable;
  final String? unavailableReason;
  final Set<ModelFormat> supportedFormats;

  const NpuBackendInfo({
    required this.type,
    required this.deviceName,
    this.vendor,
    this.isAvailable = true,
    this.unavailableReason,
    this.supportedFormats = const {},
  });

  bool supportsFormat(ModelFormat format) => supportedFormats.isEmpty || supportedFormats.contains(format);
}

/// Snapshot of local device hardware capabilities used for model compatibility
/// checks, memory guardrails, and safe default configuration.
class HardwareCapabilities {
  final int totalRamBytes;
  final int availableRamBytes;
  final int? freeDiskBytes;
  final int cpuCores;
  final String cpuArchitecture;
  final List<String> simdFeatures;
  final List<GpuBackendInfo> gpuBackends;
  final List<NpuBackendInfo> npuBackends;
  final List<String> onnxExecutionProviders;
  final bool isLowMemoryDevice;
  final String platformSummary;
  final DateTime detectedAt;

  const HardwareCapabilities({
    required this.totalRamBytes,
    required this.availableRamBytes,
    this.freeDiskBytes,
    required this.cpuCores,
    required this.cpuArchitecture,
    this.simdFeatures = const [],
    this.gpuBackends = const [],
    this.npuBackends = const [],
    this.onnxExecutionProviders = const [],
    this.isLowMemoryDevice = false,
    required this.platformSummary,
    required this.detectedAt,
  });

  /// Returns all detected GPU backends that can actually accelerate inference.
  List<GpuBackendInfo> get availableGpuBackends => [
    for (final gpu in gpuBackends)
      if (gpu.isAvailable && gpu.type != GpuBackendType.none) gpu,
  ];

  bool get hasGpuAcceleration => availableGpuBackends.isNotEmpty;

  /// Returns all detected NPU backends that can accelerate inference.
  List<NpuBackendInfo> get availableNpuBackends => [
    for (final npu in npuBackends)
      if (npu.isAvailable && npu.type != NpuBackendType.none) npu,
  ];

  bool get hasNpuAcceleration => availableNpuBackends.isNotEmpty;

  /// Returns whether any detected NPU supports local LLM inference for [format].
  bool hasNpuForFormat(ModelFormat format) => preferredNpuForFormat(format) != null;

  /// Picks the highest-priority available NPU backend for [format], or `null`.
  NpuBackendInfo? preferredNpuForFormat(ModelFormat format) {
    for (final npu in availableNpuBackends) {
      if (npu.supportedFormats.contains(format)) return npu;
    }
    return null;
  }

  /// Picks the highest-priority available NPU backend for local LLM / general inference.
  NpuBackendInfo? get preferredNpuBackend {
    final available = availableNpuBackends;
    if (available.isEmpty) return null;
    for (final type in const [
      NpuBackendType.liteRtLmDispatch,
      NpuBackendType.coreMl,
      NpuBackendType.openvino,
      NpuBackendType.hexagon,
      NpuBackendType.qnn,
      NpuBackendType.nnapi,
    ]) {
      for (final npu in available) {
        if (npu.type == type) return npu;
      }
    }
    return available.first;
  }

  /// Picks the highest-priority available GPU backend (preferring Metal on Apple
  /// Silicon, discrete CUDA/ROCm/Vulkan over integrated GPUs, or `null` when CPU-only).
  GpuBackendInfo? get preferredGpuBackend {
    final available = availableGpuBackends;
    if (available.isEmpty) return null;
    for (final gpu in available) {
      if (gpu.type == GpuBackendType.metal) return gpu;
    }
    for (final gpu in available) {
      if (gpu.type == GpuBackendType.cuda) return gpu;
    }
    for (final gpu in available) {
      if (gpu.type == GpuBackendType.hip) return gpu;
    }
    for (final gpu in available) {
      if (gpu.type == GpuBackendType.vulkan && gpu.isDiscrete) return gpu;
    }
    for (final gpu in available) {
      if (gpu.type == GpuBackendType.vulkan) return gpu;
    }
    return available.first;
  }

  /// Conservative safe RAM budget for loading a local model without triggering
  /// OS OOM kills.
  int safeModelRamBudgetBytes({required bool isMobile}) {
    final avail = availableRamBytes > 0 ? availableRamBytes : (totalRamBytes * 0.5).round();
    final total = totalRamBytes > 0 ? totalRamBytes : avail;
    // Leave ample headroom for the OS, Flutter UI, and SQLite/search engine.
    final availFraction = isMobile || isLowMemoryDevice ? 0.58 : 0.72;
    final totalCap = isMobile || isLowMemoryDevice ? (total * 0.50).round() : (total * 0.70).round();
    final budget = (avail * availFraction).round();
    return budget < totalCap ? budget : totalCap;
  }

  /// Tight-RAM warning threshold (above this fraction of safe budget, model
  /// can still run but may feel sluggish or cause memory pressure).
  int tightRamThresholdBytes({required bool isMobile}) {
    return (safeModelRamBudgetBytes(isMobile: isMobile) * 0.72).round();
  }

  String get simdSummary => simdFeatures.isEmpty ? 'Scalar' : simdFeatures.join(', ');

  HardwareCapabilities copyWith({
    int? totalRamBytes,
    int? availableRamBytes,
    int? freeDiskBytes,
    int? cpuCores,
    String? cpuArchitecture,
    List<String>? simdFeatures,
    List<GpuBackendInfo>? gpuBackends,
    List<NpuBackendInfo>? npuBackends,
    List<String>? onnxExecutionProviders,
    bool? isLowMemoryDevice,
    String? platformSummary,
    DateTime? detectedAt,
  }) {
    return HardwareCapabilities(
      totalRamBytes: totalRamBytes ?? this.totalRamBytes,
      availableRamBytes: availableRamBytes ?? this.availableRamBytes,
      freeDiskBytes: freeDiskBytes ?? this.freeDiskBytes,
      cpuCores: cpuCores ?? this.cpuCores,
      cpuArchitecture: cpuArchitecture ?? this.cpuArchitecture,
      simdFeatures: simdFeatures ?? this.simdFeatures,
      gpuBackends: gpuBackends ?? this.gpuBackends,
      npuBackends: npuBackends ?? this.npuBackends,
      onnxExecutionProviders: onnxExecutionProviders ?? this.onnxExecutionProviders,
      isLowMemoryDevice: isLowMemoryDevice ?? this.isLowMemoryDevice,
      platformSummary: platformSummary ?? this.platformSummary,
      detectedAt: detectedAt ?? this.detectedAt,
    );
  }
}

/// Pure-Dart platform contract for probing host CPU, RAM, storage, and GPU capabilities.
///
/// Implemented natively for Android (`ActivityManager`/`StatFs`/`PackageManager`),
/// Windows (Win32 FFI `GlobalMemoryStatusEx`/`GetDiskFreeSpaceExW`/CPUID/GPU probe),
/// and Linux (`/proc/meminfo`, `/proc/cpuinfo`, `df`/filesystem stats, Vulkan/CUDA probe).
abstract interface class IHardwareDetector {
  /// Inspects current RAM, disk space (at optional [storagePath]), CPU cores/SIMD,
  /// and optional GPU acceleration backends without making any network calls.
  Future<HardwareCapabilities> detect({String? storagePath});

  /// Fast refresh of currently available system RAM in bytes.
  Future<int> getAvailableRamBytes();

  /// Returns free storage space in bytes at [directoryPath], or `null` if unavailable.
  Future<int?> getFreeDiskSpaceBytes(String directoryPath);
}
