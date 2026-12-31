import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/i_ocr_engine.dart';
import 'package:folio_agent/services/models/managers/ocr_language_pack_manager.dart';
import 'package:folio_agent/services/parsers/common/image_codec_utils.dart';
import 'package:path/path.dart' as p;

/// Raw stdout/stderr/exit-code output from a local Tesseract CLI invocation.
class TesseractProcessResult {
  final int exitCode;
  final String stdout;
  final String stderr;

  const TesseractProcessResult({required this.exitCode, required this.stdout, required this.stderr});
}

/// Injectable local process executor enabling deterministic unit testing of
/// [TesseractOcrEngine] without requiring live OS processes.
typedef TesseractProcessRunner =
    Future<TesseractProcessResult> Function(String executable, List<String> arguments, {Uint8List? stdinBytes, Duration timeout});

/// 100% offline Tesseract OCR adapter.
///
/// Streams encoded image or lossless BMP bytes directly into `tesseract stdin stdout`
/// with TSV bounding-box output — writing zero temporary files to disk and making
/// zero network calls.
class TesseractOcrEngine implements IOcrEngine {
  static const Duration defaultTimeout = Duration(seconds: 30);

  final String? configuredExecutablePath;
  final String? tessdataDir;
  final Future<Directory?> Function()? managedTessdataDirProvider;
  final Future<Map<String, String>> Function()? externalTrainedDataPathsProvider;
  final List<String>? _systemTessdataDirsOverride;
  final Duration timeout;
  final TesseractProcessRunner _runProcess;

  String? _resolvedExecutable;
  List<OcrLanguagePack>? _cachedLanguages;
  Set<String> _cachedManagedCodes = const {};
  Map<String, String> _cachedExternalPaths = const {};
  Set<String> _cachedSystemCodes = const {};
  bool _disposed = false;

  TesseractOcrEngine({
    this.configuredExecutablePath,
    this.tessdataDir,
    this.managedTessdataDirProvider,
    this.externalTrainedDataPathsProvider,
    List<String>? systemTessdataDirsOverride,
    this.timeout = defaultTimeout,
    TesseractProcessRunner? processRunner,
  }) : _systemTessdataDirsOverride = systemTessdataDirsOverride,
       _runProcess = processRunner ?? defaultProcessRunner;

  /// Clears cached language pack discovery after an in-app OCR pack is installed or removed.
  void invalidateLanguageCache() {
    _cachedLanguages = null;
    _cachedManagedCodes = const {};
    _cachedExternalPaths = const {};
    _cachedSystemCodes = const {};
  }

  @override
  String get engineName => 'Tesseract OCR (Offline)';

  @override
  Future<OcrEngineStatus> getStatus() async {
    if (_disposed) {
      return OcrEngineStatus(isAvailable: false, engineName: engineName, statusMessage: 'OCR engine disposed.');
    }
    final exe = await _resolveExecutable();
    if (_disposed) {
      return OcrEngineStatus(isAvailable: false, engineName: engineName, statusMessage: 'OCR engine disposed.');
    }
    if (exe == null) {
      final managed = await _scanManagedLanguagePacks();
      return OcrEngineStatus(
        isAvailable: false,
        engineName: engineName,
        statusMessage: managed.isNotEmpty
            ? 'Installed ${managed.length} offline OCR pack${managed.length == 1 ? '' : 's'}, but the local tesseract runtime binary was not found on PATH.'
            : 'Tesseract OCR is not installed locally. Install tesseract-ocr to enable offline OCR.',
        availableLanguages: managed,
      );
    }

    final langs = await getAvailableLanguages();
    if (langs.isEmpty) {
      return OcrEngineStatus(
        isAvailable: false,
        engineName: engineName,
        statusMessage:
            'Tesseract was found at $exe, but no local language data (.traineddata) was detected. Install Persian or English packs in Models -> OCR.',
      );
    }

    return OcrEngineStatus(
      isAvailable: true,
      engineName: engineName,
      statusMessage: 'Ready offline (${langs.length} local language pack${langs.length == 1 ? '' : 's'})',
      availableLanguages: langs,
    );
  }

