import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_conversation_repository.dart';
import 'package:folio_agent/data/repositories/drift_model_repository.dart';
import 'package:folio_agent/data/repositories/drift_provider_repository.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/globals.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/services/ai/ai.dart';
import 'package:folio_agent/services/models/inspectors/gguf_inspector.dart';
import 'package:folio_agent/services/models/managers/local_llm_model_manager.dart';
import 'package:folio_agent/services/platform/desktop/desktop_hardware_detector.dart';
import 'package:folio_agent/services/platform/runtimes/llama/gpu_safe_mode_store.dart';
import 'package:folio_agent/services/platform/runtimes/llama/llamadart_local_runtime.dart';
import 'package:llamadart/llamadart.dart' show ComputeDevice, GpuBackend;
import 'package:path/path.dart' as p;

import '../helpers/gguf_fixture_builder.dart';

class _InMemoryFs implements IFileSystemAdapter {
  final Map<String, Uint8List> files;

  _InMemoryFs(this.files);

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
      lastModified: DateTime.utc(2026, 7, 1),
    );
  }

  @override
  Stream<List<int>> openReadStream(DocumentLocator documentLocator) async* {
    final bytes = files[documentLocator.rawValue];
    if (bytes != null) yield bytes;
  }
}

class _FakeSecureStorage implements ISecureStorage {
  @override
  String get backendName => 'Test Keyring';

  @override
  Future<SecureStorageStatus> checkAvailability() async => const SecureStorageStatus(isAvailable: true, backendName: 'Test Keyring');

  @override
  Future<bool> containsSecret({required String key}) async => false;

  @override
  Future<void> deleteAllSecrets() async {}

  @override
  Future<void> deleteSecret({required String key}) async {}

  @override
  Future<String?> readSecret({required String key}) async => null;

  @override
  Future<void> writeSecret({required String key, required String value}) async {}
}

/// Scriptable [HttpClientAdapter] supporting HTTP 200 & 206 Range downloads with
/// controllable mid-stream pause triggers for resumable GGUF download tests.
class _RangeStreamingAdapter implements HttpClientAdapter {
  final Uint8List payload;
  final int? pauseAfterBytesOnFirstRequest;
  final List<String?> capturedRangeHeaders = [];
  int _requestCount = 0;

  _RangeStreamingAdapter({required this.payload, this.pauseAfterBytesOnFirstRequest});

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    _requestCount += 1;
    final rangeHeader = options.headers['Range']?.toString();
    capturedRangeHeaders.add(rangeHeader);

