import 'dart:io';

import 'package:flutter/services.dart';
import 'package:folio_agent/domain/models/model_role.dart';
import 'package:folio_agent/domain/platform/i_hardware_detector.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:llamadart/llamadart.dart' hide ModelFormat;

typedef LiteRtLmNpuProbe = Future<LiteRtLmNpuDispatchReport> Function({String? dispatchLibDir});
typedef HexagonNpuProbe = Future<LlamaCppHexagonReport> Function({String? hexagonAssetsDir, String? manifestPath});
typedef OnnxProvidersProbe = Future<List<String>> Function();

/// Android implementation of [IHardwareDetector] backed by the native Kotlin
/// `HardwareHandler` (`ActivityManager.MemoryInfo`, `StatFs`, `Build.SUPPORTED_ABIS`,
/// Vulkan/OpenCL/FastRPC probes) and `llamadart` NPU dispatch/Hexagon probes.
class AndroidHardwareDetector implements IHardwareDetector {
  static const MethodChannel _defaultChannel = MethodChannel('dev.folioagent.app/hardware');

  final MethodChannel _channel;
  final LiteRtLmNpuProbe? _probeLiteRtLmNpu;
  final HexagonNpuProbe? _probeHexagon;
  final OnnxProvidersProbe? _probeOnnxProviders;
  final String? _hexagonAssetsDir;

  const AndroidHardwareDetector({
    MethodChannel? channel,
    LiteRtLmNpuProbe? probeLiteRtLmNpu,
    HexagonNpuProbe? probeHexagon,
    OnnxProvidersProbe? probeOnnxProviders,
    String? hexagonAssetsDir,
  }) : _channel = channel ?? _defaultChannel,
       _probeLiteRtLmNpu = probeLiteRtLmNpu,
       _probeHexagon = probeHexagon,
       _probeOnnxProviders = probeOnnxProviders,
       _hexagonAssetsDir = hexagonAssetsDir;

  @override
  Future<HardwareCapabilities> detect({String? storagePath}) async {
    final now = DateTime.now().toUtc();
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('getHardwareCapabilities', {'storagePath': ?storagePath});
      if (raw != null) {
        final totalRam = (raw['totalRamBytes'] as num?)?.toInt() ?? (4 * 1024 * 1024 * 1024);
        final availRam = (raw['availableRamBytes'] as num?)?.toInt() ?? (2 * 1024 * 1024 * 1024);
        final freeDisk = (raw['freeDiskBytes'] as num?)?.toInt();
        final cores = (raw['cpuCores'] as num?)?.toInt() ?? Platform.numberOfProcessors;
        final arch = raw['cpuArchitecture']?.toString() ?? 'arm64';
        final lowMem = raw['lowMemory'] as bool? ?? (totalRam <= 4 * 1024 * 1024 * 1024);
        final simdRaw = raw['simdFeatures'];
        final simd = simdRaw is List ? [for (final s in simdRaw) '$s'] : <String>['NEON'];

        final gpus = <GpuBackendInfo>[];
        final vulkanSupported = raw['vulkanSupported'] as bool? ?? false;
        final vulkanVersion = raw['vulkanVersion']?.toString();
        if (vulkanSupported) {
          gpus.add(
            GpuBackendInfo(
              type: GpuBackendType.vulkan,
              deviceName: vulkanVersion != null ? 'Android Vulkan ($vulkanVersion)' : 'Android Vulkan',
              isDiscrete: false,
              isAvailable: true,
            ),
          );
        }

        final openClSupported = raw['openClSupported'] as bool? ?? false;
        if (openClSupported) {
          gpus.add(const GpuBackendInfo(type: GpuBackendType.opencl, deviceName: 'Android OpenCL', isDiscrete: false, isAvailable: true));
        }

        final fastRpcSupported = raw['fastRpcSupported'] as bool? ?? false;
        final socManufacturer = raw['socManufacturer']?.toString();
        final socModel = raw['socModel']?.toString();
        final onnxProviders = await _probeOnnxSafely();
        final npus = await _probeAndroidNpus(
          arch: arch,
          fastRpcSupported: fastRpcSupported,
          socManufacturer: socManufacturer,
          socModel: socModel,
          onnxProviders: onnxProviders,
        );

        final socSuffix = socModel != null ? ' · $socModel' : '';
        return HardwareCapabilities(
          totalRamBytes: totalRam,
          availableRamBytes: availRam,
          freeDiskBytes: freeDisk,
          cpuCores: cores,
          cpuArchitecture: arch,
          simdFeatures: simd,
          gpuBackends: gpus,
          npuBackends: npus,
          onnxExecutionProviders: onnxProviders,
          isLowMemoryDevice: lowMem,
          platformSummary: 'Android ($arch)$socSuffix · $cores CPU cores',
          detectedAt: now,
        );
      }
    } on MissingPluginException {
      // Headless VM tests without Android channel registration.
    } catch (e) {
      Log.w('Android hardware capability probe failed, falling back to conservative baseline: $e');
    }

