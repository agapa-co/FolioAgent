import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_model_repository.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/i_ocr_engine.dart';
import 'package:folio_agent/services/models/managers/ocr_language_pack_manager.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';
import 'package:folio_agent/services/platform/ocr/tesseract_ocr_engine.dart';
import 'package:folio_agent/services/platform/ocr/windows_ocr_engine.dart';
import 'package:path/path.dart' as p;

class _StubOcrEngine implements IOcrEngine {
  @override
  final String engineName;
  final List<OcrLanguagePack> langs;
  final String recognizedText;
  int calls = 0;
  List<String>? lastLanguages;

  _StubOcrEngine({required this.engineName, required this.langs, required this.recognizedText});

  @override
  Future<OcrEngineStatus> getStatus() async =>
      OcrEngineStatus(isAvailable: true, engineName: engineName, statusMessage: 'Ready', availableLanguages: langs);

  @override
  Future<List<OcrLanguagePack>> getAvailableLanguages() async => langs;

  @override
  Future<OcrResult> recognize(OcrImageInput input, {List<String> languages = const ['eng']}) async {
    calls += 1;
    lastLanguages = languages;
    return OcrResult(
      fullText: recognizedText,
      blocks: [OcrTextBlock(text: recognizedText, boundingBox: const OcrBoundingBox(x: 0.1, y: 0.1, width: 0.8, height: 0.1))],
      imageWidth: input.width ?? 200,
      imageHeight: input.height ?? 100,
      languageCode: languages.join('+'),
      engineName: engineName,
    );
  }

  @override
  Future<void> dispose() async {}
}

