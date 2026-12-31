import 'dart:typed_data';

import 'package:folio_agent/domain/documents/entities/extracted_document.dart';
import 'package:folio_agent/domain/documents/contracts/i_document_parser.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/services/parsers/common/embedded_image_extractor.dart';
import 'package:folio_agent/services/parsers/common/safe_zip_archive.dart';
import 'package:xml/xml.dart';

/// Inline formatted text run inside a DOCX paragraph or table cell.
class DocxTextRun {
  final String text;
  final bool bold;
  final bool italic;
  final bool underline;
  final bool monospace;

  const DocxTextRun({required this.text, this.bold = false, this.italic = false, this.underline = false, this.monospace = false});
}

/// Sealed structural block inside a parsed [DocxDocumentModel].
sealed class DocxBlockNode {
  /// Deterministic anchor ID preserved across indexing, search, and viewer jump.
  String get id;

  /// Inclusive character start offset in [DocxDocumentModel.rawText].
  int get startOffset;

  /// Exclusive character end offset in [DocxDocumentModel.rawText].
  int get endOffset;

  /// Nearest enclosing heading breadcrumb, if any.
  String? get headingPath;
}

/// Heading or body paragraph extracted from `word/document.xml`.
final class DocxParagraphNode extends DocxBlockNode {
  @override
  final String id;
  final int paragraphIndex;
  final String text;
  final List<DocxTextRun> runs;

  /// `1..6` for heading paragraphs; `null` for ordinary body/list paragraphs.
  final int? headingLevel;
  final bool isListItem;
  final int listIndentLevel;
  final String? sectionAnchor;
  @override
  final String? headingPath;
  @override
  final int startOffset;
  @override
  final int endOffset;

  DocxParagraphNode({
    required this.id,
    required this.paragraphIndex,
    required this.text,
    required this.runs,
    this.headingLevel,
    this.isListItem = false,
    this.listIndentLevel = 0,
    this.sectionAnchor,
    this.headingPath,
    required this.startOffset,
    required this.endOffset,
  });

  bool get isHeading => headingLevel != null;
}

/// Single row inside a [DocxTableNode] with its own deterministic anchor ID.
class DocxTableRowNode {
  final String id;
  final int rowIndex;
  final List<String> cells;
  final String rowText;
  final int startOffset;
  final int endOffset;

  const DocxTableRowNode({
    required this.id,
    required this.rowIndex,
    required this.cells,
    required this.rowText,
    required this.startOffset,
    required this.endOffset,
  });
}

/// Table extracted from `<w:tbl>` inside `word/document.xml`.
final class DocxTableNode extends DocxBlockNode {
  @override
  final String id;
  final int tableIndex;
  final List<DocxTableRowNode> rows;
  final int columnCount;
  @override
  final String? headingPath;
  @override
  final int startOffset;
  @override
  final int endOffset;

  DocxTableNode({
    required this.id,
    required this.tableIndex,
    required this.rows,
    required this.columnCount,
    this.headingPath,
    required this.startOffset,
    required this.endOffset,
  });
}

/// Heading outline entry for one-tap section navigation in the DOCX viewer.
class DocxOutlineItem {
  final String paragraphId;
  final String title;
  final int level;

  const DocxOutlineItem({required this.paragraphId, required this.title, required this.level});
}

/// Complete structured representation of a `.docx` file shared by both
/// [DocxDocumentParser] (indexing) and the internal DOCX viewer,
/// guaranteeing deterministic anchor parity.
class DocxDocumentModel {
  final String? title;
  final String? author;
  final String? subject;
  final String? keywords;
  final String rawText;
  final List<DocxBlockNode> nodes;
  final List<DocxOutlineItem> outline;
  final List<EmbeddedImageAsset> embeddedImages;

  const DocxDocumentModel({
    this.title,
    this.author,
    this.subject,
    this.keywords,
    required this.rawText,
    required this.nodes,
    required this.outline,
    this.embeddedImages = const [],
  });
}

