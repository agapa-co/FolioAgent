import 'dart:io';

import 'package:flutter/services.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/i_ocr_engine.dart';
import 'package:folio_agent/services/models/managers/ocr_language_pack_manager.dart';
import 'package:folio_agent/services/parsers/common/image_codec_utils.dart';

/// Shared MethodChannel name matching `OcrHandler.CHANNEL_NAME` in Kotlin.
const String kAndroidOcrChannelName = 'dev.folioagent.app/ocr';

/// Android on-device offline OCR adapter communicating with `OcrHandler.kt`
/// over a platform [MethodChannel].
class AndroidOcrEngine implements IOcrEngine {
  final MethodChannel _channel;
  final Future<Directory?> Function()? managedTessdataDirProvider;

  AndroidOcrEngine({MethodChannel? channel, this.managedTessdataDirProvider})
    : _channel = channel ?? const MethodChannel(kAndroidOcrChannelName);

  @override
  String get engineName => 'Android On-Device OCR';

  Future<String?> _resolveManagedTessdataPath() async {
    final provider = managedTessdataDirProvider;
    if (provider == null) return null;
    try {
      final dir = await provider();
      if (dir != null && await dir.exists()) return dir.path;
    } catch (_) {}
    return null;
  }

  @override
  Future<OcrEngineStatus> getStatus() async {
    final tessPath = await _resolveManagedTessdataPath();
    final localManagedPacks = tessPath != null
        ? OcrLanguagePackManager.scanTessdataDirectory(Directory(tessPath))
        : const <OcrLanguagePack>[];

    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('getStatus', {'tessdataDir': ?tessPath});
      if (raw == null) {
        return OcrEngineStatus(
          isAvailable: false,
          engineName: engineName,
          statusMessage: 'On-device OCR bridge did not respond.',
          availableLanguages: localManagedPacks,
        );
      }
      final available = raw['isAvailable'] == true;
      final name = (raw['engineName'] as String?)?.trim();
      final message = (raw['statusMessage'] as String?)?.trim();
      final nativeLangs = _parseLanguages(raw['availableLanguages']);
      final merged = _mergePacks(nativeLangs, localManagedPacks);
      return OcrEngineStatus(
        isAvailable: available,
        engineName: (name == null || name.isEmpty) ? engineName : name,
        statusMessage: message,
        availableLanguages: merged,
      );
    } on PlatformException catch (e) {
      return OcrEngineStatus(
        isAvailable: false,
        engineName: engineName,
        statusMessage: e.message ?? 'On-device OCR unavailable.',
        availableLanguages: localManagedPacks,
      );
    } on MissingPluginException {
      return OcrEngineStatus(
        isAvailable: false,
        engineName: engineName,
        statusMessage: 'Android on-device OCR channel is not registered in this build.',
        availableLanguages: localManagedPacks,
      );
    }
  }

  @override
  Future<List<OcrLanguagePack>> getAvailableLanguages() async {
    final tessPath = await _resolveManagedTessdataPath();
    final localManagedPacks = tessPath != null
        ? OcrLanguagePackManager.scanTessdataDirectory(Directory(tessPath))
        : const <OcrLanguagePack>[];
    try {
      final raw = await _channel.invokeListMethod<dynamic>('getAvailableLanguages', {'tessdataDir': ?tessPath});
      return _mergePacks(_parseLanguages(raw), localManagedPacks);
    } on PlatformException {
      return localManagedPacks;
    } on MissingPluginException {
      return localManagedPacks;
    }
  }

  @override
  Future<OcrResult> recognize(OcrImageInput input, {List<String> languages = const ['eng']}) async {
    final Uint8List payloadBytes;
    if (input.isRawBitmap) {
      final w = input.width ?? 0;
      final h = input.height ?? 0;
      if (w <= 0 || h <= 0) {
        throw const OcrException('Cannot run Android OCR on a bitmap with invalid dimensions.');
      }
      payloadBytes = ImageCodecUtils.encodeBgraToBmp(input.bgraPixels!, width: w, height: h);
    } else {
      final raw = input.encodedBytes;
      if (raw == null || raw.isEmpty) {
        throw const OcrException('OCR input image bytes are empty.');
      }
      payloadBytes = raw;
    }

    final tessPath = await _resolveManagedTessdataPath();
    final sw = Stopwatch()..start();
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('recognize', {
        'imageBytes': payloadBytes,
        'languages': languages,
        'sourceName': input.sourceName,
        'tessdataDir': ?tessPath,
      });
      sw.stop();
      if (raw == null) {
        throw const OcrException('Android on-device OCR returned an empty response.');
      }
      return _parseOcrResultMap(raw, defaultEngineName: engineName, elapsed: sw.elapsed);
    } on PlatformException catch (e) {
      throw OcrException(e.message ?? 'Android on-device OCR failed.', cause: e);
    } on MissingPluginException catch (e) {
      throw OcrException('Android on-device OCR channel is not available.', cause: e);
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

  static List<OcrLanguagePack> _mergePacks(List<OcrLanguagePack> primary, List<OcrLanguagePack> managed) {
    final map = <String, OcrLanguagePack>{for (final p in primary) p.code: p, for (final m in managed) m.code: m};
    return map.values.toList();
  }

  static List<OcrLanguagePack> _parseLanguages(Object? raw) {
    if (raw is! List) return const [];
    final packs = <OcrLanguagePack>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final code = (item['code'] as String?)?.trim();
      if (code == null || code.isEmpty) continue;
      final display = (item['displayName'] as String?)?.trim();
      packs.add(
        OcrLanguagePack(
          code: OcrLanguageCatalog.normalizeToIso3(code),
          displayName: (display == null || display.isEmpty) ? OcrLanguageCatalog.displayNameFor(code) : display,
          isInstalled: item['isInstalled'] != false,
          source: (item['source'] as String?) ?? 'Android On-Device OCR',
        ),
      );
    }
    return packs;
  }

  static OcrResult _parseOcrResultMap(Map<String, dynamic> raw, {required String defaultEngineName, required Duration elapsed}) {
    final imageWidth = (raw['imageWidth'] as num?)?.toInt() ?? 1;
    final imageHeight = (raw['imageHeight'] as num?)?.toInt() ?? 1;
    final languageCode = (raw['languageCode'] as String?) ?? 'eng';
    final name = (raw['engineName'] as String?) ?? defaultEngineName;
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
        final parsedWord = OcrWordBox.fromJson(w);
        if (parsedWord != null) {
          words.add(parsedWord);
          blockBox = blockBox == null ? parsedWord.boundingBox : blockBox.union(parsedWord.boundingBox);
        }
      }

      blocks.add(OcrTextBlock(text: text, boundingBox: blockBox ?? const OcrBoundingBox(x: 0, y: 0, width: 1, height: 1), words: words));
      textParts.add(text);
    }

    final fullText = (raw['fullText'] as String?)?.trim().isNotEmpty == true ? (raw['fullText'] as String).trim() : textParts.join('\n\n');

    return OcrResult(
      fullText: fullText,
      blocks: blocks,
      imageWidth: imageWidth > 0 ? imageWidth : 1,
      imageHeight: imageHeight > 0 ? imageHeight : 1,
      languageCode: languageCode,
      engineName: name,
      elapsed: elapsed,
    );
  }
}
