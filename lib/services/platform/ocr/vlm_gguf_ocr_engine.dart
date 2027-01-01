import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/i_ocr_engine.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:folio_agent/services/models/managers/vlm_ocr_model_manager.dart';
import 'package:folio_agent/services/parsers/common/image_codec_utils.dart';
import 'package:folio_agent/services/platform/common/app_temp_directory.dart';
import 'package:folio_agent/services/platform/runtimes/llama/gpu_safe_mode_store.dart';
import 'package:llamadart/llamadart.dart' hide ModelFormat;
import 'package:path/path.dart' as p;

/// Delegate signature allowing unit tests to inject a deterministic VLM OCR runner
/// without loading native `llama.cpp` shared libraries.
typedef VlmOcrInferenceRunner = Future<String> Function({required ModelAsset asset, required String imageFilePath, required String prompt});

/// 100% offline Vision-Language GGUF OCR engine powered by `llamadart` (`llama.cpp`
/// + multimodal projector `mmproj`), supporting curated multi-tier OCR VLMs
/// (`LightOnOCR-3`, `GLM-OCR`, `PaddleOCR-VL`, `dots.ocr`, `DeepSeek-OCR`,
/// `Qianfan-OCR`, `Chandra-OCR 2`, `olmOCR 2`, `Qwen 3.5`, `Gemma 4`) as well as
/// user-imported GGUF VLM OCR models.
class VlmGgufOcrEngine implements IOcrEngine {
  static const String defaultOcrPrompt = 'OCR:';
  static const String glmOcrPrompt = 'Text Recognition:';
  static const String deepSeekOcrPrompt = 'Convert the document to markdown.';
  static const String lightOnOcrPrompt = '';
  static const String markdownOcrPrompt =
      'Extract and transcribe all text, tables, and formulas from this document image verbatim in Markdown. '
      'Preserve the original language, script, and reading order without translating or summarizing.';

  /// Resolves the optimal OCR prompt for [asset], checking the curated catalog
  /// first and falling back to architecture/name heuristics for local imports.
  static String resolvePromptForAsset(ModelAsset asset) {
    final catalogPrompt = ModelCatalogRegistry.findById(asset.id)?.ocrPrompt;
    if (catalogPrompt != null) return catalogPrompt;

    final fingerprint = '${asset.modelArchitecture} ${asset.name} ${asset.id}'.toLowerCase();
    if (fingerprint.contains('lightonocr')) return lightOnOcrPrompt;
    if (fingerprint.contains('glm-ocr') || fingerprint.contains('glm_ocr')) return glmOcrPrompt;
    if (fingerprint.contains('deepseek-ocr') || fingerprint.contains('deepseek_ocr')) return deepSeekOcrPrompt;
    if (fingerprint.contains('paddleocr')) return defaultOcrPrompt;
    if (fingerprint.contains('dots.ocr') ||
        fingerprint.contains('dots-ocr') ||
        fingerprint.contains('dots_ocr') ||
        fingerprint.contains('qianfan') ||
        fingerprint.contains('chandra') ||
        fingerprint.contains('olmocr') ||
        fingerprint.contains('qwen') ||
        fingerprint.contains('gemma')) {
      return markdownOcrPrompt;
    }
    return defaultOcrPrompt;
  }

  final IModelRepository _modelRepository;
  final IGpuSafeModeStore _gpuSafeModeStore;
  final LlamaBackend Function() _backendFactory;
  final VlmOcrInferenceRunner? _customRunner;
  final int threads;
  final int contextSize;

  final StreamController<void> _statusChangesController = StreamController<void>.broadcast();
  LlamaEngine? _engine;
  String? _loadedModelId;
  String? _activeBackend;
  bool _isProcessing = false;
  DateTime? _lastRecognizedAt;
  Duration? _lastElapsed;
  bool _disposed = false;
  Future<void> _serialChain = Future<void>.value();

  /// Emits whenever weights load, unload, or OCR recognition starts/finishes.
  Stream<void> get statusChanges => _statusChangesController.stream;

  /// Whether native VLM weights are currently loaded in memory.
  bool get isModelLoaded =>
      _loadedModelId != null && (_customRunner != null || (_engine != null && !_engine!.isDisposed && _engine!.isReady));

  /// Whether an OCR pass is currently running on this engine.
  bool get isProcessing => _isProcessing;