    final cores = Platform.numberOfProcessors;
    return HardwareCapabilities(
      totalRamBytes: 4 * 1024 * 1024 * 1024,
      availableRamBytes: 2 * 1024 * 1024 * 1024,
      freeDiskBytes: null,
      cpuCores: cores,
      cpuArchitecture: 'arm64',
      simdFeatures: const ['NEON'],
      gpuBackends: const [],
      npuBackends: const [],
      onnxExecutionProviders: const [],
      isLowMemoryDevice: true,
      platformSummary: 'Android · $cores CPU cores',
      detectedAt: now,
    );
  }

  Future<List<String>> _probeOnnxSafely() async {
    final probe = _probeOnnxProviders;
    if (probe == null) return const [];
    try {
      return List<String>.unmodifiable(await probe());
    } catch (e) {
      Log.d('Android ONNX EP probe failed: $e');
      return const [];
    }
  }

  Future<List<NpuBackendInfo>> _probeAndroidNpus({
    required String arch,
    required bool fastRpcSupported,
    String? socManufacturer,
    String? socModel,
    List<String> onnxProviders = const [],
  }) async {
    final npus = <NpuBackendInfo>[];
    if (arch == 'arm64') {
      // 1. LiteRT-LM NPU dispatch (supports.litertlm models).
      try {
        final report = await (_probeLiteRtLmNpu ?? probeLiteRtLmNpuDispatch)();
        final vendorLabel = _formatLiteRtVendor(report.vendor) ?? socManufacturer;
        if (report.isAvailable) {
          npus.add(
            NpuBackendInfo(
              type: NpuBackendType.liteRtLmDispatch,
              deviceName: vendorLabel != null ? '$vendorLabel NPU (LiteRT-LM)' : 'LiteRT-LM NPU',
              vendor: vendorLabel,
              isAvailable: true,
              supportedFormats: const {ModelFormat.litertlm},
            ),
          );
        } else if (report.status != LiteRtLmNpuDispatchStatus.unsupportedPlatform) {
          npus.add(
            NpuBackendInfo(
              type: NpuBackendType.liteRtLmDispatch,
              deviceName: vendorLabel != null ? '$vendorLabel NPU (LiteRT-LM)' : 'LiteRT-LM NPU',
              vendor: vendorLabel,
              isAvailable: false,
              unavailableReason: report.unsupportedReason ?? 'LiteRT-LM NPU dispatch status: ${report.status.name}',
              supportedFormats: const {ModelFormat.litertlm},
            ),
          );
        }
      } catch (e) {
        Log.d('LiteRT-LM NPU probe skipped or failed: $e');
      }

      // 2. llama.cpp Hexagon HTP (supports.gguf on Qualcomm SoCs with FastRPC + skeletons).
      final isQualcomm =
          (socManufacturer?.toLowerCase().contains('qualcomm') ?? false) || (socManufacturer?.toLowerCase().contains('qti') ?? false);
      if (fastRpcSupported || isQualcomm || _hexagonAssetsDir != null) {
        try {
          final hexagonReport = await (_probeHexagon ?? probeLlamaCppHexagon)(hexagonAssetsDir: _hexagonAssetsDir);
          if (hexagonReport.isAvailable) {
            npus.add(
              NpuBackendInfo(
                type: NpuBackendType.hexagon,
                deviceName: hexagonReport.deviceName ?? 'Qualcomm Hexagon HTP',
                vendor: 'Qualcomm',
                isAvailable: true,
                supportedFormats: const {ModelFormat.gguf},
              ),
            );
          } else if (hexagonReport.status != LlamaCppHexagonStatus.unsupportedPlatform) {
            npus.add(
              NpuBackendInfo(
                type: NpuBackendType.hexagon,
                deviceName: 'Qualcomm Hexagon HTP',
                vendor: 'Qualcomm',
                isAvailable: false,
                unavailableReason: hexagonReport.unsupportedReason ?? 'Hexagon NPU status: ${hexagonReport.status.name}',
                supportedFormats: const {ModelFormat.gguf},
              ),
            );
          }
        } catch (e) {
          Log.d('Hexagon NPU probe skipped or failed: $e');
        }
      }
    }

    // 3. ONNX Runtime Android NPU execution providers.
    if (onnxProviders.contains('QNN')) {
      npus.add(
        const NpuBackendInfo(
          type: NpuBackendType.qnn,
          deviceName: 'Qualcomm QNN (ONNX)',
          vendor: 'Qualcomm',
          isAvailable: true,
          supportedFormats: {ModelFormat.onnx},
        ),
      );
    }
    if (onnxProviders.contains('NNAPI')) {
      npus.add(
        const NpuBackendInfo(
          type: NpuBackendType.nnapi,
          deviceName: 'Android NNAPI (ONNX)',
          isAvailable: true,
          supportedFormats: {ModelFormat.onnx},
        ),
      );
    }

    return List<NpuBackendInfo>.unmodifiable(npus);
  }

  static String? _formatLiteRtVendor(LiteRtLmNpuVendor? vendor) {
    return switch (vendor) {
      LiteRtLmNpuVendor.googleTensor => 'Google Tensor',
      LiteRtLmNpuVendor.qualcomm => 'Qualcomm',
      LiteRtLmNpuVendor.mediaTek => 'MediaTek',
      LiteRtLmNpuVendor.samsung => 'Samsung',
      LiteRtLmNpuVendor.unknown || null => null,
    };
  }

  @override
  Future<int> getAvailableRamBytes() async {
    final caps = await detect();
    return caps.availableRamBytes;
  }

  @override
  Future<int?> getFreeDiskSpaceBytes(String directoryPath) async {
    final caps = await detect(storagePath: directoryPath);
    return caps.freeDiskBytes;
  }
}
