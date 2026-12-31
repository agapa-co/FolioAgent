import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/domain/ai/contracts/i_onnx_runtime_backend.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/i_ocr_engine.dart';
import 'package:folio_agent/services/models/managers/ocria_nano_model_manager.dart';
import 'package:folio_agent/services/platform/ocr/composite_ocr_engine.dart';
import 'package:folio_agent/services/platform/ocr/image_pixel_decoder.dart';
import 'package:folio_agent/services/platform/ocr/ocria_nano_ocr_engine.dart';
import 'package:path/path.dart' as p;

import '../helpers/office_epub_fixture_builders.dart';

class _MockOcriaSession implements IOnnxSession {
  final String modelName;
  final Map<String, OnnxTensorOutput> Function(Map<String, OnnxFloat32Tensor> inputs) onRunFloat32;
  bool closed = false;

  _MockOcriaSession({required this.modelName, required this.onRunFloat32});

  @override
  List<String> get inputNames => const ['x'];

  @override
  List<String> get outputNames => switch (modelName) {
    'det.onnx' => const ['prob'],
    'router.onnx' => const ['group', 'flip'],
    _ => const ['ids', 'conf'],
  };

  @override
  Future<Map<String, OnnxFloat32Tensor>> runInt64Inputs(Map<String, OnnxInt64Tensor> inputs) async => const {};

  @override
  Future<Map<String, OnnxTensorOutput>> runFloat32Inputs(Map<String, OnnxFloat32Tensor> inputs) async => onRunFloat32(inputs);

  @override
  Future<void> close() async {
    closed = true;
  }
}

class _MockOcriaBackend implements IOnnxRuntimeBackend {
  final Map<String, _MockOcriaSession> sessions;
  final List<String> openedPaths = [];

  _MockOcriaBackend(this.sessions);

  @override
  Future<List<String>> getAvailableExecutionProviders() async => const ['CPU'];

  @override
  Future<OnnxModelInspection> inspectModel(String modelPath) async => const OnnxModelInspection(inputNames: ['x'], outputNames: ['out']);

  @override
  Future<IOnnxSession> openSession(String modelPath, {int? intraOpThreads, int? interOpThreads}) async {
    openedPaths.add(modelPath);
    final base = p.basename(modelPath);
    final session = sessions[base];
    if (session == null) {
      throw ModelCompatibilityException('Unexpected ONNX model requested: $base');
    }
    return session;
  }
}

Future<Directory> _createFakeOcriaBundleDir({bool full = false}) async {
  final dir = await Directory.systemTemp.createTemp('folio_ocria_bundle_');
  await File(p.join(dir.path, 'config.json')).writeAsString(jsonEncode({'name': 'OCRia-nano-1.5', 'version': '1.5.0'}));
  await File(p.join(dir.path, 'det.meta.json')).writeAsString(jsonEncode({'thresh': 0.55}));
  await File(p.join(dir.path, 'det.onnx')).writeAsBytes(List<int>.filled(32, 1));
  await File(p.join(dir.path, 'router.onnx')).writeAsBytes(List<int>.filled(32, 2));

  // Minimal Latin charset: index 0 -> ' ', 1 -> 'H', 2 -> 'I', 3 -> '2', 4 -> '0', 5 -> '6'
  await File(p.join(dir.path, 'rec_latin.meta.json')).writeAsString(jsonEncode({'visual_rtl': false, 'input_h': 48}));
  await File(p.join(dir.path, 'rec_latin.charset.json')).writeAsString(jsonEncode([' ', 'H', 'I', '2', '0', '6']));
  await File(p.join(dir.path, 'rec_latin.onnx')).writeAsBytes(List<int>.filled(32, 3));

  // Minimal RTL Persian/Arabic charset: index 0 -> ' ', 1 -> 'س', 2 -> 'ل', 3 -> 'ا', 4 -> 'م', 5 -> '2', 6 -> '6'
  await File(p.join(dir.path, 'rec_rtl.meta.json')).writeAsString(jsonEncode({'visual_rtl': true, 'input_h': 48}));
  await File(p.join(dir.path, 'rec_rtl.charset.json')).writeAsString(jsonEncode([' ', 'س', 'ل', 'ا', 'م', '2', '6']));
  await File(p.join(dir.path, 'rec_rtl.onnx')).writeAsBytes(List<int>.filled(32, 4));

  if (full) {
    for (final script in const ['cjk', 'world']) {
      await File(p.join(dir.path, 'rec_$script.meta.json')).writeAsString(jsonEncode({'visual_rtl': false, 'input_h': 48}));
      await File(p.join(dir.path, 'rec_$script.charset.json')).writeAsString(jsonEncode([' ', 'A']));
      await File(p.join(dir.path, 'rec_$script.onnx')).writeAsBytes(List<int>.filled(32, 5));
    }
  }

  return dir;
}

