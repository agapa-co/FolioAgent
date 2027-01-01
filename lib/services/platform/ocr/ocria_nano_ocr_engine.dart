import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:folio_agent/domain/ai/contracts/i_onnx_runtime_backend.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/i_ocr_engine.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:folio_agent/services/models/managers/ocria_nano_model_manager.dart';
import 'package:folio_agent/services/platform/ocr/image_pixel_decoder.dart';
import 'package:path/path.dart' as p;

/// Detected text line rectangle in original image pixel coordinates.
class _DetectedLineBox {
  double x0;
  double y0;
  double x1;
  double y1;
  final double score;

  _DetectedLineBox({required this.x0, required this.y0, required this.x1, required this.y1, required this.score});

  double get width => math.max(1.0, x1 - x0);
  double get height => math.max(1.0, y1 - y0);
  double get centerY => (y0 + y1) * 0.5;
}

class _LoadedRecognizer {
  final String script;
  final IOnnxSession session;
  final List<String> charset;
  final bool visualRtl;
  final int inputHeight;
  final double xScale;
  final int stride;

  const _LoadedRecognizer({
    required this.script,
    required this.session,
    required this.charset,
    required this.visualRtl,
    required this.inputHeight,
    required this.xScale,
    required this.stride,
  });
}

/// Decoded text, mean confidence, and horizontal word spans for a single OCR line.
class OcriaLineRead {
  final String text;
  final double confidence;
  final List<({String text, double x0, double x1})> words;

  const OcriaLineRead({required this.text, required this.confidence, this.words = const []});
}

/// 100% offline neural ONNX OCR engine running `llamaindex/OCRia-nano` (v1.5)
/// in-process through FolioAgent's [IOnnxRuntimeBackend] (`flutter_onnxruntime`).
///
/// Pipeline stages (matching LiteParse's `ocria` reference):
/// 1. `det.onnx`: Segmentation line detector (RGB NCHW, `(px / 127.5) - 1.0`,
/// 4-connected components expanded by `SHRINK = 0.3`).
/// 2. `router.onnx`: Script (`latin`, `cjk`, `rtl`, `world`) & 4-way orientation
/// router (grayscale `32x512` tiled line crops).
/// 3. `rec_<script>.onnx`: Batched in-graph CTC recognizers (`H=48`, padded to
/// 128 px width buckets with `1.0`) with visual-to-logical RTL reordering for
/// Persian/Arabic/Hebrew.
class OcriaNanoOcrEngine implements IOcrEngine {
  static const List<String> routerGroups = ['latin', 'cjk', 'rtl', 'world'];
  static const double _detShrinkRatio = 0.3;
  static const int _detDefaultLongSide = 1600;
  static const double _detMinScore = 0.6;
  static const double _detDefaultThresh = 0.55;
  static const double _detMergeGapRatio = 0.6;
  static const int _routerHeight = 32;
  static const int _routerWidth = 512;
  static const int _routerBatchSize = 32;
  static const int _recBatchSize = 16;
  static const int _recBucketWidth = 128;

  final IOnnxRuntimeBackend _backend;
  final Future<Directory?> Function() _bundleDirProvider;
  final EncodedImageDecoder? _encodedDecoder;
  final int intraOpThreads;

  final StreamController<void> _statusChangesController = StreamController<void>.broadcast();
  OcriaNanoBundleInspection? _cachedInspection;
  IOnnxSession? _detSession;
  IOnnxSession? _routerSession;
  double _detThresh = _detDefaultThresh;
  final Map<String, _LoadedRecognizer> _recognizers = {};
  bool _isProcessing = false;
  DateTime? _lastRecognizedAt;
  Duration? _lastElapsed;
  bool _disposed = false;

  /// Emits whenever ONNX sessions load, close, or OCR recognition starts/finishes.
  Stream<void> get statusChanges => _statusChangesController.stream;

  /// Whether ONNX detection/routing/recognition sessions are currently resident in memory.
  bool get isModelLoaded => _detSession != null || _routerSession != null || _recognizers.isNotEmpty;

  void _notifyStatusChanged() {
    if (!_disposed && !_statusChangesController.isClosed) {
      _statusChangesController.add(null);
    }
  }

  OcriaNanoOcrEngine({
    required IOnnxRuntimeBackend backend,
    required Future<Directory?> Function() bundleDirProvider,
    EncodedImageDecoder? encodedDecoder,
    this.intraOpThreads = 2,
  }) : _backend = backend,
       _bundleDirProvider = bundleDirProvider,
       _encodedDecoder = encodedDecoder;

  @override
  String get engineName => 'OCRia-nano (Offline ONNX)';

  /// Clears cached bundle discovery and closes active ONNX sessions (called after install/delete).
  Future<void> invalidateBundleCache() async {
    _cachedInspection = null;
    await _closeSessions();
  }