void main() {
  group('Model catalog fixes (Rerankers, GGUF, Persian OCR)', () {
    test('Reranker catalog replaces broken mmarco URL with 3 verified Apache-2.0 ONNX entries', () {
      final rerankers = ModelCatalogRegistry.forRole(ModelRole.reranker);
      final ids = rerankers.map((e) => e.id).toSet();
      expect(ids, contains(EmbeddingModelCatalog.msMarcoMiniLmRerankerId));
      expect(ids, contains(EmbeddingModelCatalog.multilingualRerankerId));
      expect(ids, contains(EmbeddingModelCatalog.bgeRerankerV2M3Id));

      for (final entry in rerankers) {
        expect(entry.role, ModelRole.reranker);
        expect(entry.downloadUrl, isNot(contains('mmarco-mMiniLMv2')));
        expect(entry.downloadUrl, startsWith('https://huggingface.co/'));
        expect(entry.tokenizerUrl, endsWith('tokenizer.json'));
      }
    });

    test('Local LLM catalog uses verified HuggingFace GGUF URLs and OCR catalog leads with Persian Fast & Best', () {
      final qwen7b = LocalLlmCatalog.entries.firstWhere((e) => e.id == LocalLlmCatalog.qwen257bQ4Id);
      expect(qwen7b.downloadUrl, contains('bartowski/Qwen2.5-7B-Instruct-GGUF'));

      expect(OcrLanguagePackCatalog.entries.first.id, OcrLanguagePackCatalog.persianFastId);
      expect(OcrLanguagePackCatalog.entries[1].id, OcrLanguagePackCatalog.persianBestId);
      expect(OcrLanguagePackCatalog.entries.first.ocrLanguageCode, 'fas');
      expect(OcrLanguagePackCatalog.entries[1].ocrLanguageCode, 'fas');
      expect(ModelCatalogRegistry.forRole(ModelRole.ocr), equals(OcrLanguagePackCatalog.entries));
    });
  });

  group('Persian OCR in-app pack manager & engine bridging', () {
    test('OcrLanguagePackManager imports local .traineddata, replaces pack, lists & deletes cleanly', () async {
      final db = FolioDatabase.inMemory();
      final root = await Directory.systemTemp.createTemp('folio_ocr_unit_');
      final importSrc = await Directory.systemTemp.createTemp('folio_ocr_src_');
      addTearDown(() async {
        await db.close();
        if (await root.exists()) await root.delete(recursive: true);
        if (await importSrc.exists()) await importSrc.delete(recursive: true);
      });

      // Fake valid non-HTML binary traineddata bytes.
      final fastBytes = Uint8List.fromList([0x54, 0x45, 0x53, 0x53, 0x00, 0x01, 0x02, 0x03, ...List<int>.filled(64, 7)]);
      final srcFast = File(p.join(importSrc.path, 'fas.traineddata'));
      await srcFast.writeAsBytes(fastBytes);

      final manager = OcrLanguagePackManager(
        modelRepository: DriftModelRepository(db),
        fileSystem: const DesktopFileSystemAdapter(),
        storageRootProvider: () async => root,
      );
      addTearDown(manager.dispose);

      final asset = await manager.importLocalTrainedData(locator: DocumentLocator.nativePath(srcFast.path), fileName: 'fas.traineddata');
      expect(asset.role, ModelRole.ocr);
      expect(asset.format, ModelFormat.traineddata);
      expect(OcrLanguagePackManager.languageCodeForAsset(asset), 'fas');

      final listed = await manager.listManagedPacks();
      expect(listed.map((p) => p.code), contains('fas'));

      // Replace existing pack with larger High Accuracy pack.
      final bestBytes = Uint8List.fromList([0x54, 0x45, 0x53, 0x53, 0x00, 0x02, ...List<int>.filled(128, 9)]);
      final srcBest = File(p.join(importSrc.path, 'persian_best.traineddata'));
      await srcBest.writeAsBytes(bestBytes);
      final replaced = await manager.importLocalTrainedData(
        locator: DocumentLocator.nativePath(srcBest.path),
        fileName: 'persian_best.traineddata',
        languageCodeOverride: 'fas',
      );
      expect(replaced.modelSize, bestBytes.length);

      await manager.deletePack(replaced.id);
      expect(await manager.listManagedPacks(), isEmpty);
    });

    test('TesseractOcrEngine discovers managed fas.traineddata alongside system eng and bridges mixed eng+fas', () async {
      final sysDir = await Directory.systemTemp.createTemp('folio_tess_sys_');
      final managedDir = await Directory.systemTemp.createTemp('folio_tess_mgr_');
      addTearDown(() async {
        if (await sysDir.exists()) await sysDir.delete(recursive: true);
        if (await managedDir.exists()) await managedDir.delete(recursive: true);
      });

      await File(p.join(sysDir.path, 'eng.traineddata')).writeAsBytes([1, 2, 3, 4]);
      await File(p.join(managedDir.path, 'fas.traineddata')).writeAsBytes([5, 6, 7, 8]);

      final recordedCalls = <List<String>>[];
      const tsvOutput =
          'level\tpage_num\tblock_num\tpar_num\tline_num\tword_num\tleft\ttop\twidth\theight\tconf\ttext\n'
          '5\t1\t1\t1\t1\t1\t10\t10\t80\t20\t95\tسلام\n';

      final engine = TesseractOcrEngine(
        configuredExecutablePath: 'tesseract',
        managedTessdataDirProvider: () async => managedDir,
        systemTessdataDirsOverride: [sysDir.path],
        processRunner: (exe, args, {stdinBytes, timeout = const Duration(seconds: 30)}) async {
          recordedCalls.add(args);
          if (args.contains('--version')) {
            return const TesseractProcessResult(exitCode: 0, stdout: 'tesseract 5.3.0', stderr: '');
          }
          if (args.contains('--list-langs')) {
            return const TesseractProcessResult(exitCode: 0, stdout: 'List of available languages in "${''}" (1):\neng\n', stderr: '');
          }
          expect(args, contains('--tessdata-dir'));
          final dirIdx = args.indexOf('--tessdata-dir');
          final bridgedDir = Directory(args[dirIdx + 1]);
          expect(File(p.join(bridgedDir.path, 'eng.traineddata')).existsSync(), isTrue);
          expect(File(p.join(bridgedDir.path, 'fas.traineddata')).existsSync(), isTrue);
          return const TesseractProcessResult(exitCode: 0, stdout: tsvOutput, stderr: '');
        },
      );

      final langs = await engine.getAvailableLanguages();
      expect(langs.map((l) => l.code), containsAll(['eng', 'fas']));

      final result = await engine.recognize(
        OcrImageInput.encoded(
          bytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0, 0, 0, 0]),
          sourceName: 'farsi_scan.png',
          mimeType: 'image/png',
          width: 200,
          height: 100,
        ),
        languages: const ['eng', 'fas'],
      );
      expect(result.fullText, contains('سلام'));
      expect(recordedCalls.any((a) => a.contains('eng+fas')), isTrue);
    });

    test('FallbackOcrEngine routes Persian requests to Tesseract when Windows primary lacks fas', () async {
      final primary = _StubOcrEngine(
        engineName: 'Windows.Media.Ocr',
        langs: const [OcrLanguagePack(code: 'eng', displayName: 'English')],
        recognizedText: 'latin',
      );
      final fallback = _StubOcrEngine(
        engineName: 'Tesseract OCR',
        langs: const [
          OcrLanguagePack(code: 'eng', displayName: 'English'),
          OcrLanguagePack(code: 'fas', displayName: 'Persian (Farsi)'),
        ],
        recognizedText: 'متن فارسی',
      );
      final combined = FallbackOcrEngine(primary: primary, fallback: fallback);

      final merged = await combined.getAvailableLanguages();
      expect(merged.map((l) => l.code), containsAll(['eng', 'fas']));

      final res = await combined.recognize(
        OcrImageInput.encoded(bytes: Uint8List(8), sourceName: 'farsi.png', mimeType: 'image/png'),
        languages: const ['eng', 'fas'],
      );
      expect(res.fullText, 'متن فارسی');
      expect(fallback.calls, 1);
      expect(primary.calls, 0);
    });
  });
}
