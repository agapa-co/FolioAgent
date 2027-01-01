import 'dart:async';

import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/i_ocr_engine.dart';
import 'package:folio_agent/services/platform/ocr/ocria_nano_ocr_engine.dart';
import 'package:folio_agent/services/platform/ocr/tesseract_ocr_engine.dart';
import 'package:folio_agent/services/platform/ocr/vlm_gguf_ocr_engine.dart';
import 'package:folio_agent/services/platform/ocr/windows_ocr_engine.dart';

/// Composes optional Vision-Language GGUF OCR ([VlmGgufOcrEngine]), in-app neural
/// [OcriaNanoOcrEngine] (ONNX), and the platform's native/Tesseract fallback engine
/// according to [OcrEnginePreference].
class CompositeOcrEngine implements IOcrEngine {
  final VlmGgufOcrEngine? vlmOcrEngine;
  final OcriaNanoOcrEngine ocriaEngine;
  final IOcrEngine platformEngine;
  final OcrEnginePreference Function() preferenceProvider;

  CompositeOcrEngine({this.vlmOcrEngine, required this.ocriaEngine, required this.platformEngine, required this.preferenceProvider}) {
    final vlm = vlmOcrEngine;
    if (vlm != null) {
      _vlmSub = vlm.statusChanges.listen((_) => _emitStatusChange());
    }
    _ocriaSub = ocriaEngine.statusChanges.listen((_) => _emitStatusChange());
  }

  final StreamController<void> _statusChangesController = StreamController<void>.broadcast();
  StreamSubscription<void>? _vlmSub;
  StreamSubscription<void>? _ocriaSub;

  /// Broadcasts whenever any composed neural/VLM OCR engine loads, unloads, or runs.
  Stream<void> get statusChanges => _statusChangesController.stream;

  void _emitStatusChange() {
    if (!_statusChangesController.isClosed) {
      _statusChangesController.add(null);
    }
  }

  /// Releases any resident VLM weights or ONNX OCR sessions from RAM without uninstalling them.
  Future<void> unloadLoadedModels() async {
    await vlmOcrEngine?.invalidateModelCache();
    await ocriaEngine.invalidateBundleCache();
    _emitStatusChange();
  }

  @override
  String get engineName => switch (preferenceProvider()) {
    OcrEnginePreference.vlmGguf => vlmOcrEngine?.engineName ?? ocriaEngine.engineName,
    OcrEnginePreference.platformDefault => platformEngine.engineName,
    OcrEnginePreference.ocriaNano || OcrEnginePreference.auto => ocriaEngine.engineName,
  };

  /// Invalidates caches on VLM, neural ONNX, and platform/Tesseract engines after pack changes.
  Future<void> invalidateCaches() async {
    await vlmOcrEngine?.invalidateModelCache();
    await ocriaEngine.invalidateBundleCache();
    final plat = platformEngine;
    if (plat is TesseractOcrEngine) {
      plat.invalidateLanguageCache();
    } else if (plat is FallbackOcrEngine) {
      plat.invalidateLanguageCache();
    }
  }

  Future<List<IOcrEngine>> _orderedEngines() async {
    final pref = preferenceProvider();
    final vlm = vlmOcrEngine;
    switch (pref) {
      case OcrEnginePreference.vlmGguf:
        return [?vlm, ocriaEngine, platformEngine];
      case OcrEnginePreference.ocriaNano:
        return [ocriaEngine, ?vlm, platformEngine];
      case OcrEnginePreference.platformDefault:
        return [platformEngine, ocriaEngine, ?vlm];
      case OcrEnginePreference.auto:
        final vlmExplicitActive = vlm != null && await vlm.hasExplicitActiveModel();
        if (vlmExplicitActive) {
          return [vlm, ocriaEngine, platformEngine];
        }
        return [ocriaEngine, ?vlm, platformEngine];
    }
  }

  @override
  Future<OcrEngineStatus> getStatus() async {
    final ordered = await _orderedEngines();
    final statuses = <OcrEngineStatus>[];
    for (final engine in ordered) {
      statuses.add(await engine.getStatus());
    }

    var mergedLangs = const <OcrLanguagePack>[];
    for (final st in statuses) {
      mergedLangs = _mergeLanguages(mergedLangs, st.availableLanguages);
    }

    for (var i = 0; i < statuses.length; i++) {
      final st = statuses[i];
      if (st.isAvailable) {
        final msg = i == 0 ? st.statusMessage : '${st.statusMessage ?? 'Ready offline'} (fallback active)';
        return OcrEngineStatus(
          isAvailable: true,
          engineName: st.engineName,
          statusMessage: msg,
          availableLanguages: mergedLangs,
          isModelLoaded: st.isModelLoaded,
          isProcessing: st.isProcessing,
          activeBackend: st.activeBackend,
          lastRecognizedAt: st.lastRecognizedAt,
          lastElapsed: st.lastElapsed,
        );
      }
    }

    return OcrEngineStatus(
      isAvailable: false,
      engineName: 'Offline OCR',
      statusMessage: 'No offline OCR engine ready yet. Install PaddleOCR-VL or OCRia-nano in Models -> OCR.',
      availableLanguages: mergedLangs,
    );
  }

  @override
  Future<List<OcrLanguagePack>> getAvailableLanguages() async {
    final status = await getStatus();
    return status.availableLanguages;
  }

  @override
  Future<OcrResult> recognize(OcrImageInput input, {List<String> languages = const ['eng']}) async {
    final ordered = await _orderedEngines();
    OcrException? lastError;

    for (final engine in ordered) {
      final status = await engine.getStatus();
      if (!status.isAvailable) continue;
      try {
        return await engine.recognize(input, languages: languages);
      } on OcrException catch (e) {
        lastError = e;
      }
    }

    if (lastError != null) throw lastError;
    throw const OcrException(
      'No offline OCR engine is available. Install PaddleOCR-VL or OCRia-nano in Models -> OCR, or install Tesseract locally.',
    );
  }

  @override
  Future<void> dispose() async {
    await _vlmSub?.cancel();
    await _ocriaSub?.cancel();
    await _statusChangesController.close();
    await vlmOcrEngine?.dispose();
    await ocriaEngine.dispose();
    await platformEngine.dispose();
  }

  static List<OcrLanguagePack> _mergeLanguages(List<OcrLanguagePack> first, List<OcrLanguagePack> second) {
    final byCode = <String, OcrLanguagePack>{
      for (final p in first) p.code: p,
      for (final p in second)
        if (!first.any((existing) => existing.code == p.code)) p.code: p,
    };
    final list = byCode.values.toList();
    list.sort((a, b) {
      const priority = {'eng': 0, 'fas': 1, 'ara': 2};
      final pa = priority[a.code] ?? 99;
      final pb = priority[b.code] ?? 99;
      if (pa != pb) return pa.compareTo(pb);
      return a.displayName.compareTo(b.displayName);
    });
    return list;
  }
}
