import 'dart:math' as math;
import 'dart:typed_data';

/// Normalized bounding box (`0.0..1.0`, top-left origin) locating OCR-extracted
/// text on an image or scanned PDF page.
class OcrBoundingBox {
  /// Normalized horizontal origin (`0.0` = left edge, `1.0` = right edge).
  final double x;

  /// Normalized vertical origin (`0.0` = top edge, `1.0` = bottom edge).
  final double y;

  /// Normalized width (`0.0..1.0`).
  final double width;

  /// Normalized height (`0.0..1.0`).
  final double height;

  const OcrBoundingBox({required this.x, required this.y, required this.width, required this.height});

  /// Constructs a clamped normalized box from raw pixel coordinates.
  factory OcrBoundingBox.fromPixels({
    required double left,
    required double top,
    required double width,
    required double height,
    required int imageWidth,
    required int imageHeight,
  }) {
    if (imageWidth <= 0 || imageHeight <= 0) {
      return const OcrBoundingBox(x: 0, y: 0, width: 0, height: 0);
    }
    final nx = (left / imageWidth).clamp(0.0, 1.0);
    final ny = (top / imageHeight).clamp(0.0, 1.0);
    final nw = (width / imageWidth).clamp(0.0, 1.0 - nx);
    final nh = (height / imageHeight).clamp(0.0, 1.0 - ny);
    return OcrBoundingBox(x: nx, y: ny, width: nw, height: nh);
  }

  static OcrBoundingBox? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final x = (raw['x'] as num?)?.toDouble();
    final y = (raw['y'] as num?)?.toDouble();
    final w = ((raw['w'] ?? raw['width']) as num?)?.toDouble();
    final h = ((raw['h'] ?? raw['height']) as num?)?.toDouble();
    if (x == null || y == null || w == null || h == null) return null;
    final clampedX = x.clamp(0.0, 1.0);
    final clampedY = y.clamp(0.0, 1.0);
    return OcrBoundingBox(x: clampedX, y: clampedY, width: w.clamp(0.0, 1.0 - clampedX), height: h.clamp(0.0, 1.0 - clampedY));
  }

  double get right => (x + width).clamp(0.0, 1.0);

  double get bottom => (y + height).clamp(0.0, 1.0);

  bool get isEmpty => width <= 0.0 || height <= 0.0;

  /// Returns the minimal bounding box enclosing both `this` and [other].
  OcrBoundingBox union(OcrBoundingBox other) {
    if (isEmpty) return other;
    if (other.isEmpty) return this;
    final left = math.min(x, other.x);
    final top = math.min(y, other.y);
    final r = math.max(right, other.right);
    final b = math.max(bottom, other.bottom);
    return OcrBoundingBox(x: left, y: top, width: (r - left).clamp(0.0, 1.0), height: (b - top).clamp(0.0, 1.0));
  }

  Map<String, Object> toJson() => {'x': _round4(x), 'y': _round4(y), 'w': _round4(width), 'h': _round4(height)};

  static double _round4(double v) => (v * 10000).round() / 10000.0;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OcrBoundingBox &&
          runtimeType == other.runtimeType &&
          (x - other.x).abs() < 1e-6 &&
          (y - other.y).abs() < 1e-6 &&
          (width - other.width).abs() < 1e-6 &&
          (height - other.height).abs() < 1e-6;

  @override
  int get hashCode => Object.hash(_round4(x), _round4(y), _round4(width), _round4(height));

  @override
  String toString() => 'OcrBoundingBox(x: ${_round4(x)}, y: ${_round4(y)}, w: ${_round4(width)}, h: ${_round4(height)})';
}

/// Single OCR-recognized word with its normalized [boundingBox].
class OcrWordBox {
  final String text;
  final OcrBoundingBox boundingBox;

  /// Internal OCR recognition quality (`0.0..1.0`); never shown as a "% confidence" meter.
  final double? confidence;

  const OcrWordBox({required this.text, required this.boundingBox, this.confidence});

  static OcrWordBox? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final text = (raw['t'] ?? raw['text']) as String?;
    final box = OcrBoundingBox.fromJson(raw);
    if (text == null || text.isEmpty || box == null) return null;
    return OcrWordBox(text: text, boundingBox: box);
  }

  Map<String, Object> toCompactJson() => {'t': text, ...boundingBox.toJson()};
}

/// Optional structural role inferred by layout-aware OCR engines.
enum OcrBlockRole { text, heading, tableRow, listItem, caption }

