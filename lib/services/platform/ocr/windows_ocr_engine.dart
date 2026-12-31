import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/i_ocr_engine.dart';
import 'package:folio_agent/services/parsers/common/image_codec_utils.dart';
import 'package:folio_agent/services/platform/ocr/tesseract_ocr_engine.dart';

/// Windows 10/11 built-in offline OCR adapter invoking `Windows.Media.Ocr`
/// WinRT APIs locally via PowerShell.
///
/// Passes image bytes in-memory via stdin (`InMemoryRandomAccessStream`), writing
/// zero temporary files to disk and making zero network calls.
class WindowsOcrEngine implements IOcrEngine {
  static const Duration defaultTimeout = Duration(seconds: 30);

  static const String _listLangsScript = r'''
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$null = [Windows.Media.Ocr.OcrEngine, Windows.Foundation, ContentType = WindowsRuntime]
$langs = [Windows.Media.Ocr.OcrEngine]::AvailableRecognizerLanguages | ForEach-Object {
  @{ tag = $_.LanguageTag; displayName = $_.DisplayName }
}
if ($null -eq $langs) { '[]' } else { ConvertTo-Json -InputObject @($langs) -Compress }
''';

  static const String _recognizeScript = r'''
param([string]$LangTag)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$null = [Windows.Storage.Streams.InMemoryRandomAccessStream, Windows.Storage.Streams, ContentType = WindowsRuntime]
$null = [Windows.Storage.Streams.DataWriter, Windows.Storage.Streams, ContentType = WindowsRuntime]
$null = [Windows.Graphics.Imaging.BitmapDecoder, Windows.Graphics.Imaging, ContentType = WindowsRuntime]
$null = [Windows.Media.Ocr.OcrEngine, Windows.Foundation, ContentType = WindowsRuntime]
$null = [Windows.Globalization.Language, Windows.Globalization, ContentType = WindowsRuntime]

$asTaskGeneric = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
  $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
})[0]
function AwaitOp($op, $resultType) {
  $task = $asTaskGeneric.MakeGenericMethod($resultType).Invoke($null, @($op))
  $task.Wait()
  return $task.Result
}
$asTaskProgress = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
  $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperationWithProgress`2'
})[0]
function AwaitStore($op) {
  $task = $asTaskProgress.MakeGenericMethod([uint32], [uint32]).Invoke($null, @($op))
  $task.Wait()
  return $task.Result
}

$b64 = [Console]::In.ReadToEnd().Trim()
$bytes = [Convert]::FromBase64String($b64)
$stream = New-Object Windows.Storage.Streams.InMemoryRandomAccessStream
$writer = New-Object Windows.Storage.Streams.DataWriter($stream.GetOutputStreamAt(0))
$writer.WriteBytes($bytes)
$null = AwaitStore ($writer.StoreAsync())
$stream.Seek(0)

$decoder = AwaitOp ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($stream)) ([Windows.Graphics.Imaging.BitmapDecoder])
$bitmap = AwaitOp ($decoder.GetSoftwareBitmapAsync()) ([Windows.Graphics.Imaging.SoftwareBitmap])

$engine = $null
if ($LangTag) {
  try {
    $lang = New-Object Windows.Globalization.Language($LangTag)
    if ([Windows.Media.Ocr.OcrEngine]::IsLanguageSupported($lang)) {
      $engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromLanguage($lang)
    }
  } catch {}
}
if ($null -eq $engine) {
  $engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages()
}
if ($null -eq $engine) {
  $avail = [Windows.Media.Ocr.OcrEngine]::AvailableRecognizerLanguages
  if ($avail.Count -gt 0) {
    $engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromLanguage($avail[0])
  }
}
if ($null -eq $engine) {
  throw 'No Windows.Media.Ocr language pack installed.'
}

$result = AwaitOp ($engine.RecognizeAsync($bitmap)) ([Windows.Media.Ocr.OcrResult])
$blocks = @()
foreach ($line in $result.Lines) {
  $words = @()
  foreach ($w in $line.Words) {
    $r = $w.BoundingRect
    $words += @{ text = $w.Text; x = $r.X; y = $r.Y; w = $r.Width; h = $r.Height }
  }
  $blocks += @{ text = $line.Text; words = $words }
}
$payload = @{
  imageWidth = $bitmap.PixelWidth
  imageHeight = $bitmap.PixelHeight
  language = $engine.RecognizerLanguage.LanguageTag
  blocks = $blocks
}
ConvertTo-Json -InputObject $payload -Depth 6 -Compress
''';

