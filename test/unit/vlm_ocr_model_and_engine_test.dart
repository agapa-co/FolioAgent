import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_model_repository.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/i_hardware_detector.dart';
import 'package:folio_agent/domain/platform/i_ocr_engine.dart';
import 'package:folio_agent/services/models/model_catalog_service.dart';
import 'package:folio_agent/services/models/managers/vlm_ocr_model_manager.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';
import 'package:folio_agent/services/platform/ocr/composite_ocr_engine.dart';
import 'package:folio_agent/services/platform/ocr/ocria_nano_ocr_engine.dart';
import 'package:folio_agent/services/platform/ocr/vlm_gguf_ocr_engine.dart';
import 'package:folio_agent/services/platform/runtimes/flutter_onnx_runtime_backend.dart';
import 'package:path/path.dart' as p;

import '../helpers/gguf_fixture_builder.dart';

class _StubPlatformOcrEngine implements IOcrEngine {
  int calls = 0;

  @override
  String get engineName => 'Stub Platform OCR';

  @override
  Future<OcrEngineStatus> getStatus() async => OcrEngineStatus(isAvailable: true, engineName: engineName);

  @override
  Future<List<OcrLanguagePack>> getAvailableLanguages() async => const [OcrLanguagePack(code: 'eng', displayName: 'English')];

  @override
  Future<OcrResult> recognize(OcrImageInput input, {List<String> languages = const ['eng']}) async {
    calls += 1;
    return OcrResult(
      fullText: 'platform text',
      blocks: const [OcrTextBlock(text: 'platform text', boundingBox: OcrBoundingBox(x: 0, y: 0, width: 1, height: 1))],
      imageWidth: 16,
      imageHeight: 16,
      languageCode: 'eng',
      engineName: engineName,
    );
  }

  @override
  Future<void> dispose() async {}
}