/// Replaceable pure-Dart OOXML DOCX parser.
///
/// Enforces zip-bomb protections (compressed size limit, entry count cap,
/// path-traversal rejection, declared + runtime streaming decompressed byte caps),
/// parses style-based and outline-level headings (`Heading1`–`Heading6`), ordered
/// paragraphs, formatted runs, tables, and document metadata (`docProps/core.xml`).
class DocxDocumentParser implements IDocumentParser {
  /// Maximum uncompressed bytes allowed across all inspected XML entries (250 MB).
  static const int defaultMaxTotalDecompressedBytes = 250 * 1024 * 1024;

  /// Maximum uncompressed bytes allowed for any single XML entry (128 MB).
  static const int defaultMaxEntryDecompressedBytes = 128 * 1024 * 1024;

  /// Maximum total ZIP entries accepted before refusing an adversarial archive.
  static const int maxZipEntries = 5000;

  /// Maximum allowed inflation ratio on large entries (> 2 MB uncompressed).
  static const int maxSuspiciousCompressionRatio = 150;

  const DocxDocumentParser();

  @override
  String get id => 'docx';

  @override
  String get formatName => 'Word Document';

  @override
  Set<String> get supportedExtensions => const {'docx'};

  @override
  Set<String> get supportedMimeTypes => const {'application/vnd.openxmlformats-officedocument.wordprocessingml.document'};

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
    final effectiveLimit = input.maxBytes > 0 ? input.maxBytes : maxFileBytes;
    final model = parseDocumentModel(input.bytes, maxBytes: effectiveLimit, locator: input.locator);

    final blocks = <ExtractedBlock>[];
    for (final node in model.nodes) {
      switch (node) {
        case DocxParagraphNode():
          final blockType = node.isHeading
              ? ExtractedBlockType.heading
              : (node.isListItem ? ExtractedBlockType.listItem : ExtractedBlockType.paragraph);
          blocks.add(
            ExtractedBlock(
              type: blockType,
              text: node.text,
              startOffset: node.startOffset,
              endOffset: node.endOffset,
              heading: node.isHeading ? node.text : _leafHeading(node.headingPath),
              headingLevel: node.headingLevel,
              locationMetadata: {
                'paragraphId': node.id,
                'paragraphIndex': node.paragraphIndex,
                if (node.sectionAnchor != null) 'sectionAnchor': node.sectionAnchor,
                if (node.headingPath != null) 'headingPath': node.headingPath,
              },
            ),
          );
        case DocxTableNode():
          for (final row in node.rows) {
            if (row.rowText.trim().isEmpty) continue;
            blocks.add(
              ExtractedBlock(
                type: ExtractedBlockType.tableRow,
                text: row.rowText,
                startOffset: row.startOffset,
                endOffset: row.endOffset,
                heading: _leafHeading(node.headingPath),
                locationMetadata: {
                  'paragraphId': row.id,
                  'tableIndex': node.tableIndex,
                  'rowIndex': row.rowIndex,
                  if (node.headingPath != null) 'headingPath': node.headingPath,
                },
              ),
            );
          }
      }
    }