  final Duration timeout;
  final TesseractProcessRunner _runProcess;
  final bool _allowNonWindowsExecution;

  List<OcrLanguagePack>? _cachedLanguages;
  Map<String, String> _iso3ToBcp47 = const {};

  WindowsOcrEngine({this.timeout = defaultTimeout, TesseractProcessRunner? processRunner, bool allowNonWindowsExecution = false})
    : _runProcess = processRunner ?? TesseractOcrEngine.defaultProcessRunner,
      _allowNonWindowsExecution = allowNonWindowsExecution;

  @override
  String get engineName => 'Windows.Media.Ocr (Offline)';

  @override
  Future<OcrEngineStatus> getStatus() async {
    if (!Platform.isWindows && !_allowNonWindowsExecution) {
      return OcrEngineStatus(
        isAvailable: false,
        engineName: engineName,
        statusMessage: 'Windows.Media.Ocr is only available on Windows 10/11.',
      );
    }

    final langs = await getAvailableLanguages();
    if (langs.isEmpty) {
      return OcrEngineStatus(
        isAvailable: false,
        engineName: engineName,
        statusMessage: 'No Windows OCR language packs are installed on this device.',
      );
    }

    return OcrEngineStatus(
      isAvailable: true,
      engineName: engineName,
      statusMessage: 'Ready offline (${langs.length} Windows OCR language pack${langs.length == 1 ? '' : 's'})',
      availableLanguages: langs,
    );
  }

