import 'dart:convert';

import 'package:folio_agent/data/database/daos/chunks_dao.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/platform/i_ocr_engine.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/services/search/keyword/excerpt_builder.dart';
import 'package:folio_agent/services/search/keyword/fts_query_builder.dart';

/// SQLite FTS5 keyword search engine with weighted BM25 ranking, exact phrases,
/// prefix/identifier support, filename boosting, folder/type filtering,
/// multi-passage document grouping, and exact source-anchor
/// refinement.
class FtsKeywordSearchEngine implements IKeywordSearchEngine {
  static const int _maxHitsPerDocument = 5;
  static const double _filenameBoost = 12.0;
  static const double _headingBoost = 3.0;

  final ChunksDao _chunksDao;
  final FtsQueryBuilder _queryBuilder;
  final ExcerptBuilder _excerptBuilder;

  const FtsKeywordSearchEngine({
    required ChunksDao chunksDao,
    FtsQueryBuilder queryBuilder = const FtsQueryBuilder(),
    ExcerptBuilder excerptBuilder = const ExcerptBuilder(),
  }) : _chunksDao = chunksDao,
       _queryBuilder = queryBuilder,
       _excerptBuilder = excerptBuilder;

  @override
  Future<SearchResultSet> search(SearchQuery query) async {
    final stopwatch = Stopwatch()..start();
    final dsl = SearchQueryDslParser.parse(query.rawText);
    final filter = query.filter.mergeWithDsl(dsl);
    final parsed = _queryBuilder.parse(dsl.freeText, excludedTerms: filter.excludedTerms);

    if (parsed.isEmpty && !filter.hasActiveFilters) {
      stopwatch.stop();
      return SearchResultSet(query: query, hits: const [], groups: const [], totalMatches: 0, elapsed: stopwatch.elapsed);
    }

    final subfolderPaths = {for (final sub in filter.subfolderFilters) (folderId: sub.folderId, relativePath: sub.normalizedPath)};

    // Filter-only DSL query (e.g. `type:cs size:>10kb after:2026-01-01 tag:research has:notes`).
    if (parsed.isEmpty) {
      final rows = await _chunksDao.searchDocumentsByFilterOnly(
        folderIds: filter.folderIds,
        subfolderPaths: subfolderPaths,
        folderNameQueries: filter.folderNameQueries,
        fileExtensions: filter.fileTypes,
        tagQueries: filter.tags,
        collectionQueries: filter.collections,
        hasFlags: filter.hasFlags,
        modifiedAfter: filter.modifiedAfter,
        modifiedBefore: filter.modifiedBefore,
        minFileSizeBytes: filter.minFileSizeBytes,
        maxFileSizeBytes: filter.maxFileSizeBytes,
        limit: filter.limit * 2,
      );

      final hits = <SearchHit>[];
      for (final row in rows) {
        final previewSource = (row.firstChunkText != null && row.firstChunkText!.trim().isNotEmpty)
            ? row.firstChunkText!
            : row.relativePath;
        if (filter.containsExcludedTerm(row.fileName) || filter.containsExcludedTerm(previewSource)) {
          continue;
        }
        final excerptResult = _excerptBuilder.buildExcerpt(previewSource, const []);
        final anchor = row.firstChunkId != null
            ? SourceAnchor.fromChunkMetadata(
                startOffset: row.firstChunkStartOffset,
                endOffset: row.firstChunkEndOffset,
                pageNumber: row.firstChunkPageNumber,
                heading: row.firstChunkHeading,
                locationMetadataJson: row.firstChunkLocationMetadata,
              )
            : const SourceAnchor();
        hits.add(
          SearchHit(
            chunkId: row.firstChunkId,
            documentId: row.documentId,
            folderId: row.folderId,
            folderName: row.folderName,
            locator: DocumentLocator.fromStored(rawValue: row.documentLocator, kindKey: row.locatorKind, rootTreeUri: row.rootTreeUri),
            fileName: row.fileName,
            relativePath: row.relativePath,
            mimeType: row.mimeType,
            fileSize: row.fileSize,
            lastModified: row.lastModified,
            heading: row.firstChunkHeading,
            excerpt: excerptResult.excerpt,
            highlightSpans: excerptResult.spans,
            matchedTerms: const [],
            anchor: anchor,
            score: 1.0,
            matchedFilename: false,
          ),
        );
      }

      final allGroups = SearchDocumentGroup.groupHits(hits);
      _sortGroups(allGroups, filter.sortOrder == SearchSortOrder.relevance ? SearchSortOrder.lastModifiedDesc : filter.sortOrder);
      final limitedGroups = allGroups.length > filter.limit ? allGroups.sublist(0, filter.limit) : allGroups;
      final flatOrderedHits = <SearchHit>[for (final g in limitedGroups) ...g.passages];
      stopwatch.stop();
      return SearchResultSet(
        query: query,
        hits: flatOrderedHits,
        groups: limitedGroups,
        totalMatches: allGroups.length,
        elapsed: stopwatch.elapsed,
      );
    }

    final fetchLimit = (filter.limit * 6).clamp(80, 500);

    // Run FTS5 chunk query and filename query concurrently against SQLite WAL.
    final results = await Future.wait<Object>([
      _chunksDao.searchFtsJoined(
        parsed.ftsMatchExpression!,
        folderIds: filter.folderIds,
        subfolderPaths: subfolderPaths,
        folderNameQueries: filter.folderNameQueries,
        fileExtensions: filter.fileTypes,
        tagQueries: filter.tags,
        collectionQueries: filter.collections,
        hasFlags: filter.hasFlags,
        modifiedAfter: filter.modifiedAfter,
        modifiedBefore: filter.modifiedBefore,
        minFileSizeBytes: filter.minFileSizeBytes,
        maxFileSizeBytes: filter.maxFileSizeBytes,
        limit: fetchLimit,
      ),
      _chunksDao.searchDocumentsByFilename(
        parsed.allMatchTerms,
        folderIds: filter.folderIds,
        subfolderPaths: subfolderPaths,
        folderNameQueries: filter.folderNameQueries,
        fileExtensions: filter.fileTypes,
        tagQueries: filter.tags,
        collectionQueries: filter.collections,
        hasFlags: filter.hasFlags,
        modifiedAfter: filter.modifiedAfter,
        modifiedBefore: filter.modifiedBefore,
        minFileSizeBytes: filter.minFileSizeBytes,
        maxFileSizeBytes: filter.maxFileSizeBytes,
        limit: filter.limit,
      ),
    ]);

    final ftsRows = results[0] as List<FtsJoinedChunkRow>;
    final filenameRows = results[1] as List<FilenameSearchMatchRow>;
    final filenameMatchIds = {for (final row in filenameRows) row.documentId};

    final hits = <SearchHit>[];
    final hitsPerDocCount = <String, int>{};
    final seenDocExcerptKeys = <String>{};

    for (final row in ftsRows) {
      if (filter.containsExcludedTerm(row.fileName) || filter.containsExcludedTerm(row.extractedText)) {
        continue;
      }
      final currentCount = hitsPerDocCount[row.documentId] ?? 0;
      if (currentCount >= _maxHitsPerDocument) continue;

      final matchedFilename = filenameMatchIds.contains(row.documentId);
      final excerptResult = _excerptBuilder.buildExcerpt(row.extractedText, parsed.highlightNeedles);

      final headingMatched = row.heading != null && _excerptBuilder.findMatchSpans(row.heading!, parsed.highlightNeedles).isNotEmpty;

      // SQLite FTS5 bm25() returns negative scores where more negative == better match.
      var score = -row.bm25Rank;
      if (score <= 0) score = 0.01;
      if (headingMatched) score += _headingBoost;
      if (matchedFilename) score += _filenameBoost;

      final baseAnchor = SourceAnchor.fromChunkMetadata(
        startOffset: row.startOffset,
        endOffset: row.endOffset,
        pageNumber: row.pageNumber,
        heading: row.heading,
        locationMetadataJson: row.locationMetadata,
      );

      final refinedAnchor = _refineAnchor(
        base: baseAnchor,
        chunkText: row.extractedText,
        locationMetadataJson: row.locationMetadata,
        firstMatchOffset: excerptResult.firstMatchOffset,
        firstMatchLength: excerptResult.firstMatchLength,
        matchedTerms: parsed.highlightNeedles,
      );

      // Deduplicate identical passage excerpts pointing to the same anchor on the same doc.
      final dedupKey = '${row.documentId}|${refinedAnchor.displayLabel}|${excerptResult.excerpt.trim()}';
      if (!seenDocExcerptKeys.add(dedupKey)) continue;

      hits.add(
        SearchHit(
          chunkId: row.chunkId,
          documentId: row.documentId,
          folderId: row.folderId,
          folderName: row.folderName,
          locator: DocumentLocator.fromStored(rawValue: row.documentLocator, kindKey: row.locatorKind, rootTreeUri: row.rootTreeUri),
          fileName: row.fileName,
          relativePath: row.relativePath,
          mimeType: row.mimeType,
          fileSize: row.fileSize,
          lastModified: row.lastModified,
          heading: refinedAnchor.heading ?? row.heading,
          excerpt: excerptResult.excerpt,
          highlightSpans: excerptResult.spans,
          matchedTerms: parsed.highlightNeedles,
          anchor: refinedAnchor,
          score: score,
          matchedFilename: matchedFilename,
        ),
      );
      hitsPerDocCount[row.documentId] = currentCount + 1;
    }

    // Add documents matched by filename whose body chunks were not already returned.
    for (final row in filenameRows) {
      if (hitsPerDocCount.containsKey(row.documentId)) continue;

      final previewSource = (row.firstChunkText != null && row.firstChunkText!.trim().isNotEmpty) ? row.firstChunkText! : row.relativePath;
      if (filter.containsExcludedTerm(row.fileName) || filter.containsExcludedTerm(previewSource)) {
        continue;
      }
      final excerptResult = _excerptBuilder.buildExcerpt(previewSource, parsed.highlightNeedles);

      final anchor = row.firstChunkId != null
          ? SourceAnchor.fromChunkMetadata(
              startOffset: row.firstChunkStartOffset,
              endOffset: row.firstChunkEndOffset,
              pageNumber: row.firstChunkPageNumber,
              heading: row.firstChunkHeading,
              locationMetadataJson: row.firstChunkLocationMetadata,
            )
          : const SourceAnchor();

      final exactNameMatch = row.fileName.toLowerCase() == dsl.freeText.trim().toLowerCase();
      final filenameScore = exactNameMatch ? (_filenameBoost + 8.0) : _filenameBoost;

      hits.add(
        SearchHit(
          chunkId: row.firstChunkId,
          documentId: row.documentId,
          folderId: row.folderId,
          folderName: row.folderName,
          locator: DocumentLocator.fromStored(rawValue: row.documentLocator, kindKey: row.locatorKind, rootTreeUri: row.rootTreeUri),
          fileName: row.fileName,
          relativePath: row.relativePath,
          mimeType: row.mimeType,
          fileSize: row.fileSize,
          lastModified: row.lastModified,
          heading: row.firstChunkHeading,
          excerpt: excerptResult.excerpt,
          highlightSpans: excerptResult.spans,
          matchedTerms: parsed.highlightNeedles,
          anchor: anchor,
          score: filenameScore,
          matchedFilename: true,
        ),
      );
      hitsPerDocCount[row.documentId] = 1;
    }

    // Group passages by document, sort groups by requested sort order, and cap by filter.limit.
    final allGroups = SearchDocumentGroup.groupHits(hits);
    _sortGroups(allGroups, filter.sortOrder);

    final limitedGroups = allGroups.length > filter.limit ? allGroups.sublist(0, filter.limit) : allGroups;
    final flatOrderedHits = <SearchHit>[for (final group in limitedGroups) ...group.passages];
    final totalMatches = allGroups.length;

    stopwatch.stop();
    return SearchResultSet(
      query: query,
      hits: flatOrderedHits,
      groups: limitedGroups,
      totalMatches: totalMatches,
      elapsed: stopwatch.elapsed,
    );
  }

