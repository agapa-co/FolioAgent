import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:folio_agent/domain/models/model_role.dart';
import 'package:folio_agent/domain/platform/i_hardware_detector.dart';
import 'package:folio_agent/domain/platform_info.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:folio_agent/services/platform/runtimes/llama/windows_cuda_pack_manager.dart';
import 'package:llamadart/backend.dart' show probeLinuxVulkanUnavailableReason;
import 'package:llamadart/llamadart.dart' hide ModelFormat;

typedef OpenVinoNpuProbe = Future<LlamaCppOpenVinoReport> Function({String? sidecarDir, String? cacheDir});
typedef DesktopOnnxProvidersProbe = Future<List<String>> Function();

/// Win32 `MEMORYSTATUSEX` structure for `GlobalMemoryStatusEx`.
final class _Win32MemoryStatusEx extends Struct {
  @Uint32()
  external int dwLength;
  @Uint32()
  external int dwMemoryLoad;
  @Uint64()
  external int ullTotalPhys;
  @Uint64()
  external int ullAvailPhys;
  @Uint64()
  external int ullTotalPageFile;
  @Uint64()
  external int ullAvailPageFile;
  @Uint64()
  external int ullTotalVirtual;
  @Uint64()
  external int ullAvailVirtual;
  @Uint64()
  external int ullAvailExtendedVirtual;
}

typedef _GlobalMemoryStatusExNative = Int32 Function(Pointer<_Win32MemoryStatusEx> lpBuffer);
typedef _GlobalMemoryStatusExDart = int Function(Pointer<_Win32MemoryStatusEx> lpBuffer);

typedef _GetDiskFreeSpaceExWNative =
    Int32 Function(
      Pointer<Utf16> lpDirectoryName,
      Pointer<Uint64> lpFreeBytesAvailable,
      Pointer<Uint64> lpTotalBytes,
      Pointer<Uint64> lpTotalFree,
    );
typedef _GetDiskFreeSpaceExWDart =
    int Function(
      Pointer<Utf16> lpDirectoryName,
      Pointer<Uint64> lpFreeBytesAvailable,
      Pointer<Uint64> lpTotalBytes,
      Pointer<Uint64> lpTotalFree,
    );

typedef _IsProcessorFeaturePresentNative = Int32 Function(Uint32 processorFeature);
typedef _IsProcessorFeaturePresentDart = int Function(int processorFeature);

/// Native desktop implementation of [IHardwareDetector] for **Linux** and
/// **Windows 10/11**.
///
/// - **Linux:** reads `/proc/meminfo`, `/proc/cpuinfo`, `df -k -P`, and probes
/// Vulkan (`libvulkan.so.1` + ICD manifests + `llamadart`'s Vulkan preflight)
/// and CUDA (`libcuda.so.1` + `/dev/nvidiactl`).
/// - **Windows:** calls Win32 `kernel32.dll` (`GlobalMemoryStatusEx`,
/// `GetDiskFreeSpaceExW`, `IsProcessorFeaturePresent`) via `dart:ffi` and
/// probes `vulkan-1.dll` / `nvcuda.dll`.
class DesktopHardwareDetector implements IHardwareDetector {
  final OpenVinoNpuProbe? _probeOpenVino;
  final DesktopOnnxProvidersProbe? _probeOnnxProviders;
  final String? _openVinoCacheDir;
  final bool Function()? _isWindowsCudaModuleReady;

  const DesktopHardwareDetector({
    OpenVinoNpuProbe? probeOpenVino,
    DesktopOnnxProvidersProbe? probeOnnxProviders,
    String? openVinoCacheDir,
    bool Function()? isWindowsCudaModuleReady,
  }) : _probeOpenVino = probeOpenVino,
       _probeOnnxProviders = probeOnnxProviders,
       _openVinoCacheDir = openVinoCacheDir,
       _isWindowsCudaModuleReady = isWindowsCudaModuleReady;