  void _notifyStatusChanged() {
    if (!_disposed && !_statusChangesController.isClosed) {
      _statusChangesController.add(null);
    }
  }

  VlmGgufOcrEngine({
    required IModelRepository modelRepository,
    IGpuSafeModeStore? gpuSafeModeStore,
    LlamaBackend Function()? backendFactory,
    VlmOcrInferenceRunner? customRunner,
    this.threads = 4,
    this.contextSize = 8192,
  }) : _modelRepository = modelRepository,
       _gpuSafeModeStore = gpuSafeModeStore ?? const SharedPreferencesGpuSafeModeStore(),
       _backendFactory = backendFactory ?? LlamaBackend.new,
       _customRunner = customRunner;

  @override
  String get engineName => 'Vision-Language OCR (Offline GGUF)';

  /// Releases any loaded native VLM weights (e.g. after model switch or deletion).
  Future<void> invalidateModelCache() => _serialized(_disposeEngine);

  /// Resolves the active GGUF VLM OCR model, or falls back to the most recently
  /// installed valid GGUF VLM OCR model if none is explicitly marked active.
  Future<ModelAsset?> resolveInstalledModel() async {
    if (_disposed) return null;
    try {
      final active = await _modelRepository.getActiveModelForRole(ModelRole.ocr);
      if (active != null && VlmOcrModelManager.isVlmOcrAsset(active) && await _filesAccessible(active)) {
        return active;
      }
      final allOcr = await _modelRepository.getModels(role: ModelRole.ocr);
      for (final asset in allOcr) {
        if (VlmOcrModelManager.isVlmOcrAsset(asset) && await _filesAccessible(asset)) {
          return asset;
        }
      }
    } catch (e) {
      Log.w('Failed to resolve installed VLM OCR model: $e');
    }
    return null;
  }

  /// Returns `true` when the user has explicitly marked a VLM GGUF OCR model active.
  Future<bool> hasExplicitActiveModel() async {
    if (_disposed) return false;
    try {
      final active = await _modelRepository.getActiveModelForRole(ModelRole.ocr);
      return active != null && VlmOcrModelManager.isVlmOcrAsset(active) && await _filesAccessible(active);
    } catch (_) {
      return false;
    }
  }

  Future<bool> _filesAccessible(ModelAsset asset) async {
    if (_customRunner != null) return true;
    if (asset.isAndroidSafModel) return false;
    final modelExists = await File(asset.modelPath).exists();
    final mmprojPath = asset.tokenizerPath;
    final mmprojExists = mmprojPath != null && await File(mmprojPath).exists();
    return modelExists && mmprojExists;
  }

  @override
  Future<OcrEngineStatus> getStatus() async {
    if (_disposed) {
      return OcrEngineStatus(isAvailable: false, engineName: engineName, statusMessage: 'VLM OCR engine disposed.');
    }
    final asset = await resolveInstalledModel();
    if (asset == null) {
      return OcrEngineStatus(
        isAvailable: false,
        engineName: engineName,
        statusMessage: 'No Vision-Language GGUF OCR model installed yet. Install one in Models -> OCR.',
      );
    }
    final loadedHere = isModelLoaded && _loadedModelId == asset.id;
    final backend = loadedHere ? (_activeBackend ?? 'llama.cpp') : 'llama.cpp';
    final lastTiming = _lastElapsed != null ? ' · last scan ${_formatElapsed(_lastElapsed!)}' : '';
    final message = _isProcessing
        ? 'Recognizing with ${asset.name} ($backend)...'
        : (loadedHere
              ? 'Loaded in memory ($backend) · working offline$lastTiming'
              : 'Ready offline ($backend · loads on first scan)$lastTiming');
    return OcrEngineStatus(
      isAvailable: true,
      engineName: asset.name,
      statusMessage: message,
      availableLanguages: _multilingualPacks(asset.name),
      isModelLoaded: loadedHere,
      isProcessing: _isProcessing,
      activeBackend: loadedHere ? backend : null,
      lastRecognizedAt: _lastRecognizedAt,
      lastElapsed: _lastElapsed,
    );
  }

  @override
  Future<List<OcrLanguagePack>> getAvailableLanguages() async {
    final asset = await resolveInstalledModel();
    if (asset == null) return const [];
    return _multilingualPacks(asset.name);
  }