  /// Refines chunk-level anchors down to exact matched line, DOCX/PPTX/EPUB
  /// paragraph/table row, CSV/XLSX sheet/row/column coordinates, or pinpoint
  /// OCR word bounding boxes so tapping a search result jumps straight to the
  /// match.
  static SourceAnchor _refineAnchor({
    required SourceAnchor base,
    required String chunkText,
    required String? locationMetadataJson,
    required int? firstMatchOffset,
    required int? firstMatchLength,
    required List<String> matchedTerms,
  }) {
    Map<String, dynamic>? meta;
    if (locationMetadataJson != null && locationMetadataJson.isNotEmpty) {
      try {
        final decoded = jsonDecode(locationMetadataJson);
        if (decoded is Map<String, dynamic>) {
          meta = decoded;
        }
      } catch (_) {
        meta = null;
      }
    }

    // Refine OCR word highlight bounding boxes when word-level coordinates were persisted.
    final refinedOcrBoxes = _matchOcrHighlightBoxes(base: base, meta: meta, matchedTerms: matchedTerms);

    if (firstMatchOffset == null || firstMatchOffset < 0 || firstMatchOffset >= chunkText.length) {
      if (identical(refinedOcrBoxes, base.ocrHighlightBoxes)) return base;
      return _copyAnchor(base, ocrHighlightBoxes: refinedOcrBoxes);
    }

    // Multi-paragraph/table chunk (DOCX, PPTX, EPUB): pinpoint the exact paragraph
    // or table row containing `firstMatchOffset` via persisted relative offsets.
    if (meta != null && meta['paragraphs'] is List) {
      final rawParagraphs = meta['paragraphs'] as List;
      Map<String, dynamic>? matchedPara;
      for (final item in rawParagraphs) {
        if (item is! Map<String, dynamic>) continue;
        final offset = (item['offset'] as num?)?.toInt() ?? 0;
        if (offset <= firstMatchOffset) {
          matchedPara = item;
        } else {
          break;
        }
      }
      if (matchedPara != null) {
        final refinedStart = base.startOffset != null ? base.startOffset! + firstMatchOffset : null;
        final refinedEnd = (refinedStart != null && firstMatchLength != null)
            ? (base.endOffset != null
                  ? (refinedStart + firstMatchLength).clamp(refinedStart, base.endOffset!)
                  : refinedStart + firstMatchLength)
            : base.endOffset;
        return _copyAnchor(
          base,
          startOffset: refinedStart ?? base.startOffset,
          endOffset: refinedEnd ?? base.endOffset,
          heading: (matchedPara['heading'] as String?) ?? base.heading,
          paragraphId: (matchedPara['id'] as String?) ?? base.paragraphId,
          paragraphIndex: (matchedPara['paragraphIndex'] as num?)?.toInt() ?? base.paragraphIndex,
          tableIndex: (matchedPara['tableIndex'] as num?)?.toInt() ?? base.tableIndex,
          rowStart: (matchedPara['rowIndex'] as num?)?.toInt() ?? base.rowStart,
          rowEnd: (matchedPara['rowIndex'] as num?)?.toInt() ?? base.rowEnd,
          slideSection: (matchedPara['sectionType'] as String?) ?? base.slideSection,
          ocrHighlightBoxes: refinedOcrBoxes,
        );
      }
    }

    // Count newlines preceding the matched position inside this chunk.
    var lineOffset = 0;
    var lineStartIdx = 0;
    for (var i = 0; i < firstMatchOffset; i++) {
      if (chunkText.codeUnitAt(i) == 0x0A) {
        lineOffset += 1;
        lineStartIdx = i + 1;
      }
    }

    // CSV / XLSX chunk: 1 line == 1 spreadsheet data row (`Header: Value | Header2: Value2`).
    if (base.rowStart != null && base.tableIndex == null && base.paragraphId == null) {
      final exactRow = base.rowStart! + lineOffset;
      final lineEndIdx = chunkText.indexOf('\n', lineStartIdx);
      final rowLine = lineEndIdx == -1 ? chunkText.substring(lineStartIdx) : chunkText.substring(lineStartIdx, lineEndIdx);
      final posInRowLine = firstMatchOffset - lineStartIdx;

      var segmentIndex = 0;
      var segStart = 0;
      var segEnd = rowLine.length;
      while (true) {
        final sep = rowLine.indexOf(' | ', segStart);
        if (sep == -1 || posInRowLine < sep) {
          segEnd = sep == -1 ? rowLine.length : sep;
          break;
        }
        segmentIndex += 1;
        segStart = sep + 3;
      }

      var colIndex = segmentIndex;
      final segment = rowLine.substring(segStart, segEnd);
      final colonIdx = segment.indexOf(': ');
      if (colonIdx > 0 && meta != null && meta['headers'] is List) {
        final headerName = segment.substring(0, colonIdx).trim();
        final headers = (meta['headers'] as List).map((e) => '$e'.trim()).toList();
        final headerIdx = headers.indexOf(headerName);
        if (headerIdx >= 0) {
          colIndex = headerIdx;
        }
      }

      return _copyAnchor(
        base,
        lineStart: base.lineStart != null ? base.lineStart! + lineOffset : null,
        lineEnd: base.lineStart != null ? base.lineStart! + lineOffset : base.lineEnd,
        rowStart: exactRow,
        rowEnd: exactRow,
        columnIndex: colIndex,
        ocrHighlightBoxes: refinedOcrBoxes,
      );
    }

    // Plain-text / Markdown / PDF / OCR / single-paragraph chunk: compute refined offset & line.
    final refinedStart = base.startOffset != null ? base.startOffset! + firstMatchOffset : null;
    final refinedEnd = (refinedStart != null && firstMatchLength != null)
        ? (base.endOffset != null
              ? (refinedStart + firstMatchLength).clamp(refinedStart, base.endOffset!)
              : refinedStart + firstMatchLength)
        : base.endOffset;
    final refinedLine = base.lineStart != null ? base.lineStart! + lineOffset : null;

    return _copyAnchor(
      base,
      startOffset: refinedStart ?? base.startOffset,
      endOffset: refinedEnd ?? base.endOffset,
      lineStart: refinedLine ?? base.lineStart,
      lineEnd: refinedLine ?? base.lineEnd,
      ocrHighlightBoxes: refinedOcrBoxes,
    );
  }