/// Preferred offline OCR backend selection policy.
enum OcrEnginePreference {
  /// Automatically prefer an active Vision-Language GGUF OCR model or installed
  /// neural OCRia-nano (ONNX) when available, falling back to platform OCR / Tesseract.
  auto,

  /// Explicitly prefer a Vision-Language GGUF OCR model (e.g. PaddleOCR-VL 1.8).
  vlmGguf,

  /// Explicitly prefer OCRia-nano (ONNX Runtime) when installed.
  ocriaNano,

  /// Prefer platform-native OCR (Android ML Kit / Windows.Media.Ocr / Tesseract).
  platformDefault;

  String get storageKey => name;

  String get displayLabel => switch (this) {
    OcrEnginePreference.auto => 'Auto (best installed offline engine)',
    OcrEnginePreference.vlmGguf => 'Vision LLM (PaddleOCR-VL / GGUF)',
    OcrEnginePreference.ocriaNano => 'OCRia-nano (ONNX)',
    OcrEnginePreference.platformDefault => 'Platform / Tesseract',
  };

  static OcrEnginePreference fromStorageKey(String? raw) {
    for (final value in values) {
      if (value.name == raw) return value;
    }
    return OcrEnginePreference.auto;
  }
}

/// Cohesive paragraph or line block produced by an [IOcrEngine].
class OcrTextBlock {
  final String text;
  final OcrBoundingBox boundingBox;
  final List<OcrWordBox> words;
  final double? confidence;
  final OcrBlockRole role;

  const OcrTextBlock({
    required this.text,
    required this.boundingBox,
    this.words = const [],
    this.confidence,
    this.role = OcrBlockRole.text,
  });
}

/// Complete offline OCR output for a single image or scanned PDF page.
class OcrResult {
  final String fullText;
  final List<OcrTextBlock> blocks;
  final int imageWidth;
  final int imageHeight;
  final String languageCode;
  final String engineName;
  final Duration elapsed;

  const OcrResult({
    required this.fullText,
    required this.blocks,
    required this.imageWidth,
    required this.imageHeight,
    required this.languageCode,
    required this.engineName,
    this.elapsed = Duration.zero,
  });

  bool get isEmpty => fullText.trim().isEmpty || blocks.isEmpty;
}

/// Input media payload accepted by [IOcrEngine.recognize].
///
/// Accepts either encoded image bytes (`PNG`, `JPG`, `WEBP`, `BMP`, `TIFF`) or
/// raw BGRA8888 pixels rendered by PDFium (`IDocumentRenderSession.renderPage`).
class OcrImageInput {
  final Uint8List? encodedBytes;
  final String? mimeType;
  final Uint8List? bgraPixels;
  final int? width;
  final int? height;
  final String sourceName;

  const OcrImageInput.encoded({required Uint8List bytes, required this.sourceName, this.mimeType, this.width, this.height})
    : encodedBytes = bytes,
      bgraPixels = null;

  const OcrImageInput.bgraBitmap({required Uint8List pixels, required int this.width, required int this.height, required this.sourceName})
    : bgraPixels = pixels,
      encodedBytes = null,
      mimeType = 'image/x-bgra';

  bool get isRawBitmap => bgraPixels != null;
}

/// Locally installed or discoverable offline OCR language pack.
class OcrLanguagePack {
  /// Canonical language code (e.g. `'eng'`, `'ara'`, `'fas'`, `'deu'`, `'fra'`).
  final String code;

  /// Human-readable display label (e.g. `'English'`, `'Arabic'`, `'Persian'`).
  final String displayName;

  /// Whether the model/pack is currently available offline on this device.
  final bool isInstalled;

  /// Local source description (e.g. `'System tessdata'`, `'Windows.Media.Ocr'`).
  final String? source;

  const OcrLanguagePack({required this.code, required this.displayName, this.isInstalled = true, this.source});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OcrLanguagePack &&
          runtimeType == other.runtimeType &&
          code == other.code &&
          displayName == other.displayName &&
          isInstalled == other.isInstalled &&
          source == other.source;

  @override
  int get hashCode => Object.hash(code, displayName, isInstalled, source);
}

/// Availability and live runtime report for the active platform [IOcrEngine].
class OcrEngineStatus {
  final bool isAvailable;
  final String engineName;
  final String? statusMessage;
  final List<OcrLanguagePack> availableLanguages;

  /// Whether neural/VLM OCR weights or ONNX sessions are currently resident in memory.
  final bool isModelLoaded;

  /// Whether this OCR engine is actively recognizing a document/image right now.
  final bool isProcessing;