void main() {
  group('PaddleOCR-VL-1.8-GGUF catalog, VlmOcrModelManager, and VlmGgufOcrEngine', () {
    late Directory tempRoot;
    late FolioDatabase db;
    late DriftModelRepository modelRepo;
    late DesktopFileSystemAdapter fs;
    late VlmOcrModelManager manager;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('folio_vlm_ocr_test_');
      db = FolioDatabase.inMemory();
      modelRepo = DriftModelRepository(db);
      fs = DesktopFileSystemAdapter();
      manager = VlmOcrModelManager(modelRepository: modelRepo, fileSystem: fs, storageRootProvider: () async => tempRoot);
    });

    tearDown(() async {
      await manager.dispose();
      await db.close();
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test('PaddleOCR-VL-1.8-GGUF is present in built-in registry and catalog/models_catalog.json', () async {
      final builtIn = ModelCatalogRegistry.findById(VlmOcrCatalog.paddleOcrVl18GgufId);
      expect(builtIn, isNotNull);
      expect(builtIn!.role, ModelRole.ocr);
      expect(builtIn.format, ModelFormat.gguf);
      expect(builtIn.bundleFiles, hasLength(2));
      expect(builtIn.bundleFiles!.any((f) => f.relativePath == 'PaddleOCR-VL-1.8-GGUF.gguf'), isTrue);
      expect(builtIn.bundleFiles!.any((f) => f.relativePath == 'PaddleOCR-VL-1.8-GGUF-mmproj.gguf'), isTrue);

      final raw = await File('catalog/models_catalog.json').readAsString();
      final parsed = ModelCatalogService.parseManifestJson(raw, minCatalogVersion: ModelCatalogService.builtInCatalogVersion);
      expect(parsed, isNotNull);
      final hosted = parsed!.where((e) => e.id == VlmOcrCatalog.paddleOcrVl18GgufId).firstOrNull;
      expect(hosted, isNotNull);
      expect(builtIn.hasSameDownloadSpec(hosted!), isTrue);
    });

    test('importLocalVlmOcrModel validates GGUF + mmproj headers, links zero-copy, and activates OCR model', () async {
      final modelFile = File(p.join(tempRoot.path, 'PaddleOCR-VL-1.8-GGUF.gguf'));
      final mmprojFile = File(p.join(tempRoot.path, 'PaddleOCR-VL-1.8-GGUF-mmproj.gguf'));
      await modelFile.writeAsBytes(
        Phase7GgufFixtureBuilder.buildGguf(architecture: 'paddleocr_vl', name: 'PaddleOCR-VL-1.8', contextLength: 16384),
      );
      await mmprojFile.writeAsBytes(
        Phase7GgufFixtureBuilder.buildGguf(architecture: 'clip', name: 'PaddleOCR-VL-1.8-mmproj', contextLength: 4096),
      );

      final asset = await manager.importLocalVlmOcrModel(
        LocalVlmOcrImportRequest(
          displayName: 'PaddleOCR-VL 1.8 Local',
          modelLocator: DocumentLocator.nativePath(modelFile.path),
          modelFileName: p.basename(modelFile.path),
          mmprojLocator: DocumentLocator.nativePath(mmprojFile.path),
          mmprojFileName: p.basename(mmprojFile.path),
          setAsActive: true,
        ),
      );

      expect(VlmOcrModelManager.isVlmOcrAsset(asset), isTrue);
      expect(asset.modelPath, modelFile.path);
      expect(asset.tokenizerPath, mmprojFile.path);
      expect(asset.isImportedLocally, isTrue);

      final active = await modelRepo.getActiveModelForRole(ModelRole.ocr);
      expect(active?.id, asset.id);

      // Unlinking imported VLM model must not delete the original user files.
      await manager.deleteModel(asset);
      expect(await modelFile.exists(), isTrue);
      expect(await mmprojFile.exists(), isTrue);
      expect(await modelRepo.getActiveModelForRole(ModelRole.ocr), isNull);
    });

    test('VlmGgufOcrEngine recognizes BGRA bitmaps and integrates with CompositeOcrEngine preferences', () async {
      final modelFile = File(p.join(tempRoot.path, 'ocr.gguf'));
      final mmprojFile = File(p.join(tempRoot.path, 'ocr-mmproj.gguf'));
      await modelFile.writeAsBytes(Phase7GgufFixtureBuilder.buildGguf(architecture: 'paddleocr_vl', name: 'PaddleOCR-VL'));
      await mmprojFile.writeAsBytes(Phase7GgufFixtureBuilder.buildGguf(architecture: 'clip', name: 'PaddleOCR-VL-mmproj'));

      await manager.importLocalVlmOcrModel(
        LocalVlmOcrImportRequest(
          displayName: 'PaddleOCR-VL 1.8',
          modelLocator: DocumentLocator.nativePath(modelFile.path),
          modelFileName: 'ocr.gguf',
          mmprojLocator: DocumentLocator.nativePath(mmprojFile.path),
          mmprojFileName: 'ocr-mmproj.gguf',
          setAsActive: true,
        ),
      );

      var runnerCalls = 0;
      final vlmEngine = VlmGgufOcrEngine(
        modelRepository: modelRepo,
        customRunner: ({required asset, required imageFilePath, required prompt}) async {
          runnerCalls += 1;
          expect(await File(imageFilePath).exists(), isTrue);
          expect(prompt, VlmGgufOcrEngine.defaultOcrPrompt);
          return 'Line 1: Invoice #404\nLine 2: Total 500';
        },
      );
      addTearDown(vlmEngine.dispose);

      final ocriaEngine = OcriaNanoOcrEngine(backend: FlutterOnnxRuntimeBackend(), bundleDirProvider: () async => null);
      addTearDown(ocriaEngine.dispose);
      final platformEngine = _StubPlatformOcrEngine();

      var pref = OcrEnginePreference.auto;
      final composite = CompositeOcrEngine(
        vlmOcrEngine: vlmEngine,
        ocriaEngine: ocriaEngine,
        platformEngine: platformEngine,
        preferenceProvider: () => pref,
      );

      final bgra = Uint8List(4 * 4 * 4)..fillRange(0, 64, 255);
      final input = OcrImageInput.bgraBitmap(pixels: bgra, width: 4, height: 4, sourceName: 'page1');

      // In auto mode with explicitly active VLM OCR model, VLM engine runs first.
      final statusBefore = await composite.getStatus();
      expect(statusBefore.isAvailable, isTrue);
      expect(statusBefore.engineName, 'PaddleOCR-VL 1.8');
      expect(statusBefore.isModelLoaded, isFalse);
      expect(statusBefore.runtimeStateLabel, 'Ready');

      final resAuto = await composite.recognize(input);
      expect(runnerCalls, 1);
      expect(platformEngine.calls, 0);
      expect(resAuto.fullText, 'Line 1: Invoice #404\nLine 2: Total 500');
      expect(resAuto.blocks, hasLength(2));

      // After recognition, status reports the model is loaded & working with timing metadata.
      final statusAfter = await composite.getStatus();
      expect(statusAfter.isAvailable, isTrue);
      expect(statusAfter.engineName, 'PaddleOCR-VL 1.8');
      expect(statusAfter.isModelLoaded, isTrue);
      expect(statusAfter.isProcessing, isFalse);
      expect(statusAfter.runtimeStateLabel, 'Loaded');
      expect(statusAfter.lastRecognizedAt, isNotNull);

      // Unloading releases resident weights and returns status to Ready.
      await composite.unloadLoadedModels();
      final statusUnloaded = await composite.getStatus();
      expect(statusUnloaded.isModelLoaded, isFalse);
      expect(statusUnloaded.runtimeStateLabel, 'Ready');

      // In platformDefault mode, platform engine runs first.
      pref = OcrEnginePreference.platformDefault;
      final resPlat = await composite.recognize(input);
      expect(platformEngine.calls, 1);
      expect(resPlat.fullText, 'platform text');
    });

    test('all 6 OCR hardware tiers are populated in built-in registry and models_catalog.json', () async {
      final raw = await File('catalog/models_catalog.json').readAsString();
      final hosted = ModelCatalogService.parseManifestJson(raw, minCatalogVersion: ModelCatalogService.builtInCatalogVersion);
      expect(hosted, isNotNull);

      final hostedById = {for (final e in hosted!) e.id: e};
      final tieredBuiltIn = [...OcriaNanoCatalog.entries, ...VlmOcrCatalog.entries];

      for (final tier in OcrHardwareTier.values) {
        final inTier = tieredBuiltIn.where((e) => e.ocrTier == tier).toList();
        expect(inTier, isNotEmpty, reason: 'Expected at least one predefined OCR model in tier ${tier.name}');
        expect(inTier.where((e) => e.isTierPrimary), hasLength(1), reason: 'Expected exactly one default pick in tier ${tier.name}');
      }

      for (final entry in tieredBuiltIn) {
        final remote = hostedById[entry.id];
        expect(remote, isNotNull, reason: 'Missing ${entry.id} in catalog/models_catalog.json');
        expect(entry.hasSameDownloadSpec(remote!), isTrue, reason: 'Download spec mismatch for ${entry.id}');
        expect(remote.ocrTier, entry.ocrTier);
        expect(remote.isTierPrimary, entry.isTierPrimary);
        expect(remote.ocrPrompt, entry.ocrPrompt);
      }
    });

    test('VlmGgufOcrEngine resolves per-model OCR prompts accurately', () {
      ModelAsset makeAsset(String id, String arch, String name) => ModelAsset(
        id: id,
        name: name,
        role: ModelRole.ocr,
        format: ModelFormat.gguf,
        modelPath: '/tmp/m.gguf',
        tokenizerPath: '/tmp/mmproj.gguf',
        modelSize: 1024,
        modelArchitecture: arch,
        installedAt: DateTime.utc(2026),
      );

      expect(
        VlmGgufOcrEngine.resolvePromptForAsset(makeAsset(VlmOcrCatalog.lightOnOcr308bGgufId, 'lightonocr-3-0.8b', 'LightOnOCR-3 0.8B')),
        '',
      );
      expect(
        VlmGgufOcrEngine.resolvePromptForAsset(makeAsset(VlmOcrCatalog.lightOnOcr34bGgufId, 'lightonocr-3-4b', 'LightOnOCR-3 4B')),
        '',
      );
      expect(
        VlmGgufOcrEngine.resolvePromptForAsset(makeAsset(VlmOcrCatalog.glmOcr09bGgufId, 'glm-ocr-0.9b', 'GLM-OCR')),
        VlmGgufOcrEngine.glmOcrPrompt,
      );
      expect(
        VlmGgufOcrEngine.resolvePromptForAsset(makeAsset(VlmOcrCatalog.paddleOcrVl18GgufId, 'paddleocr-vl-1.8', 'PaddleOCR-VL 1.8')),
        VlmGgufOcrEngine.defaultOcrPrompt,
      );
      expect(
        VlmGgufOcrEngine.resolvePromptForAsset(makeAsset(VlmOcrCatalog.deepSeekOcr3bGgufId, 'deepseek-ocr-3b', 'DeepSeek-OCR')),
        VlmGgufOcrEngine.deepSeekOcrPrompt,
      );
      expect(
        VlmGgufOcrEngine.resolvePromptForAsset(makeAsset(VlmOcrCatalog.qwen359bOcrGgufId, 'qwen35-9b', 'Qwen 3.5 9B')),
        VlmGgufOcrEngine.markdownOcrPrompt,
      );
      expect(
        VlmGgufOcrEngine.resolvePromptForAsset(makeAsset(VlmOcrCatalog.chandraOcr2GgufId, 'chandra-ocr-2', 'Chandra-OCR 2')),
        VlmGgufOcrEngine.markdownOcrPrompt,
      );
      expect(
        VlmGgufOcrEngine.resolvePromptForAsset(makeAsset('custom_local_1', 'qwen35', 'My Local Qwen3.5')),
        VlmGgufOcrEngine.markdownOcrPrompt,
      );
    });

    test('ModelMemoryGuard.recommendOcrTier maps device capabilities to Eco..Ultra tiers', () {
      const gib = 1024 * 1024 * 1024;
      HardwareCapabilities hw(int totalGiB, int availGiB, {int? vramGiB, bool lowMem = false}) => HardwareCapabilities(
        totalRamBytes: totalGiB * gib,
        availableRamBytes: availGiB * gib,
        cpuCores: 8,
        cpuArchitecture: 'x86_64',
        isLowMemoryDevice: lowMem,
        gpuBackends: vramGiB == null
            ? const []
            : [GpuBackendInfo(type: GpuBackendType.vulkan, deviceName: 'GPU', vramTotalBytes: vramGiB * gib, isDiscrete: true)],
        platformSummary: 'Test',
        detectedAt: DateTime.utc(2026),
      );

      expect(ModelMemoryGuard.recommendOcrTier(hardware: hw(4, 2, lowMem: true), isMobile: true), OcrHardwareTier.eco);
      expect(ModelMemoryGuard.recommendOcrTier(hardware: hw(8, 5), isMobile: true), OcrHardwareTier.low);
      expect(ModelMemoryGuard.recommendOcrTier(hardware: hw(12, 9), isMobile: true), OcrHardwareTier.medium);
      expect(ModelMemoryGuard.recommendOcrTier(hardware: hw(16, 12), isMobile: false), OcrHardwareTier.high);
      expect(ModelMemoryGuard.recommendOcrTier(hardware: hw(32, 24), isMobile: false), OcrHardwareTier.veryHigh);
      expect(ModelMemoryGuard.recommendOcrTier(hardware: hw(64, 48, vramGiB: 24), isMobile: false), OcrHardwareTier.ultra);
    });
  });
}
