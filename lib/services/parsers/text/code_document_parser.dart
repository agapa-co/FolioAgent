import 'package:folio_agent/domain/documents/entities/extracted_document.dart';
import 'package:folio_agent/domain/documents/contracts/i_document_parser.dart';
import 'package:folio_agent/domain/documents/entities/source_code_language.dart';
import 'package:folio_agent/services/parsers/common/text_decoding.dart';

/// A top-level code declaration entry extracted for the symbol outline drawer
/// and sticky scope header inside `CodeViewerScreen`.
class CodeSymbolOutlineEntry {
  final String label;
  final int lineNumber;
  final int startOffset;

  const CodeSymbolOutlineEntry({required this.label, required this.lineNumber, required this.startOffset});
}

/// Symbol- and block-aware source code parser matching Rust `folio_extract::code`
/// with exact UTF-16 character offsets and enclosing declaration headings.
///
/// Supports C# /.NET (`.cs`, `.csx`, `.razor`, `.fs`, `.vb`, `.csproj`, `.sln`,
/// `.xaml`), Dart, Rust, TypeScript/JavaScript, Python, Go, Java, Kotlin, Swift,
/// C/C++, Ruby, PHP, Scala, Zig, SQL, Shell, PowerShell, JSON, YAML, TOML, XML,
/// GraphQL, Protobuf, Dockerfile, Makefile, and more.
class CodeDocumentParser implements IDocumentParser {
  static const int _maxLinesPerBlock = 45;

  const CodeDocumentParser();

  @override
  String get id => 'code';

  @override
  String get formatName => 'Source Code';

  @override
  Set<String> get supportedExtensions => SourceCodeLanguageRegistry.allExtensions;

  @override
  Set<String> get supportedMimeTypes => SourceCodeLanguageRegistry.allMimeTypes;

  @override
  int get maxFileBytes => DocumentParseInput.unlimitedMaxBytes;

  @override
  bool get runsInDedicatedWorker => false;

  @override
  bool canParse({required String fileName, required String mimeType}) {
    return SourceCodeLanguageRegistry.detect(fileName: fileName, mimeType: mimeType) != null;
  }

  @override
  ExtractedDocument parse(DocumentParseInput input) {
    final decoded = decodeDocumentText(input.bytes, maxBytes: input.maxBytes, locator: input.locator, format: id);
    final raw = decoded.text;
    final lang = SourceCodeLanguageRegistry.detect(fileName: input.fileName, mimeType: input.mimeType);
    final langId = lang?.id ?? 'code';
    final lineIndex = LineOffsetIndex.build(raw);

    final lines = _splitLinesWithOffsets(raw);
    final blocks = <ExtractedBlock>[];
    final symbols = <String>[];

    int? blockStart;
    int? blockEnd;
    var blockLineCount = 0;
    String? currentHeading;

    void flushBlock() {
      if (blockStart == null || blockEnd == null || blockEnd! <= blockStart!) {
        blockStart = null;
        blockEnd = null;
        blockLineCount = 0;
        return;
      }
      final start = blockStart!;
      final end = blockEnd!;
      final slice = raw.substring(start, end);
      if (slice.trim().isNotEmpty) {
        final lineStart = lineIndex.lineNumberAt(start);
        final lineEnd = lineIndex.lineNumberAt(end > start ? end - 1 : start);
        blocks.add(
          ExtractedBlock(
            type: ExtractedBlockType.codeBlock,
            text: slice,
            startOffset: start,
            endOffset: end,
            heading: currentHeading,
            lineStart: lineStart,
            lineEnd: lineEnd,
            locationMetadata: {'kind': 'code', 'language': langId, 'lineStart': lineStart, 'lineEnd': lineEnd, 'symbol': ?currentHeading},
          ),
        );
      }
      blockStart = null;
      blockEnd = null;
      blockLineCount = 0;
    }

    for (final line in lines) {
      final trimmed = raw.substring(line.start, line.end).trim();
      final sym = extractSymbolHeading(trimmed, langId);
      if (sym != null) {
        if (blockStart != null) {
          flushBlock();
        }
        if (symbols.length < 256) {
          symbols.add(sym);
        }
        currentHeading = sym;
        blockStart = line.start;
        blockEnd = line.end;
        blockLineCount = 1;
        continue;
      }

      if (trimmed.isEmpty) {
        if (blockLineCount >= 12) {
          flushBlock();
        } else if (blockStart != null) {
          blockEnd = line.end;
          blockLineCount += 1;
        }
        continue;
      }

      blockStart ??= line.start;
      blockEnd = line.end;
      blockLineCount += 1;

      if (blockLineCount >= _maxLinesPerBlock) {
        flushBlock();
      }
    }

    flushBlock();

    return ExtractedDocument(
      rawText: raw,
      format: id,
      encoding: decoded.encoding,
      metadata: {'language': langId, 'lineCount': lineIndex.lineCount, 'characterCount': raw.length, 'symbolCount': symbols.length},
      blocks: blocks,
    );
  }