  /// Active execution backend label when known (e.g. `GPU`, `CPU`, `ONNX CPU`).
  final String? activeBackend;

  /// Timestamp of the most recent completed OCR pass in this session.
  final DateTime? lastRecognizedAt;

  /// Duration of the most recent completed OCR pass in this session.
  final Duration? lastElapsed;

  const OcrEngineStatus({
    required this.isAvailable,
    required this.engineName,
    this.statusMessage,
    this.availableLanguages = const [],
    this.isModelLoaded = false,
    this.isProcessing = false,
    this.activeBackend,
    this.lastRecognizedAt,
    this.lastElapsed,
  });

  /// Short human-readable runtime state label for status badges.
  String get runtimeStateLabel {
    if (!isAvailable) return 'Unavailable';
    if (isProcessing) return 'Working';
    if (isModelLoaded) return 'Loaded';
    return 'Ready';
  }
}

/// User-configurable offline OCR settings.
class OcrConfig {
  /// Master toggle enabling offline OCR for images and scanned PDFs.
  final bool enabled;

  /// Automatically render and OCR PDF pages that lack a selectable text layer.
  final bool autoOcrScannedPdfs;

  /// Also detect and OCR embedded pictures/diagrams inside mixed-content PDFs,
  /// DOCX, PPTX, XLSX, and EPUB files alongside their native text.
  final bool ocrEmbeddedImages;

  /// Preferred offline OCR engine selection policy.
  final OcrEnginePreference enginePreference;

  /// Selected offline OCR language codes (e.g. `['eng']`, `['eng', 'ara']`).
  final List<String> languages;

  /// PDFium render scale for scanned PDF pages (`2.0` ≈ 144 DPI).
  final double pdfRenderScale;

  /// Optional cap on maximum scanned PDF pages OCR'd in a single document.
  /// `0` (default) means unlimited — never skip pages of large scanned PDFs.
  final int maxScannedPdfPages;

  /// Safety cap on maximum distinct embedded images OCR'd inside a single office/EPUB file.
  /// `0` means unlimited.
  final int maxEmbeddedImagesPerDocument;

  /// Non-whitespace character threshold below which a PDF page is treated as scanned.
  final int scannedPageMinTextChars;

  const OcrConfig({
    this.enabled = true,
    this.autoOcrScannedPdfs = true,
    this.ocrEmbeddedImages = true,
    this.enginePreference = OcrEnginePreference.auto,
    this.languages = const ['eng'],
    this.pdfRenderScale = 2.0,
    this.maxScannedPdfPages = 0,
    this.maxEmbeddedImagesPerDocument = 64,
    this.scannedPageMinTextChars = 20,
  });

  List<String> get effectiveLanguages => languages.isEmpty ? const ['eng'] : languages;