  @override
  Future<OcrResult> recognize(OcrImageInput input, {List<String> languages = const ['eng']}) {
    return _serialized(() async {
      if (_disposed) {
        throw const OcrException('VLM OCR engine has been disposed.');
      }
      final asset = await resolveInstalledModel();
      if (asset == null) {
        throw const OcrException('No Vision-Language GGUF OCR model is installed. Install one in Models -> OCR.');
      }

      final sw = Stopwatch()..start();
      final prepared = await _prepareTempImage(input);
      final prompt = resolvePromptForAsset(asset);
      _isProcessing = true;
      _notifyStatusChanged();
      try {
        final rawText = _customRunner != null
            ? await _customRunner(asset: asset, imageFilePath: prepared.file.path, prompt: prompt)
            : await _runNativeInference(asset: asset, imageFilePath: prepared.file.path, prompt: prompt);
        sw.stop();
        _lastRecognizedAt = DateTime.now().toUtc();
        _lastElapsed = sw.elapsed;
        if (_customRunner != null) {
          _loadedModelId = asset.id;
          _activeBackend = 'Offline GGUF';
        }

        final cleaned = _normalizeOutputText(rawText);
        final lines = cleaned.isEmpty ? const <String>[] : cleaned.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
        final blocks = <OcrTextBlock>[];
        if (lines.isNotEmpty) {
          final bandHeight = 1.0 / lines.length;
          for (var i = 0; i < lines.length; i++) {
            final top = (i * bandHeight).clamp(0.0, 0.99);
            final h = math.min(bandHeight, 1.0 - top);
            blocks.add(
              OcrTextBlock(
                text: lines[i],
                boundingBox: OcrBoundingBox(x: 0.0, y: top, width: 1.0, height: h),
              ),
            );
          }
        }

        return OcrResult(
          fullText: lines.join('\n'),
          blocks: blocks,
          imageWidth: prepared.width,
          imageHeight: prepared.height,
          languageCode: languages.isNotEmpty ? languages.first : 'eng',
          engineName: asset.name,
          elapsed: sw.elapsed,
        );
      } finally {
        _isProcessing = false;
        _notifyStatusChanged();
        try {
          if (await prepared.file.exists()) {
            await prepared.file.delete();
          }
        } catch (_) {}
      }
    });
  }

  Future<String> _runNativeInference({required ModelAsset asset, required String imageFilePath, required String prompt}) async {
    final engine = await _ensureLoadedEngine(asset);
    final messages = [
      LlamaChatMessage.withContent(
        role: LlamaChatRole.user,
        content: [
          LlamaImageContent(path: imageFilePath),
          if (prompt.isNotEmpty) LlamaTextContent(prompt),
        ],
      ),
    ];

    final buffer = StringBuffer();
    const params = GenerationParams(maxTokens: 4096, temp: 0.0, topP: 1.0);
    await for (final chunk in engine.create(messages, params: params, enableThinking: false)) {
      if (chunk.text.isNotEmpty) {
        buffer.write(chunk.text);
      }
    }
    return buffer.toString();
  }

  Future<LlamaEngine> _ensureLoadedEngine(ModelAsset asset) async {
    if (_engine != null && !_engine!.isDisposed && _engine!.isReady && _loadedModelId == asset.id && _engine!.hasMultimodalProjector) {
      return _engine!;
    }

    await _disposeEngine();

    final mmprojPath = asset.tokenizerPath;
    if (mmprojPath == null || mmprojPath.isEmpty) {
      throw OcrException('Missing multimodal projector (mmproj.gguf) for "${asset.name}".');
    }

    final safeCpuOnly = await _gpuSafeModeStore.isSafeModeCpuOnly();
    final effectiveCtx = math.min(contextSize, (asset.maxSequenceLength ?? contextSize).clamp(2048, 16384));

    Future<LlamaEngine> loadWithGpuLayers(int gpuLayers) async {
      final engine = LlamaEngine(_backendFactory());
      try {
        final params = ModelParams(
          contextSize: effectiveCtx,
          gpuLayers: gpuLayers,
          numberOfThreads: threads.clamp(1, 8),
          numberOfThreadsBatch: threads.clamp(1, 8),
          batchSize: 512,
          microBatchSize: 256,
          useMmap: true,
          useMlock: false,
        );
        await engine.setModel(LlamaModel(ModelSource.path(asset.modelPath), projector: ModelSource.path(mmprojPath)), params: params);
        return engine;
      } catch (_) {
        try {
          await engine.dispose();
        } catch (_) {}
        rethrow;
      }
    }

    LlamaEngine loaded;
    String backend;
    if (!safeCpuOnly) {
      try {
        loaded = await loadWithGpuLayers(99);
        backend = 'GPU';
      } catch (e) {
        Log.w('VLM OCR GPU load failed for "${asset.name}", falling back to CPU: $e');
        loaded = await loadWithGpuLayers(0);
        backend = 'CPU';
      }
    } else {
      loaded = await loadWithGpuLayers(0);
      backend = 'CPU (safe mode)';
    }

    _engine = loaded;
    _loadedModelId = asset.id;
    _activeBackend = backend;
    _notifyStatusChanged();
    return loaded;
  }