void main() {
  group('OcriaNanoCatalog & OcriaNanoModelManager bundle inspection', () {
    test('catalog defines Core and Full ONNX bundles with RAIL-M license and verified SHA-256 hashes', () {
      expect(OcriaNanoCatalog.entries, hasLength(2));
      final core = OcriaNanoCatalog.findById(OcriaNanoCatalog.coreId)!;
      final full = OcriaNanoCatalog.findById(OcriaNanoCatalog.fullId)!;

      expect(core.format, ModelFormat.onnx);
      expect(core.role, ModelRole.ocr);
      expect(core.license, OcriaNanoCatalog.licenseName);
      expect(core.isMultiFileBundle, isTrue);
      expect(core.bundleFiles!.map((f) => f.relativePath), containsAll(['det.onnx', 'router.onnx', 'rec_latin.onnx', 'rec_rtl.onnx']));
      expect(full.bundleFiles!.map((f) => f.relativePath), containsAll(['rec_cjk.onnx', 'rec_world.onnx']));
      expect(OcriaNanoCatalog.baseUrl, isNot(contains('/resolve/main')));
      expect(OcriaNanoCatalog.baseUrl, contains('/resolve/${OcriaNanoCatalog.pinnedRevision}'));
      for (final f in full.bundleFiles!) {
        expect(f.downloadUrl, isNot(contains('/resolve/main')));
        if (f.relativePath.endsWith('.onnx')) {
          expect(f.expectedSha256, isNotNull);
          expect(f.expectedSha256!.length, 64);
        }
      }
      expect(ModelCatalogRegistry.findById(OcriaNanoCatalog.coreId), isNotNull);
    });

    test('inspectBundleDirectory distinguishes Core vs Full bundles cleanly', () async {
      final coreDir = await _createFakeOcriaBundleDir(full: false);
      final fullDir = await _createFakeOcriaBundleDir(full: true);
      addTearDown(() async {
        await coreDir.delete(recursive: true);
        await fullDir.delete(recursive: true);
      });

      final coreInfo = OcriaNanoModelManager.inspectBundleDirectory(coreDir);
      expect(coreInfo, isNotNull);
      expect(coreInfo!.isValid, isTrue);
      expect(coreInfo.isFull, isFalse);
      expect(coreInfo.availableScripts, {'latin', 'rtl'});

      final fullInfo = OcriaNanoModelManager.inspectBundleDirectory(fullDir);
      expect(fullInfo, isNotNull);
      expect(fullInfo!.isFull, isTrue);
      expect(fullInfo.availableScripts, {'latin', 'rtl', 'cjk', 'world'});
    });
  });

  group('OcriaNanoOcrEngine ONNX pipeline & RTL visual-to-logical reordering', () {
    test('reorderVisualRtlToLogical converts visual Persian/Arabic readings while preserving embedded digits', () {
      // Visual left-to-right of "سلام 2026": digits "2026" on left, "مالس" on right -> logical "سلام 2026"
      expect(OcriaNanoOcrEngine.reorderVisualRtlToLogical('2026 مالس'), 'سلام 2026');
      expect(OcriaNanoOcrEngine.reorderVisualRtlToLogical('مالس'), 'سلام');
    });

    test('ImagePixelDecoder decodes 24-bit BMP and performs grayscale, crop, resize, and rot90', () async {
      final bmp = Phase4FixtureBuilders.buildTextBmp('AB', scale: 2, padding: 8);
      final rgb = await ImagePixelDecoder.decodeInput(OcrImageInput.encoded(bytes: bmp, sourceName: 'ab.bmp'));
      expect(rgb.width, greaterThan(16));
      expect(rgb.height, greaterThan(16));
      expect(rgb.channels, 3);

      final gray = rgb.toGray();
      expect(gray.channels, 1);
      final resized = gray.resize(64, 32);
      expect(resized.width, 64);
      expect(resized.height, 32);
      final rotated = resized.rot90(2);
      expect(rotated.width, 64);
      expect(rotated.height, 32);
    });

    test('executes full det -> router -> rec_latin & rec_rtl pipeline with normalized bounding boxes', () async {
      final bundleDir = await _createFakeOcriaBundleDir(full: false);
      addTearDown(() async => bundleDir.delete(recursive: true));

      final detSession = _MockOcriaSession(
        modelName: 'det.onnx',
        onRunFloat32: (inputs) {
          final shape = inputs['x']!.shape; // [1, 3, H, W]
          final h = shape[2];
          final w = shape[3];
          final ph = h ~/ 2;
          final pw = w ~/ 2;
          final prob = Float32List(ph * pw);
          // Paint two horizontal text lines: top line (Latin), bottom line (Persian RTL).
          for (var y = (ph * 0.15).round(); y < (ph * 0.25).round(); y++) {
            for (var x = (pw * 0.10).round(); x < (pw * 0.80).round(); x++) {
              prob[y * pw + x] = 0.92;
            }
          }
          for (var y = (ph * 0.65).round(); y < (ph * 0.75).round(); y++) {
            for (var x = (pw * 0.10).round(); x < (pw * 0.80).round(); x++) {
              prob[y * pw + x] = 0.94;
            }
          }
          return {
            'prob': OnnxTensorOutput.float32(data: prob, shape: [1, 1, ph, pw]),
          };
        },
      );

      final routerSession = _MockOcriaSession(
        modelName: 'router.onnx',
        onRunFloat32: (inputs) {
          final batch = inputs['x']!.shape[0];
          expect(batch, 2);
          // Line 0 -> strong Latin (idx 0), Line 1 -> strong RTL (idx 2, p > 0.9 override).
          final group = Float32List.fromList([
            6.0, -2.0, -2.0, -2.0, // Line 0: Latin
            -2.0, -2.0, 8.0, -2.0, // Line 1: RTL
          ]);
          final flip = Float32List.fromList([5.0, -2.0, -2.0, -2.0, 5.0, -2.0, -2.0, -2.0]);
          return {
            'group': OnnxTensorOutput.float32(data: group, shape: [2, 4]),
            'flip': OnnxTensorOutput.float32(data: flip, shape: [2, 4]),
          };
        },
      );

      final latinSession = _MockOcriaSession(
        modelName: 'rec_latin.onnx',
        onRunFloat32: (inputs) {
          final shape = inputs['x']!.shape;
          final w = shape[3];
          final steps = w ~/ 4;
          final ids = Int64List(steps);
          final conf = Float32List(steps)..fillRange(0, steps, 0.95);
          // Emit "HI 206" (1-based indices into [' ', 'H', 'I', '2', '0', '6'])
          if (w > 64) {
            ids[1] = 2; // H
            ids[2] = 2; // duplicate collapsed by CTC
            ids[3] = 3; // I
            ids[5] = 1; // space
            ids[7] = 4; // 2
            ids[8] = 5; // 0
            ids[9] = 6; // 6
          }
          return {
            'ids': OnnxTensorOutput.int64(data: ids, shape: [1, steps]),
            'conf': OnnxTensorOutput.float32(data: conf, shape: [1, steps]),
          };
        },
      );

      final rtlSession = _MockOcriaSession(
        modelName: 'rec_rtl.onnx',
        onRunFloat32: (inputs) {
          final shape = inputs['x']!.shape;
          final w = shape[3];
          final steps = w ~/ 4;
          final ids = Int64List(steps);
          final conf = Float32List(steps)..fillRange(0, steps, 0.93);
          // Emit visual order "مالس" -> ids [5='م', 4='ا', 3='ل', 2='س'] -> reorders to logical "سلام"!
          if (w > 64) {
            ids[1] = 5; // م
            ids[2] = 4; // ا
            ids[3] = 3; // ل
            ids[4] = 2; // س
          }
          return {
            'ids': OnnxTensorOutput.int64(data: ids, shape: [1, steps]),
            'conf': OnnxTensorOutput.float32(data: conf, shape: [1, steps]),
          };
        },
      );

      final backend = _MockOcriaBackend({
        'det.onnx': detSession,
        'router.onnx': routerSession,
        'rec_latin.onnx': latinSession,
        'rec_rtl.onnx': rtlSession,
      });

      final engine = OcriaNanoOcrEngine(backend: backend, bundleDirProvider: () async => bundleDir);
      addTearDown(engine.dispose);

      final status = await engine.getStatus();
      expect(status.isAvailable, isTrue);
      expect(status.availableLanguages.any((l) => l.code == 'fas'), isTrue);
      expect(status.availableLanguages.any((l) => l.code == 'eng'), isTrue);

      final bgra = Uint8List(320 * 240 * 4)..fillRange(0, 320 * 240 * 4, 0xFF);
      final result = await engine.recognize(
        OcrImageInput.bgraBitmap(pixels: bgra, width: 320, height: 240, sourceName: 'bilingual.pdf#page=1'),
        languages: const ['eng', 'fas'],
      );

      expect(result.blocks, hasLength(2));
      expect(result.blocks[0].text, 'HI 206');
      expect(result.blocks[0].words.map((w) => w.text), ['HI', '206']);
      expect(result.blocks[1].text, 'سلام');
      expect(result.blocks[0].boundingBox.y, lessThan(result.blocks[1].boundingBox.y));
    });
  });

  group('CompositeOcrEngine preference routing & fallback', () {
    test('routes to OCRia-nano in auto mode when installed and falls back cleanly when absent or platformDefault selected', () async {
      final emptyDir = await Directory.systemTemp.createTemp('folio_ocria_empty_');
      addTearDown(() async => emptyDir.delete(recursive: true));

      final unavailableOcria = OcriaNanoOcrEngine(backend: _MockOcriaBackend(const {}), bundleDirProvider: () async => emptyDir);
      final fallbackPlatform = FakeOcrEngine(isAvailable: true);
      var pref = OcrEnginePreference.auto;

      final composite = CompositeOcrEngine(ocriaEngine: unavailableOcria, platformEngine: fallbackPlatform, preferenceProvider: () => pref);
      addTearDown(composite.dispose);

      final status1 = await composite.getStatus();
      expect(status1.isAvailable, isTrue);
      expect(status1.engineName, fallbackPlatform.engineName);

      final res = await composite.recognize(OcrImageInput.encoded(bytes: Phase4FixtureBuilders.buildTextBmp('TEST'), sourceName: 't.bmp'));
      expect(res.fullText, contains('INV-9042'));
      expect(fallbackPlatform.recognizedInputs, hasLength(1));

      // Verify platformDefault honors platform engine preference.
      pref = OcrEnginePreference.platformDefault;
      expect(composite.engineName, fallbackPlatform.engineName);
    });
  });
}