  OcrConfig copyWith({
    bool? enabled,
    bool? autoOcrScannedPdfs,
    bool? ocrEmbeddedImages,
    OcrEnginePreference? enginePreference,
    List<String>? languages,
    double? pdfRenderScale,
    int? maxScannedPdfPages,
    int? maxEmbeddedImagesPerDocument,
    int? scannedPageMinTextChars,
  }) {
    return OcrConfig(
      enabled: enabled ?? this.enabled,
      autoOcrScannedPdfs: autoOcrScannedPdfs ?? this.autoOcrScannedPdfs,
      ocrEmbeddedImages: ocrEmbeddedImages ?? this.ocrEmbeddedImages,
      enginePreference: enginePreference ?? this.enginePreference,
      languages: languages ?? this.languages,
      pdfRenderScale: pdfRenderScale ?? this.pdfRenderScale,
      maxScannedPdfPages: maxScannedPdfPages ?? this.maxScannedPdfPages,
      maxEmbeddedImagesPerDocument: maxEmbeddedImagesPerDocument ?? this.maxEmbeddedImagesPerDocument,
      scannedPageMinTextChars: scannedPageMinTextChars ?? this.scannedPageMinTextChars,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! OcrConfig) return false;
    if (enabled != other.enabled ||
        autoOcrScannedPdfs != other.autoOcrScannedPdfs ||
        ocrEmbeddedImages != other.ocrEmbeddedImages ||
        enginePreference != other.enginePreference ||
        pdfRenderScale != other.pdfRenderScale ||
        maxScannedPdfPages != other.maxScannedPdfPages ||
        maxEmbeddedImagesPerDocument != other.maxEmbeddedImagesPerDocument ||
        scannedPageMinTextChars != other.scannedPageMinTextChars ||
        languages.length != other.languages.length) {
      return false;
    }
    for (var i = 0; i < languages.length; i++) {
      if (languages[i] != other.languages[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    enabled,
    autoOcrScannedPdfs,
    ocrEmbeddedImages,
    enginePreference,
    Object.hashAll(languages),
    pdfRenderScale,
    maxScannedPdfPages,
    maxEmbeddedImagesPerDocument,
    scannedPageMinTextChars,
  );
}

/// Maps common ISO-639-3 / BCP-47 OCR language codes to human-readable names.
abstract final class OcrLanguageCatalog {
  static const Map<String, String> _displayNames = {
    'eng': 'English',
    'en': 'English',
    'ara': 'Arabic',
    'ar': 'Arabic',
    'fas': 'Persian (Farsi)',
    'per': 'Persian (Farsi)',
    'fa': 'Persian (Farsi)',
    'deu': 'German',
    'de': 'German',
    'fra': 'French',
    'fr': 'French',
    'spa': 'Spanish',
    'es': 'Spanish',
    'ita': 'Italian',
    'it': 'Italian',
    'por': 'Portuguese',
    'pt': 'Portuguese',
    'rus': 'Russian',
    'ru': 'Russian',
    'tur': 'Turkish',
    'tr': 'Turkish',
    'chi_sim': 'Chinese (Simplified)',
    'zh-hans': 'Chinese (Simplified)',
    'chi_tra': 'Chinese (Traditional)',
    'zh-hant': 'Chinese (Traditional)',
    'jpn': 'Japanese',
    'ja': 'Japanese',
    'kor': 'Korean',
    'ko': 'Korean',
    'hin': 'Hindi',
    'hi': 'Hindi',
    'nld': 'Dutch',
    'nl': 'Dutch',
    'pol': 'Polish',
    'pl': 'Polish',
    'ukr': 'Ukrainian',
    'uk': 'Ukrainian',
    'heb': 'Hebrew',
    'he': 'Hebrew',
    'afr': 'Afrikaans',
    'af': 'Afrikaans',
  };

  /// Returns a readable label for [code], falling back to the raw code.
  static String displayNameFor(String code) {
    final lower = code.trim().toLowerCase();
    if (_displayNames.containsKey(lower)) return _displayNames[lower]!;
    final base = lower.split(RegExp(r'[-_]')).first;
    if (_displayNames.containsKey(base)) return _displayNames[base]!;
    return code;
  }

  /// Normalizes a BCP-47 tag (e.g. `'en-US'`, `'fa-IR'`) to a canonical ISO-639-3
  /// code when recognized, or lowercase [code] otherwise.
  static String normalizeToIso3(String code) {
    final lower = code.trim().toLowerCase();
    if (lower.startsWith('zh-hans') || lower == 'zh-cn' || lower == 'zh-sg') return 'chi_sim';
    if (lower.startsWith('zh-hant') || lower == 'zh-tw' || lower == 'zh-hk') return 'chi_tra';
    final base = lower.split(RegExp(r'[-_]')).first;
    return switch (base) {
      'en' => 'eng',
      'ar' => 'ara',
      'fa' => 'fas',
      'de' => 'deu',
      'fr' => 'fra',
      'es' => 'spa',
      'it' => 'ita',
      'pt' => 'por',
      'ru' => 'rus',
      'tr' => 'tur',
      'ja' => 'jpn',
      'ko' => 'kor',
      'hi' => 'hin',
      'nl' => 'nld',
      'pl' => 'pol',
      'uk' => 'ukr',
      'he' || 'iw' => 'heb',
      'af' => 'afr',
      _ => lower,
    };
  }
}

/// Platform abstraction #6: replaceable 100% offline OCR engine.
///
/// Implementations must never transmit image bytes or document pages to external
/// servers and must return normalized bounding-box coordinates
/// (`0.0..1.0`) so viewers can highlight matched OCR regions accurately.
abstract interface class IOcrEngine {
  /// Human-readable engine name (e.g. `'Tesseract OCR (Offline)'`, `'Windows.Media.Ocr'`).
  String get engineName;

  /// Probes availability and locally installed offline language packs.
  Future<OcrEngineStatus> getStatus();

  /// Lists locally available offline OCR language packs on this device.
  Future<List<OcrLanguagePack>> getAvailableLanguages();

  /// Runs offline optical character recognition on [input] using [languages].
  Future<OcrResult> recognize(OcrImageInput input, {List<String> languages = const ['eng']});

  Future<void> dispose();
}
