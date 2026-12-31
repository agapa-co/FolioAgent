import 'package:flutter/services.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/i_ocr_engine.dart';
import 'package:folio_agent/services/parsers/common/image_codec_utils.dart';

/// Shared MethodChannel name matching `AppleVisionOcrHandler` in Swift on macOS & iOS.
const String kAppleOcrChannelName = 'dev.folioagent.app/ocr';

/// Native macOS & iOS/iPadOS offline OCR adapter backed by Apple's `Vision.framework`
/// (`VNRecognizeTextRequest`).
///
/// Runs 100% locally on CPU / Apple Neural Engine with zero network requests and
/// returns normalized top-left bounding boxes matching [IOcrEngine].
class AppleVisionOcrEngine implements IOcrEngine {
  final MethodChannel _channel;
  final String _platformLabel;

  AppleVisionOcrEngine({MethodChannel? channel, String platformLabel = 'Apple Vision OCR'})
    : _channel = channel ?? const MethodChannel(kAppleOcrChannelName),
      _platformLabel = platformLabel;

  @override
  String get engineName => _platformLabel;

  @override
  Future<OcrEngineStatus> getStatus() async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('getStatus');
      if (raw == null) {
        return OcrEngineStatus(isAvailable: false, engineName: engineName, statusMessage: 'Apple Vision OCR bridge did not respond.');
      }
      final available = raw['isAvailable'] == true;
      final name = (raw['engineName'] as String?)?.trim();
      final message = (raw['statusMessage'] as String?)?.trim();
      final languages = parseLanguages(raw['availableLanguages']);
      return OcrEngineStatus(
        isAvailable: available,
        engineName: (name == null || name.isEmpty) ? engineName : name,
        statusMessage: message,
        availableLanguages: languages,
      );
    } on PlatformException catch (e) {
      return OcrEngineStatus(
        isAvailable: false,
        engineName: engineName,
        statusMessage: e.message ?? 'Apple Vision OCR is unavailable on this device.',
      );
    } on MissingPluginException {
      return OcrEngineStatus(
        isAvailable: false,
        engineName: engineName,
        statusMessage: 'Apple Vision OCR channel is not registered in this build.',
      );
    }
  }

  @override
  Future<List<OcrLanguagePack>> getAvailableLanguages() async {
    try {
      final raw = await _channel.invokeListMethod<dynamic>('getAvailableLanguages');
      return parseLanguages(raw);
    } on PlatformException {
      return const [];
    } on MissingPluginException {
      return const [];
    }
  }

  @override
  Future<OcrResult> recognize(OcrImageInput input, {List<String> languages = const ['eng']}) async {
    final Uint8List payloadBytes;
    if (input.isRawBitmap) {
      final w = input.width ?? 0;
      final h = input.height ?? 0;
      if (w <= 0 || h <= 0) {
        throw const OcrException('Cannot run Apple Vision OCR on a bitmap with invalid dimensions.');
      }
      payloadBytes = ImageCodecUtils.encodeBgraToBmp(input.bgraPixels!, width: w, height: h);
    } else {
      final raw = input.encodedBytes;
      if (raw == null || raw.isEmpty) {
        throw const OcrException('OCR input image bytes are empty.');
      }
      payloadBytes = raw;
    }

    final visionLangTags = toVisionLanguageHints(languages);
    final sw = Stopwatch()..start();
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('recognize', {
        'imageBytes': payloadBytes,
        'languages': visionLangTags,
        'sourceName': input.sourceName,
      });
      sw.stop();
      if (raw == null) {
        throw const OcrException('Apple Vision OCR returned an empty response.');
      }
      return parseOcrResultMap(raw, defaultEngineName: engineName, elapsed: sw.elapsed);
    } on PlatformException catch (e) {
      throw OcrException(e.message ?? 'Apple Vision OCR failed.', cause: e);
    } on MissingPluginException catch (e) {
      throw OcrException('Apple Vision OCR channel is not available.', cause: e);
    }
  }

  @override
  Future<void> dispose() async {
    try {
      await _channel.invokeMethod<void>('dispose');
    } catch (_) {
      // Safe to ignore on teardown.
    }
  }

  /// Maps ISO-639-3 language codes (e.g. `eng`, `deu`, `ara`) to BCP-47 hints
  /// accepted by `VNRecognizeTextRequest.recognitionLanguages`.
  static List<String> toVisionLanguageHints(List<String> languages) {
    const iso3ToBcp47 = <String, String>{
      'eng': 'en-US',
      'fra': 'fr-FR',
      'deu': 'de-DE',
      'spa': 'es-ES',
      'ita': 'it-IT',
      'por': 'pt-BR',
      'rus': 'ru-RU',
      'ara': 'ar-SA',
      'fas': 'fa-IR',
      'zho': 'zh-Hans',
      'chi_sim': 'zh-Hans',
      'chi_tra': 'zh-Hant',
      'jpn': 'ja-JP',
      'kor': 'ko-KR',
      'ukr': 'uk-UA',
      'tha': 'th-TH',
      'vie': 'vi-VN',
      'tur': 'tr-TR',
      'nld': 'nl-NL',
      'pol': 'pl-PL',
    };
    final result = <String>[];
    final seen = <String>{};
    for (final raw in languages) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;
      final normalized = OcrLanguageCatalog.normalizeToIso3(trimmed);
      final mapped = iso3ToBcp47[trimmed.toLowerCase()] ?? iso3ToBcp47[normalized] ?? trimmed;
      if (seen.add(mapped)) {
        result.add(mapped);
      }
    }
    return result.isEmpty ? const ['en-US'] : result;
  }

  /// Parses the language list returned by `VNRecognizeTextRequest.supportedRecognitionLanguages`.
  static List<OcrLanguagePack> parseLanguages(Object? raw) {
    if (raw is! List) return const [];
    final packs = <OcrLanguagePack>[];
    final seen = <String>{};
    for (final item in raw) {
      String? rawCode;
      String? rawDisplay;
      String? source;
      if (item is String) {
        rawCode = item.trim();
      } else if (item is Map) {
        rawCode = (item['code'] as String?)?.trim() ?? (item['tag'] as String?)?.trim();
        rawDisplay = (item['displayName'] as String?)?.trim();
        source = (item['source'] as String?)?.trim();
      }
      if (rawCode == null || rawCode.isEmpty) continue;
      final iso3 = OcrLanguageCatalog.normalizeToIso3(rawCode);
      if (!seen.add(iso3)) continue;
      packs.add(
        OcrLanguagePack(
          code: iso3,
          displayName: (rawDisplay != null && rawDisplay.isNotEmpty) ? rawDisplay : OcrLanguageCatalog.displayNameFor(iso3),
          isInstalled: true,
          source: (source != null && source.isNotEmpty) ? source : 'Apple Vision',
        ),
      );
    }
    return packs;
  }

  /// Parses a normalized result map from `AppleVisionOcrHandler` into [OcrResult].
  static OcrResult parseOcrResultMap(Map<String, dynamic> raw, {required String defaultEngineName, required Duration elapsed}) {
    final imageWidth = (raw['imageWidth'] as num?)?.toInt() ?? 1;
    final imageHeight = (raw['imageHeight'] as num?)?.toInt() ?? 1;
    final rawLang = (raw['languageCode'] as String?) ?? 'eng';
    final languageCode = OcrLanguageCatalog.normalizeToIso3(rawLang);
    final name = (raw['engineName'] as String?)?.trim();
    final rawBlocks = raw['blocks'] is List ? (raw['blocks'] as List) : const [];

    final blocks = <OcrTextBlock>[];
    final textParts = <String>[];

    for (final item in rawBlocks) {
      if (item is! Map) continue;
      final text = (item['text'] as String?)?.trim() ?? '';
      if (text.isEmpty) continue;

      final words = <OcrWordBox>[];
      OcrBoundingBox? blockBox = OcrBoundingBox.fromJson(item['bbox']);
      final rawWords = item['words'] is List ? (item['words'] as List) : const [];
      for (final w in rawWords) {
        OcrWordBox? parsedWord = OcrWordBox.fromJson(w);
        if (parsedWord == null && w is Map) {
          final wText = (w['t'] ?? w['text']) as String?;
          final nestedBox = OcrBoundingBox.fromJson(w['bbox']);
          final conf = (w['confidence'] as num?)?.toDouble();
          if (wText != null && wText.isNotEmpty && nestedBox != null) {
            parsedWord = OcrWordBox(text: wText, boundingBox: nestedBox, confidence: conf);
          }
        }
        if (parsedWord != null) {
          words.add(parsedWord);
          blockBox = blockBox == null ? parsedWord.boundingBox : blockBox.union(parsedWord.boundingBox);
        }
      }

      blocks.add(OcrTextBlock(text: text, boundingBox: blockBox ?? const OcrBoundingBox(x: 0, y: 0, width: 1, height: 1), words: words));
      textParts.add(text);
    }

    final fullTextRaw = (raw['fullText'] as String?)?.trim();
    final fullText = (fullTextRaw != null && fullTextRaw.isNotEmpty) ? fullTextRaw : textParts.join('\n');

    return OcrResult(
      fullText: fullText,
      blocks: blocks,
      imageWidth: imageWidth > 0 ? imageWidth : 1,
      imageHeight: imageHeight > 0 ? imageHeight : 1,
      languageCode: languageCode,
      engineName: (name == null || name.isEmpty) ? defaultEngineName : name,
      elapsed: elapsed,
    );
  }
}
