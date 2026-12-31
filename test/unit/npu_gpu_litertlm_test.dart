import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_model_repository.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/services/models/inspectors/litert_lm_inspector.dart';
import 'package:folio_agent/services/models/managers/local_llm_model_manager.dart';
import 'package:folio_agent/services/platform/android/android_hardware_detector.dart';
import 'package:folio_agent/services/platform/desktop/desktop_hardware_detector.dart';
import 'package:folio_agent/services/platform/runtimes/llama/gpu_safe_mode_store.dart';
import 'package:folio_agent/services/platform/runtimes/llama/llamadart_local_runtime.dart';
import 'package:folio_agent/services/platform/runtimes/flutter_onnx_runtime_backend.dart';
import 'package:llamadart/backend.dart';
import 'package:llamadart/llamadart.dart'
    show
        ComputeDevice,
        GenerationParams,
        GpuBackend,
        LiteRtLmModelParams,
        LiteRtLmNpuDispatchReport,
        LiteRtLmNpuDispatchStatus,
        LiteRtLmNpuVendor,
        LlamaCppHexagonReport,
        LlamaCppHexagonStatus,
        LlamaCppModelParams,
        LlamaCppOpenVinoReport,
        LlamaCppOpenVinoStatus,
        LlamaContentPart,
        LlamaLogLevel,
        LlamaModelException,
        ModelParams;
import 'package:path/path.dart' as p;

Uint8List _buildFakeLiteRtLm({int totalLength = 64}) {
  final bytes = Uint8List(totalLength);
  bytes.setRange(0, LiteRtLmInspector.magicBytes.length, LiteRtLmInspector.magicBytes);
  for (var i = LiteRtLmInspector.magicBytes.length; i < totalLength; i++) {
    bytes[i] = i & 0xFF;
  }
  return bytes;
}

class _FakeHardwareDetector implements IHardwareDetector {
  HardwareCapabilities capabilities;

  _FakeHardwareDetector(this.capabilities);

  @override
  Future<HardwareCapabilities> detect({String? storagePath}) async => capabilities;

  @override
  Future<int> getAvailableRamBytes() async => capabilities.availableRamBytes;

  @override
  Future<int?> getFreeDiskSpaceBytes(String directoryPath) async => capabilities.freeDiskBytes;
}

class _InMemorySafeModeStore implements IGpuSafeModeStore {
  bool safeMode = false;
  String? reason;
  bool initStarted = false;

  @override
  Future<String?> consumeUncleanCrashIfAny() async => null;

  @override
  Future<void> enableSafeModeCpuOnly(String reason) async {
    safeMode = true;
    this.reason = reason;
  }

  @override
  Future<String?> getSafeModeReason() async => reason;

  @override
  Future<bool> isSafeModeCpuOnly() async => safeMode;

  @override
  Future<void> markGpuInitCompleted() async {
    initStarted = false;
  }

  @override
  Future<void> markGpuInitStarted() async {
    initStarted = true;
  }

  @override
  Future<void> clearSafeMode() async {
    safeMode = false;
    reason = null;
    initStarted = false;
  }
}

class _AcceleratorFakeLlamaBackend implements LlamaBackend, BackendAvailability, BackendRuntimeDiagnostics {
  final bool failOnNpuLoad;
  final List<ModelParams> recordedParams = [];
  bool _ready = false;
  String _backendName = 'CPU';
  int _gpuLayers = 0;
  int _ctxSize = 4096;

  _AcceleratorFakeLlamaBackend({this.failOnNpuLoad = false});

  @override
  bool get isReady => _ready;

  @override
  bool get supportsUrlLoading => false;

  @override
  Future<int> modelLoad(String path, ModelParams params) async {
    recordedParams.add(params);
    if (params.device == ComputeDevice.npu && failOnNpuLoad) {
      throw LlamaModelException('Simulated NPU dispatcher failure');
    }
    _ready = true;
    _ctxSize = params.contextSize;
    if (params.device == ComputeDevice.npu) {
      _backendName = path.endsWith('.litertlm') ? 'LiteRT-LM NPU' : 'OpenVINO NPU';
      _gpuLayers = params.gpuLayers;
    } else if (params.gpuLayers > 0 && params.device != ComputeDevice.cpu && params.preferredBackend != GpuBackend.cpu) {
      _backendName = params.preferredBackend == GpuBackend.auto ? 'Vulkan GPU' : params.preferredBackend.name.toUpperCase();
      _gpuLayers = params.gpuLayers;
    } else {
      _backendName = 'CPU';
      _gpuLayers = 0;
    }
    return 1;
  }

