import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_model_repository.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/services/models/managers/embedding_model_manager.dart';
import 'package:folio_agent/services/models/managers/local_llm_model_manager.dart';
import 'package:folio_agent/services/models/managers/ocr_language_pack_manager.dart';
import 'package:folio_agent/services/models/managers/ocria_nano_model_manager.dart';
import 'package:folio_agent/services/models/managers/vlm_ocr_model_manager.dart';
import 'package:folio_agent/services/models/model_zip_import_service.dart';
import 'package:folio_agent/services/platform/android/android_saf_adapter.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';
import 'package:folio_agent/services/platform/runtimes/llama/gpu_safe_mode_store.dart';
import 'package:path/path.dart' as p;

import '../helpers/gguf_fixture_builder.dart';

const String _validTokenizerJson = '''
{
  "version": "1.0",
  "model": {
    "type": "WordPiece",
    "unk_token": "[UNK]",
    "vocab": {
      "[PAD]": 0,
      "[UNK]": 1,
      "[CLS]": 2,
      "[SEP]": 3,
      "hello": 4,
      "world": 5
    }
  }
}
''';

List<int> _fakeOnnxBytes([int seed = 1]) => List<int>.generate(64, (i) => (i + seed) % 256);

List<int> _fakeTrainedDataBytes() => [0x01, 0x02, 0x03, 0x04, ...List<int>.filled(128, 0x41)];

