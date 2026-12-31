import 'dart:io';

import 'package:flutter/services.dart';
import 'package:folio_agent/domain/models/model_role.dart';
import 'package:folio_agent/domain/platform/i_hardware_detector.dart';
import 'package:folio_agent/domain/platform_info.dart';
import 'package:folio_agent/services/logging/log.dart';

/// Shared MethodChannel name matching `ApplePowerAndHardwareHandler` in Swift.
const String kAppleHardwareChannelName = 'dev.folioagent.app/hardware';

typedef AppleOnnxProvidersProbe = Future<List<String>> Function();

/// Native macOS & iOS/iPadOS implementation of [IHardwareDetector].
///
/// Queries Swift (`ProcessInfo`, `os_proc_available_memory()` on iOS, `vm_statistics64`
/// on macOS, `MTLCreateSystemDefaultDevice()`, and `URLResourceKey.volumeAvailableCapacityForImportantUsageKey`)
/// with zero network calls.
class AppleHardwareDetector implements IHardwareDetector {
  final MethodChannel _channel;
  final AppleOnnxProvidersProbe? _probeOnnxProviders;
  final bool _isIos;

  AppleHardwareDetector({MethodChannel? channel, AppleOnnxProvidersProbe? probeOnnxProviders, bool? isIosOverride})
    : _channel = channel ?? const MethodChannel(kAppleHardwareChannelName),
      _probeOnnxProviders = probeOnnxProviders,
      _isIos = isIosOverride ?? isIOS;

  Future<List<String>> _probeOnnxSafely() async {
    final probe = _probeOnnxProviders;
    if (probe == null) return const [];
    try {
      return List<String>.unmodifiable(await probe());
    } catch (e) {
      Log.d('Apple ONNX EP probe failed: $e');
      return const [];
    }
  }

  @override
  Future<HardwareCapabilities> detect({String? storagePath}) async {
    final now = DateTime.now().toUtc();
    final onnxProviders = await _probeOnnxSafely();
    try {
      final raw = await _channel.invokeMapMethod<Object?, Object?>('detectHardware', {
        if (storagePath != null && storagePath.trim().isNotEmpty) 'storagePath': storagePath.trim(),
      });
      if (raw != null) {
        return parseHardwareMap(raw, onnxProviders: onnxProviders, isIos: _isIos, detectedAt: now);
      }
    } on MissingPluginException {
      // Fallback below for headless unit tests without native Apple channel.
    } catch (e) {
      Log.d('Apple hardware detection bridge failed: $e');
    }

    final cores = Platform.numberOfProcessors;
    final totalFallback = _isIos ? 4 * 1024 * 1024 * 1024 : 16 * 1024 * 1024 * 1024;
    final availFallback = _isIos ? 1536 * 1024 * 1024 : 8 * 1024 * 1024 * 1024;
    final arch = _isIos ? 'arm64' : _inferHostArch();
    final isAppleSilicon = arch == 'arm64';

    return HardwareCapabilities(
      totalRamBytes: totalFallback,
      availableRamBytes: availFallback,
      freeDiskBytes: null,
      cpuCores: cores,
      cpuArchitecture: arch,
      simdFeatures: isAppleSilicon ? const ['NEON', 'DotProd', 'FP16'] : const ['AVX2'],
      gpuBackends: isAppleSilicon
          ? [
              GpuBackendInfo(
                type: GpuBackendType.metal,
                deviceName: _isIos ? 'Apple GPU (Metal)' : 'Apple Silicon GPU (Metal)',
                isDiscrete: false,
                isAvailable: true,
              ),
            ]
          : const [],
      npuBackends: _detectCoreMlNpus(onnxProviders),
      onnxExecutionProviders: onnxProviders,
      isLowMemoryDevice: _isIos && totalFallback <= 4 * 1024 * 1024 * 1024,
      platformSummary: '${_isIos ? 'iOS' : 'macOS'} ($arch) · $cores CPU cores',
      detectedAt: now,
    );
  }

  @override
  Future<int> getAvailableRamBytes() async {
    try {
      final bytes = await _channel.invokeMethod<num>('getAvailableRamBytes');
      if (bytes != null && bytes > 0) return bytes.toInt();
    } on MissingPluginException {
      // Fallback below.
    } catch (e) {
      Log.d('Apple getAvailableRamBytes failed: $e');
    }
    return _isIos ? 1536 * 1024 * 1024 : 8 * 1024 * 1024 * 1024;
  }

  @override
  Future<int?> getFreeDiskSpaceBytes(String directoryPath) async {
    if (directoryPath.trim().isEmpty) return null;
    try {
      final bytes = await _channel.invokeMethod<num>('getFreeDiskSpaceBytes', {'path': directoryPath.trim()});
      if (bytes != null && bytes >= 0) return bytes.toInt();
    } on MissingPluginException {
      return null;
    } catch (e) {
      Log.d('Apple getFreeDiskSpaceBytes failed: $e');
    }
    return null;
  }