  @override
  Future<int> modelLoadFromUrl(String url, ModelParams params, {void Function(double progress)? onProgress}) {
    throw UnimplementedError();
  }

  @override
  Future<void> modelFree(int modelHandle) async {
    _ready = false;
  }

  @override
  Future<int> contextCreate(int modelHandle, ModelParams params) async {
    _ctxSize = params.contextSize;
    return 1;
  }

  @override
  Future<void> contextFree(int contextHandle) async {}

  @override
  Future<int> getContextSize(int contextHandle) async => _ctxSize;

  @override
  Stream<List<int>> generate(int contextHandle, String prompt, GenerationParams params, {List<LlamaContentPart>? parts}) async* {
    yield utf8.encode('Hello from ');
    yield utf8.encode(_backendName);
  }

  @override
  void cancelGeneration() {}

  @override
  Future<List<int>> tokenize(int modelHandle, String text, {bool addSpecial = true}) async => [1, 2, 3];

  @override
  Future<String> detokenize(int modelHandle, List<int> tokens, {bool special = false}) async => 'tok';

  @override
  Future<Map<String, String>> modelMetadata(int modelHandle) async => const {};

  @override
  Future<String> getBackendName() async => _backendName;

  @override
  Future<String> getAvailableBackends() async => 'CPU, Vulkan, OpenVINO, LiteRT-LM NPU';

  @override
  Future<int?> getResolvedGpuLayers() async => _gpuLayers;

  @override
  Future<bool> isGpuSupported() async => true;

  @override
  Future<void> setLogLevel(LlamaLogLevel level) async {}

  @override
  Future<void> dispose() async {
    _ready = false;
  }

  @override
  Future<({int total, int free})> getVramInfo() async => (total: 0, free: 0);

  @override
  Future<String> applyChatTemplate(
    int modelHandle,
    List<Map<String, dynamic>> messages, {
    String? customTemplate,
    bool addAssistant = true,
  }) async => messages.map((m) => '${m['role']}: ${m['content']}').join('\n');
}

class _FakeOnnxSession implements OrtSession {
  @override
  List<String> get inputNames => const ['input_ids'];

  @override
  List<String> get outputNames => const ['last_hidden_state'];

