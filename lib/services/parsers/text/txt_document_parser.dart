import 'package:folio_agent/domain/documents/entities/extracted_document.dart';
import 'package:folio_agent/domain/documents/contracts/i_document_parser.dart';
import 'package:folio_agent/services/parsers/common/text_decoding.dart';

/// Replaceable plain-text parser (`TXT`, `LOG`, `TEXT`) preserving exact
/// paragraph and line offsets.
class TxtDocumentParser implements IDocumentParser {
  const TxtDocumentParser();

  @override
  String get id => 'txt';

  @override
  String get formatName => 'Plain Text';

  @override
  Set<String> get supportedExtensions => const {'txt', 'text', 'log'};

  @override
  Set<String> get supportedMimeTypes => const {'text/plain'};

  @override
  int get maxFileBytes => DocumentParseInput.unlimitedMaxBytes;

  @override
  bool get runsInDedicatedWorker => false;

  @override
  bool canParse({required String fileName, required String mimeType}) {
    final ext = _extensionOf(fileName);
    if (supportedExtensions.contains(ext)) return true;
    // Allow extensionless `text/plain` files, while leaving `.md`/`.csv` to specialized parsers.
    if (ext.isEmpty && supportedMimeTypes.contains(mimeType.toLowerCase())) return true;
    return false;
  }

  @override
  ExtractedDocument parse(DocumentParseInput input) {
    final decoded = decodeDocumentText(input.bytes, maxBytes: input.maxBytes, locator: input.locator, format: id);
    final raw = decoded.text;
    final lineIndex = LineOffsetIndex.build(raw);

    final blocks = <ExtractedBlock>[];
    final len = raw.length;
    var cursor = 0;

    int? paragraphStart;
    int? paragraphEnd;

    void flushParagraph() {
      if (paragraphStart == null || paragraphEnd == null || paragraphEnd! <= paragraphStart!) {
        paragraphStart = null;
        paragraphEnd = null;
        return;
      }
      final start = paragraphStart!;
      final end = paragraphEnd!;
      final slice = raw.substring(start, end);
      if (slice.trim().isNotEmpty) {
        final lineStart = lineIndex.lineNumberAt(start);
        final lineEnd = lineIndex.lineNumberAt(end > start ? end - 1 : start);
        blocks.add(
          ExtractedBlock(
            type: ExtractedBlockType.paragraph,
            text: slice,
            startOffset: start,
            endOffset: end,
            lineStart: lineStart,
            lineEnd: lineEnd,
            locationMetadata: {'kind': 'txt', 'lineStart': lineStart, 'lineEnd': lineEnd},
          ),
        );
      }
      paragraphStart = null;
      paragraphEnd = null;
    }

    while (cursor < len) {
      final lineStart = cursor;
      var lineContentEnd = cursor;
      while (lineContentEnd < len) {
        final c = raw.codeUnitAt(lineContentEnd);
        if (c == 0x0A || c == 0x0D) break;
        lineContentEnd += 1;
      }

      var nextCursor = lineContentEnd;
      if (nextCursor < len) {
        if (raw.codeUnitAt(nextCursor) == 0x0D && nextCursor + 1 < len && raw.codeUnitAt(nextCursor + 1) == 0x0A) {
          nextCursor += 2;
        } else {
          nextCursor += 1;
        }
      }

      final lineText = raw.substring(lineStart, lineContentEnd);
      if (lineText.trim().isEmpty) {
        flushParagraph();
      } else {
        paragraphStart ??= lineStart;
        paragraphEnd = lineContentEnd;
      }

      cursor = nextCursor;
    }

    flushParagraph();

    return ExtractedDocument(
      rawText: raw,
      format: id,
      encoding: decoded.encoding,
      metadata: {'lineCount': lineIndex.lineCount, 'characterCount': raw.length, 'paragraphCount': blocks.length},
      blocks: blocks,
    );
  }

  static String _extensionOf(String fileName) {
    final dot = fileName.lastIndexOf('.');
    if (dot <= 0 || dot == fileName.length - 1) return '';
    return fileName.substring(dot + 1).toLowerCase();
  }
}
