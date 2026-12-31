import 'dart:typed_data';

import 'package:folio_agent/domain/documents/entities/extracted_document.dart';
import 'package:folio_agent/domain/documents/contracts/i_document_parser.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/services/parsers/common/embedded_image_extractor.dart';
import 'package:folio_agent/services/parsers/common/safe_zip_archive.dart';
import 'package:xml/xml.dart';

/// Structural role of a text block inside a PPTX slide.
enum PptxSlideSectionType { title, subtitle, body, table, notes }

/// Single table row extracted from a slide's `<a:tbl>` element.
class PptxSlideTableRow {
  final String id;
  final int rowIndex;
  final List<String> cells;
  final String rowText;
  final int startOffset;
  final int endOffset;

  const PptxSlideTableRow({
    required this.id,
    required this.rowIndex,
    required this.cells,
    required this.rowText,
    required this.startOffset,
    required this.endOffset,
  });
}

/// Table extracted from a slide's graphic frame (`<a:tbl>`).
class PptxSlideTable {
  final String id;
  final int tableIndex;
  final List<PptxSlideTableRow> rows;
  final int columnCount;
  final int startOffset;
  final int endOffset;

  const PptxSlideTable({
    required this.id,
    required this.tableIndex,
    required this.rows,
    required this.columnCount,
    required this.startOffset,
    required this.endOffset,
  });
}

/// Single text block (title, subtitle, body bullet/paragraph, or speaker note) on a slide.
class PptxSlideBlock {
  final String id;
  final int slideNumber;
  final PptxSlideSectionType sectionType;
  final String text;
  final bool isListItem;
  final int indentLevel;
  final int startOffset;
  final int endOffset;

  const PptxSlideBlock({
    required this.id,
    required this.slideNumber,
    required this.sectionType,
    required this.text,
    this.isListItem = false,
    this.indentLevel = 0,
    required this.startOffset,
    required this.endOffset,
  });
}

/// Complete extracted representation of one slide (`1`-based [slideNumber]).
class PptxSlideModel {
  final int slideNumber;
  final int slideIndex;
  final String? title;
  final List<PptxSlideBlock> blocks;
  final List<PptxSlideTable> tables;
  final List<PptxSlideBlock> notes;
  final int startOffset;
  final int endOffset;

  const PptxSlideModel({
    required this.slideNumber,
    required this.slideIndex,
    this.title,
    required this.blocks,
    required this.tables,
    required this.notes,
    required this.startOffset,
    required this.endOffset,
  });

  bool get isEmpty => blocks.isEmpty && tables.isEmpty && notes.isEmpty;
}

/// Structured presentation model shared between [PptxDocumentParser] (indexing)
/// and the internal PPTX slide-text reader.
class PptxPresentationModel {
  final String? title;
  final String? author;
  final String? subject;
  final String rawText;
  final List<PptxSlideModel> slides;
  final List<EmbeddedImageAsset> embeddedImages;

  const PptxPresentationModel({
    this.title,
    this.author,
    this.subject,
    required this.rawText,
    required this.slides,
    this.embeddedImages = const [],
  });
}

/// Replaceable pure-Dart OOXML PPTX parser.
///
/// Extracts ordered slides, slide titles/subtitles, body text & bullets
/// (including grouped shapes), slide tables (`<a:tbl>`), and linked speaker
/// notes (`ppt/notesSlides/notesSlide*.xml`) anchored by 1-based slide number.
class PptxDocumentParser implements IDocumentParser {
  static const int maxSlides = 500;

  const PptxDocumentParser();

  @override
  String get id => 'pptx';

  @override
  String get formatName => 'Presentation';

  @override
  Set<String> get supportedExtensions => const {'pptx'};

  @override
  Set<String> get supportedMimeTypes => const {'application/vnd.openxmlformats-officedocument.presentationml.presentation'};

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
    final model = parsePresentation(input.bytes, maxBytes: effectiveLimit, locator: input.locator);