  static List<OcrBoundingBox> _matchOcrHighlightBoxes({
    required SourceAnchor base,
    required Map<String, dynamic>? meta,
    required List<String> matchedTerms,
  }) {
    if (!base.isOcr || meta == null || matchedTerms.isEmpty) {
      return base.ocrHighlightBoxes;
    }
    final rawWords = meta['ocrWords'];
    if (rawWords is! List || rawWords.isEmpty) {
      return base.ocrHighlightBoxes;
    }

    final needles = <String>[];
    for (final term in matchedTerms) {
      for (final token in term.toLowerCase().split(RegExp(r'\s+'))) {
        final cleaned = token.replaceAll(RegExp(r'''^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$''', unicode: true), '');
        if (cleaned.isNotEmpty && !needles.contains(cleaned)) {
          needles.add(cleaned);
        }
      }
    }
    if (needles.isEmpty) return base.ocrHighlightBoxes;

    final matched = <OcrBoundingBox>[];
    for (final raw in rawWords) {
      final word = OcrWordBox.fromJson(raw);
      if (word == null) continue;
      final normalizedWord = word.text.toLowerCase().replaceAll(RegExp(r'''^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$''', unicode: true), '');
      if (normalizedWord.isEmpty) continue;
      final hitsTerm = needles.any((n) => normalizedWord == n || normalizedWord.contains(n));
      if (hitsTerm) {
        matched.add(word.boundingBox);
      }
    }

    if (matched.isEmpty) return base.ocrHighlightBoxes;
    return List.unmodifiable(matched);
  }

