import 'package:folio_agent/domain/documents/entities/extracted_document.dart';
import 'package:folio_agent/domain/documents/contracts/i_document_parser.dart';
import 'package:folio_agent/services/parsers/common/text_decoding.dart';

class _RawLine {
  final int lineNumber;
  final int start;
  final int contentEnd;
  final String text;

  const _RawLine({required this.lineNumber, required this.start, required this.contentEnd, required this.text});
}

/// Replaceable Markdown parser preserving H1–H6 heading hierarchy, section
/// anchors, fenced code blocks, quotes, lists, and exact raw source offsets
///.
class MarkdownDocumentParser implements IDocumentParser {
  const MarkdownDocumentParser();

  static final RegExp _atxHeadingPattern = RegExp(r'^[ ]{0,3}(#{1,6})(?:[ \t]+(.*?))?[ \t]*#*[ \t]*$');
  static final RegExp _fencePattern = RegExp(r'^[ ]{0,3}(`{3,}|~{3,})(.*)$');
  static final RegExp _setextH1Pattern = RegExp(r'^[ ]{0,3}={2,}[ \t]*$');
  static final RegExp _setextH2Pattern = RegExp(r'^[ ]{0,3}-{2,}[ \t]*$');
  static final RegExp _listPattern = RegExp(r'^[ ]{0,3}(?:[-*+]|\d+[.)])[ \t]+');
  static final RegExp _quotePattern = RegExp(r'^[ ]{0,3}>');
  static final RegExp _hrPattern = RegExp(r'^[ ]{0,3}(?:(\*[ \t]*){3,}|(-[ \t]*){3,}|(_[ \t]*){3,})$');

  @override
  String get id => 'markdown';

  @override
  String get formatName => 'Markdown';

  @override
  Set<String> get supportedExtensions => const {'md', 'markdown', 'mdown', 'mkd'};

  @override
  Set<String> get supportedMimeTypes => const {'text/markdown', 'text/x-markdown'};

  @override
  int get maxFileBytes => DocumentParseInput.unlimitedMaxBytes;

  @override
  bool get runsInDedicatedWorker => false;

  @override
  bool canParse({required String fileName, required String mimeType}) {
    final ext = _extensionOf(fileName);
    if (supportedExtensions.contains(ext)) return true;
    return supportedMimeTypes.contains(mimeType.toLowerCase());
  }