    var start = 0;
    var statusCode = 200;
    if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
      final rawStart = rangeHeader.substring('bytes='.length).split('-').first;
      start = int.tryParse(rawStart) ?? 0;
      statusCode = 206;
    }

    final slice = Uint8List.sublistView(payload, start);
    late final StreamController<Uint8List> controller;
    controller = StreamController<Uint8List>(
      onListen: () {
        unawaited(() async {
          final chunkLimit = (_requestCount == 1 && pauseAfterBytesOnFirstRequest != null)
              ? pauseAfterBytesOnFirstRequest!.clamp(1, slice.length)
              : slice.length;

          if (!controller.isClosed) {
            controller.add(Uint8List.sublistView(slice, 0, chunkLimit));
          }

          if (_requestCount == 1 && pauseAfterBytesOnFirstRequest != null) {
            await cancelFuture;
            if (!controller.isClosed) await controller.close();
            return;
          }

          if (!controller.isClosed) await controller.close();
        }());
      },
    );

    return ResponseBody(
      controller.stream,
      statusCode,
      headers: {
        Headers.contentLengthHeader: ['${slice.length}'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  group('GGUF binary header inspector', () {
    const inspector = GgufInspector();

    test('parses valid GGUF v3 header, extracts architecture/quant/context/geometry, and skips tokenizer arrays cleanly', () async {
      final bytes = Phase7GgufFixtureBuilder.buildGguf(
        version: 3,
        architecture: 'qwen2',
        name: 'Qwen2.5 3B Instruct',
        fileTypeId: 15, // Q4_K_M
        contextLength: 32768,
        blockCount: 36,
        embeddingLength: 2048,
        headCount: 16,
        headCountKv: 2,
        sizeLabel: '3B',
        license: 'Apache-2.0',
        sampleTokens: List<String>.generate(256, (i) => 'tok_$i'),
      );

      final meta = await inspector.inspectBytes(
        bytes,
        fileName: 'qwen2.5-3b-instruct-q4_k_m.gguf',
        totalFileSizeBytes: 2 * 1024 * 1024 * 1024,
      );

      expect(meta.ggufVersion, 3);
      expect(meta.architecture, 'qwen2');
      expect(meta.modelName, 'Qwen2.5 3B Instruct');
      expect(meta.quantization, 'Q4_K_M');
      expect(meta.fileTypeId, 15);
      expect(meta.maxContextLength, 32768);
      expect(meta.blockCount, 36);
      expect(meta.embeddingLength, 2048);
      expect(meta.headCount, 16);
      expect(meta.headCountKv, 2);
      expect(meta.sizeLabel, '3B');
      expect(meta.license, 'Apache-2.0');
      expect(meta.hasChatTemplate, isTrue);

      // KV cache & RAM estimate scale sensibly with context length.
      final ram2k = meta.estimateRamBytes(contextLength: 2048);
      final ram8k = meta.estimateRamBytes(contextLength: 8192);
      expect(ram2k, greaterThan(2 * 1024 * 1024 * 1024));
      expect(ram8k, greaterThan(ram2k));

      // JSON round-trip preserves all geometry fields.
      final roundTrip = GgufModelMetadata.fromJsonString(meta.toJsonString());
      expect(roundTrip, isNotNull);
      expect(roundTrip!.architecture, 'qwen2');
      expect(roundTrip.blockCount, 36);
      expect(roundTrip.headCountKv, 2);
      expect(roundTrip.hasChatTemplate, isTrue);
    });

    test('rejects HTML pages, ONNX binaries, truncated headers, and unsupported GGUF versions with ModelCompatibilityException', () async {
      final htmlBytes = Uint8List.fromList(utf8.encode('<!DOCTYPE html><html><body>404 Not Found</body></html>'));
      await expectLater(
        inspector.inspectBytes(htmlBytes, fileName: 'bad.gguf'),
        throwsA(isA<ModelCompatibilityException>().having((e) => e.message, 'message', contains('HTML'))),
      );

      final onnxBytes = Uint8List.fromList([0x08, 0x07, 0x12, 0x06, ...List<int>.filled(40, 0x1A)]);
      await expectLater(
        inspector.inspectBytes(onnxBytes, fileName: 'embed.onnx'),
        throwsA(isA<ModelCompatibilityException>().having((e) => e.message, 'message', contains('ONNX'))),
      );

      final v1Bytes = Phase7GgufFixtureBuilder.buildGguf(version: 1);
      await expectLater(
        inspector.inspectBytes(v1Bytes, fileName: 'legacy.gguf'),
        throwsA(isA<ModelCompatibilityException>().having((e) => e.message, 'message', contains('version 1'))),
      );

      final truncated = Uint8List.sublistView(Phase7GgufFixtureBuilder.buildGguf(), 0, 28);
      await expectLater(inspector.inspectBytes(truncated, fileName: 'trunc.gguf'), throwsA(isA<ModelCompatibilityException>()));
    });
  });

  group('Hardware parsers & ModelMemoryGuard + Presets', () {
    test('parses Linux /proc/meminfo, /proc/cpuinfo SIMD flags, and POSIX df output accurately', () {
      const meminfo = '''
MemTotal:       16384000 kB
MemFree:         2048000 kB
MemAvailable:   10240000 kB
Buffers:          512000 kB
Cached:          4096000 kB
''';
      final mem = DesktopHardwareDetector.parseLinuxMeminfo(meminfo);
      expect(mem.totalBytes, 16384000 * 1024);
      expect(mem.availableBytes, 10240000 * 1024);

      const x64CpuInfo = 'processor\t: 0\nflags\t\t: fpu sse4_2 avx avx2 fma f16c\n';
      final x64 = DesktopHardwareDetector.parseLinuxCpuinfo(x64CpuInfo, fallbackArch: 'x64');
      expect(x64.architecture, 'x64');
      expect(x64.simdFeatures, containsAll(['AVX2', 'FMA', 'F16C']));

      const armCpuInfo = 'processor\t: 0\nFeatures\t: fp asimd asimddp i8mm\n';
      final arm = DesktopHardwareDetector.parseLinuxCpuinfo(armCpuInfo, fallbackArch: 'x64');
      expect(arm.architecture, 'arm64');
      expect(arm.simdFeatures, containsAll(['NEON', 'DotProd', 'I8MM']));

      const dfOut = 'Filesystem 1024-blocks Used Available Capacity Mounted on\n/dev/nvme0n1p2 500000000 100000000 400000000 20% /\n';
      expect(DesktopHardwareDetector.parseDfFreeBytes(dfOut), 400000000 * 1024);
    });

    test('blocks oversized models with InsufficientMemoryException & smaller quantization guidance before load', () {
      final lowRamPhone = HardwareCapabilities(
        totalRamBytes: 4 * 1024 * 1024 * 1024,
        availableRamBytes: 2 * 1024 * 1024 * 1024,
        freeDiskBytes: 500 * 1024 * 1024, // 500 MB free
        cpuCores: 8,
        cpuArchitecture: 'arm64',
        simdFeatures: const ['NEON'],
        isLowMemoryDevice: true,
        platformSummary: 'Android (arm64) · 8 cores',
        detectedAt: DateTime.utc(2026, 7, 1),
      );

      final bigMeta = const GgufModelMetadata(
        ggufVersion: 3,
        tensorCount: 291,
        kvCount: 25,
        architecture: 'qwen2',
        quantization: 'Q8_0',
        fileSizeBytes: 7 * 1024 * 1024 * 1024,
        maxContextLength: 32768,
        blockCount: 28,
        embeddingLength: 3584,
        headCount: 28,
        headCountKv: 4,
      );

      expect(
        () => ModelMemoryGuard.assertCanLoad(
          hardware: lowRamPhone,
          modelName: 'Qwen 7B Q8_0',
          fileSizeBytes: bigMeta.fileSizeBytes,
          metadata: bigMeta,
          contextLength: 4096,
          isMobile: true,
        ),
        throwsA(
          isA<InsufficientMemoryException>()
              .having((e) => e.requiredBytes, 'requiredBytes', greaterThan(lowRamPhone.availableRamBytes))
              .having((e) => e.message, 'message', contains('Q4_K_M')),
        ),
      );

      // Disk space guardrail blocks 2 GB download when only 500 MB free.
      expect(
        () => ModelMemoryGuard.assertSufficientDiskSpace(
          hardware: lowRamPhone,
          requiredBytes: 2 * 1024 * 1024 * 1024,
          modelName: 'Llama 3.2 3B',
        ),
        throwsA(isA<StorageAccessException>()),
      );
    });

    test('computes safe platform presets (Low memory, Balanced, High performance) and serializes cleanly', () {
      final desktopHw = HardwareCapabilities(
        totalRamBytes: 16 * 1024 * 1024 * 1024,
        availableRamBytes: 12 * 1024 * 1024 * 1024,
        freeDiskBytes: 80 * 1024 * 1024 * 1024,
        cpuCores: 12,
        cpuArchitecture: 'x64',
        simdFeatures: const ['AVX2', 'FMA'],
        gpuBackends: const [GpuBackendInfo(type: GpuBackendType.vulkan, deviceName: 'AMD Vulkan', isDiscrete: true)],
        platformSummary: 'Linux (x64) · 12 cores',
        detectedAt: DateTime.utc(2026, 7, 1),
      );

      const meta = GgufModelMetadata(
        ggufVersion: 3,
        tensorCount: 100,
        kvCount: 20,
        architecture: 'llama',
        quantization: 'Q4_K_M',
        fileSizeBytes: 2 * 1024 * 1024 * 1024,
        maxContextLength: 4096,
        blockCount: 28,
      );

      final lowMem = LocalModelConfig.forPreset(LocalModelPreset.lowMemory, hardware: desktopHw, metadata: meta);
      final balanced = LocalModelConfig.forPreset(LocalModelPreset.balanced, hardware: desktopHw, metadata: meta);
      final highPerf = LocalModelConfig.forPreset(LocalModelPreset.highPerformance, hardware: desktopHw, metadata: meta);
      final safeModeHigh = LocalModelConfig.forPreset(
        LocalModelPreset.highPerformance,
        hardware: desktopHw,
        metadata: meta,
        gpuSafeModeCpuOnly: true,
      );

      expect(lowMem.gpuOffloadLayers, 0);
      expect(lowMem.contextSize, 2048);
      expect(balanced.gpuOffloadLayers, greaterThan(0));
      expect(balanced.preferredGpuBackend, GpuBackendType.vulkan);
      expect(highPerf.gpuOffloadLayers, 28);
      expect(highPerf.contextSize, 4096); // Clamped to model maxContextLength!
      expect(safeModeHigh.gpuOffloadLayers, 0); // Safe mode forces CPU!

      final parsed = LocalModelConfig.fromJsonString(balanced.toJsonString());
      expect(parsed, equals(balanced));
    });
  });

  group('LlamadartLocalRuntime & InAppLlamaChatProvider (streaming, cancel, CPU fallback, safe-mode, memory pressure)', () {
    late Directory tempDir;
    late File smallGgufFile;
    late ModelAsset smallAsset;

    setUp(() async {
      Globals.resetForTesting();
      tempDir = await Directory.systemTemp.createTemp('folio_gguf_rt_');
      smallGgufFile = File(p.join(tempDir.path, 'qwen_tiny_q4_k_m.gguf'));
      await smallGgufFile.writeAsBytes(Phase7GgufFixtureBuilder.buildGguf(blockCount: 16, contextLength: 8192));
      smallAsset = ModelAsset(
        id: 'local-qwen-tiny',
        name: 'Qwen Tiny Q4_K_M',
        role: ModelRole.chatLlm,
        format: ModelFormat.gguf,
        modelPath: smallGgufFile.path,
        modelSize: await smallGgufFile.length(),
        modelArchitecture: 'qwen2',
        quantization: 'Q4_K_M',
        installedAt: DateTime.utc(2026, 7, 1),
      );
    });

    tearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test(
      'streams tokens, supports mid-stream cancel, handles memory pressure unload, and warns without blocking oversized models',
      () async {
        final gate = Completer<void>();
        final fakeBackend = FakeLlamaBackend(streamedChunks: const ['First ', 'second ', 'third'], holdStreamGate: gate);
        final memoryWarnings = <String>[];
        final hw = FakeHardwareDetector(
          HardwareCapabilities(
            totalRamBytes: 16 * 1024 * 1024 * 1024,
            availableRamBytes: 10 * 1024 * 1024 * 1024,
            cpuCores: 8,
            cpuArchitecture: 'x64',
            platformSummary: 'Linux x64',
            detectedAt: DateTime.utc(2026, 7, 1),
          ),
        );
        final runtime = LlamadartLocalRuntime(
          hardwareDetector: hw,
          gpuSafeModeStore: InMemoryGpuSafeModeStore(),
          backendFactory: () => fakeBackend,
          isMobile: false,
          onMemoryWarning: memoryWarnings.add,
        );
        addTearDown(runtime.dispose);

        // 1. Load on CPU & stream with mid-stream cancellation.
        const cfg = LocalModelConfig(contextSize: 4096, cpuThreads: 4, batchSize: 256, maxOutputTokens: 256, gpuOffloadLayers: 0);
        await runtime.loadModel(asset: smallAsset, config: cfg);
        expect(runtime.isModelLoaded, isTrue);
        expect(runtime.currentState.activeBackendName, 'CPU');

        final cancelToken = ChatCancellationToken();
        final deltas = <String>[];
        String? finishReason;

        await for (final ev in runtime.generateStream(
          messages: const [ChatMessagePayload(role: ChatMessageRole.user, content: 'Hello offline')],
          config: cfg,
          cancelToken: cancelToken,
        )) {
          if (ev.textDelta.isNotEmpty) {
            deltas.add(ev.textDelta);
            cancelToken.cancel();
          }
          if (ev.isDone) finishReason = ev.finishReason;
        }

        expect(deltas, hasLength(1));
        expect(deltas.single.trim(), 'First');
        expect(finishReason, 'cancelled');
        expect(fakeBackend.cancelCalls, greaterThanOrEqualTo(1));

        // 2. OS memory pressure cleanly unloads the loaded model!
        await runtime.handleMemoryPressure();
        expect(runtime.isModelLoaded, isFalse);
        expect(runtime.currentState.status, LocalRuntimeStatus.unloaded);
        expect(fakeBackend.modelFreeCount, 1);

        // 3. Oversized model emits a memory warning but still proceeds to load!
        hw.capabilities = hw.capabilities.copyWith(totalRamBytes: 256 * 1024 * 1024, availableRamBytes: 100 * 1024 * 1024);
        final callsBefore = fakeBackend.recordedLoadParams.length;
        await runtime.loadModel(asset: smallAsset, config: cfg);
        expect(runtime.isModelLoaded, isTrue);
        expect(fakeBackend.recordedLoadParams.length, callsBefore + 1);
        expect(runtime.currentState.memoryWarning, isNotNull);
        expect(memoryWarnings, hasLength(1));
      },
    );

    test('automatically falls back to CPU when GPU init fails and recovers unclean GPU crash sentinel on startup', () async {
      final warnings = <String>[];
      final safeStore = InMemoryGpuSafeModeStore();
      final createdBackends = <FakeLlamaBackend>[];

      final hw = FakeHardwareDetector(
        HardwareCapabilities(
          totalRamBytes: 16 * 1024 * 1024 * 1024,
          availableRamBytes: 12 * 1024 * 1024 * 1024,
          cpuCores: 8,
          cpuArchitecture: 'x64',
          gpuBackends: const [GpuBackendInfo(type: GpuBackendType.vulkan, deviceName: 'Test Vulkan', isDiscrete: true)],
          platformSummary: 'Linux x64',
          detectedAt: DateTime.utc(2026, 7, 1),
        ),
      );

      final runtime = LlamadartLocalRuntime(
        hardwareDetector: hw,
        gpuSafeModeStore: safeStore,
        backendFactory: () {
          final b = FakeLlamaBackend(failOnGpuLoad: true);
          createdBackends.add(b);
          return b;
        },
        isMobile: false,
        onCpuFallbackWarning: warnings.add,
      );
      addTearDown(runtime.dispose);

      const gpuCfg = LocalModelConfig(
        preset: LocalModelPreset.highPerformance,
        contextSize: 4096,
        gpuOffloadLayers: 16,
        preferredGpuBackend: GpuBackendType.vulkan,
      );

      // GPU fails -> automatically retries on CPU and succeeds!
      await runtime.loadModel(asset: smallAsset, config: gpuCfg);
      expect(runtime.isModelLoaded, isTrue);
      expect(runtime.currentState.usedCpuFallback, isTrue);
      expect(runtime.currentState.activeBackendName, 'CPU');
      expect(runtime.currentState.offloadedGpuLayers, 0);
      expect(await safeStore.isSafeModeCpuOnly(), isTrue);
      expect(warnings, isNotEmpty);
      expect(createdBackends.first.recordedLoadParams.first.preferredBackend, GpuBackend.vulkan);
      expect(createdBackends.last.recordedLoadParams.last.device, ComputeDevice.cpu);

      // Simulate an unclean native GPU crash on a fresh runtime launch:
      final crashedStore = InMemoryGpuSafeModeStore(gpuInitInProgress: true);
      final crashedWarnings = <String>[];
      final recoveredRuntime = LlamadartLocalRuntime(
        hardwareDetector: hw,
        gpuSafeModeStore: crashedStore,
        backendFactory: () => FakeLlamaBackend(failOnGpuLoad: false),
        isMobile: false,
        onCpuFallbackWarning: crashedWarnings.add,
      );
      addTearDown(recoveredRuntime.dispose);

      final msg = await recoveredRuntime.checkStartupSafeModeRecovery();
      expect(msg, isNotNull);
      expect(await crashedStore.isSafeModeCpuOnly(), isTrue);
      expect(crashedWarnings, hasLength(1));
    });

    test('falls back from an unbundled CUDA backend to Vulkan GPU and clears stale unbundled safe mode', () async {
      final warnings = <String>[];
      final staleStore = InMemoryGpuSafeModeStore(
        safeModeCpuOnly: true,
        reason:
            'GPU initialization failed (LlamaException: ComputeDevice.gpu needs the cuda backend for llama.cpp on windows, but its backend module is not bundled. Add cuda to the llamadart_native_backends hook user-def...). Switched automatically to CPU fallback.',
      );
      final createdBackends = <FakeLlamaBackend>[];

      final hw = FakeHardwareDetector(
        HardwareCapabilities(
          totalRamBytes: 16 * 1024 * 1024 * 1024,
          availableRamBytes: 12 * 1024 * 1024 * 1024,
          cpuCores: 8,
          cpuArchitecture: 'x64',
          gpuBackends: const [
            GpuBackendInfo(type: GpuBackendType.cuda, deviceName: 'NVIDIA CUDA GPU', isDiscrete: true),
            GpuBackendInfo(type: GpuBackendType.vulkan, deviceName: 'Vulkan GPU', isDiscrete: true),
          ],
          platformSummary: 'Windows x64',
          detectedAt: DateTime.utc(2026, 12, 13),
        ),
      );

      final runtime = LlamadartLocalRuntime(
        hardwareDetector: hw,
        gpuSafeModeStore: staleStore,
        backendFactory: () {
          final b = FakeLlamaBackend(
            failingGpuBackends: const {GpuBackend.cuda},
            gpuFailureMessage:
                'ComputeDevice.gpu needs the cuda backend for llama.cpp on windows, but its backend module is not bundled. Add cuda to the llamadart_native_backends hook user-define in your app pubspec.yaml.',
          );
          createdBackends.add(b);
          return b;
        },
        isMobile: false,
        onCpuFallbackWarning: warnings.add,
      );
      addTearDown(runtime.dispose);

      const cudaCfg = LocalModelConfig(
        preset: LocalModelPreset.balanced,
        computeDevice: LocalComputeDevice.gpu,
        contextSize: 4096,
        gpuOffloadLayers: 20,
        preferredGpuBackend: GpuBackendType.cuda,
      );

      // Stale unbundled-backend safe mode clears automatically; CUDA fails -> retries Vulkan GPU and succeeds!
      await runtime.loadModel(asset: smallAsset, config: cudaCfg);
      expect(runtime.isModelLoaded, isTrue);
      expect(runtime.currentState.usedCpuFallback, isFalse);
      expect(runtime.currentState.activeGpuBackend, GpuBackendType.vulkan);
      expect(runtime.currentState.offloadedGpuLayers, 20);
      expect(await staleStore.isSafeModeCpuOnly(), isFalse);
      expect(warnings, isEmpty);
      expect(createdBackends, hasLength(2));
      expect(createdBackends.first.recordedLoadParams.single.preferredBackend, GpuBackend.cuda);
      expect(createdBackends.last.recordedLoadParams.single.preferredBackend, GpuBackend.vulkan);
    });

    test('InAppLlamaChatProvider runs offline through DirectChatOrchestrator with zero external API opt-in', () async {
      final db = FolioDatabase.inMemory();
      addTearDown(db.close);
      final modelRepo = DriftModelRepository(db);
      final providerRepo = DriftProviderRepository(db);
      final convRepo = DriftConversationRepository(db);

      await modelRepo.upsertModel(smallAsset);
      await modelRepo.setActiveModelForRole(ModelRole.chatLlm, smallAsset.id);

      final fakeBackend = FakeLlamaBackend(streamedChunks: const ['Offline ', 'local ', 'answer!']);
      final hw = FakeHardwareDetector(
        HardwareCapabilities(
          totalRamBytes: 16 * 1024 * 1024 * 1024,
          availableRamBytes: 12 * 1024 * 1024 * 1024,
          cpuCores: 8,
          cpuArchitecture: 'x64',
          platformSummary: 'Linux x64',
          detectedAt: DateTime.utc(2026, 7, 1),
        ),
      );
      final runtime = LlamadartLocalRuntime(
        hardwareDetector: hw,
        gpuSafeModeStore: InMemoryGpuSafeModeStore(),
        backendFactory: () => fakeBackend,
        isMobile: false,
      );
      addTearDown(runtime.dispose);

      // External AI providers are strictly DISABLED globally!
      expect(Globals.externalAiProvidersEnabled, isFalse);

      final registry = AiProviderRegistry(
        secureStorage: _FakeSecureStorage(),
        privacyGuard: AiPrivacyGuard(isExternalEnabledGlobally: () => false),
        localModelRuntime: runtime,
        modelRepository: modelRepo,
        hardwareDetector: hw,
      );
      final orchestrator = DirectChatOrchestrator(providerRegistry: registry, conversationRepository: convRepo);

      final now = DateTime.now().toUtc();
      final localProvider = ProviderConfiguration(
        id: InAppLlamaChatProvider.builtInProviderId,
        providerType: AiProviderType.inAppLlama,
        name: 'On-device GGUF',
        endpoint: InAppLlamaChatProvider.builtInEndpoint,
        modelIdentifier: smallAsset.id,
        enabled: true,
        isDefault: true,
        createdAt: now,
        updatedAt: now,
      );
      await providerRepo.upsertProvider(localProvider);

      // Model discovery works 100% offline.
      final discovered = await registry.listModels(localProvider);
      expect(discovered, hasLength(1));
      expect(discovered.single.id, smallAsset.id);

      final conv = await convRepo.createConversation(title: 'New conversation', providerId: localProvider.id, modelId: smallAsset.id);
      await orchestrator
          .runTurn(AgentTurnRequest(conversationId: conv.id, userPrompt: 'Test offline local LLM', provider: localProvider))
          .drain<void>();

      final msgs = await convRepo.getMessages(conv.id);
      expect(msgs, hasLength(2));
      expect(msgs.last.content, 'Offline local answer!');
      // Shared runtime remains warm across turns (not unloaded by provider.dispose()).
      expect(runtime.isModelLoaded, isTrue);
      expect(fakeBackend.modelFreeCount, 0);
    });

    test('trimMessagesToContextWindow trims oversized system prompts & InAppLlamaChatProvider reloads when config changes', () async {
      final trimmed = LlamadartLocalRuntime.trimMessagesToContextWindow(
        messages: [
          ChatMessagePayload(role: ChatMessageRole.system, content: List.filled(400, 'System context entry.').join(' ')),
          const ChatMessagePayload(role: ChatMessageRole.user, content: '简短问题 summarize this'),
        ],
        contextWindowTokens: 512,
        reservedOutputTokens: 128,
      );
      expect(trimmed, hasLength(2));
      expect(trimmed.first.role, ChatMessageRole.system);
      expect(trimmed.first.content.length, lessThan(2000));
      expect(trimmed.last.content, '简短问题 summarize this');

      final db = FolioDatabase.inMemory();
      addTearDown(db.close);
      final modelRepo = DriftModelRepository(db);
      const initialCfg = LocalModelConfig(contextSize: 2048, cpuThreads: 4, batchSize: 256, maxOutputTokens: 256, gpuOffloadLayers: 0);
      await modelRepo.upsertModel(smallAsset);
      await modelRepo.setActiveModelForRole(ModelRole.chatLlm, smallAsset.id, configurationJson: initialCfg.toJsonString());

      final fakeBackend = FakeLlamaBackend(streamedChunks: const ['OK']);
      final hw = FakeHardwareDetector(
        HardwareCapabilities(
          totalRamBytes: 16 * 1024 * 1024 * 1024,
          availableRamBytes: 12 * 1024 * 1024 * 1024,
          cpuCores: 8,
          cpuArchitecture: 'x64',
          platformSummary: 'Linux x64',
          detectedAt: DateTime.utc(2026, 7, 1),
        ),
      );
      final runtime = LlamadartLocalRuntime(
        hardwareDetector: hw,
        gpuSafeModeStore: InMemoryGpuSafeModeStore(),
        backendFactory: () => fakeBackend,
        isMobile: false,
      );
      addTearDown(runtime.dispose);

      final now = DateTime.now().toUtc();
      final localProvider = InAppLlamaChatProvider(
        config: ProviderConfiguration(
          id: InAppLlamaChatProvider.builtInProviderId,
          providerType: AiProviderType.inAppLlama,
          name: 'On-device GGUF',
          endpoint: InAppLlamaChatProvider.builtInEndpoint,
          modelIdentifier: smallAsset.id,
          enabled: true,
          createdAt: now,
          updatedAt: now,
        ),
        runtime: runtime,
        modelRepository: modelRepo,
        hardwareDetector: hw,
      );

      await localProvider
          .streamCompletion(
            ChatCompletionRequest(
              modelId: smallAsset.id,
              messages: const [ChatMessagePayload(role: ChatMessageRole.user, content: 'Hi')],
            ),
          )
          .drain<void>();
      expect(runtime.currentState.activeContextSize, 2048);

      final updatedCfg = initialCfg.copyWith(contextSize: 4096);
      await modelRepo.setActiveModelForRole(ModelRole.chatLlm, smallAsset.id, configurationJson: updatedCfg.toJsonString());

      await localProvider
          .streamCompletion(
            ChatCompletionRequest(
              modelId: smallAsset.id,
              messages: const [ChatMessagePayload(role: ChatMessageRole.user, content: 'Hi again')],
            ),
          )
          .drain<void>();
      expect(runtime.currentState.activeContextSize, 4096);
    });
  });

  group('LocalLlmModelManager (resumable Range downloads, SHA-256 verification, offline .gguf import, validation)', () {
    late FolioDatabase db;
    late DriftModelRepository modelRepo;
    late Directory tempRoot;
    late FakeHardwareDetector hw;

    setUp(() async {
      db = FolioDatabase.inMemory();
      modelRepo = DriftModelRepository(db);
      tempRoot = await Directory.systemTemp.createTemp('folio_gguf_mgr_');
      hw = FakeHardwareDetector(
        HardwareCapabilities(
          totalRamBytes: 16 * 1024 * 1024 * 1024,
          availableRamBytes: 12 * 1024 * 1024 * 1024,
          freeDiskBytes: 20 * 1024 * 1024 * 1024,
          cpuCores: 8,
          cpuArchitecture: 'x64',
          platformSummary: 'Linux x64',
          detectedAt: DateTime.utc(2026, 7, 1),
        ),
      );
    });

    tearDown(() async {
      await db.close();
      if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
    });

    test('supports resumable HTTP Range (206) pause/resume download, SHA-256 verification, and GGUF inspection', () async {
      final ggufBytes = Phase7GgufFixtureBuilder.buildGguf(
        name: 'Resumable GGUF Model',
        architecture: 'llama',
        fileTypeId: 15,
        trailingPaddingBytes: 1024,
      );
      final expectedSha = sha256.convert(ggufBytes).toString().toLowerCase();

      late LocalLlmModelManager manager;
      final adapter = _RangeStreamingAdapter(payload: ggufBytes, pauseAfterBytesOnFirstRequest: 256);

      manager = LocalLlmModelManager(
        modelRepository: modelRepo,
        fileSystem: _InMemoryFs(const {}),
        hardwareDetector: hw,
        storageRootProvider: () async => tempRoot,
        gpuSafeModeStore: InMemoryGpuSafeModeStore(),
        dioFactory: () => Dio()..httpClientAdapter = adapter,
        isMobile: false,
      );
      addTearDown(manager.dispose);

      var triggeredPause = false;
      final progressSub = manager.downloadStreams.listen((map) {
        final progress = map['test-resumable-gguf'];
        if (!triggeredPause && progress != null && progress.status == ModelDownloadStatus.downloading && progress.downloadedBytes >= 256) {
          triggeredPause = true;
          manager.pauseDownload('test-resumable-gguf');
        }
      });
      addTearDown(progressSub.cancel);

      final entry = ModelCatalogEntry(
        id: 'test-resumable-gguf',
        name: 'Resumable GGUF Model',
        description: 'Test catalog entry',
        role: ModelRole.chatLlm,
        format: ModelFormat.gguf,
        architecture: 'llama',
        quantization: 'Q4_K_M',
        license: 'MIT',
        languagesSummary: 'English',
        sizeBytes: ggufBytes.length,
        estimatedRamBytes: 512 * 1024 * 1024,
        maxSequenceLength: 8192,
        recommendedProfile: SearchPerformanceProfile.fast,
        downloadUrl: 'https://models.local.test/model.gguf',
        expectedSha256: expectedSha,
      );

      // 1. Start download -> pauses after 256 bytes and persists paused task!
      final firstResult = await manager.downloadCatalogModel(entry);
      expect(firstResult, isNull);
      expect(manager.currentDownloads[entry.id]?.status, ModelDownloadStatus.paused);
      final pausedTask = await modelRepo.getDownloadTaskById(entry.id);
      expect(pausedTask, isNotNull);
      expect(pausedTask!.status, ModelDownloadStatus.paused);
      expect(pausedTask.downloadedBytes, 256);

      // 2. Resume download -> sends `Range: bytes=256-`, verifies SHA-256 & GGUF header, installs!
      final installed = await manager.downloadCatalogModel(entry);
      expect(installed, isNotNull);
      expect(adapter.capturedRangeHeaders, [null, 'bytes=256-']);
      expect(installed!.checksum, expectedSha);
      expect(installed.modelArchitecture, 'llama');
      expect(installed.quantization, 'Q4_K_M');
      expect(installed.ggufMetadata?.blockCount, 28);
      expect(await modelRepo.getDownloadTaskById(entry.id), isNull);

      // 3. Validate installed model passes, then tampering with file flags checksum mismatch!
      final validCheck = await manager.validateInstalledModel(installed);
      expect(validCheck.isValid, isTrue);
      expect(validCheck.checksumMatches, isTrue);

      await File(installed.modelPath).writeAsBytes(Uint8List.fromList([...ggufBytes, 0xFF]));
      final tamperedCheck = await manager.validateInstalledModel(installed);
      expect(tamperedCheck.isValid, isFalse);
      expect(tamperedCheck.checksumMatches, isFalse);
    });

    test('rejects SHA-256 mismatch downloads and imports local .gguf files offline cleanly', () async {
      final ggufBytes = Phase7GgufFixtureBuilder.buildGguf(name: 'Offline Imported GGUF', architecture: 'qwen2', fileTypeId: 17);
      final expectedSha = sha256.convert(ggufBytes).toString().toLowerCase();

      final externalDir = await Directory.systemTemp.createTemp('folio_external_gguf_');
      addTearDown(() async {
        if (await externalDir.exists()) await externalDir.delete(recursive: true);
      });
      final externalSrcFile = File('${externalDir.path}/qwen-q5_k_m.gguf');
      await externalSrcFile.writeAsBytes(ggufBytes);

      final badAdapter = _RangeStreamingAdapter(payload: ggufBytes);
      final fakeFs = _InMemoryFs({externalSrcFile.path: ggufBytes});
      final manager = LocalLlmModelManager(
        modelRepository: modelRepo,
        fileSystem: fakeFs,
        hardwareDetector: hw,
        storageRootProvider: () async => tempRoot,
        gpuSafeModeStore: InMemoryGpuSafeModeStore(),
        dioFactory: () => Dio()..httpClientAdapter = badAdapter,
        isMobile: false,
      );
      addTearDown(manager.dispose);

      // Bad SHA-256 on custom URL download is rejected and cleaned up!
      await expectLater(
        manager.downloadCustomUrlModel(
          const CustomUrlGgufDownloadRequest(
            displayName: 'Tampered Model',
            downloadUrl: 'https://models.local.test/tampered.gguf',
            expectedSha256: '0000000000000000000000000000000000000000000000000000000000000000',
          ),
        ),
        throwsA(isA<ModelCompatibilityException>().having((e) => e.message, 'message', contains('SHA-256'))),
      );
      expect(await modelRepo.getModels(role: ModelRole.chatLlm), isEmpty);

      // Offline local .gguf import emits live progress events and clears them upon completion.
      final seenStatuses = <ModelDownloadStatus>[];
      var latestSnapshot = const <String, ModelDownloadProgress>{};
      final importSub = manager.downloadStreams.listen((map) {
        latestSnapshot = map;
        for (final entry in map.entries) {
          if (entry.key.startsWith('local_import_')) {
            seenStatuses.add(entry.value.status);
          }
        }
      });
      addTearDown(importSub.cancel);

      final imported = await manager.importLocalGgufModel(
        LocalGgufImportRequest(
          displayName: 'My Local Qwen',
          ggufLocator: DocumentLocator.nativePath(externalSrcFile.path),
          fileName: 'qwen-q5_k_m.gguf',
          expectedSha256: expectedSha,
          setAsActive: true,
        ),
      );
      await pumpEventQueue();
      expect(seenStatuses, contains(ModelDownloadStatus.verifying));
      expect(latestSnapshot.keys.where((k) => k.startsWith('local_import_')), isEmpty);
      expect(imported.name, 'My Local Qwen');
      expect(imported.quantization, 'Q5_K_M');
      expect(imported.checksum, expectedSha);
      expect(imported.isImportedLocally, isTrue);
      // Zero-copy: modelPath points directly to the user's file; nothing copied into app storage.
      expect(imported.modelPath, externalSrcFile.path);
      expect(await Directory('${tempRoot.path}/models/chat_llm/${imported.id}').exists(), isFalse);
      expect((await modelRepo.getActiveModelForRole(ModelRole.chatLlm))?.id, imported.id);

      // Unlinking an externally imported model removes the DB row without deleting the user's file on disk.
      await manager.deleteModel(imported.id);
      expect(await externalSrcFile.exists(), isTrue);
      expect(await modelRepo.getModelById(imported.id), isNull);
    });
  });
}