  static SourceAnchor _copyAnchor(
    SourceAnchor base, {
    int? startOffset,
    int? endOffset,
    int? lineStart,
    int? lineEnd,
    String? heading,
    String? paragraphId,
    int? paragraphIndex,
    int? tableIndex,
    int? rowStart,
    int? rowEnd,
    int? columnIndex,
    String? slideSection,
    List<OcrBoundingBox>? ocrHighlightBoxes,
  }) {
    return SourceAnchor(
      startOffset: startOffset ?? base.startOffset,
      endOffset: endOffset ?? base.endOffset,
      pageNumber: base.pageNumber,
      lineStart: lineStart ?? base.lineStart,
      lineEnd: lineEnd ?? base.lineEnd,
      heading: heading ?? base.heading,
      sectionAnchor: base.sectionAnchor,
      paragraphId: paragraphId ?? base.paragraphId,
      paragraphIndex: paragraphIndex ?? base.paragraphIndex,
      tableIndex: tableIndex ?? base.tableIndex,
      rowStart: rowStart ?? base.rowStart,
      rowEnd: rowEnd ?? base.rowEnd,
      columnIndex: columnIndex ?? base.columnIndex,
      sheetIndex: base.sheetIndex,
      sheetName: base.sheetName,
      slideNumber: base.slideNumber,
      slideSection: slideSection ?? base.slideSection,
      chapterIndex: base.chapterIndex,
      chapterTitle: base.chapterTitle,
      isOcr: base.isOcr,
      ocrBbox: base.ocrBbox,
      ocrHighlightBoxes: ocrHighlightBoxes ?? base.ocrHighlightBoxes,
      imageWidth: base.imageWidth,
      imageHeight: base.imageHeight,
    );
  }

  static void _sortGroups(List<SearchDocumentGroup> groups, SearchSortOrder order) {
    if (groups.length <= 1) return;
    switch (order) {
      case SearchSortOrder.relevance:
        groups.sort((a, b) {
          final cmp = b.topScore.compareTo(a.topScore);
          return cmp != 0 ? cmp : b.lastModified.compareTo(a.lastModified);
        });
      case SearchSortOrder.lastModifiedDesc:
        groups.sort((a, b) {
          final cmp = b.lastModified.compareTo(a.lastModified);
          return cmp != 0 ? cmp : b.topScore.compareTo(a.topScore);
        });
      case SearchSortOrder.fileNameAsc:
        groups.sort((a, b) {
          final cmp = a.fileName.toLowerCase().compareTo(b.fileName.toLowerCase());
          return cmp != 0 ? cmp : b.topScore.compareTo(a.topScore);
        });
    }
  }
}