  /// Extracts a list of symbol outline entries from [rawText] for `CodeViewerScreen`.
  static List<CodeSymbolOutlineEntry> extractSymbols(String rawText, String languageId) {
    final lines = _splitLinesWithOffsets(rawText);
    final entries = <CodeSymbolOutlineEntry>[];
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final trimmed = rawText.substring(line.start, line.end).trim();
      final sym = extractSymbolHeading(trimmed, languageId);
      if (sym != null) {
        entries.add(CodeSymbolOutlineEntry(label: sym, lineNumber: i + 1, startOffset: line.start));
        if (entries.length >= 256) break;
      }
    }
    return entries;
  }

  /// Linear-time symbol declaration extractor matching Rust `folio_extract::code::extract_symbol_heading`.
  static String? extractSymbolHeading(String trimmed, String language) {
    if (trimmed.isEmpty ||
        trimmed.startsWith('//') ||
        trimmed.startsWith('/*') ||
        trimmed.startsWith('*') ||
        trimmed.startsWith('#') ||
        trimmed.startsWith('--')) {
      return null;
    }

    if ((language == 'toml' || language == 'ini') && trimmed.startsWith('[') && trimmed.endsWith(']') && trimmed.length <= 80) {
      return trimmed;
    }

    if (language == 'sql') {
      final upper = trimmed.toUpperCase();
      for (final prefix in const [
        'CREATE TABLE',
        'CREATE OR REPLACE VIEW',
        'CREATE VIEW',
        'CREATE OR REPLACE FUNCTION',
        'CREATE FUNCTION',
        'CREATE PROCEDURE',
        'CREATE INDEX',
        'CREATE TRIGGER',
      ]) {
        if (upper.startsWith(prefix)) {
          return _truncate(trimmed, 80);
        }
      }
      return null;
    }

    final stripped = _stripLeadingModifiers(trimmed);

    for (final kw in const [
      'namespace ',
      'class ',
      'record ',
      'struct ',
      'interface ',
      'enum ',
      'trait ',
      'impl ',
      'impl<',
      'mod ',
      'protocol ',
      'actor ',
      'extension ',
      'mixin ',
      'typedef ',
      'module ',
      'fn ',
      'func ',
      'function ',
      'def ',
      'sub ',
      'type ',
      'object ',
      'package ',
    ]) {
      if (stripped.startsWith(kw)) {
        final rest = stripped.substring(kw.length);
        final name = _extractIdentifier(rest);
        if (name != null) {
          final kind = kw.trim().replaceAll(RegExp(r'<$'), '');
          return '$kind $name';
        }
      }
    }

    const methodLanguages = {'csharp', 'java', 'cpp', 'c', 'dart', 'swift', 'kotlin'};
    if (methodLanguages.contains(language) && !stripped.endsWith(';') && stripped.contains('(')) {
      final beforeParen = stripped.split('(').first.trim();
      final tokens = beforeParen.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
      if (tokens.length >= 2) {
        final first = tokens.first;
        final last = tokens.last;
        const excluded = {'if', 'for', 'foreach', 'while', 'switch', 'catch', 'return', 'new', 'throw', 'using', 'lock', 'yield', 'await'};
        if (!excluded.contains(first) && _isValidMethodName(last)) {
          return _truncate(last, 64);
        }
      }
    }

    return null;
  }

  static String _stripLeadingModifiers(String input) {
    var s = input.trimLeft();
    const modifiers = [
      'public ',
      'private ',
      'protected ',
      'internal ',
      'pub ',
      'export ',
      'default ',
      'static ',
      'final ',
      'abstract ',
      'sealed ',
      'partial ',
      'readonly ',
      'virtual ',
      'override ',
      'extern ',
      'unsafe ',
      'async ',
      'const ',
      'inline ',
      'open ',
      'data ',
      'suspend ',
      'fileprivate ',
      'mutating ',
      'nonmutating ',
      'ref ',
      'required ',
      'new ',
    ];
    while (true) {
      if (s.startsWith('pub(')) {
        final close = s.indexOf(')');
        if (close > 0) {
          s = s.substring(close + 1).trimLeft();
          continue;
        }
      }
      var matched = false;
      for (final m in modifiers) {
        if (s.startsWith(m)) {
          s = s.substring(m.length).trimLeft();
          matched = true;
          break;
        }
      }
      if (!matched) break;
    }
    return s;
  }

  static String? _extractIdentifier(String input) {
    final trimmed = input.trimLeft();
    final match = RegExp(r'^[A-Za-z0-9_.:<>]+').firstMatch(trimmed);
    if (match == null) return null;
    final candidate = match.group(0)!.replaceAll(RegExp(r':+$'), '');
    return candidate.isEmpty ? null : candidate;
  }

  static bool _isValidMethodName(String token) {
    final clean = token.split('<').first;
    if (clean.isEmpty) return false;
    return RegExp(r'^[A-Za-z_~][A-Za-z0-9_.:]*$').hasMatch(clean);
  }

  static String _truncate(String s, int maxChars) {
    final clean = s.trim();
    return clean.length <= maxChars ? clean : clean.substring(0, maxChars);
  }

  static List<({int start, int end})> _splitLinesWithOffsets(String raw) {
    final result = <({int start, int end})>[];
    final len = raw.length;
    var cursor = 0;
    while (cursor < len) {
      final start = cursor;
      var end = cursor;
      while (end < len && raw.codeUnitAt(end) != 0x0A && raw.codeUnitAt(end) != 0x0D) {
        end += 1;
      }
      result.add((start: start, end: end));
      cursor = end;
      if (cursor < len) {
        if (raw.codeUnitAt(cursor) == 0x0D && cursor + 1 < len && raw.codeUnitAt(cursor + 1) == 0x0A) {
          cursor += 2;
        } else {
          cursor += 1;
        }
      }
    }
    return result;
  }
}
