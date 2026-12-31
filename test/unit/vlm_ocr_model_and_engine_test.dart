import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_model_repository.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/models/models.dart';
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
      final resAuto = await composite.recognize(input);
      expect(runnerCalls, 1);
      expect(platformEngine.calls, 0);
      expect(resAuto.fullText, 'Line 1: Invoice #404\nLine 2: Total 500');
      expect(resAuto.blocks, hasLength(2));

      // In platformDefault mode, platform engine runs first.
      pref = OcrEnginePreference.platformDefault;
      final resPlat = await composite.recognize(input);
      expect(platformEngine.calls, 1);
      expect(resPlat.fullText, 'platform text');
    });
  });
}