  @override
  Future<List<OcrLanguagePack>> getAvailableLanguages() async {
    if (_cachedLanguages != null) return _cachedLanguages!;
    final managedPacks = await _scanManagedLanguagePacks();
    final managedCodes = {for (final p in managedPacks) p.code};

    final systemPacks = <OcrLanguagePack>[];
    final exe = await _resolveExecutable();
    if (exe != null) {
      final args = <String>[
        if (tessdataDir != null && tessdataDir!.isNotEmpty) ...['--tessdata-dir', tessdataDir!],
        '--list-langs',
      ];
      try {
        final result = await _runProcess(exe, args, timeout: const Duration(seconds: 8));
        if (result.exitCode == 0) {
          final combined = '${result.stdout}\n${result.stderr}';
          systemPacks.addAll(parseListLangsOutput(combined));
        }
      } catch (_) {
        // Keep managed packs even if system tessdata listing fails.
      }
    }

    final systemCodes = {for (final p in systemPacks) p.code};
    final mergedByCode = <String, OcrLanguagePack>{
      for (final pack in systemPacks) pack.code: pack,
      // Prefer in-app managed packs so upgraded packs (e.g. Persian Fast/Best) take precedence.
      for (final pack in managedPacks) pack.code: pack,
    };

    final merged = mergedByCode.values.toList()..sort(_compareLanguagePacks);
    _cachedManagedCodes = managedCodes;
    _cachedSystemCodes = systemCodes;
    _cachedLanguages = merged;
    return merged;
  }

  @override
  Future<OcrResult> recognize(OcrImageInput input, {List<String> languages = const ['eng']}) async {
    final exe = await _resolveExecutable();
    if (exe == null) {
      throw const OcrException('Tesseract OCR binary is not available on this device.');
    }

    final Uint8List imageBytes;
    int? fallbackWidth = input.width;
    int? fallbackHeight = input.height;

    if (input.isRawBitmap) {
      final w = input.width ?? 0;
      final h = input.height ?? 0;
      if (w <= 0 || h <= 0) {
        throw const OcrException('Cannot run OCR on a bitmap with invalid dimensions.');
      }
      imageBytes = ImageCodecUtils.encodeBgraToBmp(input.bgraPixels!, width: w, height: h);
      fallbackWidth = w;
      fallbackHeight = h;
    } else {
      final raw = input.encodedBytes;
      if (raw == null || raw.isEmpty) {
        throw const OcrException('OCR input image bytes are empty.');
      }
      imageBytes = raw;
      if (fallbackWidth == null || fallbackHeight == null) {
        final header = ImageCodecUtils.inspectHeader(raw);
        if (header != null && header.width > 0 && header.height > 0) {
          fallbackWidth = header.width;
          fallbackHeight = header.height;
        }
      }
    }

    final available = await getAvailableLanguages();
    final installedCodes = {for (final l in available) l.code};

    final normalizedRequested = <String>[
      for (final code in languages)
        if (code.trim().isNotEmpty) OcrLanguageCatalog.normalizeToIso3(code),
    ];

    final effectiveLangs = <String>[];
    for (final code in normalizedRequested) {
      if (installedCodes.isEmpty || installedCodes.contains(code)) {
        if (!effectiveLangs.contains(code)) effectiveLangs.add(code);
      }
    }
    if (effectiveLangs.isEmpty) {
      if (installedCodes.contains('eng')) {
        effectiveLangs.add('eng');
      } else if (available.isNotEmpty) {
        effectiveLangs.add(available.first.code);
      } else {
        effectiveLangs.add('eng');
      }
    }

    final effectiveTessdata = await _resolveTessdataDirForLanguages(effectiveLangs);
    final finalLangs = effectiveTessdata.resolvedLangs;
    final langExpr = finalLangs.join('+');
    final args = <String>[
      'stdin',
      'stdout',
      if (effectiveTessdata.tessdataDir != null && effectiveTessdata.tessdataDir!.isNotEmpty) ...[
        '--tessdata-dir',
        effectiveTessdata.tessdataDir!,
      ],
      '-l',
      langExpr,
      '--psm',
      '3',
      'tsv',
    ];

    final sw = Stopwatch()..start();
    final TesseractProcessResult res;
    try {
      res = await _runProcess(exe, args, stdinBytes: imageBytes, timeout: timeout);
    } on TimeoutException catch (e) {
      throw OcrException('Offline OCR timed out for ${input.sourceName}.', cause: e);
    } catch (e) {
      throw OcrException('Failed to execute local Tesseract OCR.', cause: e);
    }
    sw.stop();

    if (res.exitCode != 0) {
      final errDetail = res.stderr.trim();
      throw OcrException(errDetail.isEmpty ? 'Tesseract OCR exited with code ${res.exitCode}.' : 'Tesseract OCR failed: $errDetail');
    }

    return parseTsv(
      res.stdout,
      languageCode: langExpr,
      engineName: engineName,
      fallbackWidth: fallbackWidth,
      fallbackHeight: fallbackHeight,
      elapsed: sw.elapsed,
    );
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    invalidateLanguageCache();
  }