    return ExtractedDocument(
      rawText: model.rawText,
      format: id,
      encoding: 'ooxml-utf-8',
      title: model.title,
      metadata: {
        if (model.title != null) 'title': model.title,
        if (model.author != null) 'author': model.author,
        if (model.subject != null) 'subject': model.subject,
        if (model.keywords != null) 'keywords': model.keywords,
        'paragraphCount': model.nodes.whereType<DocxParagraphNode>().length,
        'tableCount': model.nodes.whereType<DocxTableNode>().length,
        'headingCount': model.outline.length,
        'embeddedImageCount': model.embeddedImages.length,
      },
      blocks: blocks,
      embeddedImages: model.embeddedImages,
    );
  }

  /// Parses raw `.docx` bytes into a structured [DocxDocumentModel] with full
  /// zip-bomb and malformed-archive defenses.
  static DocxDocumentModel parseDocumentModel(
    Uint8List bytes, {
    int maxBytes = DocumentParseInput.defaultRichDocumentMaxBytes,
    int maxTotalDecompressedBytes = defaultMaxTotalDecompressedBytes,
    int maxEntryDecompressedBytes = defaultMaxEntryDecompressedBytes,
    String? locator,
  }) {
    final zip = SafeZipArchive.open(
      bytes,
      format: 'docx',
      formatLabel: 'DOCX',
      maxBytes: maxBytes,
      maxTotalDecompressedBytes: maxTotalDecompressedBytes,
      maxEntryDecompressedBytes: maxEntryDecompressedBytes,
      maxZipEntries: maxZipEntries,
      locator: locator,
      ole2Message: 'Document is password-protected or uses the legacy binary .doc format, which cannot be indexed.',
    );

    if (!zip.containsPath('word/document.xml')) {
      throw DocumentParseException('DOCX archive is missing word/document.xml.', locator: locator, format: 'docx');
    }

    final coreXmlText = zip.readUtf8('docProps/core.xml');
    final stylesXmlText = zip.readUtf8('word/styles.xml');
    final documentXmlText = zip.readUtf8('word/document.xml');
    if (documentXmlText == null || documentXmlText.trim().isEmpty) {
      throw DocumentParseException('DOCX word/document.xml is empty.', locator: locator, format: 'docx');
    }

    final coreMeta = _parseCoreProperties(coreXmlText);
    final headingStyleLevels = _parseHeadingStyleLevels(stylesXmlText);
    final docRels = XmlNav.parseRelationships(zip.readUtf8('word/_rels/document.xml.rels'));

    final XmlDocument xmlDoc;
    try {
      xmlDoc = XmlDocument.parse(documentXmlText);
    } catch (e) {
      throw DocumentParseException('DOCX document XML is malformed.', locator: locator, format: 'docx', cause: e);
    }

    final body = _findFirstElementByLocalName(xmlDoc.rootElement, 'body');
    if (body == null) {
      throw DocumentParseException('DOCX document XML is missing its body element.', locator: locator, format: 'docx');
    }

    final rawBuffer = StringBuffer();
    final nodes = <DocxBlockNode>[];
    final outline = <DocxOutlineItem>[];
    final headingStack = <({int level, String title})>[];
    final imageCollector = EmbeddedImageCollector();
    var paragraphCounter = 0;
    var tableCounter = 0;

    String? currentHeadingPath() {
      if (headingStack.isEmpty) return null;
      return headingStack.map((h) => h.title).join(' > ');
    }

    void appendParagraphNode({
      required String text,
      required List<DocxTextRun> runs,
      int? headingLevel,
      bool isListItem = false,
      int listIndentLevel = 0,
      String? headingPathOverride,
    }) {
      final cleaned = text.trim();
      if (cleaned.isEmpty) return;

      final paragraphId = 'p-$paragraphCounter';
      final pIdx = paragraphCounter;
      paragraphCounter += 1;

      if (rawBuffer.isNotEmpty) {
        rawBuffer.write('\n\n');
      }
      final startOffset = rawBuffer.length;
      rawBuffer.write(cleaned);
      final endOffset = rawBuffer.length;

      String? sectionAnchor;
      if (headingLevel != null) {
        while (headingStack.isNotEmpty && headingStack.last.level >= headingLevel) {
          headingStack.removeLast();
        }
        headingStack.add((level: headingLevel, title: cleaned));
        sectionAnchor = _slugifyHeading(cleaned);
        outline.add(DocxOutlineItem(paragraphId: paragraphId, title: cleaned, level: headingLevel));
      }

      nodes.add(
        DocxParagraphNode(
          id: paragraphId,
          paragraphIndex: pIdx,
          text: cleaned,
          runs: runs,
          headingLevel: headingLevel,
          isListItem: isListItem,
          listIndentLevel: listIndentLevel,
          sectionAnchor: sectionAnchor,
          headingPath: headingPathOverride ?? currentHeadingPath(),
          startOffset: startOffset,
          endOffset: endOffset,
        ),
      );
    }

    void collectImagesInElement(XmlElement element, Map<String, ({String target, String type})> rels, String relBasePath) {
      final headingPath = currentHeadingPath();
      final altText = _extractDrawingAltText(element);
      final rIds = _extractImageRelIds(element);
      for (final rId in rIds) {
        final rel = rels[rId];
        if (rel == null) continue;
        final resolved = SafeZipArchive.resolveRelativePath(relBasePath, rel.target);
        if (resolved == null || !zip.containsPath(resolved)) continue;
        imageCollector.collectFromZip(
          zip,
          zipPath: resolved,
          sourceName: '${locator ?? 'document.docx'}#$resolved',
          altText: altText,
          heading: _leafHeading(headingPath),
          locationMetadata: {
            'kind': 'docx_image_ocr',
            'headingPath': ?headingPath,
            if (altText != null && altText.isNotEmpty) 'altText': altText,
          },
        );
      }
    }

    void walkBodyChildren(XmlElement container) {
      for (final child in container.children.whereType<XmlElement>()) {
        final local = child.name.local;
        if (local == 'p') {
          final parsed = _parseParagraphElement(child, headingStyleLevels);
          if (parsed != null) {
            appendParagraphNode(
              text: parsed.text,
              runs: parsed.runs,
              headingLevel: parsed.headingLevel,
              isListItem: parsed.isListItem,
              listIndentLevel: parsed.listIndentLevel,
            );
          }
          // Extract embedded text boxes (<w:txbxContent>) and image alt-text/media inside this paragraph.
          for (final txbx in XmlNav.allDescendants(child, 'txbxContent')) {
            for (final tp in XmlNav.directChildren(txbx, 'p')) {
              final parsedBox = _parseParagraphElement(tp, headingStyleLevels);
              if (parsedBox != null) {
                appendParagraphNode(
                  text: parsedBox.text,
                  runs: parsedBox.runs,
                  isListItem: parsedBox.isListItem,
                  listIndentLevel: parsedBox.listIndentLevel,
                );
              }
            }
          }
          collectImagesInElement(child, docRels, 'word/document.xml');
          final alt = _extractDrawingAltText(child);
          if (alt != null && alt.length >= 3 && (parsed == null || !parsed.text.contains(alt))) {
            appendParagraphNode(
              text: alt,
              runs: [DocxTextRun(text: alt)],
            );
          }
        } else if (local == 'tbl') {
          final tableIdx = tableCounter;
          final tableNode = _parseTableElement(child, tableIndex: tableIdx, headingPath: currentHeadingPath(), rawBuffer: rawBuffer);
          if (tableNode != null) {
            tableCounter += 1;
            nodes.add(tableNode);
          }
          collectImagesInElement(child, docRels, 'word/document.xml');
        } else if (local == 'sdt' || local == 'sdtContent') {
          walkBodyChildren(child);
        }
      }
    }

    walkBodyChildren(body);

    // Extract supplementary XML parts (headers, footers, footnotes, endnotes, comments) and their embedded media.
    final seenSupplementary = <String>{};
    void extractSupplementaryXml(String partPath, String sectionLabel) {
      final xmlText = zip.readUtf8(partPath);
      if (xmlText == null || xmlText.trim().isEmpty) return;
      final lastSlash = partPath.lastIndexOf('/');
      final dir = lastSlash >= 0 ? partPath.substring(0, lastSlash) : '';
      final fileName = lastSlash >= 0 ? partPath.substring(lastSlash + 1) : partPath;
      final partRels = XmlNav.parseRelationships(zip.readUtf8(dir.isEmpty ? '_rels/$fileName.rels' : '$dir/_rels/$fileName.rels'));
      try {
        final partDoc = XmlDocument.parse(xmlText);
        collectImagesInElement(partDoc.rootElement, partRels, partPath);
        for (final pEl in XmlNav.allDescendants(partDoc.rootElement, 'p')) {
          final parsed = _parseParagraphElement(pEl, headingStyleLevels);
          if (parsed == null) continue;
          if (!seenSupplementary.add('$sectionLabel:${parsed.text}')) continue;
          appendParagraphNode(
            text: parsed.text,
            runs: parsed.runs,
            isListItem: parsed.isListItem,
            listIndentLevel: parsed.listIndentLevel,
            headingPathOverride: sectionLabel,
          );
        }
      } catch (_) {
        // Ignore malformed supplementary parts without aborting body extraction.
      }
    }

    for (final path in zip.paths) {
      final lower = path.toLowerCase();
      if (lower.startsWith('word/header') && lower.endsWith('.xml')) {
        extractSupplementaryXml(path, 'Header');
      } else if (lower.startsWith('word/footer') && lower.endsWith('.xml')) {
        extractSupplementaryXml(path, 'Footer');
      } else if (lower == 'word/footnotes.xml') {
        extractSupplementaryXml(path, 'Footnotes');
      } else if (lower == 'word/endnotes.xml') {
        extractSupplementaryXml(path, 'Endnotes');
      } else if (lower == 'word/comments.xml') {
        extractSupplementaryXml(path, 'Comments');
      }
    }

    // Fallback: collect any remaining embedded raster images in `word/media/*` not linked directly above.
    for (final path in zip.paths) {
      if (path.toLowerCase().startsWith('word/media/')) {
        imageCollector.collectFromZip(
          zip,
          zipPath: path,
          sourceName: '${locator ?? 'document.docx'}#$path',
          locationMetadata: const {'kind': 'docx_image_ocr'},
        );
      }
    }

    // Fall back to first level-1 heading as title if core.xml lacks dc:title.
    final resolvedTitle =
        coreMeta.title ?? outline.where((o) => o.level == 1).map((o) => o.title).firstOrNull ?? outline.firstOrNull?.title;

    return DocxDocumentModel(
      title: resolvedTitle,
      author: coreMeta.author,
      subject: coreMeta.subject,
      keywords: coreMeta.keywords,
      rawText: rawBuffer.toString(),
      nodes: nodes,
      outline: outline,
      embeddedImages: imageCollector.assets,
    );
  }

  static List<String> _extractImageRelIds(XmlElement element) {
    final ids = <String>[];
    for (final desc in element.descendants.whereType<XmlElement>()) {
      final local = desc.name.local;
      if (local == 'blip') {
        final embed = _getAttr(desc, 'embed') ?? _getAttr(desc, 'link');
        if (embed != null && embed.isNotEmpty) ids.add(embed);
      } else if (local == 'imagedata') {
        final rId = _getAttr(desc, 'id');
        if (rId != null && rId.isNotEmpty) ids.add(rId);
      }
    }
    return ids;
  }

  static String? _extractDrawingAltText(XmlElement element) {
    final parts = <String>[];
    for (final desc in element.descendants.whereType<XmlElement>()) {
      final local = desc.name.local;
      if (local == 'docPr' || local == 'cNvPr') {
        final descr = _getAttr(desc, 'descr')?.trim();
        final title = _getAttr(desc, 'title')?.trim();
        if (title != null && title.isNotEmpty && !parts.contains(title)) parts.add(title);
        if (descr != null && descr.isNotEmpty && !parts.contains(descr)) parts.add(descr);
      }
    }
    if (parts.isEmpty) return null;
    return parts.join(' — ');
  }

  static ({String? title, String? author, String? subject, String? keywords}) _parseCoreProperties(String? xmlText) {
    if (xmlText == null || xmlText.trim().isEmpty) {
      return (title: null, author: null, subject: null, keywords: null);
    }
    try {
      final doc = XmlDocument.parse(xmlText);
      String? readLocal(String localName) {
        final el = _findFirstElementByLocalName(doc.rootElement, localName);
        final value = el?.innerText.trim();
        return (value == null || value.isEmpty) ? null : value;
      }

      return (title: readLocal('title'), author: readLocal('creator'), subject: readLocal('subject'), keywords: readLocal('keywords'));
    } catch (_) {
      return (title: null, author: null, subject: null, keywords: null);
    }
  }

  static Map<String, int> _parseHeadingStyleLevels(String? xmlText) {
    final directLevels = <String, int>{};
    final basedOn = <String, String>{};
    if (xmlText == null || xmlText.trim().isEmpty) return directLevels;

    try {
      final doc = XmlDocument.parse(xmlText);
      for (final styleEl in doc.rootElement.children.whereType<XmlElement>()) {
        if (styleEl.name.local != 'style') continue;
        final styleId = _getAttr(styleEl, 'styleId');
        if (styleId == null || styleId.isEmpty) continue;
        final styleKey = styleId.toLowerCase();

        final basedOnEl = _findDirectChild(styleEl, 'basedOn');
        final parentId = basedOnEl != null ? _getAttr(basedOnEl, 'val') : null;
        if (parentId != null && parentId.isNotEmpty) {
          basedOn[styleKey] = parentId.toLowerCase();
        }

        // 1. Explicit `<w:pPr><w:outlineLvl w:val="0..5"/>`
        final pPr = _findDirectChild(styleEl, 'pPr');
        final outlineLvlEl = pPr != null ? _findDirectChild(pPr, 'outlineLvl') : null;
        final outlineVal = outlineLvlEl != null ? int.tryParse(_getAttr(outlineLvlEl, 'val') ?? '') : null;
        if (outlineVal != null && outlineVal >= 0 && outlineVal <= 5) {
          directLevels[styleKey] = outlineVal + 1;
          continue;
        }

        // 2. Style name or style ID convention (`Heading 1`, `Heading1`, `Title`, `Subtitle`).
        final nameEl = _findDirectChild(styleEl, 'name');
        final styleName = nameEl != null ? _getAttr(nameEl, 'val') : null;
        final inferred = _inferHeadingLevelFromStyleName(styleName) ?? _inferHeadingLevelFromStyleName(styleId);
        if (inferred != null) {
          directLevels[styleKey] = inferred;
        }
      }
    } catch (_) {
      return directLevels;
    }

    // Resolve inherited heading levels with cycle protection.
    final resolved = Map<String, int>.of(directLevels);
    for (final key in basedOn.keys) {
      if (resolved.containsKey(key)) continue;
      final visited = <String>{key};
      var cursor = basedOn[key];
      while (cursor != null && visited.add(cursor)) {
        final lvl = resolved[cursor];
        if (lvl != null) {
          resolved[key] = lvl;
          break;
        }
        cursor = basedOn[cursor];
      }
    }
    return resolved;
  }

  static ({String text, List<DocxTextRun> runs, int? headingLevel, bool isListItem, int listIndentLevel})? _parseParagraphElement(
    XmlElement pEl,
    Map<String, int> headingStyleLevels,
  ) {
    final pPr = _findDirectChild(pEl, 'pPr');

    int? headingLevel;
    var isListItem = false;
    var listIndentLevel = 0;

    if (pPr != null) {
      // Explicit paragraph-level outlineLvl takes precedence.
      final outlineLvlEl = _findDirectChild(pPr, 'outlineLvl');
      final outlineVal = outlineLvlEl != null ? int.tryParse(_getAttr(outlineLvlEl, 'val') ?? '') : null;
      if (outlineVal != null && outlineVal >= 0 && outlineVal <= 5) {
        headingLevel = outlineVal + 1;
      }

      if (headingLevel == null) {
        final pStyleEl = _findDirectChild(pPr, 'pStyle');
        final styleVal = pStyleEl != null ? _getAttr(pStyleEl, 'val') : null;
        if (styleVal != null && styleVal.isNotEmpty) {
          headingLevel = headingStyleLevels[styleVal.toLowerCase()] ?? _inferHeadingLevelFromStyleName(styleVal);
        }
      }

      final numPr = _findDirectChild(pPr, 'numPr');
      if (numPr != null) {
        isListItem = true;
        final ilvlEl = _findDirectChild(numPr, 'ilvl');
        final parsedLevel = ilvlEl != null ? int.tryParse(_getAttr(ilvlEl, 'val') ?? '') : null;
        listIndentLevel = (parsedLevel ?? 0).clamp(0, 6);
      }
    }

    final runs = <DocxTextRun>[];
    _collectParagraphRuns(pEl, runs);

    final fullText = runs.map((r) => r.text).join().trim();
    if (fullText.isEmpty) return null;

    return (
      text: fullText,
      runs: _coalesceRuns(runs),
      headingLevel: headingLevel,
      isListItem: isListItem,
      listIndentLevel: listIndentLevel,
    );
  }

  static void _collectParagraphRuns(XmlElement container, List<DocxTextRun> out) {
    for (final child in container.children.whereType<XmlElement>()) {
      final local = child.name.local;
      if (local == 'pPr' || local == 'del' || local == 'moveFrom' || local == 'instrText' || local == 'fldData') {
        // Skip paragraph properties, tracked deletions, and field instruction metadata.
        continue;
      }
      if (local == 'r') {
        final run = _parseRun(child);
        if (run != null) out.add(run);
        continue;
      }
      if (local == 'hyperlink' ||
          local == 'ins' ||
          local == 'smartTag' ||
          local == 'sdt' ||
          local == 'sdtContent' ||
          local == 'fldSimple') {
        _collectParagraphRuns(child, out);
      }
    }
  }

  static DocxTextRun? _parseRun(XmlElement rEl) {
    final rPr = _findDirectChild(rEl, 'rPr');
    var bold = false;
    var italic = false;
    var underline = false;
    var monospace = false;

    if (rPr != null) {
      bold = _isToggleEnabled(_findDirectChild(rPr, 'b'));
      italic = _isToggleEnabled(_findDirectChild(rPr, 'i'));
      final uEl = _findDirectChild(rPr, 'u');
      if (uEl != null) {
        final uVal = _getAttr(uEl, 'val')?.toLowerCase();
        underline = uVal != 'none';
      }
      final rFonts = _findDirectChild(rPr, 'rFonts');
      final fontName = (rFonts != null ? (_getAttr(rFonts, 'ascii') ?? _getAttr(rFonts, 'hAnsi')) : null)?.toLowerCase() ?? '';
      if (fontName.contains('mono') || fontName.contains('courier') || fontName.contains('consolas') || fontName.contains('code')) {
        monospace = true;
      }
    }

    final buf = StringBuffer();
    for (final child in rEl.children.whereType<XmlElement>()) {
      switch (child.name.local) {
        case 't':
          buf.write(child.innerText);
        case 'tab':
          buf.write('\t');
        case 'br':
        case 'cr':
          buf.write('\n');
        case 'noBreakHyphen':
          buf.write('-');
        case 'softHyphen':
          break;
        default:
          break;
      }
    }

    final text = buf.toString();
    if (text.isEmpty) return null;
    return DocxTextRun(text: text, bold: bold, italic: italic, underline: underline, monospace: monospace);
  }

  static List<DocxTextRun> _coalesceRuns(List<DocxTextRun> runs) {
    if (runs.length <= 1) return runs;
    final merged = <DocxTextRun>[runs.first];
    for (var i = 1; i < runs.length; i++) {
      final prev = merged.last;
      final cur = runs[i];
      if (prev.bold == cur.bold && prev.italic == cur.italic && prev.underline == cur.underline && prev.monospace == cur.monospace) {
        merged[merged.length - 1] = DocxTextRun(
          text: '${prev.text}${cur.text}',
          bold: prev.bold,
          italic: prev.italic,
          underline: prev.underline,
          monospace: prev.monospace,
        );
      } else {
        merged.add(cur);
      }
    }
    return merged;
  }

  static DocxTableNode? _parseTableElement(
    XmlElement tblEl, {
    required int tableIndex,
    required String? headingPath,
    required StringBuffer rawBuffer,
  }) {
    final rows = <DocxTableRowNode>[];
    var maxCols = 0;
    int? tableStartOffset;
    var tableEndOffset = rawBuffer.length;

    var rowIdx = 0;
    for (final trEl in tblEl.children.whereType<XmlElement>()) {
      if (trEl.name.local != 'tr') continue;
      final cells = <String>[];
      for (final tcEl in trEl.children.whereType<XmlElement>()) {
        if (tcEl.name.local != 'tc') continue;
        final cellParts = <String>[];
        for (final pEl in tcEl.children.whereType<XmlElement>()) {
          if (pEl.name.local != 'p') continue;
          final runs = <DocxTextRun>[];
          _collectParagraphRuns(pEl, runs);
          final text = runs.map((r) => r.text).join().trim();
          if (text.isNotEmpty) cellParts.add(text);
        }
        cells.add(cellParts.join('\n'));
      }
      if (cells.isEmpty) continue;
      if (cells.length > maxCols) maxCols = cells.length;

      final rowText = cells.map((c) => c.replaceAll('\n', ' ').trim()).join(' | ');
      if (rawBuffer.isNotEmpty) {
        rawBuffer.write(rows.isEmpty ? '\n\n' : '\n');
      }
      final rowStart = rawBuffer.length;
      rawBuffer.write(rowText);
      final rowEnd = rawBuffer.length;

      tableStartOffset ??= rowStart;
      tableEndOffset = rowEnd;

      rows.add(
        DocxTableRowNode(
          id: 't-$tableIndex-r-$rowIdx',
          rowIndex: rowIdx,
          cells: cells,
          rowText: rowText,
          startOffset: rowStart,
          endOffset: rowEnd,
        ),
      );
      rowIdx += 1;
    }

    if (rows.isEmpty) return null;
    return DocxTableNode(
      id: 't-$tableIndex',
      tableIndex: tableIndex,
      rows: rows,
      columnCount: maxCols,
      headingPath: headingPath,
      startOffset: tableStartOffset ?? 0,
      endOffset: tableEndOffset,
    );
  }

  static int? _inferHeadingLevelFromStyleName(String? rawName) {
    if (rawName == null || rawName.isEmpty) return null;
    final lower = rawName.trim().toLowerCase();
    if (lower == 'title') return 1;
    if (lower == 'subtitle') return 2;
    final match = RegExp(r'^heading\s*([1-6])$').firstMatch(lower);
    if (match != null) {
      return int.tryParse(match.group(1)!);
    }
    return null;
  }

  static bool _isToggleEnabled(XmlElement? el) {
    if (el == null) return false;
    final val = _getAttr(el, 'val')?.toLowerCase();
    if (val == null || val.isEmpty) return true;
    return val != '0' && val != 'false' && val != 'off';
  }

  static XmlElement? _findDirectChild(XmlElement parent, String localName) {
    for (final child in parent.children.whereType<XmlElement>()) {
      if (child.name.local == localName) return child;
    }
    return null;
  }

  static XmlElement? _findFirstElementByLocalName(XmlElement root, String localName) {
    if (root.name.local == localName) return root;
    for (final el in root.descendants.whereType<XmlElement>()) {
      if (el.name.local == localName) return el;
    }
    return null;
  }

  static String? _getAttr(XmlElement el, String localName) {
    for (final attr in el.attributes) {
      if (attr.name.local == localName) return attr.value;
    }
    return null;
  }

  static String? _leafHeading(String? headingPath) {
    if (headingPath == null || headingPath.isEmpty) return null;
    final idx = headingPath.lastIndexOf(' > ');
    return idx == -1 ? headingPath : headingPath.substring(idx + 3);
  }

  static String _slugifyHeading(String heading) {
    final slug = heading.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}\s_-]', unicode: true), '').trim().replaceAll(RegExp(r'\s+'), '-');
    return slug.isEmpty ? 'section' : slug;
  }

  static String _extensionOf(String fileName) {
    final dot = fileName.lastIndexOf('.');
    if (dot <= 0 || dot == fileName.length - 1) return '';
    return fileName.substring(dot + 1).toLowerCase();
  }
}