  /// Pure, deterministic parser converting Swift `detectHardware` maps into [HardwareCapabilities].
  static HardwareCapabilities parseHardwareMap(
    Map<Object?, Object?> raw, {
    List<String> onnxProviders = const [],
    bool isIos = false,
    DateTime? detectedAt,
  }) {
    final ts = detectedAt ?? DateTime.now().toUtc();
    final totalRam = (raw['totalRamBytes'] as num?)?.toInt() ?? (isIos ? 4 * 1024 * 1024 * 1024 : 8 * 1024 * 1024 * 1024);
    final availableRam = (raw['availableRamBytes'] as num?)?.toInt() ?? (totalRam ~/ 2);
    final freeDisk = (raw['freeDiskBytes'] as num?)?.toInt();
    final cpuCores = (raw['cpuCores'] as num?)?.toInt() ?? Platform.numberOfProcessors;
    final arch = (raw['cpuArchitecture'] as String?)?.trim().isNotEmpty == true
        ? (raw['cpuArchitecture'] as String).trim()
        : (isIos ? 'arm64' : 'arm64');

    final rawSimd = raw['simdFeatures'];
    final simdFeatures = <String>[
      if (rawSimd is List)
        for (final s in rawSimd)
          if (s != null && s.toString().trim().isNotEmpty) s.toString().trim(),
    ];

    final gpus = <GpuBackendInfo>[];
    final hasMetal = raw['hasMetal'] == true;
    final metalDeviceName = (raw['metalDeviceName'] as String?)?.trim();
    final metalMaxWorkingSet = (raw['metalRecommendedMaxWorkingSetBytes'] as num?)?.toInt();
    final metalUnified = raw['metalHasUnifiedMemory'] == true;
    final metalUnavailableReason = (raw['metalUnavailableReason'] as String?)?.trim();

    if (hasMetal) {
      // On Intel macOS (`x64`), `pubspec.yaml` intentionally ships CPU-only llamadart
      // (`macos-x64: [cpu]`) for driver stability; only Apple Silicon (`arm64`) enables
      // Metal offload for local GGUF inference.
      final metalBundledForArch = arch == 'arm64';
      gpus.add(
        GpuBackendInfo(
          type: GpuBackendType.metal,
          deviceName: (metalDeviceName != null && metalDeviceName.isNotEmpty) ? '$metalDeviceName (Metal)' : 'Apple Metal GPU',
          vramTotalBytes: metalMaxWorkingSet != null && metalMaxWorkingSet > 0 ? metalMaxWorkingSet : null,
          vramFreeBytes: metalUnified ? availableRam : null,
          isDiscrete: !metalUnified,
          isAvailable: metalBundledForArch,
          unavailableReason: metalBundledForArch ? null : 'Metal GGUF offload is enabled on Apple Silicon (arm64); Intel macOS uses CPU.',
        ),
      );
    } else if (metalUnavailableReason != null && metalUnavailableReason.isNotEmpty) {
      gpus.add(
        GpuBackendInfo(
          type: GpuBackendType.metal,
          deviceName: 'Apple Metal GPU',
          isAvailable: false,
          unavailableReason: metalUnavailableReason,
        ),
      );
    }

    final npus = _detectCoreMlNpus(onnxProviders);
    final osName = (raw['osName'] as String?)?.trim();
    final summaryPrefix = (osName != null && osName.isNotEmpty) ? osName : (isIos ? 'iOS' : 'macOS');
    final isLowMem = raw['isLowMemoryDevice'] == true || (totalRam > 0 && totalRam <= 4 * 1024 * 1024 * 1024);

    return HardwareCapabilities(
      totalRamBytes: totalRam,
      availableRamBytes: availableRam,
      freeDiskBytes: freeDisk,
      cpuCores: cpuCores,
      cpuArchitecture: arch,
      simdFeatures: List<String>.unmodifiable(simdFeatures),
      gpuBackends: List<GpuBackendInfo>.unmodifiable(gpus),
      npuBackends: npus,
      onnxExecutionProviders: List<String>.unmodifiable(onnxProviders),
      isLowMemoryDevice: isLowMem,
      platformSummary: '$summaryPrefix ($arch) · $cpuCores CPU cores',
      detectedAt: ts,
    );
  }

  static List<NpuBackendInfo> _detectCoreMlNpus(List<String> onnxProviders) {
    final hasCoreMl = onnxProviders.any((p) => p.toUpperCase().replaceAll('_', '').contains('COREML'));
    if (!hasCoreMl) return const [];
    return const [
      NpuBackendInfo(
        type: NpuBackendType.coreMl,
        deviceName: 'Apple Neural Engine (CoreML EP)',
        vendor: 'Apple',
        isAvailable: true,
        supportedFormats: {ModelFormat.onnx},
      ),
    ];
  }

  static String _inferHostArch() {
    final version = Platform.version.toLowerCase();
    if (version.contains('arm64') || version.contains('aarch64')) return 'arm64';
    if (version.contains('x64') || version.contains('x86_64')) return 'x64';
    return 'arm64';
  }
}