  Future<List<OcrLanguagePack>> _scanManagedLanguagePacks() async {
    final byCode = <String, OcrLanguagePack>{};
    final provider = managedTessdataDirProvider;
    if (provider != null) {
      try {
        final dir = await provider();
        if (dir != null && await dir.exists()) {
          for (final pack in OcrLanguagePackManager.scanTessdataDirectory(dir)) {
            byCode[pack.code] = pack;
          }
        }
      } catch (_) {}
    }

    final extProvider = externalTrainedDataPathsProvider;
    if (extProvider != null) {
      try {
        final extPaths = await extProvider();
        _cachedExternalPaths = extPaths;
        for (final entry in extPaths.entries) {
          byCode.putIfAbsent(
            entry.key,
            () => OcrLanguagePack(
              code: entry.key,
              displayName: OcrLanguageCatalog.displayNameFor(entry.key),
              isInstalled: true,
              source: 'Linked local pack',
            ),
          );
        }
      } catch (_) {}
    }
    return byCode.values.toList();
  }

  /// Resolves the best `--tessdata-dir` when combining system, externally linked,
  /// and in-app managed `.traineddata` packs (e.g. `eng+fas`).
  Future<({String? tessdataDir, List<String> resolvedLangs})> _resolveTessdataDirForLanguages(List<String> requestedLangs) async {
    if (tessdataDir != null && tessdataDir!.isNotEmpty) {
      return (tessdataDir: tessdataDir, resolvedLangs: requestedLangs);
    }

    // Fast zero-copy path: if all requested languages exist in the same external linked directory, use it directly.
    if (_cachedExternalPaths.isNotEmpty) {
      final dirs = <String>{};
      var allInExternal = true;
      for (final code in requestedLangs) {
        final extPath = _cachedExternalPaths[code];
        if (extPath == null || !await File(extPath).exists()) {
          allInExternal = false;
          break;
        }
        dirs.add(p.dirname(extPath));
      }
      if (allInExternal && dirs.length == 1) {
        return (tessdataDir: dirs.first, resolvedLangs: requestedLangs);
      }
    }

    final provider = managedTessdataDirProvider;
    if (provider == null || _cachedManagedCodes.isEmpty) {
      return (tessdataDir: null, resolvedLangs: requestedLangs);
    }

    final needsManaged = requestedLangs.any(_cachedManagedCodes.contains);
    if (!needsManaged) {
      return (tessdataDir: null, resolvedLangs: requestedLangs);
    }

    final managedDir = await provider();
    if (managedDir == null || !await managedDir.exists()) {
      return (tessdataDir: null, resolvedLangs: requestedLangs);
    }

    final resolved = <String>[];
    for (final code in requestedLangs) {
      final managedFile = File(p.join(managedDir.path, '$code.traineddata'));
      if (await managedFile.exists()) {
        resolved.add(code);
        continue;
      }
      final extPath = _cachedExternalPaths[code];
      if (extPath != null && await File(extPath).exists()) {
        // On POSIX, create a zero-byte symlink in managedDir so multi-language OCR works without copying.
        if (!Platform.isWindows) {
          try {
            final link = Link(managedFile.path);
            if (!await link.exists()) {
              await link.create(extPath);
            }
            resolved.add(code);
            continue;
          } catch (_) {}
        }
      }
      if (_cachedSystemCodes.contains(code)) {
        final bridged = await _bridgeSystemPackIntoManagedDir(code: code, managedDir: managedDir);
        if (bridged) {
          resolved.add(code);
        }
      }
    }

    if (resolved.isEmpty) {
      // Fallback: if at least one requested language is externally linked, run with its parent directory.
      for (final code in requestedLangs) {
        final extPath = _cachedExternalPaths[code];
        if (extPath != null && await File(extPath).exists()) {
          return (tessdataDir: p.dirname(extPath), resolvedLangs: [code]);
        }
      }
      return (tessdataDir: null, resolvedLangs: requestedLangs);
    }
    return (tessdataDir: managedDir.path, resolvedLangs: resolved);
  }