  Future<List<String>> _probeOnnxSafely() async {
    final probe = _probeOnnxProviders;
    if (probe == null) return const [];
    try {
      return List<String>.unmodifiable(await probe());
    } catch (e) {
      Log.d('Desktop ONNX EP probe failed: $e');
      return const [];
    }
  }

  @override
  Future<HardwareCapabilities> detect({String? storagePath}) async {
    final now = DateTime.now().toUtc();
    if (isLinux) {
      return _detectLinux(storagePath: storagePath, detectedAt: now);
    }
    if (isWindows) {
      return _detectWindows(storagePath: storagePath, detectedAt: now);
    }

    // Fallback for any other non-Android desktop host (e.g. macOS/tests).
    final cores = Platform.numberOfProcessors;
    return HardwareCapabilities(
      totalRamBytes: 8 * 1024 * 1024 * 1024,
      availableRamBytes: 4 * 1024 * 1024 * 1024,
      freeDiskBytes: storagePath != null ? await getFreeDiskSpaceBytes(storagePath) : null,
      cpuCores: cores,
      cpuArchitecture: _inferHostArch(),
      simdFeatures: const [],
      gpuBackends: const [],
      platformSummary: '$platformName · $cores cores',
      detectedAt: now,
    );
  }

  @override
  Future<int> getAvailableRamBytes() async {
    if (isLinux) {
      final mem = _readLinuxMemory();
      if (mem.availableBytes > 0) return mem.availableBytes;
    } else if (isWindows) {
      final mem = _readWindowsMemory();
      if (mem.availableBytes > 0) return mem.availableBytes;
    }
    return 4 * 1024 * 1024 * 1024;
  }