File _buildZip(Directory dir, String name, Map<String, List<int>> entries) {
  final archive = Archive();
  for (final e in entries.entries) {
    archive.addFile(ArchiveFile(e.key, e.value.length, e.value));
  }
  final outFile = File(p.join(dir.path, name));
  outFile.writeAsBytesSync(ZipEncoder().encode(archive));
  return outFile;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Directory zipSourceDir;
  late FolioDatabase db;
  late DriftModelRepository modelRepo;
  late FakeHardwareDetector hardwareDetector;
  late InMemoryGpuSafeModeStore safeModeStore;
  late EmbeddingModelManager embeddingManager;
  late OcriaNanoModelManager ocriaManager;
  late VlmOcrModelManager vlmOcrManager;
  late OcrLanguagePackManager ocrPackManager;
  late LocalLlmModelManager llmManager;
  late ModelZipImportService zipService;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('folio_zip_import_test_');
    zipSourceDir = await Directory(p.join(tempDir.path, 'zips')).create(recursive: true);
    db = FolioDatabase.inMemory();
    modelRepo = DriftModelRepository(db);
    hardwareDetector = FakeHardwareDetector(
      HardwareCapabilities(
        totalRamBytes: 8 * 1024 * 1024 * 1024,
        availableRamBytes: 6 * 1024 * 1024 * 1024,
        freeDiskBytes: 32 * 1024 * 1024 * 1024,
        cpuCores: 8,
        cpuArchitecture: 'arm64',
        platformSummary: 'Android (arm64) · 8 cores',
        detectedAt: DateTime.utc(2026, 8, 1),
      ),
    );
    safeModeStore = InMemoryGpuSafeModeStore();
    final fs = const DesktopFileSystemAdapter();
    Future<Directory> storageRoot() async => Directory(p.join(tempDir.path, 'storage'));

    embeddingManager = EmbeddingModelManager(
      modelRepository: modelRepo,
      fileSystem: fs,
      storageRootProvider: storageRoot,
    );
    ocriaManager = OcriaNanoModelManager(modelRepository: modelRepo, storageRootProvider: storageRoot);
    vlmOcrManager = VlmOcrModelManager(modelRepository: modelRepo, fileSystem: fs, storageRootProvider: storageRoot);
    ocrPackManager = OcrLanguagePackManager(modelRepository: modelRepo, fileSystem: fs, storageRootProvider: storageRoot);
    llmManager = LocalLlmModelManager(
      modelRepository: modelRepo,
      fileSystem: fs,
      hardwareDetector: hardwareDetector,
      storageRootProvider: storageRoot,
      gpuSafeModeStore: safeModeStore,
      isMobile: true,
    );
    zipService = ModelZipImportService(
      modelRepository: modelRepo,
      fileSystem: fs,
      storageRootProvider: storageRoot,
      ocriaNanoModelManager: ocriaManager,
      vlmOcrModelManager: vlmOcrManager,
      ocrLanguagePackManager: ocrPackManager,
      localLlmModelManager: llmManager,
    );
  });

  tearDown(() async {
    await embeddingManager.dispose();
    await ocriaManager.dispose();
    await vlmOcrManager.dispose();
    await ocrPackManager.dispose();
    await llmManager.dispose();
    await db.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('ModelZipImportService', () {
    test('imports manifest-equipped ONNX embedding ZIP, preserves metadata, and cleans up on delete', () async {
      final onnxBytes = _fakeOnnxBytes(7);
      final sha = sha256.convert(onnxBytes).toString();
      final manifest = ModelBundleManifest(
        id: EmbeddingModelCatalog.multilingualE5SmallId,
        name: 'Multilingual E5 Small (INT8)',
        role: ModelRole.embedding,
        format: ModelFormat.onnx,
        modelFile: 'model.onnx',
        tokenizerFile: 'tokenizer.json',
        modelArchitecture: 'xlm-roberta-e5-small',
        quantization: 'INT8',
        license: 'MIT',
        checksum: sha,
        embeddingDimensions: 384,
        maxSequenceLength: 512,
        poolingStrategy: EmbeddingPoolingStrategy.mean,
        queryPrefix: 'query: ',
        passagePrefix: 'passage: ',
      );
      final zipFile = _buildZip(zipSourceDir, 'Multilingual_E5_Small_onnx.zip', {
        'model.onnx': onnxBytes,
        'tokenizer.json': utf8.encode(_validTokenizerJson),
        ModelBundleManifest.fileName: utf8.encode(manifest.toJsonString()),
      });

      final asset = await zipService.importModelZip(
        zipLocator: DocumentLocator.nativePath(zipFile.path),
        fileName: p.basename(zipFile.path),
      );

      expect(asset.id, EmbeddingModelCatalog.multilingualE5SmallId);
      expect(asset.name, 'Multilingual E5 Small (INT8)');
      expect(asset.role, ModelRole.embedding);
      expect(asset.format, ModelFormat.onnx);
      expect(asset.downloadSource, ModelZipImportService.zipImportSource);
      expect(asset.isImportedLocally, isFalse);
      expect(asset.isAndroidSafModel, isFalse);
      expect(asset.queryPrefix, 'query: ');
      expect(asset.passagePrefix, 'passage: ');
      expect(asset.embeddingDimensions, 384);
      expect(asset.checksum, sha);
      expect(await File(asset.modelPath).exists(), isTrue);
      expect(await File(asset.tokenizerPath!).exists(), isTrue);

      final active = await modelRepo.getActiveModelForRole(ModelRole.embedding);
      expect(active?.id, asset.id);

      // Deleting removes extracted files from app-managed storage.
      final modelDir = File(asset.modelPath).parent;
      await embeddingManager.deleteModel(asset.id);
      expect(await modelDir.exists(), isFalse);
    });

    test('imports legacy PC-exported ONNX embedding & reranker ZIPs without manifest', () async {
      final onnxBytes = _fakeOnnxBytes(11);
      final e5Zip = _buildZip(zipSourceDir, 'Custom_E5_Multilingual_onnx.zip', {
        'model.onnx': onnxBytes,
        'tokenizer.json': utf8.encode(_validTokenizerJson),
      });

      final e5Asset = await zipService.importModelZip(
        zipLocator: DocumentLocator.nativePath(e5Zip.path),
        fileName: p.basename(e5Zip.path),
      );
      expect(e5Asset.role, ModelRole.embedding);
      expect(e5Asset.queryPrefix, 'query: ');
      expect(e5Asset.passagePrefix, 'passage: ');
      expect(e5Asset.name, 'Custom E5 Multilingual');

      final rerankerZip = _buildZip(zipSourceDir, 'BGE_Custom_Reranker_onnx.zip', {
        'model.onnx': _fakeOnnxBytes(19),
        'tokenizer.json': utf8.encode(_validTokenizerJson),
      });
      final rerankerAsset = await zipService.importModelZip(
        zipLocator: DocumentLocator.nativePath(rerankerZip.path),
        fileName: p.basename(rerankerZip.path),
        preferredRole: ModelRole.embedding,
      );
      expect(rerankerAsset.role, ModelRole.reranker);
      expect(rerankerAsset.embeddingDimensions, isNull);
    });

    test('imports OCRia-nano multi-file ONNX bundle ZIP (legacy without manifest) into managed ocria-nano dir', () async {
      final ocriaZip = _buildZip(zipSourceDir, 'OCRia-nano_1.5_Core_onnx.zip', {
        'det.onnx': _fakeOnnxBytes(1),
        'router.onnx': _fakeOnnxBytes(2),
        'rec_latin.onnx': _fakeOnnxBytes(3),
        'rec_latin.charset.json': utf8.encode('["a","b","c"]'),
        'rec_rtl.onnx': _fakeOnnxBytes(4),
        'rec_rtl.charset.json': utf8.encode('["ا","ب"]'),
        'config.json': utf8.encode('{"version":"1.5.1"}'),
      });

      final asset = await zipService.importModelZip(
        zipLocator: DocumentLocator.nativePath(ocriaZip.path),
        fileName: p.basename(ocriaZip.path),
      );

      expect(asset.id, OcriaNanoCatalog.coreId);
      expect(asset.role, ModelRole.ocr);
      expect(asset.format, ModelFormat.onnx);
      expect(asset.downloadSource, ModelZipImportService.zipImportSource);
      final bundleDir = await ocriaManager.resolveBundleDirectory(create: false);
      final inspection = OcriaNanoModelManager.inspectBundleDirectory(bundleDir);
      expect(inspection, isNotNull);
      expect(inspection!.availableScripts, containsAll(['latin', 'rtl']));
      expect(inspection.isFull, isFalse);
    });

    test('imports VLM OCR GGUF + mmproj ZIP into app storage so Android runtime can read local paths', () async {
      final modelBytes = Phase7GgufFixtureBuilder.buildGguf(blockCount: 8, contextLength: 4096);
      final mmprojBytes = Phase7GgufFixtureBuilder.buildGguf(blockCount: 4, contextLength: 2048);
      final vlmZip = _buildZip(zipSourceDir, 'PaddleOCR-VL_1.8_vlm_ocr.zip', {
        'PaddleOCR-VL-1.8-GGUF.gguf': modelBytes,
        'PaddleOCR-VL-1.8-GGUF-mmproj.gguf': mmprojBytes,
      });

      final asset = await zipService.importModelZip(
        zipLocator: DocumentLocator.nativePath(vlmZip.path),
        fileName: p.basename(vlmZip.path),
      );

      expect(asset.id, VlmOcrCatalog.paddleOcrVl18GgufId);
      expect(asset.role, ModelRole.ocr);
      expect(asset.format, ModelFormat.gguf);
      expect(asset.isAndroidSafModel, isFalse);
      expect(asset.isImportedLocally, isFalse);
      expect(await File(asset.modelPath).exists(), isTrue);
      expect(await File(asset.tokenizerPath!).exists(), isTrue);
      expect(p.basename(asset.tokenizerPath!), 'PaddleOCR-VL-1.8-GGUF-mmproj.gguf');

      final activeOcr = await modelRepo.getActiveModelForRole(ModelRole.ocr);
      expect(activeOcr?.id, asset.id);

      // Deleting removes the extracted VLM directory from app storage.
      final vlmDir = File(asset.modelPath).parent;
      await vlmOcrManager.deleteModel(asset);
      expect(await vlmDir.exists(), isFalse);
    });

    test('imports Chat LLM GGUF and Tesseract .traineddata packaged inside ZIPs and unwraps single wrapper folder', () async {
      final ggufBytes = Phase7GgufFixtureBuilder.buildGguf(blockCount: 6, contextLength: 4096);
      final chatZip = _buildZip(zipSourceDir, 'my_chat_model.zip', {
        'nested_folder/qwen_small.gguf': ggufBytes,
      });
      final chatAsset = await zipService.importModelZip(
        zipLocator: DocumentLocator.nativePath(chatZip.path),
        fileName: p.basename(chatZip.path),
      );
      expect(chatAsset.role, ModelRole.chatLlm);
      expect(chatAsset.format, ModelFormat.gguf);
      expect(await File(chatAsset.modelPath).exists(), isTrue);
      final cfg = await modelRepo.getConfigurationForModel(chatAsset.id, ModelRole.chatLlm);
      expect(cfg, isNotNull);

      final tessZip = _buildZip(zipSourceDir, 'persian_ocr.zip', {'fas.traineddata': _fakeTrainedDataBytes()});
      final tessAsset = await zipService.importModelZip(
        zipLocator: DocumentLocator.nativePath(tessZip.path),
        fileName: p.basename(tessZip.path),
      );
      expect(tessAsset.role, ModelRole.ocr);
      expect(tessAsset.format, ModelFormat.traineddata);
      expect(OcrLanguagePackManager.languageCodeForAsset(tessAsset), 'fas');
      expect(await File(tessAsset.modelPath).exists(), isTrue);
    });

    test('imports model ZIP from Android SAF URI using native streaming extractZipFromUri', () async {
      const channel = MethodChannel('dev.folioagent.app/saf_zip_test');
      const safZipUri = 'content://com.android.externalstorage.documents/document/primary%3ADownload%2FE5_Small_onnx.zip';
      final onnxBytes = _fakeOnnxBytes(23);
      var nativeExtractCalled = false;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'checkFileAvailability':
            return 'accessible';
          case 'getFileMetadata':
            return {'fileName': 'E5_Small_onnx.zip', 'mimeType': 'application/zip', 'fileSize': 200, 'lastModifiedMs': 0};
          case 'extractZipFromUri':
            nativeExtractCalled = true;
            final args = call.arguments as Map;
            final destDir = Directory(args['destDir'] as String);
            await destDir.create(recursive: true);
            await File(p.join(destDir.path, 'model.onnx')).writeAsBytes(onnxBytes);
            await File(p.join(destDir.path, 'tokenizer.json')).writeAsString(_validTokenizerJson);
            return {
              'files': ['model.onnx', 'tokenizer.json'],
              'totalBytes': onnxBytes.length + _validTokenizerJson.length,
            };
          default:
            throw PlatformException(code: 'UNSUPPORTED', message: 'Unsupported');
        }
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      });

      final safAdapter = AndroidSafFileSystemAdapter(channel: channel);
      Future<Directory> storageRoot() async => Directory(p.join(tempDir.path, 'android_storage'));
      final androidZipService = ModelZipImportService(
        modelRepository: modelRepo,
        fileSystem: safAdapter,
        storageRootProvider: storageRoot,
        ocriaNanoModelManager: OcriaNanoModelManager(modelRepository: modelRepo, storageRootProvider: storageRoot),
        vlmOcrModelManager: VlmOcrModelManager(modelRepository: modelRepo, fileSystem: safAdapter, storageRootProvider: storageRoot),
        ocrLanguagePackManager: OcrLanguagePackManager(modelRepository: modelRepo, fileSystem: safAdapter, storageRootProvider: storageRoot),
        localLlmModelManager: LocalLlmModelManager(
          modelRepository: modelRepo,
          fileSystem: safAdapter,
          hardwareDetector: hardwareDetector,
          storageRootProvider: storageRoot,
          gpuSafeModeStore: safeModeStore,
          isMobile: true,
        ),
      );

      final asset = await androidZipService.importModelZip(
        zipLocator: DocumentLocator.androidSafDocument(safZipUri),
        fileName: 'E5_Small_onnx.zip',
      );

      expect(nativeExtractCalled, isTrue);
      expect(asset.role, ModelRole.embedding);
      expect(asset.isAndroidSafModel, isFalse);
      expect(await File(asset.modelPath).exists(), isTrue);
      expect(await File(asset.tokenizerPath!).exists(), isTrue);
    });

    test('rejects zip-slip path traversal, corrupted checksums, and unrecognized zips', () async {
      final slipZip = _buildZip(zipSourceDir, 'evil_slip.zip', {
        '../outside.onnx': _fakeOnnxBytes(),
        'tokenizer.json': utf8.encode(_validTokenizerJson),
      });
      await expectLater(
        zipService.importModelZip(zipLocator: DocumentLocator.nativePath(slipZip.path), fileName: 'evil_slip.zip'),
        throwsA(isA<ModelCompatibilityException>()),
      );

      final badManifest = const ModelBundleManifest(
        name: 'Tampered',
        role: ModelRole.embedding,
        format: ModelFormat.onnx,
        modelFile: 'model.onnx',
        tokenizerFile: 'tokenizer.json',
        checksum: '0000000000000000000000000000000000000000000000000000000000000000',
      );
      final tamperedZip = _buildZip(zipSourceDir, 'tampered.zip', {
        'model.onnx': _fakeOnnxBytes(9),
        'tokenizer.json': utf8.encode(_validTokenizerJson),
        ModelBundleManifest.fileName: utf8.encode(badManifest.toJsonString()),
      });
      await expectLater(
        zipService.importModelZip(zipLocator: DocumentLocator.nativePath(tamperedZip.path), fileName: 'tampered.zip'),
        throwsA(isA<ModelCompatibilityException>()),
      );

      final randomZip = _buildZip(zipSourceDir, 'notes.zip', {'readme.txt': utf8.encode('not a model')});
      await expectLater(
        zipService.importModelZip(zipLocator: DocumentLocator.nativePath(randomZip.path), fileName: 'notes.zip'),
        throwsA(isA<ModelCompatibilityException>()),
      );
    });
  });
}