  Future<({File file, int width, int height})> _prepareTempImage(OcrImageInput input) async {
    final tempDir = await resolveAppTempRoot();
    final unique = '${DateTime.now().microsecondsSinceEpoch}_${identityHashCode(input)}';

    if (input.isRawBitmap) {
      final w = input.width ?? 0;
      final h = input.height ?? 0;
      if (w <= 0 || h <= 0 || input.bgraPixels == null) {
        throw const OcrException('Invalid raw bitmap dimensions for VLM OCR.');
      }
      final bmpBytes = ImageCodecUtils.encodeBgraToBmp(input.bgraPixels!, width: w, height: h);
      final file = File(p.join(tempDir.path, 'vlm_ocr_$unique.bmp'));
      await file.writeAsBytes(bmpBytes, flush: true);
      return (file: file, width: w, height: h);
    }

    final raw = input.encodedBytes;
    if (raw == null || raw.isEmpty) {
      throw const OcrException('OCR input image bytes are empty.');
    }
    final info = ImageCodecUtils.inspectHeader(raw);
    final ext = info?.format ?? 'png';
    final file = File(p.join(tempDir.path, 'vlm_ocr_$unique.$ext'));
    await file.writeAsBytes(raw, flush: true);
    return (file: file, width: input.width ?? info?.width ?? 0, height: input.height ?? info?.height ?? 0);
  }

  static String _normalizeOutputText(String raw) {
    return raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
  }

  static List<OcrLanguagePack> _multilingualPacks(String sourceName) => [
    OcrLanguagePack(code: 'eng', displayName: 'English', source: sourceName),
    OcrLanguagePack(code: 'fas', displayName: 'Persian (Farsi)', source: sourceName),
    OcrLanguagePack(code: 'ara', displayName: 'Arabic', source: sourceName),
    OcrLanguagePack(code: 'deu', displayName: 'German', source: sourceName),
    OcrLanguagePack(code: 'fra', displayName: 'French', source: sourceName),
    OcrLanguagePack(code: 'spa', displayName: 'Spanish', source: sourceName),
    OcrLanguagePack(code: 'tur', displayName: 'Turkish', source: sourceName),
    OcrLanguagePack(code: 'rus', displayName: 'Russian', source: sourceName),
    OcrLanguagePack(code: 'chi_sim', displayName: 'Chinese (Simplified)', source: sourceName),
    OcrLanguagePack(code: 'jpn', displayName: 'Japanese', source: sourceName),
    OcrLanguagePack(code: 'kor', displayName: 'Korean', source: sourceName),
  ];

  static String _formatElapsed(Duration d) {
    if (d.inMilliseconds < 1000) return '${d.inMilliseconds} ms';
    return '${(d.inMilliseconds / 1000).toStringAsFixed(1)} s';
  }

  Future<void> _disposeEngine() async {
    final engine = _engine;
    final hadLoaded = engine != null || _loadedModelId != null;
    _engine = null;
    _loadedModelId = null;
    _activeBackend = null;
    if (engine != null && !engine.isDisposed) {
      try {
        engine.cancelGeneration();
        await engine.dispose().timeout(const Duration(seconds: 5));
      } catch (e) {
        Log.d('Ignored error disposing VLM OCR LlamaEngine: $e');
      }
    }
    if (hadLoaded) {
      _notifyStatusChanged();
    }
  }

  Future<T> _serialized<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _serialChain = _serialChain.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _serialized(_disposeEngine);
    await _statusChangesController.close();
  }
}