  @override
  Future<int?> getFreeDiskSpaceBytes(String directoryPath) async {
    if (directoryPath.trim().isEmpty) return null;
    try {
      final target = Directory(directoryPath).existsSync() ? directoryPath : Directory(directoryPath).parent.path;
      if (isWindows) {
        return _readWindowsFreeDiskBytes(target);
      }
      final result = Process.runSync('df', ['-k', '-P', target]);
      if (result.exitCode == 0 && result.stdout is String) {
        return parseDfFreeBytes(result.stdout as String);
      }
    } catch (e) {
      Log.d('Could not inspect free disk space at "$directoryPath": $e');
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Linux Detection
  // ---------------------------------------------------------------------------

  Future<HardwareCapabilities> _detectLinux({String? storagePath, required DateTime detectedAt}) async {
    final mem = _readLinuxMemory();
    final cpu = _readLinuxCpuInfo();
    final freeDisk = storagePath != null ? await getFreeDiskSpaceBytes(storagePath) : null;
    final gpus = _probeLinuxGpus();
    final onnxProviders = await _probeOnnxSafely();
    final npus = await _probeLinuxNpus(arch: cpu.architecture, onnxProviders: onnxProviders);

    return HardwareCapabilities(
      totalRamBytes: mem.totalBytes,
      availableRamBytes: mem.availableBytes,
      freeDiskBytes: freeDisk,
      cpuCores: Platform.numberOfProcessors,
      cpuArchitecture: cpu.architecture,
      simdFeatures: cpu.simdFeatures,
      gpuBackends: gpus,
      npuBackends: npus,
      onnxExecutionProviders: onnxProviders,
      isLowMemoryDevice: mem.totalBytes > 0 && mem.totalBytes <= 4 * 1024 * 1024 * 1024,
      platformSummary: 'Linux (${cpu.architecture}) · ${Platform.numberOfProcessors} CPU cores',
      detectedAt: detectedAt,
    );
  }

  ({int totalBytes, int availableBytes}) _readLinuxMemory() {
    try {
      final file = File('/proc/meminfo');
      if (file.existsSync()) {
        return parseLinuxMeminfo(file.readAsStringSync());
      }
    } catch (e) {
      Log.d('Could not read /proc/meminfo: $e');
    }
    return (totalBytes: 8 * 1024 * 1024 * 1024, availableBytes: 4 * 1024 * 1024 * 1024);
  }

  ({String architecture, List<String> simdFeatures}) _readLinuxCpuInfo() {
    try {
      final file = File('/proc/cpuinfo');
      if (file.existsSync()) {
        return parseLinuxCpuinfo(file.readAsStringSync(), fallbackArch: _inferHostArch());
      }
    } catch (e) {
      Log.d('Could not read /proc/cpuinfo: $e');
    }
    return (architecture: _inferHostArch(), simdFeatures: const []);
  }

  List<GpuBackendInfo> _probeLinuxGpus() {
    final results = <GpuBackendInfo>[];

    // 1. CUDA probe (NVIDIA driver + CUDA 12 runtime required by `libggml-cuda.so`).
    final hasNvidiaDev = File('/dev/nvidiactl').existsSync();
    final hasCudaDriver = _canOpenDynamicLibrary(const ['libcuda.so.1', 'libcuda.so']);
    if (hasNvidiaDev && hasCudaDriver) {
      final hasCuda12Runtime =
          _canOpenDynamicLibrary(const ['libcudart.so.12']) &&
          _canOpenDynamicLibrary(const ['libcublas.so.12']) &&
          _canOpenDynamicLibrary(const ['libcublasLt.so.12']);
      if (hasCuda12Runtime) {
        results.add(const GpuBackendInfo(type: GpuBackendType.cuda, deviceName: 'NVIDIA CUDA GPU', isDiscrete: true, isAvailable: true));
      } else {
        results.add(
          const GpuBackendInfo(
            type: GpuBackendType.cuda,
            deviceName: 'NVIDIA CUDA GPU',
            isDiscrete: true,
            isAvailable: false,
            unavailableReason:
                'NVIDIA driver detected, but CUDA 12 runtime libraries (libcudart.so.12, libcublas.so.12, libcublasLt.so.12) are not installed.',
          ),
        );
      }
    }

    // 2. Vulkan probe (preflight via llamadart + system libvulkan + ICD presence).
    final unavailableReason = probeLinuxVulkanUnavailableReason();
    if (unavailableReason == null) {
      final hasVulkanLib = _canOpenDynamicLibrary(const ['libvulkan.so.1', 'libvulkan.so']);
      final icdNames = _readLinuxVulkanIcdNames();
      if (hasVulkanLib && icdNames.isNotEmpty) {
        results.add(
          GpuBackendInfo(
            type: GpuBackendType.vulkan,
            deviceName: 'Vulkan (${icdNames.join(', ')})',
            isDiscrete: icdNames.any((n) => n.toLowerCase().contains('nvidia') || n.toLowerCase().contains('radeon')),
            isAvailable: true,
          ),
        );
      }
    } else {
      results.add(
        GpuBackendInfo(type: GpuBackendType.vulkan, deviceName: 'Vulkan', isAvailable: false, unavailableReason: unavailableReason),
      );
    }

    // 3. AMD ROCm/HIP probe (`/dev/kfd` + HIP/rocBLAS runtime required by `libggml-hip.so`).
    if (File('/dev/kfd').existsSync() && _canOpenDynamicLibrary(const ['libamdhip64.so.6', 'libamdhip64.so.5', 'libamdhip64.so'])) {
      final hasHipRuntime =
          _canOpenDynamicLibrary(const ['libamdhip64.so.6']) &&
          _canOpenDynamicLibrary(const ['libhipblas.so.2']) &&
          _canOpenDynamicLibrary(const ['librocblas.so.4']);
      if (hasHipRuntime) {
        results.add(const GpuBackendInfo(type: GpuBackendType.hip, deviceName: 'AMD ROCm / HIP GPU', isDiscrete: true, isAvailable: true));
      } else {
        results.add(
          const GpuBackendInfo(
            type: GpuBackendType.hip,
            deviceName: 'AMD ROCm / HIP GPU',
            isDiscrete: true,
            isAvailable: false,
            unavailableReason:
                'ROCm device detected, but required runtime (libamdhip64.so.6, libhipblas.so.2, librocblas.so.4) is missing.',
          ),
        );
      }
    }

    // 4. OpenCL probe (ICD vendor files + libOpenCL).
    if (_hasLinuxOpenClVendors() && _canOpenDynamicLibrary(const ['libOpenCL.so.1', 'libOpenCL.so'])) {
      results.add(const GpuBackendInfo(type: GpuBackendType.opencl, deviceName: 'OpenCL GPU', isDiscrete: false, isAvailable: true));
    }

    return results;
  }

  bool _hasLinuxOpenClVendors() {
    try {
      final dir = Directory('/etc/OpenCL/vendors');
      if (!dir.existsSync()) return false;
      return dir.listSync().any((e) => e is File && e.path.endsWith('.icd'));
    } catch (_) {
      return false;
    }
  }

  bool _hasLinuxAccelDevice() {
    try {
      final dir = Directory('/dev/accel');
      if (!dir.existsSync()) return false;
      return dir.listSync().any((e) => e.uri.pathSegments.last.startsWith('accel'));
    } catch (_) {
      return false;
    }
  }

  Future<List<NpuBackendInfo>> _probeLinuxNpus({required String arch, List<String> onnxProviders = const []}) async {
    final npus = <NpuBackendInfo>[];
    // On Linux Flutter GTK builds, calling native `probeLlamaCppOpenVino()` loads
    // `libopenvino.so` whose internal C++ exceptions unwind through
    // `libflutter_linux_gtk.so`'s exported `_Unwind_RaiseException`, causing
    // `terminate called recursively` (SIGABRT). Only invoke an explicitly
    // injected probe (tests); on real Linux hosts keep GGUF on Vulkan GPU / CPU.
    final injectedProbe = _probeOpenVino;
    if (arch == 'x64' && injectedProbe != null) {
      try {
        final report = await injectedProbe(cacheDir: _openVinoCacheDir);
        if (report.isAvailable) {
          npus.add(
            NpuBackendInfo(
              type: NpuBackendType.openvino,
              deviceName: report.deviceDescription ?? 'Intel NPU (OpenVINO)',
              vendor: 'Intel',
              isAvailable: true,
              supportedFormats: const {ModelFormat.gguf},
            ),
          );
        } else {
          final hasHardwareOrPermissionDiagnostic =
              _hasLinuxAccelDevice() ||
              report.status == LlamaCppOpenVinoStatus.deviceAccessDenied ||
              report.status == LlamaCppOpenVinoStatus.driverVersionMismatch ||
              report.status == LlamaCppOpenVinoStatus.missingDriver;
          if (report.status != LlamaCppOpenVinoStatus.unsupportedPlatform && hasHardwareOrPermissionDiagnostic) {
            npus.add(
              NpuBackendInfo(
                type: NpuBackendType.openvino,
                deviceName: report.deviceDescription ?? 'Intel NPU (OpenVINO)',
                vendor: 'Intel',
                isAvailable: false,
                unavailableReason: report.unsupportedReason ?? 'OpenVINO NPU status: ${report.status.name}',
                supportedFormats: const {ModelFormat.gguf},
              ),
            );
          }
        }
      } catch (e) {
        Log.d('Linux OpenVINO NPU probe skipped or failed: $e');
      }
    } else if (arch == 'x64' && _hasLinuxAccelDevice()) {
      npus.add(
        const NpuBackendInfo(
          type: NpuBackendType.openvino,
          deviceName: 'Intel NPU (OpenVINO)',
          vendor: 'Intel',
          isAvailable: false,
          unavailableReason: 'OpenVINO NPU probing is disabled on Linux desktop builds; using Vulkan GPU or CPU instead.',
          supportedFormats: {ModelFormat.gguf},
        ),
      );
    }

    if (onnxProviders.contains('OPEN_VINO')) {
      npus.add(
        const NpuBackendInfo(
          type: NpuBackendType.openvino,
          deviceName: 'OpenVINO EP (ONNX)',
          vendor: 'Intel',
          isAvailable: true,
          supportedFormats: {ModelFormat.onnx},
        ),
      );
    }

    return List<NpuBackendInfo>.unmodifiable(npus);
  }

  List<String> _readLinuxVulkanIcdNames() {
    final names = <String>[];
    for (final dirPath in const ['/usr/share/vulkan/icd.d', '/etc/vulkan/icd.d']) {
      try {
        final dir = Directory(dirPath);
        if (!dir.existsSync()) continue;
        for (final entity in dir.listSync()) {
          if (entity is File && entity.path.endsWith('.json')) {
            final base = entity.uri.pathSegments.last.replaceAll('.json', '');
            if (!base.toLowerCase().contains('lvp') && !base.toLowerCase().contains('swiftshader')) {
              names.add(base);
            }
          }
        }
      } catch (_) {}
    }
    return names;
  }

  // ---------------------------------------------------------------------------
  // Windows Detection (Win32 FFI)
  // ---------------------------------------------------------------------------

  Future<HardwareCapabilities> _detectWindows({String? storagePath, required DateTime detectedAt}) async {
    final mem = _readWindowsMemory();
    final freeDisk = storagePath != null ? _readWindowsFreeDiskBytes(storagePath) : null;
    final simd = _readWindowsSimdFeatures();
    final gpus = _probeWindowsGpus();
    final onnxProviders = await _probeOnnxSafely();
    final npus = _probeWindowsNpus(onnxProviders: onnxProviders);
    final arch = _inferHostArch();

    return HardwareCapabilities(
      totalRamBytes: mem.totalBytes,
      availableRamBytes: mem.availableBytes,
      freeDiskBytes: freeDisk,
      cpuCores: Platform.numberOfProcessors,
      cpuArchitecture: arch,
      simdFeatures: simd,
      gpuBackends: gpus,
      npuBackends: npus,
      onnxExecutionProviders: onnxProviders,
      isLowMemoryDevice: mem.totalBytes > 0 && mem.totalBytes <= 4 * 1024 * 1024 * 1024,
      platformSummary: 'Windows ($arch) · ${Platform.numberOfProcessors} CPU cores',
      detectedAt: detectedAt,
    );
  }

  ({int totalBytes, int availableBytes}) _readWindowsMemory() {
    Pointer<_Win32MemoryStatusEx>? statusPtr;
    try {
      final kernel32 = DynamicLibrary.open('kernel32.dll');
      final fn = kernel32.lookupFunction<_GlobalMemoryStatusExNative, _GlobalMemoryStatusExDart>('GlobalMemoryStatusEx');
      statusPtr = calloc<_Win32MemoryStatusEx>();
      statusPtr.ref.dwLength = sizeOf<_Win32MemoryStatusEx>();
      final ok = fn(statusPtr);
      if (ok != 0) {
        return (totalBytes: statusPtr.ref.ullTotalPhys, availableBytes: statusPtr.ref.ullAvailPhys);
      }
    } catch (e) {
      Log.d('Win32 GlobalMemoryStatusEx failed: $e');
    } finally {
      if (statusPtr != null) calloc.free(statusPtr);
    }
    return (totalBytes: 8 * 1024 * 1024 * 1024, availableBytes: 4 * 1024 * 1024 * 1024);
  }

  int? _readWindowsFreeDiskBytes(String path) {
    Pointer<Utf16>? dirPtr;
    Pointer<Uint64>? freeAvail;
    Pointer<Uint64>? totalBytes;
    Pointer<Uint64>? totalFree;
    try {
      final kernel32 = DynamicLibrary.open('kernel32.dll');
      final fn = kernel32.lookupFunction<_GetDiskFreeSpaceExWNative, _GetDiskFreeSpaceExWDart>('GetDiskFreeSpaceExW');
      dirPtr = path.toNativeUtf16();
      freeAvail = calloc<Uint64>();
      totalBytes = calloc<Uint64>();
      totalFree = calloc<Uint64>();
      final ok = fn(dirPtr, freeAvail, totalBytes, totalFree);
      if (ok != 0) {
        return freeAvail.value;
      }
    } catch (e) {
      Log.d('Win32 GetDiskFreeSpaceExW failed: $e');
    } finally {
      if (dirPtr != null) calloc.free(dirPtr);
      if (freeAvail != null) calloc.free(freeAvail);
      if (totalBytes != null) calloc.free(totalBytes);
      if (totalFree != null) calloc.free(totalFree);
    }
    return null;
  }

  List<String> _readWindowsSimdFeatures() {
    final features = <String>[];
    try {
      final kernel32 = DynamicLibrary.open('kernel32.dll');
      final fn = kernel32.lookupFunction<_IsProcessorFeaturePresentNative, _IsProcessorFeaturePresentDart>('IsProcessorFeaturePresent');
      if (fn(40) != 0) features.add('AVX2'); // PF_AVX2_INSTRUCTIONS_AVAILABLE
      if (fn(39) != 0) features.add('AVX'); // PF_AVX_INSTRUCTIONS_AVAILABLE
      if (fn(41) != 0) features.add('AVX-512'); // PF_AVX512F_INSTRUCTIONS_AVAILABLE
      if (fn(19) != 0) features.add('NEON'); // PF_ARM_NEON_INSTRUCTIONS_AVAILABLE
    } catch (e) {
      Log.d('Win32 IsProcessorFeaturePresent failed: $e');
    }
    return features;
  }

  List<GpuBackendInfo> _probeWindowsGpus() {
    final results = <GpuBackendInfo>[];
    final hasNvidiaDriver = _canOpenDynamicLibrary(const ['nvcuda.dll']);
    if (hasNvidiaDriver) {
      final hasCudaPack = (_isWindowsCudaModuleReady ?? WindowsCudaPackManager.isCudaModuleReadySync)();
      if (hasCudaPack) {
        results.add(const GpuBackendInfo(type: GpuBackendType.cuda, deviceName: 'NVIDIA CUDA GPU', isDiscrete: true, isAvailable: true));
      } else {
        results.add(
          const GpuBackendInfo(
            type: GpuBackendType.cuda,
            deviceName: 'NVIDIA CUDA GPU',
            isDiscrete: true,
            isAvailable: false,
            unavailableReason:
                'Optional CUDA 12 pack is not installed yet. Using Vulkan on your NVIDIA GPU by default to keep app updates small. Install it from Hardware & storage on the Models screen.',
          ),
        );
      }
    }
    if (_canOpenDynamicLibrary(const ['vulkan-1.dll'])) {
      results.add(GpuBackendInfo(type: GpuBackendType.vulkan, deviceName: 'Vulkan GPU', isDiscrete: hasNvidiaDriver, isAvailable: true));
    }
    if (_canOpenDynamicLibrary(const ['OpenCL.dll'])) {
      results.add(const GpuBackendInfo(type: GpuBackendType.opencl, deviceName: 'OpenCL GPU', isDiscrete: false, isAvailable: true));
    }
    return results;
  }

  List<NpuBackendInfo> _probeWindowsNpus({List<String> onnxProviders = const []}) {
    final npus = <NpuBackendInfo>[];
    if (onnxProviders.contains('QNN')) {
      npus.add(
        const NpuBackendInfo(
          type: NpuBackendType.qnn,
          deviceName: 'Qualcomm QNN EP (ONNX)',
          vendor: 'Qualcomm',
          isAvailable: true,
          supportedFormats: {ModelFormat.onnx},
        ),
      );
    }
    if (onnxProviders.contains('OPEN_VINO')) {
      npus.add(
        const NpuBackendInfo(
          type: NpuBackendType.openvino,
          deviceName: 'OpenVINO EP (ONNX)',
          vendor: 'Intel',
          isAvailable: true,
          supportedFormats: {ModelFormat.onnx},
        ),
      );
    }
    return List<NpuBackendInfo>.unmodifiable(npus);
  }

  static bool _canOpenDynamicLibrary(List<String> names) {
    for (final name in names) {
      try {
        DynamicLibrary.open(name);
        return true;
      } catch (_) {}
    }
    return false;
  }

  static String _inferHostArch() {
    final version = Platform.version.toLowerCase();
    if (version.contains('arm64') || version.contains('aarch64')) return 'arm64';
    if (version.contains('x64') || version.contains('x86_64')) return 'x64';
    if (version.contains('ia32') || version.contains('x86')) return 'x86';
    return 'unknown';
  }

  // ---------------------------------------------------------------------------
  // Pure testable parsers
  // ---------------------------------------------------------------------------

  /// Parses `/proc/meminfo` text into total and available bytes.
  static ({int totalBytes, int availableBytes}) parseLinuxMeminfo(String content) {
    int totalKb = 0;
    int availableKb = 0;
    int freeKb = 0;
    int buffersKb = 0;
    int cachedKb = 0;

    for (final line in content.split('\n')) {
      final parts = line.trim().split(RegExp(r'\s+'));
      if (parts.length < 2) continue;
      final value = int.tryParse(parts[1]) ?? 0;
      switch (parts[0]) {
        case 'MemTotal:':
          totalKb = value;
        case 'MemAvailable:':
          availableKb = value;
        case 'MemFree:':
          freeKb = value;
        case 'Buffers:':
          buffersKb = value;
        case 'Cached:':
          cachedKb = value;
      }
    }

    final resolvedAvailableKb = availableKb > 0 ? availableKb : (freeKb + buffersKb + cachedKb);
    return (totalBytes: totalKb * 1024, availableBytes: resolvedAvailableKb * 1024);
  }

  /// Parses `/proc/cpuinfo` flags/features into CPU architecture and SIMD list.
  static ({String architecture, List<String> simdFeatures}) parseLinuxCpuinfo(String content, {String fallbackArch = 'x64'}) {
    final simd = <String>{};
    var arch = fallbackArch;

    for (final line in content.split('\n')) {
      final lower = line.toLowerCase().trim();
      if (lower.startsWith('flags') || lower.startsWith('features')) {
        final idx = lower.indexOf(':');
        if (idx < 0) continue;
        final tokens = lower.substring(idx + 1).trim().split(RegExp(r'\s+')).toSet();
        if (tokens.contains('avx512f')) simd.add('AVX-512');
        if (tokens.contains('avx2')) simd.add('AVX2');
        if (tokens.contains('avx')) simd.add('AVX');
        if (tokens.contains('fma')) simd.add('FMA');
        if (tokens.contains('f16c')) simd.add('F16C');
        if (tokens.contains('asimd') || tokens.contains('neon')) {
          simd.add('NEON');
          arch = 'arm64';
        }
        if (tokens.contains('asimddp') || tokens.contains('dotprod')) simd.add('DotProd');
        if (tokens.contains('i8mm')) simd.add('I8MM');
        break;
      }
    }

    return (architecture: arch, simdFeatures: simd.toList(growable: false));
  }

  /// Parses POSIX `df -k -P` output into available free disk bytes.
  static int? parseDfFreeBytes(String dfStdout) {
    final lines = dfStdout.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
    if (lines.length < 2) return null;
    final cols = lines.last.split(RegExp(r'\s+'));
    if (cols.length < 4) return null;
    final availKb = int.tryParse(cols[3]);
    if (availKb == null || availKb < 0) return null;
    return availKb * 1024;
  }
}