    final blocks = <ExtractedBlock>[];
    final slideCount = model.slides.length;

    for (final slide in model.slides) {
      final slideHeading = slide.title ?? 'Slide ${slide.slideNumber}';

      for (final block in slide.blocks) {
        final blockType = switch (block.sectionType) {
          PptxSlideSectionType.title => ExtractedBlockType.heading,
          PptxSlideSectionType.subtitle => ExtractedBlockType.heading,
          PptxSlideSectionType.body => block.isListItem ? ExtractedBlockType.listItem : ExtractedBlockType.paragraph,
          PptxSlideSectionType.table => ExtractedBlockType.tableRow,
          PptxSlideSectionType.notes => ExtractedBlockType.quote,
        };
        blocks.add(
          ExtractedBlock(
            type: blockType,
            text: block.text,
            startOffset: block.startOffset,
            endOffset: block.endOffset,
            heading: slideHeading,
            headingLevel: block.sectionType == PptxSlideSectionType.title
                ? 1
                : (block.sectionType == PptxSlideSectionType.subtitle ? 2 : null),
            pageNumber: slide.slideNumber,
            locationMetadata: {
              'kind': 'pptx',
              'slideNumber': slide.slideNumber,
              'slideIndex': slide.slideIndex,
              'slideCount': slideCount,
              'paragraphId': block.id,
              'sectionType': block.sectionType.name,
            },
          ),
        );
      }

      for (final table in slide.tables) {
        for (final row in table.rows) {
          if (row.rowText.trim().isEmpty) continue;
          blocks.add(
            ExtractedBlock(
              type: ExtractedBlockType.tableRow,
              text: row.rowText,
              startOffset: row.startOffset,
              endOffset: row.endOffset,
              heading: slideHeading,
              pageNumber: slide.slideNumber,
              locationMetadata: {
                'kind': 'pptx',
                'slideNumber': slide.slideNumber,
                'slideIndex': slide.slideIndex,
                'slideCount': slideCount,
                'paragraphId': row.id,
                'tableIndex': table.tableIndex,
                'rowIndex': row.rowIndex,
                'sectionType': PptxSlideSectionType.table.name,
              },
            ),
          );
        }
      }

      for (final note in slide.notes) {
        blocks.add(
          ExtractedBlock(
            type: ExtractedBlockType.quote,
            text: note.text,
            startOffset: note.startOffset,
            endOffset: note.endOffset,
            heading: '$slideHeading · Speaker Notes',
            pageNumber: slide.slideNumber,
            locationMetadata: {
              'kind': 'pptx',
              'slideNumber': slide.slideNumber,
              'slideIndex': slide.slideIndex,
              'slideCount': slideCount,
              'paragraphId': note.id,
              'sectionType': PptxSlideSectionType.notes.name,
            },
          ),
        );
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
        'slideCount': slideCount,
        'hasNotes': model.slides.any((s) => s.notes.isNotEmpty),
        'embeddedImageCount': model.embeddedImages.length,
      },
      blocks: blocks,
      embeddedImages: model.embeddedImages,
    );
  }

  /// Parses raw `.pptx` bytes into a structured [PptxPresentationModel] shared
  /// between indexing and the internal PPTX viewer.
  static PptxPresentationModel parsePresentation(
    Uint8List bytes, {
    int maxBytes = DocumentParseInput.defaultRichDocumentMaxBytes,
    int maxTotalDecompressedBytes = SafeZipArchive.defaultMaxTotalDecompressedBytes,
    int maxEntryDecompressedBytes = SafeZipArchive.defaultMaxEntryDecompressedBytes,
    String? locator,
  }) {
    final zip = SafeZipArchive.open(
      bytes,
      format: 'pptx',
      formatLabel: 'PPTX',
      maxBytes: maxBytes,
      maxTotalDecompressedBytes: maxTotalDecompressedBytes,
      maxEntryDecompressedBytes: maxEntryDecompressedBytes,
      locator: locator,
      ole2Message: 'Presentation is password-protected or uses the legacy binary .ppt format, which cannot be indexed.',
    );

    final coreMeta = XmlNav.parseCoreProperties(zip.readUtf8('docProps/core.xml'));
    final slidePaths = _resolveOrderedSlidePaths(zip, locator: locator);

    if (slidePaths.isEmpty) {
      throw DocumentParseException('PPTX presentation contains no readable slides.', locator: locator, format: 'pptx');
    }

    final rawBuffer = StringBuffer();
    final slides = <PptxSlideModel>[];
    final imageCollector = EmbeddedImageCollector();

    for (var idx = 0; idx < slidePaths.length && idx < maxSlides; idx++) {
      final slidePath = slidePaths[idx];
      final slideNumber = idx + 1;
      final slideRels = _readSlideRelationships(zip, slidePath);
      final slideXmlText = zip.readUtf8(slidePath);
      if (slideXmlText == null || slideXmlText.trim().isEmpty) {
        slides.add(
          PptxSlideModel(
            slideNumber: slideNumber,
            slideIndex: idx,
            blocks: const [],
            tables: const [],
            notes: const [],
            startOffset: rawBuffer.length,
            endOffset: rawBuffer.length,
          ),
        );
        continue;
      }

      final XmlDocument slideDoc;
      try {
        slideDoc = XmlDocument.parse(slideXmlText);
      } catch (e) {
        throw DocumentParseException('PPTX slide $slideNumber XML is malformed.', locator: locator, format: 'pptx', cause: e);
      }

      final slideBlocks = <PptxSlideBlock>[];
      final slideTables = <PptxSlideTable>[];
      final slideNotes = <PptxSlideBlock>[];
      var blockCounter = 0;
      var tableCounter = 0;
      int? slideStart;
      var slideEnd = rawBuffer.length;
      String? slideTitle;

      void appendTextBlock({
        required PptxSlideSectionType sectionType,
        required String text,
        required bool isListItem,
        required int indentLevel,
        required List<PptxSlideBlock> target,
        required String idPrefix,
        required int counter,
      }) {
        if (rawBuffer.isNotEmpty) {
          rawBuffer.write('\n\n');
        }
        final start = rawBuffer.length;
        rawBuffer.write(text);
        final end = rawBuffer.length;
        slideStart ??= start;
        slideEnd = end;
        target.add(
          PptxSlideBlock(
            id: '$idPrefix-$counter',
            slideNumber: slideNumber,
            sectionType: sectionType,
            text: text,
            isListItem: isListItem,
            indentLevel: indentLevel,
            startOffset: start,
            endOffset: end,
          ),
        );
      }

      final pendingSlideImages = <({String mediaPath, String? altText})>[];

      void walkShapeTree(XmlElement container) {
        for (final child in container.children.whereType<XmlElement>()) {
          final local = child.name.local;
          if (local == 'grpSp') {
            walkShapeTree(child);
            continue;
          }
          if (local == 'sp') {
            final phType = _placeholderType(child);
            if (_isChromePlaceholder(phType)) continue;

            final sectionType = switch (phType) {
              'title' || 'ctrTitle' => PptxSlideSectionType.title,
              'subTitle' => PptxSlideSectionType.subtitle,
              _ => PptxSlideSectionType.body,
            };

            final txBody = XmlNav.directChild(child, 'txBody');
            if (txBody == null) continue;

            for (final para in _extractTextBodyParagraphs(txBody)) {
              if (sectionType == PptxSlideSectionType.title) {
                slideTitle ??= para.text;
              }
              appendTextBlock(
                sectionType: sectionType,
                text: para.text,
                isListItem: para.isListItem,
                indentLevel: para.indentLevel,
                target: slideBlocks,
                idPrefix: 's-$slideNumber-b',
                counter: blockCounter,
              );
              blockCounter += 1;
            }
          } else if (local == 'pic') {
            final altText = _extractPicAltText(child);
            if (altText != null && altText.length >= 3) {
              appendTextBlock(
                sectionType: PptxSlideSectionType.body,
                text: altText,
                isListItem: false,
                indentLevel: 0,
                target: slideBlocks,
                idPrefix: 's-$slideNumber-b',
                counter: blockCounter,
              );
              blockCounter += 1;
            }
            for (final blip in XmlNav.allDescendants(child, 'blip')) {
              final rId = XmlNav.attr(blip, 'embed') ?? XmlNav.attr(blip, 'link');
              if (rId == null || !slideRels.containsKey(rId)) continue;
              final resolved = SafeZipArchive.resolveRelativePath(slidePath, slideRels[rId]!.target);
              if (resolved != null && zip.containsPath(resolved)) {
                pendingSlideImages.add((mediaPath: resolved, altText: altText));
              }
            }
          } else if (local == 'graphicFrame') {
            for (final tblEl in XmlNav.allDescendants(child, 'tbl')) {
              final table = _parseSlideTable(tblEl, slideNumber: slideNumber, tableIndex: tableCounter, rawBuffer: rawBuffer);
              if (table != null) {
                slideStart ??= table.startOffset;
                slideEnd = table.endOffset;
                slideTables.add(table);
                tableCounter += 1;
              }
            }
          }
        }
      }

      final spTree = XmlNav.firstDescendant(slideDoc.rootElement, 'spTree');
      if (spTree != null) {
        walkShapeTree(spTree);
      }

      // Extract embedded chart & SmartArt diagram text linked from this slide.
      for (final rel in slideRels.values) {
        final lowerType = rel.type.toLowerCase();
        final lowerTarget = rel.target.toLowerCase();
        if (lowerType.endsWith('/chart') || lowerTarget.contains('charts/chart')) {
          final chartPath = SafeZipArchive.resolveRelativePath(slidePath, rel.target);
          if (chartPath != null && zip.containsPath(chartPath)) {
            for (final text in _extractChartOrDiagramTexts(zip.readUtf8(chartPath))) {
              appendTextBlock(
                sectionType: PptxSlideSectionType.body,
                text: text,
                isListItem: false,
                indentLevel: 0,
                target: slideBlocks,
                idPrefix: 's-$slideNumber-b',
                counter: blockCounter,
              );
              blockCounter += 1;
            }
          }
        } else if (lowerType.contains('diagramdata') || lowerTarget.contains('diagrams/data')) {
          final diagPath = SafeZipArchive.resolveRelativePath(slidePath, rel.target);
          if (diagPath != null && zip.containsPath(diagPath)) {
            for (final text in _extractChartOrDiagramTexts(zip.readUtf8(diagPath))) {
              appendTextBlock(
                sectionType: PptxSlideSectionType.body,
                text: text,
                isListItem: false,
                indentLevel: 0,
                target: slideBlocks,
                idPrefix: 's-$slideNumber-b',
                counter: blockCounter,
              );
              blockCounter += 1;
            }
          }
        }
      }

      final resolvedSlideHeading = slideTitle ?? 'Slide $slideNumber';
      for (final img in pendingSlideImages) {
        imageCollector.collectFromZip(
          zip,
          zipPath: img.mediaPath,
          sourceName: '${locator ?? 'presentation.pptx'}#slide=$slideNumber&media=${img.mediaPath}',
          altText: img.altText,
          pageNumber: slideNumber,
          heading: resolvedSlideHeading,
          locationMetadata: {
            'kind': 'pptx_image_ocr',
            'slideNumber': slideNumber,
            'slideIndex': idx,
            'slideCount': slidePaths.length,
            if (img.altText != null && img.altText!.isNotEmpty) 'altText': img.altText,
          },
        );
      }

      // Extract linked speaker notes for this slide, if present.
      final notesPath = _resolveNotesPath(zip, slidePath);
      if (notesPath != null) {
        final notesXml = zip.readUtf8(notesPath);
        if (notesXml != null && notesXml.trim().isNotEmpty) {
          var noteCounter = 0;
          for (final noteText in _extractSpeakerNotes(notesXml)) {
            appendTextBlock(
              sectionType: PptxSlideSectionType.notes,
              text: noteText,
              isListItem: false,
              indentLevel: 0,
              target: slideNotes,
              idPrefix: 's-$slideNumber-n',
              counter: noteCounter,
            );
            noteCounter += 1;
          }
        }
      }

      slides.add(
        PptxSlideModel(
          slideNumber: slideNumber,
          slideIndex: idx,
          title: slideTitle,
          blocks: slideBlocks,
          tables: slideTables,
          notes: slideNotes,
          startOffset: slideStart ?? rawBuffer.length,
          endOffset: slideEnd,
        ),
      );
    }

    // Fallback: collect any remaining embedded raster images in `ppt/media/*`.
    for (final path in zip.paths) {
      if (path.toLowerCase().startsWith('ppt/media/')) {
        imageCollector.collectFromZip(
          zip,
          zipPath: path,
          sourceName: '${locator ?? 'presentation.pptx'}#$path',
          locationMetadata: const {'kind': 'pptx_image_ocr'},
        );
      }
    }

    final resolvedTitle = coreMeta.title ?? slides.map((s) => s.title).whereType<String>().firstOrNull;

    return PptxPresentationModel(
      title: resolvedTitle,
      author: coreMeta.author,
      subject: coreMeta.subject,
      rawText: rawBuffer.toString(),
      slides: slides,
      embeddedImages: imageCollector.assets,
    );
  }

  static Map<String, ({String target, String type})> _readSlideRelationships(SafeZipArchive zip, String slidePath) {
    final lastSlash = slidePath.lastIndexOf('/');
    final dir = lastSlash >= 0 ? slidePath.substring(0, lastSlash) : '';
    final fileName = lastSlash >= 0 ? slidePath.substring(lastSlash + 1) : slidePath;
    final relsPath = dir.isEmpty ? '_rels/$fileName.rels' : '$dir/_rels/$fileName.rels';
    return XmlNav.parseRelationships(zip.readUtf8(relsPath));
  }

  static String? _extractPicAltText(XmlElement picEl) {
    final nvPicPr = XmlNav.directChild(picEl, 'nvPicPr');
    final cNvPr = nvPicPr != null ? XmlNav.directChild(nvPicPr, 'cNvPr') : null;
    if (cNvPr == null) return null;
    final descr = XmlNav.attr(cNvPr, 'descr')?.trim();
    final title = XmlNav.attr(cNvPr, 'title')?.trim();
    final parts = <String>[];
    if (title != null && title.isNotEmpty) parts.add(title);
    if (descr != null && descr.isNotEmpty && !parts.contains(descr)) parts.add(descr);
    return parts.isEmpty ? null : parts.join(' — ');
  }

  static List<String> _extractChartOrDiagramTexts(String? xmlText) {
    if (xmlText == null || xmlText.trim().isEmpty) return const [];
    try {
      final doc = XmlDocument.parse(xmlText);
      final texts = <String>[];
      final seen = <String>{};
      for (final el in doc.rootElement.descendants.whereType<XmlElement>()) {
        final local = el.name.local;
        if (local == 't' || local == 'v') {
          final text = el.innerText.trim();
          if (text.isNotEmpty && seen.add(text)) {
            texts.add(text);
          }
        }
      }
      return texts;
    } catch (_) {
      return const [];
    }
  }

  static List<String> _resolveOrderedSlidePaths(SafeZipArchive zip, {String? locator}) {
    final presentationXml = zip.readUtf8('ppt/presentation.xml');
    final rels = XmlNav.parseRelationships(zip.readUtf8('ppt/_rels/presentation.xml.rels'));

    final ordered = <String>[];
    if (presentationXml != null && presentationXml.trim().isEmpty == false) {
      final XmlDocument presDoc;
      try {
        presDoc = XmlDocument.parse(presentationXml);
      } catch (e) {
        throw DocumentParseException('PPTX presentation.xml is malformed.', locator: locator, format: 'pptx', cause: e);
      }

      for (final sldId in XmlNav.allDescendants(presDoc.rootElement, 'sldId')) {
        final rId = XmlNav.attr(sldId, 'id');
        if (rId == null || !rels.containsKey(rId)) continue;
        final resolved = SafeZipArchive.resolveRelativePath('ppt/presentation.xml', rels[rId]!.target);
        if (resolved != null && zip.containsPath(resolved)) {
          ordered.add(resolved);
        }
      }
    }

    if (ordered.isNotEmpty) return ordered;

    // Fallback: natural sort of `ppt/slides/slide*.xml`.
    final fallback = zip.paths.where((p) {
      final lower = p.toLowerCase();
      return lower.startsWith('ppt/slides/slide') && lower.endsWith('.xml');
    }).toList()..sort(_naturalPathCompare);
    return fallback;
  }

  static String? _resolveNotesPath(SafeZipArchive zip, String slidePath) {
    final lastSlash = slidePath.lastIndexOf('/');
    final dir = lastSlash >= 0 ? slidePath.substring(0, lastSlash) : '';
    final fileName = lastSlash >= 0 ? slidePath.substring(lastSlash + 1) : slidePath;
    final relsPath = dir.isEmpty ? '_rels/$fileName.rels' : '$dir/_rels/$fileName.rels';
    final rels = XmlNav.parseRelationships(zip.readUtf8(relsPath));
    for (final entry in rels.values) {
      final lowerType = entry.type.toLowerCase();
      final lowerTarget = entry.target.toLowerCase();
      if (lowerType.endsWith('/notesslide') || lowerTarget.contains('notesslide')) {
        final resolved = SafeZipArchive.resolveRelativePath(slidePath, entry.target);
        if (resolved != null && zip.containsPath(resolved)) {
          return resolved;
        }
      }
    }
    return null;
  }

  static List<String> _extractSpeakerNotes(String notesXml) {
    try {
      final doc = XmlDocument.parse(notesXml);
      final spTree = XmlNav.firstDescendant(doc.rootElement, 'spTree');
      if (spTree == null) return const [];
      final notes = <String>[];
      for (final sp in XmlNav.allDescendants(spTree, 'sp')) {
        final phType = _placeholderType(sp);
        if (phType == 'sldImg' || phType == 'sldNum' || phType == 'hdr' || phType == 'ftr' || phType == 'dt') {
          continue;
        }
        final txBody = XmlNav.directChild(sp, 'txBody');
        if (txBody == null) continue;
        for (final para in _extractTextBodyParagraphs(txBody)) {
          notes.add(para.text);
        }
      }
      return notes;
    } catch (_) {
      return const [];
    }
  }

  static PptxSlideTable? _parseSlideTable(
    XmlElement tblEl, {
    required int slideNumber,
    required int tableIndex,
    required StringBuffer rawBuffer,
  }) {
    final rows = <PptxSlideTableRow>[];
    var maxCols = 0;
    int? tableStart;
    var tableEnd = rawBuffer.length;
    var rowIdx = 0;

    for (final trEl in XmlNav.directChildren(tblEl, 'tr')) {
      final cells = <String>[];
      for (final tcEl in XmlNav.directChildren(trEl, 'tc')) {
        final txBody = XmlNav.directChild(tcEl, 'txBody');
        if (txBody == null) {
          cells.add('');
          continue;
        }
        final cellLines = _extractTextBodyParagraphs(txBody).map((p) => p.text).toList();
        cells.add(cellLines.join(' '));
      }
      if (cells.isEmpty || cells.every((c) => c.trim().isEmpty)) continue;
      if (cells.length > maxCols) maxCols = cells.length;

      final rowText = cells.map((c) => c.replaceAll('\n', ' ').trim()).join(' | ');
      if (rawBuffer.isNotEmpty) {
        rawBuffer.write(rows.isEmpty ? '\n\n' : '\n');
      }
      final start = rawBuffer.length;
      rawBuffer.write(rowText);
      final end = rawBuffer.length;
      tableStart ??= start;
      tableEnd = end;

      rows.add(
        PptxSlideTableRow(
          id: 's-$slideNumber-t-$tableIndex-r-$rowIdx',
          rowIndex: rowIdx,
          cells: cells,
          rowText: rowText,
          startOffset: start,
          endOffset: end,
        ),
      );
      rowIdx += 1;
    }

    if (rows.isEmpty) return null;
    return PptxSlideTable(
      id: 's-$slideNumber-t-$tableIndex',
      tableIndex: tableIndex,
      rows: rows,
      columnCount: maxCols,
      startOffset: tableStart ?? 0,
      endOffset: tableEnd,
    );
  }

  static String? _placeholderType(XmlElement spEl) {
    final nvSpPr = XmlNav.directChild(spEl, 'nvSpPr');
    final nvPr = nvSpPr != null ? XmlNav.directChild(nvSpPr, 'nvPr') : null;
    final ph = nvPr != null ? XmlNav.directChild(nvPr, 'ph') : null;
    return ph != null ? XmlNav.attr(ph, 'type') : null;
  }

  static bool _isChromePlaceholder(String? phType) => phType == 'sldNum' || phType == 'dt' || phType == 'ftr' || phType == 'hdr';

  static List<({String text, bool isListItem, int indentLevel})> _extractTextBodyParagraphs(XmlElement txBody) {
    final results = <({String text, bool isListItem, int indentLevel})>[];
    for (final pEl in XmlNav.directChildren(txBody, 'p')) {
      final pPr = XmlNav.directChild(pEl, 'pPr');
      var indentLevel = 0;
      var isListItem = false;
      if (pPr != null) {
        indentLevel = (int.tryParse(XmlNav.attr(pPr, 'lvl') ?? '') ?? 0).clamp(0, 6);
        final hasBuNone = XmlNav.directChild(pPr, 'buNone') != null;
        final hasBullet = XmlNav.directChild(pPr, 'buChar') != null || XmlNav.directChild(pPr, 'buAutoNum') != null || indentLevel > 0;
        isListItem = !hasBuNone && hasBullet;
      }

      final buf = StringBuffer();
      for (final child in pEl.children.whereType<XmlElement>()) {
        final local = child.name.local;
        if (local == 'r') {
          final tEl = XmlNav.directChild(child, 't');
          if (tEl != null) buf.write(tEl.innerText);
        } else if (local == 'br') {
          buf.write('\n');
        } else if (local == 'fld') {
          final fldType = (XmlNav.attr(child, 'type') ?? '').toLowerCase();
          if (fldType.contains('slidenum')) continue;
          final tEl = XmlNav.directChild(child, 't');
          if (tEl != null) buf.write(tEl.innerText);
        }
      }

      final text = buf.toString().trim();
      if (text.isNotEmpty) {
        results.add((text: text, isListItem: isListItem, indentLevel: indentLevel));
      }
    }
    return results;
  }

  static int _naturalPathCompare(String a, String b) {
    final na = int.tryParse(RegExp(r'(\d+)').firstMatch(a)?.group(1) ?? '');
    final nb = int.tryParse(RegExp(r'(\d+)').firstMatch(b)?.group(1) ?? '');
    if (na != null && nb != null && na != nb) return na.compareTo(nb);
    return a.compareTo(b);
  }

  static String _extensionOf(String fileName) {
    final dot = fileName.lastIndexOf('.');
    if (dot <= 0 || dot == fileName.length - 1) return '';
    return fileName.substring(dot + 1).toLowerCase();
  }
}