  Future<OcriaNanoBundleInspection?> _inspectBundle() async {
    if (_disposed) return null;
    if (_cachedInspection != null) return _cachedInspection;
    try {
      final dir = await _bundleDirProvider();
      if (dir == null) return null;
      final inspection = OcriaNanoModelManager.inspectBundleDirectory(dir);
      _cachedInspection = inspection;
      return inspection;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<OcrEngineStatus> getStatus() async {
    if (_disposed) {
      return OcrEngineStatus(isAvailable: false, engineName: engineName, statusMessage: 'OCRia-nano engine disposed.');
    }
    final inspection = await _inspectBundle();
    if (inspection == null) {
      return OcrEngineStatus(
        isAvailable: false,
        engineName: engineName,
        statusMessage: 'OCRia-nano is not installed yet. Install it in Models -> OCR for high-accuracy offline neural OCR.',
      );
    }

    final langs = _languagePacksForScripts(inspection.availableScripts);
    final profileLabel = inspection.isFull ? 'Full' : 'Core';
    final loaded = isModelLoaded;
    final lastTiming = _lastElapsed != null
        ? ' · last scan ${_lastElapsed!.inMilliseconds < 1000 ? '${_lastElapsed!.inMilliseconds} ms' : '${(_lastElapsed!.inMilliseconds / 1000).toStringAsFixed(1)} s'}'
        : '';
    final statusMsg = _isProcessing
        ? 'Recognizing with OCRia-nano ${inspection.version} $profileLabel (ONNX CPU)...'
        : (loaded
              ? 'Loaded in memory (ONNX CPU · ${inspection.availableScripts.join(', ')})$lastTiming'
              : 'Ready offline (OCRia-nano ${inspection.version} $profileLabel · ${inspection.availableScripts.join(', ')})$lastTiming');
    return OcrEngineStatus(
      isAvailable: true,
      engineName: 'OCRia-nano ${inspection.version} $profileLabel (ONNX)',
      statusMessage: statusMsg,
      availableLanguages: langs,
      isModelLoaded: loaded,
      isProcessing: _isProcessing,
      activeBackend: 'ONNX CPU',
      lastRecognizedAt: _lastRecognizedAt,
      lastElapsed: _lastElapsed,
    );
  }

  @override
  Future<List<OcrLanguagePack>> getAvailableLanguages() async {
    final inspection = await _inspectBundle();
    if (inspection == null) return const [];
    return _languagePacksForScripts(inspection.availableScripts);
  }

  @override
  Future<OcrResult> recognize(OcrImageInput input, {List<String> languages = const ['eng']}) async {
    if (_disposed) {
      throw const OcrException('OCRia-nano engine has been disposed.');
    }
    final inspection = await _inspectBundle();
    if (inspection == null) {
      throw const OcrException('OCRia-nano ONNX bundle is not installed.');
    }

    final sw = Stopwatch()..start();
    _isProcessing = true;
    _notifyStatusChanged();
    try {
      final rgb = await ImagePixelDecoder.decodeInput(input, encodedDecoder: _encodedDecoder);
      await _ensureCoreSessionsLoaded(inspection);

      // 1. Detect text line bounding boxes.
      final lineBoxes = await _detectLines(rgb);
      if (lineBoxes.isEmpty) {
        sw.stop();
        _lastRecognizedAt = DateTime.now().toUtc();
        _lastElapsed = sw.elapsed;
        return OcrResult(
          fullText: '',
          blocks: const [],
          imageWidth: rgb.width,
          imageHeight: rgb.height,
          languageCode: _formatLanguageSummary(languages, inspection.availableScripts),
          engineName: engineName,
          elapsed: sw.elapsed,
        );
      }

      // 2. Crop detected lines and run script + orientation router.
      var crops = <RgbImage>[for (final box in lineBoxes) _cropLineBox(rgb, box)];

      final routed = await _routeLines(crops, availableScripts: inspection.availableScripts, requestedLanguages: languages);
      if (routed.flip180) {
        crops = [for (final c in crops) c.rot90(2)];
      }

      // 3. Group line indices by routed script and run each recognizer in width-sorted batches.
      final indicesByScript = <String, List<int>>{};
      for (var i = 0; i < routed.scripts.length; i++) {
        indicesByScript.putIfAbsent(routed.scripts[i], () => []).add(i);
      }

      final lineReads = List<OcriaLineRead?>.filled(lineBoxes.length, null);
      for (final entry in indicesByScript.entries) {
        final recognizer = await _getOrLoadRecognizer(inspection, entry.key);
        if (recognizer == null) continue;
        final batchCrops = [for (final idx in entry.value) crops[idx]];
        final reads = await _recognizeLines(recognizer, batchCrops);
        for (var j = 0; j < entry.value.length; j++) {
          lineReads[entry.value[j]] = reads[j];
        }
      }

      // 4. Assemble line reads into cohesive paragraph blocks with normalized [0..1] bboxes.
      final blocks = _groupLinesIntoBlocks(boxes: lineBoxes, reads: lineReads, imageWidth: rgb.width, imageHeight: rgb.height);

      sw.stop();
      _lastRecognizedAt = DateTime.now().toUtc();
      _lastElapsed = sw.elapsed;
      final fullText = blocks.map((b) => b.text).join('\n\n');
      return OcrResult(
        fullText: fullText,
        blocks: blocks,
        imageWidth: rgb.width,
        imageHeight: rgb.height,
        languageCode: _formatLanguageSummary(languages, routed.usedScripts),
        engineName: engineName,
        elapsed: sw.elapsed,
      );
    } finally {
      _isProcessing = false;
      _notifyStatusChanged();
    }
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    _cachedInspection = null;
    await _closeSessions();
    await _statusChangesController.close();
  }

  Future<void> _closeSessions() async {
    final hadSessions = isModelLoaded;
    final det = _detSession;
    _detSession = null;
    if (det != null) {
      try {
        await det.close();
      } catch (_) {}
    }

    final router = _routerSession;
    _routerSession = null;
    if (router != null) {
      try {
        await router.close();
      } catch (_) {}
    }

    final recs = _recognizers.values.toList();
    _recognizers.clear();
    for (final r in recs) {
      try {
        await r.session.close();
      } catch (_) {}
    }
    if (hadSessions) {
      _notifyStatusChanged();
    }
  }

  Future<void> _ensureCoreSessionsLoaded(OcriaNanoBundleInspection inspection) async {
    if (_detSession == null) {
      final metaFile = File(p.join(inspection.directory.path, 'det.meta.json'));
      if (metaFile.existsSync()) {
        try {
          final decoded = jsonDecode(metaFile.readAsStringSync());
          if (decoded is Map && decoded['thresh'] is num) {
            _detThresh = (decoded['thresh'] as num).toDouble().clamp(0.1, 0.95);
          }
        } catch (_) {}
      }
      _detSession = await _backend.openSession(
        p.join(inspection.directory.path, 'det.onnx'),
        intraOpThreads: intraOpThreads,
        interOpThreads: 1,
      );
    }

    _routerSession ??= await _backend.openSession(
      p.join(inspection.directory.path, 'router.onnx'),
      intraOpThreads: intraOpThreads,
      interOpThreads: 1,
    );
  }

  Future<_LoadedRecognizer?> _getOrLoadRecognizer(OcriaNanoBundleInspection inspection, String script) async {
    final cached = _recognizers[script];
    if (cached != null) return cached;

    final targetScript = inspection.availableScripts.contains(script) ? script : inspection.availableScripts.first;
    if (_recognizers.containsKey(targetScript)) return _recognizers[targetScript];

    final onnxPath = p.join(inspection.directory.path, 'rec_$targetScript.onnx');
    final charsetPath = p.join(inspection.directory.path, 'rec_$targetScript.charset.json');
    final metaPath = p.join(inspection.directory.path, 'rec_$targetScript.meta.json');

    final charsetRaw = jsonDecode(await File(charsetPath).readAsString());
    if (charsetRaw is! List) {
      throw OcrException('Invalid charset JSON for OCRia-nano recognizer "$targetScript".');
    }
    final charset = [for (final item in charsetRaw) item.toString()];

    var visualRtl = targetScript == 'rtl';
    var inputH = 48;
    var xScale = 1.0;
    final metaFile = File(metaPath);
    if (metaFile.existsSync()) {
      try {
        final meta = jsonDecode(await metaFile.readAsString());
        if (meta is Map) {
          if (meta['visual_rtl'] is bool) visualRtl = meta['visual_rtl'] as bool;
          if (meta['input_h'] is num) inputH = (meta['input_h'] as num).toInt().clamp(16, 128);
          if (meta['xscale'] is num) xScale = (meta['xscale'] as num).toDouble().clamp(0.25, 4.0);
        }
      } catch (_) {}
    }

    final session = await _backend.openSession(onnxPath, intraOpThreads: intraOpThreads, interOpThreads: 1);

    // Probe timestep stride via a tiny 64px dummy run (matches LiteParse Recognizer::with_config).
    var stride = 4;
    try {
      final inputName = session.inputNames.isNotEmpty ? session.inputNames.first : 'x';
      final probeData = Float32List(inputH * 64)..fillRange(0, inputH * 64, 1.0);
      final probeOut = await session.runFloat32Inputs({
        inputName: OnnxFloat32Tensor(data: probeData, shape: [1, 1, inputH, 64]),
      });
      final idsTensor = probeOut['ids'] ?? (probeOut.isNotEmpty ? probeOut.values.first : null);
      if (idsTensor != null && idsTensor.shape.length >= 2 && idsTensor.shape[1] > 0) {
        stride = math.max(1, 64 ~/ idsTensor.shape[1]);
      }
    } catch (e) {
      Log.w('OCRia-nano stride probe fallback (using stride=4) for $targetScript: $e');
    }

    final loaded = _LoadedRecognizer(
      script: targetScript,
      session: session,
      charset: charset,
      visualRtl: visualRtl,
      inputHeight: inputH,
      xScale: xScale,
      stride: stride,
    );
    _recognizers[targetScript] = loaded;
    return loaded;
  }

  /// Stage 1: Run `det.onnx` and extract reading-order text line boxes.
  Future<List<_DetectedLineBox>> _detectLines(RgbImage img) async {
    final session = _detSession!;
    final bigW = img.width.toDouble();
    final bigH = img.height.toDouble();
    final scale = math.min(1.0, _detDefaultLongSide / math.max(bigW, bigH));
    final h = math.max(32, ((bigH * scale / 32.0).round()) * 32);
    final w = math.max(32, ((bigW * scale / 32.0).round()) * 32);
    final sx = w / bigW;
    final sy = h / bigH;

    final small = img.resize(w, h);
    final planeSize = h * w;
    final inputData = Float32List(3 * planeSize);
    for (var i = 0; i < planeSize; i++) {
      final p = i * 3;
      inputData[i] = small.data[p] / 127.5 - 1.0;
      inputData[planeSize + i] = small.data[p + 1] / 127.5 - 1.0;
      inputData[2 * planeSize + i] = small.data[p + 2] / 127.5 - 1.0;
    }

    final inputName = session.inputNames.isNotEmpty ? session.inputNames.first : 'x';
    final outputs = await session.runFloat32Inputs({
      inputName: OnnxFloat32Tensor(data: inputData, shape: [1, 3, h, w]),
    });
    final probOut = outputs['prob'] ?? outputs.values.first;
    final prob = probOut.asFloat32;
    final shape = probOut.shape;
    final ph = shape.length >= 4 ? shape[2] : (shape.length >= 2 ? shape[shape.length - 2] : h);
    final pw = shape.length >= 4 ? shape[3] : (shape.length >= 2 ? shape[shape.length - 1] : w);
    if (ph <= 0 || pw <= 0 || prob.length < ph * pw) return const [];

    final strideX = w / pw;
    final strideY = h / ph;

    // 4-connected components over probability map > _detThresh.
    final visited = Uint8List(ph * pw);
    final queue = <int>[];
    final boxes = <_DetectedLineBox>[];

    for (var y = 0; y < ph; y++) {
      for (var x = 0; x < pw; x++) {
        final start = y * pw + x;
        if (visited[start] != 0 || prob[start] <= _detThresh) continue;
        visited[start] = 1;
        queue.clear();
        queue.add(start);

        var minX = x;
        var maxX = x;
        var minY = y;
        var maxY = y;
        var probSum = 0.0;
        var count = 0;
        var head = 0;

        while (head < queue.length) {
          final idx = queue[head++];
          final cx = idx % pw;
          final cy = idx ~/ pw;
          probSum += prob[idx];
          count += 1;
          if (cx < minX) minX = cx;
          if (cx > maxX) maxX = cx;
          if (cy < minY) minY = cy;
          if (cy > maxY) maxY = cy;

          if (cx > 0) {
            final n = idx - 1;
            if (visited[n] == 0 && prob[n] > _detThresh) {
              visited[n] = 1;
              queue.add(n);
            }
          }
          if (cx + 1 < pw) {
            final n = idx + 1;
            if (visited[n] == 0 && prob[n] > _detThresh) {
              visited[n] = 1;
              queue.add(n);
            }
          }
          if (cy > 0) {
            final n = idx - pw;
            if (visited[n] == 0 && prob[n] > _detThresh) {
              visited[n] = 1;
              queue.add(n);
            }
          }
          if (cy + 1 < ph) {
            final n = idx + pw;
            if (visited[n] == 0 && prob[n] > _detThresh) {
              visited[n] = 1;
              queue.add(n);
            }
          }
        }

        if (count < 2) continue;
        final meanScore = probSum / count;
        if (meanScore < _detMinScore) continue;

        final rawX0 = minX * strideX;
        final rawY0 = minY * strideY;
        final rawX1 = (maxX + 1) * strideX;
        final rawY1 = (maxY + 1) * strideY;
        final kernelH = rawY1 - rawY0;
        final lineH = kernelH / (1.0 - 2.0 * _detShrinkRatio);
        final expand = _detShrinkRatio * lineH;

        final origX0 = ((rawX0 - expand) / sx).clamp(0.0, bigW - 1.0);
        final origY0 = ((rawY0 - expand) / sy).clamp(0.0, bigH - 1.0);
        final origX1 = ((rawX1 + expand) / sx).clamp(origX0 + 1.0, bigW);
        final origY1 = ((rawY1 + expand) / sy).clamp(origY0 + 1.0, bigH);

        boxes.add(_DetectedLineBox(x0: origX0, y0: origY0, x1: origX1, y1: origY1, score: meanScore));
      }
    }

    if (boxes.isEmpty) return const [];
    final merged = _mergeCollinearLines(boxes);
    _sortReadingOrder(merged);
    return merged;
  }

  /// Merges collinear horizontal line segments separated by small horizontal gaps (< 0.6 * lineHeight).
  static List<_DetectedLineBox> _mergeCollinearLines(List<_DetectedLineBox> input) {
    final sorted = List<_DetectedLineBox>.of(input)
      ..sort((a, b) {
        final dy = a.centerY.compareTo(b.centerY);
        return dy != 0 ? dy : a.x0.compareTo(b.x0);
      });

    final out = <_DetectedLineBox>[];
    for (final box in sorted) {
      var merged = false;
      for (var i = out.length - 1; i >= 0; i--) {
        final prev = out[i];
        final minH = math.min(prev.height, box.height);
        final maxH = math.max(prev.height, box.height);
        if (maxH > minH * 1.8) continue;

        final overlapY = math.min(prev.y1, box.y1) - math.max(prev.y0, box.y0);
        if (overlapY < minH * 0.5) continue;

        final gapX = math.max(box.x0 - prev.x1, prev.x0 - box.x1);
        if (gapX <= minH * _detMergeGapRatio) {
          prev.x0 = math.min(prev.x0, box.x0);
          prev.y0 = math.min(prev.y0, box.y0);
          prev.x1 = math.max(prev.x1, box.x1);
          prev.y1 = math.max(prev.y1, box.y1);
          merged = true;
          break;
        }
      }
      if (!merged) out.add(box);
    }
    return out;
  }

  static void _sortReadingOrder(List<_DetectedLineBox> boxes) {
    if (boxes.length <= 1) return;
    final heights = [for (final b in boxes) b.height]..sort();
    final medianH = math.max(8.0, heights[heights.length ~/ 2]);
    final rowBand = medianH * 0.6;
    boxes.sort((a, b) {
      if ((a.centerY - b.centerY).abs() > rowBand) {
        return a.centerY.compareTo(b.centerY);
      }
      return a.x0.compareTo(b.x0);
    });
  }

  static RgbImage _cropLineBox(RgbImage img, _DetectedLineBox box) {
    final crop = img.cropRect(box.x0.floor(), box.y0.floor(), box.x1.ceil(), box.y1.ceil());
    if (crop.height >= crop.width * 1.5) {
      return crop.rot90(1);
    }
    return crop;
  }

  /// Stage 2: Run `router.onnx` to pick script group per line and detect 180° flipped pages.
  Future<({List<String> scripts, bool flip180, Set<String> usedScripts})> _routeLines(
    List<RgbImage> crops, {
    required Set<String> availableScripts,
    required List<String> requestedLanguages,
  }) async {
    if (crops.isEmpty) {
      return (scripts: const <String>[], flip180: false, usedScripts: const <String>{});
    }

    final session = _routerSession!;
    final inputName = session.inputNames.isNotEmpty ? session.inputNames.first : 'x';

    final groupProbs = <List<double>>[];
    final orientProbs = <List<double>>[];

    for (var start = 0; start < crops.length; start += _routerBatchSize) {
      final end = math.min(crops.length, start + _routerBatchSize);
      final batchLen = end - start;
      final tensorData = Float32List(batchLen * _routerHeight * _routerWidth);

      for (var b = 0; b < batchLen; b++) {
        final gray = crops[start + b].toGray();
        final scaledW = math.max(8, (gray.width * _routerHeight / math.max(1, gray.height)).round());
        final resized = gray.resize(scaledW, _routerHeight);
        final batchOff = b * _routerHeight * _routerWidth;
        for (var y = 0; y < _routerHeight; y++) {
          final dstRow = batchOff + y * _routerWidth;
          final srcRow = y * resized.width;
          for (var x = 0; x < _routerWidth; x++) {
            final v = resized.data[srcRow + (x % resized.width)];
            tensorData[dstRow + x] = v / 127.5 - 1.0;
          }
        }
      }

      final outputs = await session.runFloat32Inputs({
        inputName: OnnxFloat32Tensor(data: tensorData, shape: [batchLen, 1, _routerHeight, _routerWidth]),
      });

      final gRaw = (outputs['group'] ?? outputs.values.first).asFloat32;
      final fRaw = (outputs['flip'] ?? (outputs.length > 1 ? outputs.values.elementAt(1) : outputs.values.first)).asFloat32;
      final fDim = math.max(2, fRaw.length ~/ math.max(1, batchLen));

      for (var b = 0; b < batchLen; b++) {
        groupProbs.add(_softmax(gRaw, b * 4, 4));
        final op = _softmax(fRaw, b * fDim, fDim);
        if (fDim >= 4) {
          orientProbs.add([op[0], op[1], op[2], op[3]]);
        } else {
          orientProbs.add([op[0], 0.0, op[1], 0.0]);
        }
      }
    }

    // Width-weighted page-level script & orientation voting (matches LiteParse Router::route).
    final share = List<double>.filled(4, 0.0);
    final orientShare = List<double>.filled(4, 0.0);
    var weightSum = 0.0;
    for (var i = 0; i < crops.length; i++) {
      final w = crops[i].width.toDouble();
      weightSum += w;
      for (var k = 0; k < 4; k++) {
        share[k] += groupProbs[i][k] * w;
        orientShare[k] += orientProbs[i][k] * w;
      }
    }
    if (weightSum > 0) {
      for (var k = 0; k < 4; k++) {
        share[k] /= weightSum;
        orientShare[k] /= weightSum;
      }
    }

    var domIdx = _argmax(share);
    if (domIdx != 0 && share[domIdx] <= 0.65) {
      // Honor explicit user RTL hint when RTL share is strong even if slightly below 0.65.
      final userWantsRtl = requestedLanguages.any((l) {
        final iso = OcrLanguageCatalog.normalizeToIso3(l);
        return iso == 'fas' || iso == 'ara' || iso == 'heb';
      });
      if (domIdx == 2 && userWantsRtl && share[2] >= 0.35) {
        domIdx = 2;
      } else {
        domIdx = 0;
      }
    }

    String resolveInstalledScript(int groupIdx) {
      final name = routerGroups[groupIdx.clamp(0, 3)];
      if (availableScripts.contains(name)) return name;
      if (availableScripts.contains('latin')) return 'latin';
      return availableScripts.first;
    }

    final routedScripts = <String>[];
    final usedScripts = <String>{};
    for (var i = 0; i < crops.length; i++) {
      final own = _argmax(groupProbs[i]);
      final pMax = groupProbs[i][own];
      final crop = crops[i];
      final chosenIdx = (own != domIdx && pMax > 0.9 && crop.width >= 4.0 * crop.height) ? own : domIdx;
      final resolved = resolveInstalledScript(chosenIdx);
      routedScripts.add(resolved);
      usedScripts.add(resolved);
    }

    final flip180 = crops.length >= 3 && orientShare[2] > 0.7;
    return (scripts: routedScripts, flip180: flip180, usedScripts: usedScripts);
  }

  /// Stage 3: Run a script recognizer over width-sorted padded batches and decode CTC outputs.
  Future<List<OcriaLineRead>> _recognizeLines(_LoadedRecognizer rec, List<RgbImage> crops) async {
    if (crops.isEmpty) return const [];
    final effScale = math.max(1.0, rec.inputHeight * rec.xScale / 32.0);
    final maxW = math.max(1280, (1280 * effScale).ceil());
    final minW = math.max(8, rec.stride * 2);

    final prepped = <RgbImage>[
      for (final c in crops)
        () {
          final gray = c.toGray();
          final targetW = (gray.width * rec.inputHeight * rec.xScale / math.max(1, gray.height)).round().clamp(minW, maxW);
          return gray.resize(targetW, rec.inputHeight);
        }(),
    ];

    final order = List<int>.generate(prepped.length, (i) => i)..sort((a, b) => prepped[a].width.compareTo(prepped[b].width));
    final results = List<OcriaLineRead>.filled(prepped.length, const OcriaLineRead(text: '', confidence: 0.0));
    final inputName = rec.session.inputNames.isNotEmpty ? rec.session.inputNames.first : 'x';

    for (var start = 0; start < order.length; start += _recBatchSize) {
      final end = math.min(order.length, start + _recBatchSize);
      final batchIndices = order.sublist(start, end);
      final maxLineW = batchIndices.fold<int>(1, (m, idx) => math.max(m, prepped[idx].width));
      final bucketW = ((maxLineW + _recBucketWidth - 1) ~/ _recBucketWidth) * _recBucketWidth;

      final h = rec.inputHeight;
      final tensorData = Float32List(batchIndices.length * h * bucketW)..fillRange(0, batchIndices.length * h * bucketW, 1.0);

      for (var j = 0; j < batchIndices.length; j++) {
        final line = prepped[batchIndices[j]];
        final base = j * h * bucketW;
        for (var y = 0; y < h; y++) {
          final dstRow = base + y * bucketW;
          final srcRow = y * line.width;
          for (var x = 0; x < line.width; x++) {
            tensorData[dstRow + x] = line.data[srcRow + x] / 127.5 - 1.0;
          }
        }
      }

      final outputs = await rec.session.runFloat32Inputs({
        inputName: OnnxFloat32Tensor(data: tensorData, shape: [batchIndices.length, 1, h, bucketW]),
      });
      final idsOut = outputs['ids'] ?? outputs.values.first;
      final confOut = outputs['conf'] ?? (outputs.length > 1 ? outputs.values.elementAt(1) : null);

      final ids = idsOut.asInt64;
      final conf = confOut?.asFloat32;
      final tAll = idsOut.shape.length >= 2 ? idsOut.shape[1] : (ids.length ~/ math.max(1, batchIndices.length));

      for (var j = 0; j < batchIndices.length; j++) {
        final origIdx = batchIndices[j];
        final lineW = prepped[origIdx].width;
        final steps = math.min(tAll, math.max(1, lineW ~/ rec.stride));
        final decoded = decodeCtcSequence(
          ids: ids,
          conf: conf,
          offset: j * tAll,
          steps: steps,
          charset: rec.charset,
          lineWidth: lineW,
          stride: rec.stride,
          visualRtl: rec.visualRtl,
        );
        results[origIdx] = decoded;
      }
    }

    return results;
  }

  /// Decodes in-graph CTC `ids` + `conf` outputs into logical text, mean confidence,
  /// and word horizontal spans `[0..1]`.
  static OcriaLineRead decodeCtcSequence({
    required Int64List ids,
    required Float32List? conf,
    required int offset,
    required int steps,
    required List<String> charset,
    required int lineWidth,
    required int stride,
    required bool visualRtl,
  }) {
    final buf = StringBuffer();
    final wordBuffers = <({StringBuffer text, int startStep, int endStep})>[];
    var confSum = 0.0;
    var confCount = 0;
    var prev = 0;
    var inWord = false;

    for (var k = 0; k < steps; k++) {
      final idx = offset + k;
      if (idx >= ids.length) break;
      final c = ids[idx];
      if (c != 0 && c != prev) {
        final charIdx = c - 1;
        if (charIdx >= 0 && charIdx < charset.length) {
          final glyph = charset[charIdx];
          buf.write(glyph);
          if (glyph.trim().isEmpty) {
            inWord = false;
          } else if (inWord && wordBuffers.isNotEmpty) {
            final last = wordBuffers.last;
            last.text.write(glyph);
            wordBuffers[wordBuffers.length - 1] = (text: last.text, startStep: last.startStep, endStep: k);
          } else {
            wordBuffers.add((text: StringBuffer(glyph), startStep: k, endStep: k));
            inWord = true;
          }
        }
        if (conf != null && idx < conf.length) {
          confSum += conf[idx];
          confCount += 1;
        }
      }
      prev = c;
    }

    var text = buf.toString().trim();
    final meanConf = confCount > 0 ? (confSum / confCount).clamp(0.0, 1.0) : 0.0;

    if (visualRtl && containsRtlChar(text)) {
      text = reorderVisualRtlToLogical(text);
      return OcriaLineRead(text: text, confidence: meanConf);
    }

    final wl = math.max(1.0, lineWidth.toDouble());
    final px = stride.toDouble();
    final words = <({String text, double x0, double x1})>[
      for (final wb in wordBuffers)
        (
          text: wb.text.toString(),
          x0: ((wb.startStep * px - px) / wl).clamp(0.0, 1.0),
          x1: (((wb.endStep + 1) * px + px) / wl).clamp(0.0, 1.0),
        ),
    ];

    return OcriaLineRead(text: text, confidence: meanConf, words: words);
  }

  /// Checks whether [s] contains Arabic, Persian, or Hebrew RTL codepoints.
  static bool containsRtlChar(String s) {
    for (final rune in s.runes) {
      if ((rune >= 0x0590 && rune <= 0x08FF) || (rune >= 0xFB1D && rune <= 0xFEFF)) {
        return true;
      }
    }
    return false;
  }

  /// Converts a visual left-to-right RTL recognizer reading (where RTL characters
  /// appear left-to-right as painted on the image, while embedded Latin/digits
  /// appear left-to-right) into logical Unicode RTL order.
  static String reorderVisualRtlToLogical(String visual) {
    if (visual.isEmpty) return visual;
    // Reverse full grapheme/codepoint sequence for base RTL direction, then
    // re-reverse contiguous embedded LTR runs (Latin letters & digits) so
    // numbers like "2026" and English words inside Persian lines stay readable.
    final runes = visual.runes.toList().reversed.toList();
    final ltrRun = RegExp(r'[A-Za-z0-9\u0660-\u0669\u06F0-\u06F9]');

    var i = 0;
    while (i < runes.length) {
      final ch = String.fromCharCode(runes[i]);
      if (ltrRun.hasMatch(ch)) {
        final start = i;
        var end = i;
        while (end + 1 < runes.length) {
          final nextCh = String.fromCharCode(runes[end + 1]);
          if (ltrRun.hasMatch(nextCh) ||
              ((nextCh == '.' || nextCh == ',' || nextCh == '-' || nextCh == '/' || nextCh == ':') &&
                  end + 2 < runes.length &&
                  ltrRun.hasMatch(String.fromCharCode(runes[end + 2])))) {
            end += 1;
          } else {
            break;
          }
        }
        // Mirror bracketed/LTR span back to logical left-to-right order.
        var l = start;
        var r = end;
        while (l < r) {
          final tmp = runes[l];
          runes[l] = runes[r];
          runes[r] = tmp;
          l += 1;
          r -= 1;
        }
        i = end + 1;
      } else {
        i += 1;
      }
    }

    // Mirror paired brackets after reversing base RTL direction.
    const mirrored = {0x28: 0x29, 0x29: 0x28, 0x5B: 0x5D, 0x5D: 0x5B, 0x7B: 0x7D, 0x7D: 0x7B, 0xAB: 0xBB, 0xBB: 0xAB};
    for (var k = 0; k < runes.length; k++) {
      final m = mirrored[runes[k]];
      if (m != null) runes[k] = m;
    }

    return String.fromCharCodes(runes).trim();
  }

  /// Groups adjacent recognized lines into paragraph [OcrTextBlock]s with normalized coordinates.
  static List<OcrTextBlock> _groupLinesIntoBlocks({
    required List<_DetectedLineBox> boxes,
    required List<OcriaLineRead?> reads,
    required int imageWidth,
    required int imageHeight,
  }) {
    final validLines = <({_DetectedLineBox box, OcriaLineRead read})>[];
    for (var i = 0; i < boxes.length; i++) {
      final r = reads[i];
      if (r == null || r.text.trim().isEmpty) continue;
      validLines.add((box: boxes[i], read: r));
    }
    if (validLines.isEmpty) return const [];

    final blocks = <OcrTextBlock>[];
    var currentLines = <({_DetectedLineBox box, OcriaLineRead read})>[validLines.first];

    void flush() {
      if (currentLines.isEmpty) return;
      final text = currentLines.map((l) => l.read.text.trim()).join('\n');
      OcrBoundingBox? unionBox;
      final words = <OcrWordBox>[];
      var confSum = 0.0;

      for (final line in currentLines) {
        final lb = OcrBoundingBox.fromPixels(
          left: line.box.x0,
          top: line.box.y0,
          width: line.box.width,
          height: line.box.height,
          imageWidth: imageWidth,
          imageHeight: imageHeight,
        );
        unionBox = unionBox == null ? lb : unionBox.union(lb);
        confSum += line.read.confidence;

        if (line.read.words.isNotEmpty) {
          for (final w in line.read.words) {
            final wx = (lb.x + w.x0 * lb.width).clamp(0.0, 1.0);
            final ww = ((w.x1 - w.x0) * lb.width).clamp(0.0, 1.0 - wx);
            words.add(
              OcrWordBox(
                text: w.text,
                boundingBox: OcrBoundingBox(x: wx, y: lb.y, width: ww, height: lb.height),
                confidence: line.read.confidence,
              ),
            );
          }
        } else {
          // Provide token-level fallback word boxes for RTL/CJK lines.
          for (final token in line.read.text.split(RegExp(r'\s+')).where((t) => t.isNotEmpty)) {
            words.add(OcrWordBox(text: token, boundingBox: lb, confidence: line.read.confidence));
          }
        }
      }

      blocks.add(
        OcrTextBlock(
          text: text,
          boundingBox: unionBox ?? const OcrBoundingBox(x: 0, y: 0, width: 1, height: 1),
          words: words,
          confidence: confSum / currentLines.length,
        ),
      );
      currentLines = [];
    }

    for (var i = 1; i < validLines.length; i++) {
      final prev = currentLines.last.box;
      final cur = validLines[i].box;
      final avgH = (prev.height + cur.height) * 0.5;
      final verticalGap = cur.y0 - prev.y1;
      final horizOverlap = math.min(prev.x1, cur.x1) - math.max(prev.x0, cur.x0);
      final sameColumn = horizOverlap > 0 || (cur.x0 - prev.x0).abs() < avgH * 2.5;
      final sameDirection = containsRtlChar(currentLines.last.read.text) == containsRtlChar(validLines[i].read.text);
      if (sameColumn && sameDirection && verticalGap >= -avgH * 0.3 && verticalGap <= avgH * 0.85) {
        currentLines.add(validLines[i]);
      } else {
        flush();
        currentLines = [validLines[i]];
      }
    }
    flush();
    return blocks;
  }

  static List<double> _softmax(Float32List logits, int offset, int length) {
    var maxVal = double.negativeInfinity;
    for (var i = 0; i < length; i++) {
      final v = logits[offset + i].toDouble();
      if (v > maxVal) maxVal = v;
    }
    final exps = List<double>.filled(length, 0.0);
    var sum = 0.0;
    for (var i = 0; i < length; i++) {
      final e = math.exp(logits[offset + i] - maxVal);
      exps[i] = e;
      sum += e;
    }
    if (sum <= 0) return List<double>.filled(length, 1.0 / length);
    for (var i = 0; i < length; i++) {
      exps[i] /= sum;
    }
    return exps;
  }

  static int _argmax(List<double> values) {
    var best = 0;
    for (var i = 1; i < values.length; i++) {
      if (values[i] > values[best]) best = i;
    }
    return best;
  }

  static List<OcrLanguagePack> _languagePacksForScripts(Set<String> scripts) {
    final packs = <OcrLanguagePack>[];
    if (scripts.contains('latin')) {
      packs.addAll(const [
        OcrLanguagePack(code: 'eng', displayName: 'English', source: 'OCRia-nano ONNX'),
        OcrLanguagePack(code: 'deu', displayName: 'German', source: 'OCRia-nano ONNX'),
        OcrLanguagePack(code: 'fra', displayName: 'French', source: 'OCRia-nano ONNX'),
        OcrLanguagePack(code: 'spa', displayName: 'Spanish', source: 'OCRia-nano ONNX'),
        OcrLanguagePack(code: 'tur', displayName: 'Turkish', source: 'OCRia-nano ONNX'),
      ]);
    }
    if (scripts.contains('rtl')) {
      packs.addAll(const [
        OcrLanguagePack(code: 'fas', displayName: 'Persian (Farsi)', source: 'OCRia-nano ONNX'),
        OcrLanguagePack(code: 'ara', displayName: 'Arabic', source: 'OCRia-nano ONNX'),
        OcrLanguagePack(code: 'heb', displayName: 'Hebrew', source: 'OCRia-nano ONNX'),
      ]);
    }
    if (scripts.contains('cjk')) {
      packs.addAll(const [
        OcrLanguagePack(code: 'chi_sim', displayName: 'Chinese (Simplified)', source: 'OCRia-nano ONNX'),
        OcrLanguagePack(code: 'jpn', displayName: 'Japanese', source: 'OCRia-nano ONNX'),
        OcrLanguagePack(code: 'kor', displayName: 'Korean', source: 'OCRia-nano ONNX'),
      ]);
    }
    if (scripts.contains('world')) {
      packs.addAll(const [
        OcrLanguagePack(code: 'rus', displayName: 'Russian', source: 'OCRia-nano ONNX'),
        OcrLanguagePack(code: 'ukr', displayName: 'Ukrainian', source: 'OCRia-nano ONNX'),
        OcrLanguagePack(code: 'hin', displayName: 'Hindi', source: 'OCRia-nano ONNX'),
      ]);
    }
    return packs;
  }

  static String _formatLanguageSummary(List<String> requested, Set<String> usedScripts) {
    if (usedScripts.isNotEmpty) {
      return usedScripts.join('+');
    }
    return requested.isEmpty ? 'auto' : requested.join('+');
  }
}