  Future<bool> _bridgeSystemPackIntoManagedDir({required String code, required Directory managedDir}) async {
    final source = _locateSystemTrainedData(code);
    if (source == null) return false;
    final destPath = p.join(managedDir.path, '$code.traineddata');
    try {
      if (!Platform.isWindows) {
        final link = Link(destPath);
        if (!await link.exists() && !await File(destPath).exists()) {
          await link.create(source.path);
        }
        return true;
      }
    } catch (_) {
      // Fall through to file copy when symlinks are unavailable/unprivileged.
    }
    try {
      final destFile = File(destPath);
      if (!await destFile.exists()) {
        await source.copy(destPath);
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  File? _locateSystemTrainedData(String code) {
    final envPrefix = Platform.environment['TESSDATA_PREFIX'];
    final searchDirs = <String>[
      ...?_systemTessdataDirsOverride,
      if (envPrefix != null && envPrefix.trim().isNotEmpty) ...[envPrefix.trim(), p.join(envPrefix.trim(), 'tessdata')],
      if (!Platform.isWindows) ...[
        '/usr/share/tessdata',
        '/usr/share/tesseract-ocr/5/tessdata',
        '/usr/share/tesseract-ocr/4.00/tessdata',
        '/usr/local/share/tessdata',
      ],
      if (Platform.isWindows) ...[r'C:\Program Files\Tesseract-OCR\tessdata', r'C:\Program Files (x86)\Tesseract-OCR\tessdata'],
    ];
    for (final dirPath in searchDirs) {
      final candidate = File(p.join(dirPath, '$code.traineddata'));
      if (candidate.existsSync()) return candidate;
    }
    return null;
  }

  static int _compareLanguagePacks(OcrLanguagePack a, OcrLanguagePack b) {
    const priority = {'eng': 0, 'fas': 1, 'ara': 2};
    final pa = priority[a.code] ?? 99;
    final pb = priority[b.code] ?? 99;
    if (pa != pb) return pa.compareTo(pb);
    return a.displayName.compareTo(b.displayName);
  }

  /// Parses `tesseract --list-langs` output into sorted [OcrLanguagePack] records.
  static List<OcrLanguagePack> parseListLangsOutput(String output) {
    final seen = <String>{};
    final packs = <OcrLanguagePack>[];
    for (final rawLine in output.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('List of available languages')) continue;
      if (line.contains(' ') || line.contains(':') || line.contains('/')) continue;
      final code = line.toLowerCase();
      if (code == 'osd' || code == 'equ' || !seen.add(code)) continue;
      packs.add(
        OcrLanguagePack(code: code, displayName: OcrLanguageCatalog.displayNameFor(code), isInstalled: true, source: 'System tessdata'),
      );
    }
    packs.sort((a, b) {
      if (a.code == 'eng') return -1;
      if (b.code == 'eng') return 1;
      return a.displayName.compareTo(b.displayName);
    });
    return packs;
  }

  /// Parses Tesseract TSV output (`level 1..5`) into normalized [OcrResult] blocks and word boxes.
  static OcrResult parseTsv(
    String tsv, {
    required String languageCode,
    required String engineName,
    int? fallbackWidth,
    int? fallbackHeight,
    Duration elapsed = Duration.zero,
  }) {
    var pageWidth = fallbackWidth ?? 0;
    var pageHeight = fallbackHeight ?? 0;

    final rawWords =
        <({int blockNum, int parNum, int lineNum, int wordNum, int left, int top, int width, int height, double? conf, String text})>[];
    var maxRight = 0;
    var maxBottom = 0;

    for (final rawLine in tsv.split(RegExp(r'\r?\n'))) {
      if (rawLine.isEmpty) continue;
      final cols = rawLine.split('\t');
      if (cols.length < 11) continue;
      final level = int.tryParse(cols[0].trim());
      if (level == null) continue; // Header row

      final blockNum = int.tryParse(cols[2].trim()) ?? 0;
      final parNum = int.tryParse(cols[3].trim()) ?? 0;
      final lineNum = int.tryParse(cols[4].trim()) ?? 0;
      final wordNum = int.tryParse(cols[5].trim()) ?? 0;
      final left = int.tryParse(cols[6].trim()) ?? 0;
      final top = int.tryParse(cols[7].trim()) ?? 0;
      final width = int.tryParse(cols[8].trim()) ?? 0;
      final height = int.tryParse(cols[9].trim()) ?? 0;
      final rawConf = double.tryParse(cols[10].trim());

      if (level == 1 && width > 0 && height > 0) {
        pageWidth = width;
        pageHeight = height;
        continue;
      }

      if (level == 5 && cols.length >= 12) {
        final text = cols.sublist(11).join('\t').trim();
        if (text.isEmpty) continue;
        if (left + width > maxRight) maxRight = left + width;
        if (top + height > maxBottom) maxBottom = top + height;
        final conf = (rawConf != null && rawConf >= 0) ? (rawConf / 100.0).clamp(0.0, 1.0) : null;
        rawWords.add((
          blockNum: blockNum,
          parNum: parNum,
          lineNum: lineNum,
          wordNum: wordNum,
          left: left,
          top: top,
          width: width,
          height: height,
          conf: conf,
          text: text,
        ));
      }
    }

    if (pageWidth <= 0) pageWidth = maxRight > 0 ? maxRight : 1;
    if (pageHeight <= 0) pageHeight = maxBottom > 0 ? maxBottom : 1;

    if (rawWords.isEmpty) {
      return OcrResult(
        fullText: '',
        blocks: const [],
        imageWidth: pageWidth,
        imageHeight: pageHeight,
        languageCode: languageCode,
        engineName: engineName,
        elapsed: elapsed,
      );
    }

    // Group words by (blockNum, parNum) into cohesive paragraph blocks preserving reading order.
    final parOrder = <String>[];
    final parBuckets = <String, List<({int lineNum, int wordNum, OcrWordBox word})>>{};

    for (final w in rawWords) {
      final key = '${w.blockNum}:${w.parNum}';
      if (!parBuckets.containsKey(key)) {
        parOrder.add(key);
        parBuckets[key] = [];
      }
      final box = OcrBoundingBox.fromPixels(
        left: w.left.toDouble(),
        top: w.top.toDouble(),
        width: w.width.toDouble(),
        height: w.height.toDouble(),
        imageWidth: pageWidth,
        imageHeight: pageHeight,
      );
      parBuckets[key]!.add((lineNum: w.lineNum, wordNum: w.wordNum, word: OcrWordBox(text: w.text, boundingBox: box, confidence: w.conf)));
    }

    final blocks = <OcrTextBlock>[];
    final fullTextParts = <String>[];

    for (final key in parOrder) {
      final items = parBuckets[key]!;
      items.sort((a, b) {
        final lineCmp = a.lineNum.compareTo(b.lineNum);
        return lineCmp != 0 ? lineCmp : a.wordNum.compareTo(b.wordNum);
      });

      final lines = <String>[];
      final currentLineWords = <String>[];
      int? activeLine;
      OcrBoundingBox? blockBox;
      var confSum = 0.0;
      var confCount = 0;

      for (final item in items) {
        if (activeLine != null && item.lineNum != activeLine && currentLineWords.isNotEmpty) {
          lines.add(currentLineWords.join(' '));
          currentLineWords.clear();
        }
        activeLine = item.lineNum;
        currentLineWords.add(item.word.text);
        blockBox = blockBox == null ? item.word.boundingBox : blockBox.union(item.word.boundingBox);
        if (item.word.confidence != null) {
          confSum += item.word.confidence!;
          confCount += 1;
        }
      }
      if (currentLineWords.isNotEmpty) {
        lines.add(currentLineWords.join(' '));
      }

      final paraText = lines.join('\n').trim();
      if (paraText.isEmpty || blockBox == null) continue;

      blocks.add(
        OcrTextBlock(
          text: paraText,
          boundingBox: blockBox,
          words: [for (final item in items) item.word],
          confidence: confCount > 0 ? confSum / confCount : null,
        ),
      );
      fullTextParts.add(paraText);
    }

    return OcrResult(
      fullText: fullTextParts.join('\n\n'),
      blocks: blocks,
      imageWidth: pageWidth,
      imageHeight: pageHeight,
      languageCode: languageCode,
      engineName: engineName,
      elapsed: elapsed,
    );
  }

  Future<String?> _resolveExecutable() async {
    if (_resolvedExecutable != null) return _resolvedExecutable;

    final candidates = <String>[
      if (configuredExecutablePath != null && configuredExecutablePath!.isNotEmpty) configuredExecutablePath!,
      'tesseract',
      if (!Platform.isWindows) ...['/usr/bin/tesseract', '/usr/local/bin/tesseract'],
      if (Platform.isWindows) ...[r'C:\Program Files\Tesseract-OCR\tesseract.exe', r'C:\Program Files (x86)\Tesseract-OCR\tesseract.exe'],
    ];

    for (final candidate in candidates) {
      try {
        final res = await _runProcess(candidate, const ['--version'], timeout: const Duration(seconds: 4));
        if (res.exitCode == 0) {
          _resolvedExecutable = candidate;
          return candidate;
        }
      } catch (_) {
        // Try next candidate.
      }
    }
    return null;
  }

  static Future<TesseractProcessResult> defaultProcessRunner(
    String executable,
    List<String> arguments, {
    Uint8List? stdinBytes,
    Duration timeout = defaultTimeout,
  }) async {
    final process = await Process.start(executable, arguments);
    final stdoutFuture = process.stdout.transform(utf8.decoder).join();
    final stderrFuture = process.stderr.transform(utf8.decoder).join();

    if (stdinBytes != null) {
      try {
        process.stdin.add(stdinBytes);
        await process.stdin.close();
      } catch (_) {
        // Process may exit before stdin closes if input is rejected.
      }
    } else {
      unawaited(process.stdin.close().catchError((_) {}));
    }

    var timedOut = false;
    // Measure OS subprocess timeouts on wall-clock Zone.root rather than Zone.current
    // (avoiding FakeAsync timer leaks in Flutter widget tests).
    final timer = Zone.root.createTimer(timeout, () {
      timedOut = true;
      process.kill(ProcessSignal.sigkill);
    });

    try {
      final exitCode = await process.exitCode;
      if (timedOut) {
        throw TimeoutException('Local OCR subprocess timed out after $timeout', timeout);
      }
      final outputs = await Future.wait<String>([stdoutFuture, stderrFuture]);
      return TesseractProcessResult(exitCode: exitCode, stdout: outputs[0], stderr: outputs[1]);
    } finally {
      timer.cancel();
    }
  }
}