  @override
  Future<void> close() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeOnnxRuntime implements OnnxRuntime {
  final List<OrtProvider> providersToReport;
  final bool failAcceleratedSession;
  final List<List<OrtProvider>> recordedProviderLists = [];
  final List<Map<String, String>?> recordedSessionConfigs = [];

  _FakeOnnxRuntime({required this.providersToReport, this.failAcceleratedSession = false});

  @override
  Future<List<OrtProvider>> getAvailableProviders() async => providersToReport;

  @override
  Future<OrtSession> createSession(String modelPath, {OrtSessionOptions? options}) async {
    final requested = options?.providers ?? const <OrtProvider>[];
    recordedProviderLists.add(List<OrtProvider>.from(requested));
    recordedSessionConfigs.add(options?.sessionConfigs);
    final hasAccelerator = requested.any((p) => p != OrtProvider.CPU);
    if (hasAccelerator && failAcceleratedSession) {
      throw StateError('Simulated EP initialization failure');
    }
    return _FakeOnnxSession();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MemoryFsAdapter implements IFileSystemAdapter {
  final Map<String, Uint8List> files;
  _MemoryFsAdapter(this.files);

  @override
  Future<FolderAccessStatus> checkFolderAccess(DocumentLocator folderLocator) async => FolderAccessStatus.accessible;

  @override
  Future<FileAvailabilityStatus> checkFileAvailability(DocumentLocator documentLocator) async =>
      files.containsKey(documentLocator.rawValue) ? FileAvailabilityStatus.accessible : FileAvailabilityStatus.missing;

  @override
  Future<void> releaseFolderPermission(DocumentLocator folderLocator) async {}

  @override
  Stream<FileEntryMetadata> listFilesRecursively(DocumentLocator folderLocator, {List<FolderExclusion> exclusions = const []}) async* {}

  @override
  Future<FileEntryMetadata?> getFileMetadata(DocumentLocator documentLocator) async {
    final bytes = files[documentLocator.rawValue];
    if (bytes == null) return null;
    return FileEntryMetadata(
      locator: documentLocator,
      relativePath: p.basename(documentLocator.rawValue),
      fileName: p.basename(documentLocator.rawValue),
      mimeType: 'application/octet-stream',
      fileSize: bytes.length,
      lastModified: DateTime.utc(2026, 12, 8),
    );
  }

  @override
  Stream<List<int>> openReadStream(DocumentLocator documentLocator) async* {
    final bytes = files[documentLocator.rawValue];
    if (bytes != null) yield bytes;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LiteRtLmInspector & ModelFormat.litertlm', () {
    test('inspects valid LITERTLM magic header and infers metadata from filename', () async {
      final inspector = const LiteRtLmInspector();
      final meta = await inspector.inspectBytes(
        _buildFakeLiteRtLm(),
        fileName: 'gemma-3-1b-it-int4.litertlm',
        totalFileSizeBytes: 512 * 1024 * 1024,
      );

      expect(ModelFormat.litertlm.isChatLlmFormat, isTrue);
      expect(ModelFormat.gguf.isChatLlmFormat, isTrue);
      expect(ModelFormat.onnx.isChatLlmFormat, isFalse);
      expect(ModelFormat.litertlm.displayLabel, 'LiteRT-LM');

      expect(meta.architecture, 'gemma');
      expect(meta.quantization, 'INT4');
      expect(meta.sizeLabel, '1B');
      expect(meta.fileSizeBytes, 512 * 1024 * 1024);
      expect(meta.hasChatTemplate, isTrue);
    });

    test('rejects HTML, GGUF, ONNX, and truncated payloads with ModelCompatibilityException', () async {
      const inspector = LiteRtLmInspector();

      await expectLater(
        inspector.inspectBytes(Uint8List.fromList(utf8.encode('<!DOCTYPE html><html>error</html>')), fileName: 'bad.litertlm'),
        throwsA(isA<ModelCompatibilityException>()),
      );
      await expectLater(
        inspector.inspectBytes(Uint8List.fromList([0x47, 0x47, 0x55, 0x46, ...List<int>.filled(24, 0)]), fileName: 'wrong.litertlm'),
        throwsA(isA<ModelCompatibilityException>().having((e) => e.message, 'message', contains('GGUF'))),
      );
      await expectLater(
        inspector.inspectBytes(Uint8List.fromList(List<int>.filled(32, 0x11)), fileName: 'model.onnx'),
        throwsA(isA<ModelCompatibilityException>().having((e) => e.message, 'message', contains('ONNX'))),
      );
      await expectLater(
        inspector.inspectBytes(Uint8List.fromList([0x4C, 0x49, 0x54, 0x45]), fileName: 'tiny.litertlm'),
        throwsA(isA<ModelCompatibilityException>()),
      );
    });
  });

  group('LocalModelConfig compute device presets & HardwareCapabilities NPU', () {
    test('serializes computeDevice cleanly and defaults missing legacy key to auto', () {
      const cfg = LocalModelConfig(
        preset: LocalModelPreset.highPerformance,
        computeDevice: LocalComputeDevice.npu,
        contextSize: 8192,
        cpuThreads: 6,
      );
      final parsed = LocalModelConfig.tryParseJsonString(cfg.toJsonString());
      expect(parsed, equals(cfg));
      expect(parsed!.computeDevice, LocalComputeDevice.npu);

      final legacyParsed = LocalModelConfig.tryParseJsonString(
        '{"preset":"balanced","contextSize":4096,"cpuThreads":4,"batchSize":256,"temperature":0.7,"topP":0.9,"maxOutputTokens":1024,"gpuOffloadLayers":0,"preferredGpuBackend":"none"}',
      );
      expect(legacyParsed, isNotNull);
      expect(legacyParsed!.computeDevice, LocalComputeDevice.auto);
      expect(cfg.forceCpuOnly().computeDevice, LocalComputeDevice.cpu);
    });

    test('HardwareCapabilities resolves preferred NPU by model format and GPU backend priority', () {
      final caps = HardwareCapabilities(
        totalRamBytes: 16 * 1024 * 1024 * 1024,
        availableRamBytes: 10 * 1024 * 1024 * 1024,
        cpuCores: 8,
        cpuArchitecture: 'arm64',
        gpuBackends: const [
          GpuBackendInfo(type: GpuBackendType.opencl, deviceName: 'Android OpenCL', isAvailable: true),
          GpuBackendInfo(type: GpuBackendType.vulkan, deviceName: 'Android Vulkan', isAvailable: true),
        ],
        npuBackends: const [
          NpuBackendInfo(
            type: NpuBackendType.liteRtLmDispatch,
            deviceName: 'Qualcomm NPU (LiteRT-LM)',
            vendor: 'Qualcomm',
            isAvailable: true,
            supportedFormats: {ModelFormat.litertlm},
          ),
          NpuBackendInfo(
            type: NpuBackendType.hexagon,
            deviceName: 'Hexagon HTP',
            vendor: 'Qualcomm',
            isAvailable: true,
            supportedFormats: {ModelFormat.gguf},
          ),
        ],
        platformSummary: 'Android arm64',
        detectedAt: DateTime.utc(2026, 12, 8),
      );

      expect(caps.preferredGpuBackend?.type, GpuBackendType.vulkan);
      expect(caps.hasNpuAcceleration, isTrue);
      expect(caps.preferredNpuForFormat(ModelFormat.litertlm)?.type, NpuBackendType.liteRtLmDispatch);
      expect(caps.preferredNpuForFormat(ModelFormat.gguf)?.type, NpuBackendType.hexagon);
      expect(caps.preferredNpuForFormat(ModelFormat.onnx), isNull);

      final highPerfLiteRt = LocalModelConfig.forPreset(
        LocalModelPreset.highPerformance,
        hardware: caps,
        format: ModelFormat.litertlm,
        isMobile: true,
      );
      expect(highPerfLiteRt.computeDevice, LocalComputeDevice.npu);
    });
  });

  group('AndroidHardwareDetector & DesktopHardwareDetector GPU/NPU probes', () {
    test('AndroidHardwareDetector aggregates Vulkan, OpenCL, LiteRT-LM NPU, Hexagon, and ONNX EPs', () async {
      const channel = MethodChannel('dev.folioagent.app/hardware.test');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'getHardwareCapabilities');
        return <String, dynamic>{
          'totalRamBytes': 12 * 1024 * 1024 * 1024,
          'availableRamBytes': 7 * 1024 * 1024 * 1024,
          'freeDiskBytes': 40 * 1024 * 1024 * 1024,
          'cpuCores': 8,
          'cpuArchitecture': 'arm64',
          'simdFeatures': ['NEON'],
          'vulkanSupported': true,
          'vulkanVersion': '1.3',
          'openClSupported': true,
          'fastRpcSupported': true,
          'socManufacturer': 'Qualcomm',
          'socModel': 'SM8650',
        };
      });
      addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

      final detector = AndroidHardwareDetector(
        channel: channel,
        probeLiteRtLmNpu: ({String? dispatchLibDir}) async =>
            LiteRtLmNpuDispatchReport(status: LiteRtLmNpuDispatchStatus.available, vendor: LiteRtLmNpuVendor.qualcomm),
        probeHexagon: ({String? hexagonAssetsDir, String? manifestPath}) async =>
            LlamaCppHexagonReport(status: LlamaCppHexagonStatus.available, deviceName: 'HTP0', hasFastRpc: true, hasHostModule: true),
        probeOnnxProviders: () async => const ['QNN', 'NNAPI', 'CPU'],
      );

      final caps = await detector.detect();
      expect(caps.gpuBackends.map((g) => g.type), containsAll([GpuBackendType.vulkan, GpuBackendType.opencl]));
      expect(caps.preferredGpuBackend?.type, GpuBackendType.vulkan);
      expect(caps.hasNpuForFormat(ModelFormat.litertlm), isTrue);
      expect(caps.hasNpuForFormat(ModelFormat.gguf), isTrue);
      expect(caps.hasNpuForFormat(ModelFormat.onnx), isTrue);
      expect(caps.onnxExecutionProviders, const ['QNN', 'NNAPI', 'CPU']);
      expect(caps.platformSummary, contains('SM8650'));
    });

    test('DesktopHardwareDetector captures OpenVINO NPU availability and permission diagnostics on Linux', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final detectorAvailable = DesktopHardwareDetector(
        probeOpenVino: ({String? sidecarDir, String? cacheDir}) async =>
            const LlamaCppOpenVinoReport(status: LlamaCppOpenVinoStatus.available, deviceDescription: 'Intel Core Ultra NPU'),
        probeOnnxProviders: () async => const ['OPEN_VINO', 'CPU'],
      );
      final capsAvailable = await detectorAvailable.detect();
      if (Platform.isLinux) {
        expect(capsAvailable.hasNpuForFormat(ModelFormat.gguf), isTrue);
        expect(capsAvailable.preferredNpuForFormat(ModelFormat.gguf)?.deviceName, 'Intel Core Ultra NPU');
        expect(capsAvailable.onnxExecutionProviders, const ['OPEN_VINO', 'CPU']);
      }

      final detectorDenied = DesktopHardwareDetector(
        probeOpenVino: ({String? sidecarDir, String? cacheDir}) async => const LlamaCppOpenVinoReport(
          status: LlamaCppOpenVinoStatus.deviceAccessDenied,
          unsupportedReason: 'Grant render/accel group permissions to /dev/accel/accel0.',
        ),
      );
      final capsDenied = await detectorDenied.detect();
      if (Platform.isLinux) {
        expect(capsDenied.hasNpuForFormat(ModelFormat.gguf), isFalse);
        expect(capsDenied.npuBackends.single.isAvailable, isFalse);
        expect(capsDenied.npuBackends.single.unavailableReason, contains('/dev/accel/accel0'));
      }
    });
  });

  group('FlutterOnnxRuntimeBackend EP prioritization & CPU fallback', () {
    test('restricts Android ONNX sessions to CPU and disables KleidiAI', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final tempDir = await Directory.systemTemp.createTemp('folio_onnx_android_test_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final dummyOnnx = File(p.join(tempDir.path, 'model.onnx'))..writeAsBytesSync(List<int>.filled(64, 1));

      final runtime = _FakeOnnxRuntime(providersToReport: const [OrtProvider.CPU, OrtProvider.NNAPI, OrtProvider.QNN, OrtProvider.XNNPACK]);
      final backend = FlutterOnnxRuntimeBackend(runtime: runtime);

      expect(await backend.getAvailableExecutionProviders(), const ['CPU']);

      final session = await backend.openSession(dummyOnnx.path);
      expect(runtime.recordedProviderLists, const [
        [OrtProvider.CPU],
      ]);
      expect(runtime.recordedSessionConfigs, const [
        {'mlas.disable_kleidiai': '1'},
      ]);
      await session.close();
    });

    test('selects NPU/GPU execution providers first and falls back to CPU on init failure', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final prioritized = FlutterOnnxRuntimeBackend.prioritizeProviders(const [
        OrtProvider.CPU,
        OrtProvider.XNNPACK,
        OrtProvider.CUDA,
        OrtProvider.QNN,
        OrtProvider.NNAPI,
      ]);
      expect(prioritized, const [OrtProvider.QNN, OrtProvider.CUDA, OrtProvider.NNAPI, OrtProvider.XNNPACK, OrtProvider.CPU]);

      final tempDir = await Directory.systemTemp.createTemp('folio_onnx_ep_test_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final dummyOnnx = File(p.join(tempDir.path, 'model.onnx'))..writeAsBytesSync(List<int>.filled(64, 1));

      final fakeRuntime = _FakeOnnxRuntime(
        providersToReport: const [OrtProvider.CPU, OrtProvider.QNN, OrtProvider.NNAPI],
        failAcceleratedSession: true,
      );
      final backend = FlutterOnnxRuntimeBackend(runtime: fakeRuntime);

      expect(await backend.getAvailableExecutionProviders(), const ['QNN', 'NNAPI', 'CPU']);

      final session = await backend.openSession(dummyOnnx.path);
      expect(session.inputNames, const ['input_ids']);
      expect(fakeRuntime.recordedProviderLists.length, 2);
      expect(fakeRuntime.recordedProviderLists[0], const [OrtProvider.QNN, OrtProvider.NNAPI, OrtProvider.CPU]);
      expect(fakeRuntime.recordedProviderLists[1], const [OrtProvider.CPU]);
      await session.close();
    });
  });

  group('LlamadartLocalRuntime LiteRT-LM & NPU/GPU dispatch', () {
    late Directory tempRoot;
    late File litertFile;
    late File ggufFile;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('folio_litert_rt_');
      litertFile = File(p.join(tempRoot.path, 'gemma-3-1b-int4.litertlm'))..writeAsBytesSync(_buildFakeLiteRtLm());
      ggufFile = File(p.join(tempRoot.path, 'qwen.gguf'))
        ..writeAsBytesSync([0x47, 0x47, 0x55, 0x46, 3, 0, 0, 0, ...List<int>.filled(64, 0)]);
    });

    tearDown(() async {
      if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
    });

    test('loads .litertlm via LiteRtLmModelParams on ComputeDevice.npu and streams output', () async {
      final backend = _AcceleratorFakeLlamaBackend();
      final caps = HardwareCapabilities(
        totalRamBytes: 16 * 1024 * 1024 * 1024,
        availableRamBytes: 10 * 1024 * 1024 * 1024,
        cpuCores: 8,
        cpuArchitecture: 'arm64',
        npuBackends: const [
          NpuBackendInfo(
            type: NpuBackendType.liteRtLmDispatch,
            deviceName: 'Qualcomm NPU',
            vendor: 'Qualcomm',
            isAvailable: true,
            supportedFormats: {ModelFormat.litertlm},
          ),
        ],
        platformSummary: 'Android arm64',
        detectedAt: DateTime.utc(2026, 12, 8),
      );

      final runtime = LlamadartLocalRuntime(
        hardwareDetector: _FakeHardwareDetector(caps),
        gpuSafeModeStore: _InMemorySafeModeStore(),
        backendFactory: () => backend,
        isMobile: true,
        cacheRootProvider: () async => tempRoot,
      );
      addTearDown(runtime.dispose);

      final asset = ModelAsset(
        id: 'gemma-litertlm',
        name: 'Gemma 3 1B LiteRT-LM',
        role: ModelRole.chatLlm,
        format: ModelFormat.litertlm,
        modelPath: litertFile.path,
        modelSize: await litertFile.length(),
        modelArchitecture: 'gemma',
        installedAt: DateTime.utc(2026, 12, 8),
      );
      const cfg = LocalModelConfig(
        preset: LocalModelPreset.highPerformance,
        computeDevice: LocalComputeDevice.npu,
        contextSize: 4096,
        cpuThreads: 4,
      );

      await runtime.loadModel(asset: asset, config: cfg, metadata: await const LiteRtLmInspector().inspectFile(litertFile));

      expect(backend.recordedParams.single, isA<LiteRtLmModelParams>());
      expect(backend.recordedParams.single.device, ComputeDevice.npu);
      expect(backend.recordedParams.single.preferredBackend, GpuBackend.auto);
      expect(runtime.currentState.activeRuntimeName, 'LiteRT-LM');
      expect(runtime.currentState.activeNpuBackend, NpuBackendType.liteRtLmDispatch);
      expect(runtime.currentState.usedCpuFallback, isFalse);

      final output = await runtime
          .generateStream(
            messages: const [ChatMessagePayload(role: ChatMessageRole.user, content: 'Hi')],
            config: cfg,
          )
          .map((e) => e.textDelta)
          .join();
      expect(output, 'Hello from LiteRT-LM NPU');
    });

    test('falls back safely to CPU when NPU fails or GGUF GPU fails', () async {
      final safeMode = _InMemorySafeModeStore();
      final backend = _AcceleratorFakeLlamaBackend(failOnNpuLoad: true);
      final caps = HardwareCapabilities(
        totalRamBytes: 16 * 1024 * 1024 * 1024,
        availableRamBytes: 10 * 1024 * 1024 * 1024,
        cpuCores: 8,
        cpuArchitecture: 'arm64',
        gpuBackends: const [GpuBackendInfo(type: GpuBackendType.vulkan, deviceName: 'Vulkan', isAvailable: true)],
        npuBackends: const [
          NpuBackendInfo(
            type: NpuBackendType.liteRtLmDispatch,
            deviceName: 'Qualcomm NPU',
            isAvailable: true,
            supportedFormats: {ModelFormat.litertlm},
          ),
        ],
        platformSummary: 'Android arm64',
        detectedAt: DateTime.utc(2026, 12, 8),
      );

      final warnings = <String>[];
      final runtime = LlamadartLocalRuntime(
        hardwareDetector: _FakeHardwareDetector(caps),
        gpuSafeModeStore: safeMode,
        backendFactory: () => backend,
        isMobile: true,
        onCpuFallbackWarning: warnings.add,
      );
      addTearDown(runtime.dispose);

      final asset = ModelAsset(
        id: 'gemma-litertlm-fallback',
        name: 'Gemma Fallback',
        role: ModelRole.chatLlm,
        format: ModelFormat.litertlm,
        modelPath: litertFile.path,
        modelSize: await litertFile.length(),
        modelArchitecture: 'gemma',
        installedAt: DateTime.utc(2026, 12, 8),
      );
      const cfg = LocalModelConfig(computeDevice: LocalComputeDevice.npu, contextSize: 4096, cpuThreads: 4);

      await runtime.loadModel(asset: asset, config: cfg, metadata: await const LiteRtLmInspector().inspectFile(litertFile));

      expect(backend.recordedParams.length, 2);
      expect(backend.recordedParams[0].device, ComputeDevice.npu);
      expect(backend.recordedParams[1].device, ComputeDevice.cpu);
      expect(runtime.currentState.usedCpuFallback, isTrue);
      expect(safeMode.safeMode, isTrue);
      expect(warnings.single, contains('NPU initialization failed'));

      await runtime.unloadModel();
      await safeMode.clearSafeMode();

      final ggufAsset = ModelAsset(
        id: 'qwen-gpu',
        name: 'Qwen GPU',
        role: ModelRole.chatLlm,
        format: ModelFormat.gguf,
        modelPath: ggufFile.path,
        modelSize: await ggufFile.length(),
        modelArchitecture: 'qwen2',
        installedAt: DateTime.utc(2026, 12, 8),
      );
      const gpuCfg = LocalModelConfig(
        computeDevice: LocalComputeDevice.gpu,
        preferredGpuBackend: GpuBackendType.vulkan,
        gpuOffloadLayers: 16,
        contextSize: 4096,
      );
      await runtime.loadModel(
        asset: ggufAsset,
        config: gpuCfg,
        metadata: const GgufModelMetadata(
          ggufVersion: 3,
          tensorCount: 1,
          kvCount: 0,
          architecture: 'qwen2',
          quantization: 'Q4_K_M',
          fileSizeBytes: 72,
        ),
      );
      expect(backend.recordedParams.last, isA<LlamaCppModelParams>());
      expect(backend.recordedParams.last.device, ComputeDevice.gpu);
      expect(backend.recordedParams.last.preferredBackend, GpuBackend.vulkan);
    });
  });

  group('LocalLlmModelManager .litertlm import & validation', () {
    test('imports and validates .litertlm offline cleanly', () async {
      final db = FolioDatabase.inMemory();
      final repo = DriftModelRepository(db);
      final tempRoot = await Directory.systemTemp.createTemp('folio_litert_mgr_');
      addTearDown(() async {
        await db.close();
        if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
      });

      final bytes = _buildFakeLiteRtLm(totalLength: 128);
      final expectedSha = sha256.convert(bytes).toString().toLowerCase();
      final fs = _MemoryFsAdapter({'/sdcard/gemma-3-1b-int4.litertlm': bytes});
      final manager = LocalLlmModelManager(
        modelRepository: repo,
        fileSystem: fs,
        hardwareDetector: _FakeHardwareDetector(
          HardwareCapabilities(
            totalRamBytes: 16 * 1024 * 1024 * 1024,
            availableRamBytes: 8 * 1024 * 1024 * 1024,
            freeDiskBytes: 20 * 1024 * 1024 * 1024,
            cpuCores: 8,
            cpuArchitecture: 'arm64',
            platformSummary: 'Android arm64',
            detectedAt: DateTime.utc(2026, 12, 8),
          ),
        ),
        storageRootProvider: () async => tempRoot,
        gpuSafeModeStore: _InMemorySafeModeStore(),
        isMobile: true,
      );
      addTearDown(manager.dispose);

      final asset = await manager.importLocalChatModel(
        LocalGgufImportRequest(
          displayName: 'Gemma 3 1B NPU',
          ggufLocator: DocumentLocator.nativePath('/sdcard/gemma-3-1b-int4.litertlm'),
          fileName: 'gemma-3-1b-int4.litertlm',
          expectedSha256: expectedSha,
          setAsActive: true,
        ),
      );

      expect(asset.format, ModelFormat.litertlm);
      expect(asset.modelPath, '/sdcard/gemma-3-1b-int4.litertlm');
      expect(asset.quantization, 'INT4');
      expect(asset.modelArchitecture, 'gemma');

      final validation = await manager.validateInstalledModel(asset);
      expect(validation.isValid, isTrue);
      expect(validation.message, contains('LiteRT-LM'));
    });
  });
}