  @override
  ExtractedDocument parse(DocumentParseInput input) {
    final decoded = decodeDocumentText(input.bytes, maxBytes: input.maxBytes, locator: input.locator, format: id);
    final raw = decoded.text;
    final lines = _splitLinesWithOffsets(raw);

    String? docTitle;
    var index = 0;

    // Optional YAML frontmatter at top of file.
    if (lines.isNotEmpty && lines.first.text.trim() == '---') {
      for (var i = 1; i < lines.length; i++) {
        final trimmed = lines[i].text.trim();
        if (trimmed == '---' || trimmed == '...') {
          for (var j = 1; j < i; j++) {
            final line = lines[j].text;
            final match = RegExp(r'^title\s*:\s*(.+)$', caseSensitive: false).firstMatch(line.trim());
            if (match != null) {
              docTitle = match.group(1)!.trim().replaceAll(RegExp(r'''^["']|["']$'''), '');
            }
          }
          index = i + 1;
          break;
        }
      }
    }

    final blocks = <ExtractedBlock>[];
    final headingStack = <({int level, String text, String anchor})>[];
    final anchorCounts = <String, int>{};

    String? currentHeadingText() => headingStack.isEmpty ? null : headingStack.last.text;
    String? currentSectionAnchor() => headingStack.isEmpty ? null : headingStack.last.anchor;
    List<String> currentHeadingPath() => [for (final h in headingStack) h.text];

    String registerHeading(int level, String title) {
      final clean = title.trim();
      docTitle ??= level == 1 && clean.isNotEmpty ? clean : null;
      while (headingStack.isNotEmpty && headingStack.last.level >= level) {
        headingStack.removeLast();
      }
      final baseSlug = _slugify(clean);
      final count = (anchorCounts[baseSlug] ?? 0) + 1;
      anchorCounts[baseSlug] = count;
      final anchor = count == 1 ? baseSlug : '$baseSlug-$count';
      headingStack.add((level: level, text: clean, anchor: anchor));
      return anchor;
    }

    Map<String, Object?> buildLocationMeta(int lineStart, int lineEnd, {String? codeLanguage}) {
      return {
        'kind': 'markdown',
        'lineStart': lineStart,
        'lineEnd': lineEnd,
        if (currentSectionAnchor() != null) 'sectionAnchor': currentSectionAnchor(),
        if (headingStack.isNotEmpty) 'headingPath': currentHeadingPath(),
        if (codeLanguage != null && codeLanguage.isNotEmpty) 'language': codeLanguage,
      };
    }

    while (index < lines.length) {
      final line = lines[index];
      final trimmed = line.text.trim();

      if (trimmed.isEmpty) {
        index += 1;
        continue;
      }

      // 1. Fenced code block (``` or ~~~) — headings inside fences are ignored.
      final fenceMatch = _fencePattern.firstMatch(line.text);
      if (fenceMatch != null) {
        final fenceMarker = fenceMatch.group(1)!;
        final fenceChar = fenceMarker[0];
        final fenceLen = fenceMarker.length;
        final language = fenceMatch.group(2)?.trim() ?? '';
        final blockStart = line.start;
        final startLineNum = line.lineNumber;
        var endLineIdx = index;
        index += 1;
        while (index < lines.length) {
          endLineIdx = index;
          final closeTrimmed = lines[index].text.trimLeft();
          final isClosing = closeTrimmed.startsWith(fenceChar * fenceLen) && closeTrimmed.replaceAll(fenceChar, '').trim().isEmpty;
          index += 1;
          if (isClosing) break;
        }
        final endLine = lines[endLineIdx];
        blocks.add(
          ExtractedBlock(
            type: ExtractedBlockType.codeBlock,
            text: raw.substring(blockStart, endLine.contentEnd),
            startOffset: blockStart,
            endOffset: endLine.contentEnd,
            heading: currentHeadingText(),
            lineStart: startLineNum,
            lineEnd: endLine.lineNumber,
            locationMetadata: buildLocationMeta(startLineNum, endLine.lineNumber, codeLanguage: language),
          ),
        );
        continue;
      }

      // 2. ATX Heading (#.. ######)
      final atxMatch = _atxHeadingPattern.firstMatch(line.text);
      if (atxMatch != null) {
        final level = atxMatch.group(1)!.length;
        final headingText = (atxMatch.group(2) ?? '').trim();
        final anchor = registerHeading(level, headingText);
        blocks.add(
          ExtractedBlock(
            type: ExtractedBlockType.heading,
            text: headingText.isEmpty ? line.text.trim() : headingText,
            startOffset: line.start,
            endOffset: line.contentEnd,
            heading: currentHeadingText(),
            headingLevel: level,
            lineStart: line.lineNumber,
            lineEnd: line.lineNumber,
            locationMetadata: {
              'kind': 'markdown',
              'lineStart': line.lineNumber,
              'lineEnd': line.lineNumber,
              'headingLevel': level,
              'sectionAnchor': anchor,
              'headingPath': currentHeadingPath(),
            },
          ),
        );
        index += 1;
        continue;
      }

      // 3. Horizontal rule
      if (_hrPattern.hasMatch(line.text)) {
        index += 1;
        continue;
      }

      // 4. Blockquote
      if (_quotePattern.hasMatch(line.text)) {
        final startOffset = line.start;
        final startLine = line.lineNumber;
        var endLineIdx = index;
        index += 1;
        while (index < lines.length && _quotePattern.hasMatch(lines[index].text)) {
          endLineIdx = index;
          index += 1;
        }
        final endLine = lines[endLineIdx];
        blocks.add(
          ExtractedBlock(
            type: ExtractedBlockType.quote,
            text: raw.substring(startOffset, endLine.contentEnd),
            startOffset: startOffset,
            endOffset: endLine.contentEnd,
            heading: currentHeadingText(),
            lineStart: startLine,
            lineEnd: endLine.lineNumber,
            locationMetadata: buildLocationMeta(startLine, endLine.lineNumber),
          ),
        );
        continue;
      }

      // 5. List block
      if (_listPattern.hasMatch(line.text)) {
        final startOffset = line.start;
        final startLine = line.lineNumber;
        var endLineIdx = index;
        index += 1;
        while (index < lines.length) {
          final next = lines[index];
          if (next.text.trim().isEmpty) break;
          if (_atxHeadingPattern.hasMatch(next.text) || _fencePattern.hasMatch(next.text) || _quotePattern.hasMatch(next.text)) {
            break;
          }
          if (_listPattern.hasMatch(next.text) || next.text.startsWith('  ') || next.text.startsWith('\t')) {
            endLineIdx = index;
            index += 1;
          } else {
            break;
          }
        }
        final endLine = lines[endLineIdx];
        blocks.add(
          ExtractedBlock(
            type: ExtractedBlockType.listItem,
            text: raw.substring(startOffset, endLine.contentEnd),
            startOffset: startOffset,
            endOffset: endLine.contentEnd,
            heading: currentHeadingText(),
            lineStart: startLine,
            lineEnd: endLine.lineNumber,
            locationMetadata: buildLocationMeta(startLine, endLine.lineNumber),
          ),
        );
        continue;
      }

      // 6. Setext heading (paragraph line followed by === or ---)
      if (index + 1 < lines.length &&
          (_setextH1Pattern.hasMatch(lines[index + 1].text) || _setextH2Pattern.hasMatch(lines[index + 1].text))) {
        final level = _setextH1Pattern.hasMatch(lines[index + 1].text) ? 1 : 2;
        final headingText = line.text.trim();
        final anchor = registerHeading(level, headingText);
        final underlineLine = lines[index + 1];
        blocks.add(
          ExtractedBlock(
            type: ExtractedBlockType.heading,
            text: headingText,
            startOffset: line.start,
            endOffset: underlineLine.contentEnd,
            heading: currentHeadingText(),
            headingLevel: level,
            lineStart: line.lineNumber,
            lineEnd: underlineLine.lineNumber,
            locationMetadata: {
              'kind': 'markdown',
              'lineStart': line.lineNumber,
              'lineEnd': underlineLine.lineNumber,
              'headingLevel': level,
              'sectionAnchor': anchor,
              'headingPath': currentHeadingPath(),
            },
          ),
        );
        index += 2;
        continue;
      }

      // 7. Standard paragraph
      final startOffset = line.start;
      final startLine = line.lineNumber;
      var endLineIdx = index;
      index += 1;
      while (index < lines.length) {
        final next = lines[index];
        if (next.text.trim().isEmpty) break;
        if (_atxHeadingPattern.hasMatch(next.text) ||
            _fencePattern.hasMatch(next.text) ||
            _quotePattern.hasMatch(next.text) ||
            _listPattern.hasMatch(next.text) ||
            _hrPattern.hasMatch(next.text)) {
          break;
        }
        if (index + 1 < lines.length &&
            (_setextH1Pattern.hasMatch(lines[index + 1].text) || _setextH2Pattern.hasMatch(lines[index + 1].text))) {
          break;
        }
        endLineIdx = index;
        index += 1;
      }
      final endLine = lines[endLineIdx];
      blocks.add(
        ExtractedBlock(
          type: ExtractedBlockType.paragraph,
          text: raw.substring(startOffset, endLine.contentEnd),
          startOffset: startOffset,
          endOffset: endLine.contentEnd,
          heading: currentHeadingText(),
          lineStart: startLine,
          lineEnd: endLine.lineNumber,
          locationMetadata: buildLocationMeta(startLine, endLine.lineNumber),
        ),
      );
    }

    return ExtractedDocument(
      rawText: raw,
      format: id,
      encoding: decoded.encoding,
      title: docTitle,
      metadata: {
        'lineCount': lines.length,
        'characterCount': raw.length,
        'headingCount': blocks.where((b) => b.type == ExtractedBlockType.heading).length,
      },
      blocks: blocks,
    );
  }

  static List<_RawLine> _splitLinesWithOffsets(String raw) {
    final result = <_RawLine>[];
    if (raw.isEmpty) return result;
    final len = raw.length;
    var cursor = 0;
    var lineNumber = 1;
    while (cursor < len) {
      final start = cursor;
      var contentEnd = cursor;
      while (contentEnd < len) {
        final c = raw.codeUnitAt(contentEnd);
        if (c == 0x0A || c == 0x0D) break;
        contentEnd += 1;
      }
      result.add(_RawLine(lineNumber: lineNumber, start: start, contentEnd: contentEnd, text: raw.substring(start, contentEnd)));
      lineNumber += 1;
      cursor = contentEnd;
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

  static String _slugify(String heading) {
    final normalized = heading
        .toLowerCase()
        .replaceAll(RegExp(r'[^\p{L}\p{N}\s_-]', unicode: true), '')
        .trim()
        .replaceAll(RegExp(r'[\s_]+'), '-');
    return normalized.isEmpty ? 'section' : normalized;
  }

  static String _extensionOf(String fileName) {
    final dot = fileName.lastIndexOf('.');
    if (dot <= 0 || dot == fileName.length - 1) return '';
    return fileName.substring(dot + 1).toLowerCase();
  }
}