  @override
  Future<List<OcrLanguagePack>> getAvailableLanguages() async {
    if (_cachedLanguages != null) return _cachedLanguages!;
    if (!Platform.isWindows && !_allowNonWindowsExecution) return const [];

    try {
      final res = await _runProcess('powershell.exe', const [
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy',
        'Bypass',
        '-Command',
        _listLangsScript,
      ], timeout: const Duration(seconds: 10));
      if (res.exitCode != 0 || res.stdout.trim().isEmpty) return const [];
      final parsed = parseAvailableLanguagesJson(res.stdout);
      _cachedLanguages = parsed.packs;
      _iso3ToBcp47 = parsed.iso3ToBcp47;
      return parsed.packs;
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<OcrResult> recognize(OcrImageInput input, {List<String> languages = const ['eng']}) async {
    if (!Platform.isWindows && !_allowNonWindowsExecution) {
      throw const OcrException('Windows.Media.Ocr is only available on Windows.');
    }

    final Uint8List imageBytes;
    if (input.isRawBitmap) {
      final w = input.width ?? 0;
      final h = input.height ?? 0;
      if (w <= 0 || h <= 0) {
        throw const OcrException('Cannot run OCR on a bitmap with invalid dimensions.');
      }
      imageBytes = ImageCodecUtils.encodeBgraToBmp(input.bgraPixels!, width: w, height: h);
    } else {
      final raw = input.encodedBytes;
      if (raw == null || raw.isEmpty) {
        throw const OcrException('OCR input image bytes are empty.');
      }
      imageBytes = raw;
    }

    await getAvailableLanguages();
    final requestedIso = languages.isNotEmpty ? OcrLanguageCatalog.normalizeToIso3(languages.first) : 'eng';
    final bcpTag = _iso3ToBcp47[requestedIso] ?? '';

    final sw = Stopwatch()..start();
    final encodedStdin = Uint8List.fromList(utf8.encode(base64Encode(imageBytes)));
    final res = await _runProcess(
      'powershell.exe',
      ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-Command', _recognizeScript, bcpTag],
      stdinBytes: encodedStdin,
      timeout: timeout,
    );
    sw.stop();

    if (res.exitCode != 0) {
      final err = res.stderr.trim();
      throw OcrException(err.isEmpty ? 'Windows.Media.Ocr exited with code ${res.exitCode}.' : 'Windows.Media.Ocr failed: $err');
    }

    return parseWindowsOcrJson(res.stdout, engineName: engineName, elapsed: sw.elapsed);
  }

  @override
  Future<void> dispose() async {
    _cachedLanguages = null;
    _iso3ToBcp47 = const {};
  }

  /// Parses JSON returned by the local `AvailableRecognizerLanguages` probe.
  static ({List<OcrLanguagePack> packs, Map<String, String> iso3ToBcp47}) parseAvailableLanguagesJson(String rawJson) {
    final decoded = jsonDecode(rawJson.trim());
    final items = decoded is List ? decoded : (decoded is Map ? [decoded] : const []);
    final packs = <OcrLanguagePack>[];
    final seen = <String>{};
    final map = <String, String>{};

    for (final item in items) {
      if (item is! Map) continue;
      final tag = (item['tag'] as String?)?.trim();
      if (tag == null || tag.isEmpty) continue;
      final iso3 = OcrLanguageCatalog.normalizeToIso3(tag);
      map.putIfAbsent(iso3, () => tag);
      if (!seen.add(iso3)) continue;
      final rawDisplay = (item['displayName'] as String?)?.trim();
      final display = (rawDisplay != null && rawDisplay.isNotEmpty) ? rawDisplay : OcrLanguageCatalog.displayNameFor(iso3);
      packs.add(OcrLanguagePack(code: iso3, displayName: display, isInstalled: true, source: 'Windows.Media.Ocr'));
    }

    return (packs: packs, iso3ToBcp47: map);
  }

  /// Parses JSON emitted by the offline `Windows.Media.Ocr` script into a normalized [OcrResult].
  static OcrResult parseWindowsOcrJson(String rawJson, {required String engineName, Duration elapsed = Duration.zero}) {
    final dynamic decoded;
    try {
      decoded = jsonDecode(rawJson.trim());
    } catch (e) {
      throw OcrException('Malformed JSON output from Windows.Media.Ocr.', cause: e);
    }
    if (decoded is! Map) {
      throw const OcrException('Unexpected response payload from Windows.Media.Ocr.');
    }

    final width = (decoded['imageWidth'] as num?)?.toInt() ?? 1;
    final height = (decoded['imageHeight'] as num?)?.toInt() ?? 1;
    final langTag = (decoded['language'] as String?) ?? 'eng';
    final rawBlocks = decoded['blocks'] is List ? (decoded['blocks'] as List) : const [];

    final blocks = <OcrTextBlock>[];
    final textParts = <String>[];

    for (final rawBlock in rawBlocks) {
      if (rawBlock is! Map) continue;
      final lineText = (rawBlock['text'] as String?)?.trim() ?? '';
      if (lineText.isEmpty) continue;

      final words = <OcrWordBox>[];
      OcrBoundingBox? blockBox;
      final rawWords = rawBlock['words'] is List ? (rawBlock['words'] as List) : const [];
      for (final rawWord in rawWords) {
        if (rawWord is! Map) continue;
        final wText = (rawWord['text'] as String?)?.trim() ?? '';
        if (wText.isEmpty) continue;
        final box = OcrBoundingBox.fromPixels(
          left: (rawWord['x'] as num?)?.toDouble() ?? 0,
          top: (rawWord['y'] as num?)?.toDouble() ?? 0,
          width: (rawWord['w'] as num?)?.toDouble() ?? 0,
          height: (rawWord['h'] as num?)?.toDouble() ?? 0,
          imageWidth: width > 0 ? width : 1,
          imageHeight: height > 0 ? height : 1,
        );
        words.add(OcrWordBox(text: wText, boundingBox: box));
        blockBox = blockBox == null ? box : blockBox.union(box);
      }

      blocks.add(
        OcrTextBlock(text: lineText, boundingBox: blockBox ?? const OcrBoundingBox(x: 0, y: 0, width: 1, height: 1), words: words),
      );
      textParts.add(lineText);
    }

    return OcrResult(
      fullText: textParts.join('\n'),
      blocks: blocks,
      imageWidth: width > 0 ? width : 1,
      imageHeight: height > 0 ? height : 1,
      languageCode: OcrLanguageCatalog.normalizeToIso3(langTag),
      engineName: engineName,
      elapsed: elapsed,
    );
  }
}

/// Composes a [primary] offline [IOcrEngine] with a local [fallback] engine
/// (e.g. Windows `Windows.Media.Ocr` -> local `TesseractOcrEngine`).
///
/// Language-aware: merges locally installed language packs from BOTH engines
/// and automatically routes requests whose languages (such as Persian `fas`) are
/// installed on [fallback] rather than [primary].
class FallbackOcrEngine implements IOcrEngine {
  final IOcrEngine primary;
  final IOcrEngine fallback;

  const FallbackOcrEngine({required this.primary, required this.fallback});

  @override
  String get engineName => primary.engineName;

  /// Invalidates cached language discovery on any underlying [TesseractOcrEngine].
  void invalidateLanguageCache() {
    if (primary is TesseractOcrEngine) (primary as TesseractOcrEngine).invalidateLanguageCache();
    if (fallback is TesseractOcrEngine) (fallback as TesseractOcrEngine).invalidateLanguageCache();
  }

  @override
  Future<OcrEngineStatus> getStatus() async {
    final primaryStatus = await primary.getStatus();
    final fallbackStatus = await fallback.getStatus();
    final mergedLangs = _mergeLanguages(primaryStatus.availableLanguages, fallbackStatus.availableLanguages);

    if (primaryStatus.isAvailable && fallbackStatus.isAvailable) {
      return OcrEngineStatus(
        isAvailable: true,
        engineName: '${primaryStatus.engineName} + Tesseract',
        statusMessage: 'Ready offline (${mergedLangs.length} local language pack${mergedLangs.length == 1 ? '' : 's'})',
        availableLanguages: mergedLangs,
      );
    }
    if (primaryStatus.isAvailable) {
      return OcrEngineStatus(
        isAvailable: true,
        engineName: primaryStatus.engineName,
        statusMessage: primaryStatus.statusMessage,
        availableLanguages: mergedLangs,
      );
    }
    if (fallbackStatus.isAvailable) {
      return OcrEngineStatus(
        isAvailable: true,
        engineName: fallbackStatus.engineName,
        statusMessage: fallbackStatus.statusMessage,
        availableLanguages: mergedLangs,
      );
    }
    return OcrEngineStatus(
      isAvailable: false,
      engineName: primaryStatus.engineName,
      statusMessage: primaryStatus.statusMessage ?? fallbackStatus.statusMessage,
      availableLanguages: mergedLangs,
    );
  }

  @override
  Future<List<OcrLanguagePack>> getAvailableLanguages() async {
    final primaryLangs = await primary.getAvailableLanguages();
    final fallbackLangs = await fallback.getAvailableLanguages();
    return _mergeLanguages(primaryLangs, fallbackLangs);
  }

  @override
  Future<OcrResult> recognize(OcrImageInput input, {List<String> languages = const ['eng']}) async {
    final primaryStatus = await primary.getStatus();
    final fallbackStatus = await fallback.getStatus();

    final requestedCodes = {
      for (final lang in languages)
        if (lang.trim().isNotEmpty) OcrLanguageCatalog.normalizeToIso3(lang),
    };

    if (primaryStatus.isAvailable && fallbackStatus.isAvailable && requestedCodes.isNotEmpty) {
      final primaryCodes = {for (final l in primaryStatus.availableLanguages) l.code};
      final fallbackCodes = {for (final l in fallbackStatus.availableLanguages) l.code};
      final primaryMatches = requestedCodes.where(primaryCodes.contains).length;
      final fallbackMatches = requestedCodes.where(fallbackCodes.contains).length;
      // Route directly to fallback (e.g. Tesseract with in-app Persian `fas.traineddata`)
      // whenever fallback covers requested language(s) that primary lacks.
      if (fallbackMatches > primaryMatches) {
        try {
          return await fallback.recognize(input, languages: languages);
        } on OcrException {
          return primary.recognize(input, languages: languages);
        }
      }
    }

    if (primaryStatus.isAvailable) {
      try {
        return await primary.recognize(input, languages: languages);
      } on OcrException {
        if (fallbackStatus.isAvailable) {
          return fallback.recognize(input, languages: languages);
        }
        rethrow;
      }
    }
    return fallback.recognize(input, languages: languages);
  }

  @override
  Future<void> dispose() async {
    await primary.dispose();
    await fallback.dispose();
  }

  static List<OcrLanguagePack> _mergeLanguages(List<OcrLanguagePack> primaryLangs, List<OcrLanguagePack> fallbackLangs) {
    final byCode = <String, OcrLanguagePack>{
      for (final p in primaryLangs) p.code: p,
      for (final f in fallbackLangs)
        if (!primaryLangs.any((p) => p.code == f.code)) f.code: f,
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
