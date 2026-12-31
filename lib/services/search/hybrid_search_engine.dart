import 'dart:async';
import 'dart:math' as math;

import 'package:folio_agent/data/database/daos/chunks_dao.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:folio_agent/services/search/keyword/excerpt_builder.dart';
import 'package:folio_agent/services/search/keyword/fts_query_builder.dart';
import 'package:folio_agent/services/search/onnx/onnx_embedding_provider.dart';

/// Unified offline Keyword + Semantic + Hybrid search engine.
///
/// - `Keyword`: SQLite FTS5 BM25 + filename boost + anchor refinement.
/// - `Semantic`: Local ONNX query embedding + pre-filtered quantized SIMD cosine lookup.
/// - `Hybrid`: Parallel FTS5 + semantic retrieval fused via configurable weighted
/// Reciprocal Rank Fusion (RRF), near-duplicate passage suppression, and optional
/// local cross-encoder reranking (`ModelRole.reranker`).
///
/// Works 100% offline with zero conversational LLM configured, and falls back
/// gracefully to offline keyword search whenever no embedding model is installed.
class HybridSearchEngine implements IHybridSearchEngine {
  static const int _maxPassagesPerDocument = 5;

  final IKeywordSearchEngine _keywordEngine;
  final ChunksDao _chunksDao;
  final IVectorIndex _vectorIndex;
  final FutureOr<IEmbeddingProvider?> Function() _embeddingProviderResolver;
  final FutureOr<IRerankerProvider?> Function()? _rerankerProviderResolver;
  final FtsQueryBuilder _queryBuilder;
  final ExcerptBuilder _excerptBuilder;

  HybridSearchEngine({
    required IKeywordSearchEngine keywordEngine,
    required ChunksDao chunksDao,
    required IVectorIndex vectorIndex,
    required FutureOr<IEmbeddingProvider?> Function() embeddingProviderResolver,
    FutureOr<IRerankerProvider?> Function()? rerankerProviderResolver,
    FtsQueryBuilder queryBuilder = const FtsQueryBuilder(),
    ExcerptBuilder excerptBuilder = const ExcerptBuilder(),
  }) : _keywordEngine = keywordEngine,
       _chunksDao = chunksDao,
       _vectorIndex = vectorIndex,
       _embeddingProviderResolver = embeddingProviderResolver,
       _rerankerProviderResolver = rerankerProviderResolver,
       _queryBuilder = queryBuilder,
       _excerptBuilder = excerptBuilder;

  @override
  Future<SearchResultSet> search(SearchQuery query, {SearchRankingConfig? rankingConfig, EmbeddingCancellationToken? cancelToken}) async {
    final stopwatch = Stopwatch()..start();
    final config = rankingConfig ?? SearchRankingConfig(preferredMode: query.mode);

    if (cancelToken?.isCancelled ?? false) {
      throw const EmbeddingCancelledException();
    }

    if (query.isEmpty) {
      stopwatch.stop();
      return SearchResultSet(
        query: query,
        hits: const [],
        groups: const [],
        totalMatches: 0,
        elapsed: stopwatch.elapsed,
        executedMode: query.mode,
      );
    }

    final dsl = SearchQueryDslParser.parse(query.rawText);
    final effectiveFilter = query.filter.mergeWithDsl(dsl);

    // Filter-only queries (e.g. `type:cs size:>10kb`) or Keyword mode run directly via FTS/SQL.
    if (query.mode == SearchMode.keyword || dsl.semanticQueryText.trim().isEmpty) {
      final kw = await _keywordEngine.search(query);
      if (cancelToken?.isCancelled ?? false) {
        throw const EmbeddingCancelledException();
      }
      stopwatch.stop();
      return SearchResultSet(
        query: query,
        hits: kw.hits,
        groups: kw.groups,
        totalMatches: kw.totalMatches,
        elapsed: stopwatch.elapsed,
        executedMode: SearchMode.keyword,
      );
    }

    final embeddingProvider = await _embeddingProviderResolver();
    if (cancelToken?.isCancelled ?? false) {
      throw const EmbeddingCancelledException();
    }
    if (embeddingProvider == null || !embeddingProvider.isReady) {
      final fallback = await _keywordEngine.search(query.copyWith(mode: SearchMode.keyword));
      stopwatch.stop();
      final notice = query.mode == SearchMode.semantic
          ? 'No local embedding model is active. Showing offline keyword results — install an embedding model in Models to enable semantic search.'
          : 'Showing offline keyword results — install a local embedding model in Models to enable hybrid semantic ranking.';
      return SearchResultSet(
        query: query,
        hits: fallback.hits,
        groups: fallback.groups,
        totalMatches: fallback.totalMatches,
        elapsed: stopwatch.elapsed,
        executedMode: SearchMode.keyword,
        fallbackNotice: notice,
      );
    }

    final poolSize = math.max(config.profile.candidatePoolSize, query.filter.limit * 3);
    final expandedQuery = query.copyWith(filter: query.filter.copyWith(limit: poolSize));

    try {
      if (query.mode == SearchMode.semantic) {
        return await _runSemanticSearch(
          query: query,
          dsl: dsl,
          effectiveFilter: effectiveFilter,
          provider: embeddingProvider,
          config: config,
          poolSize: poolSize,
          stopwatch: stopwatch,
          cancelToken: cancelToken,
        );
      }

      return await _runHybridSearch(
        query: query,
        dsl: dsl,
        effectiveFilter: effectiveFilter,
        expandedKeywordQuery: expandedQuery,
        provider: embeddingProvider,
        config: config,
        poolSize: poolSize,
        stopwatch: stopwatch,
        cancelToken: cancelToken,
      );
    } on EmbeddingCancelledException {
      rethrow;
    } catch (e, st) {
      if (cancelToken?.isCancelled ?? false) {
        throw const EmbeddingCancelledException();
      }
      Log.e('Semantic/hybrid search failed, falling back to offline keyword search', error: e, stackTrace: st);
      final fallback = await _keywordEngine.search(query.copyWith(mode: SearchMode.keyword));
      stopwatch.stop();
      return SearchResultSet(
        query: query,
        hits: fallback.hits,
        groups: fallback.groups,
        totalMatches: fallback.totalMatches,
        elapsed: stopwatch.elapsed,
        executedMode: SearchMode.keyword,
        fallbackNotice: 'Semantic inference was temporarily unavailable. Showing offline keyword results.',
      );
    }
  }

  Future<SearchResultSet> _runSemanticSearch({
    required SearchQuery query,
    required ParsedSearchDsl dsl,
    required SearchFilter effectiveFilter,
    required IEmbeddingProvider provider,
    required SearchRankingConfig config,
    required int poolSize,
    required Stopwatch stopwatch,
    EmbeddingCancellationToken? cancelToken,
  }) async {
    final semanticQueryText = dsl.semanticQueryText.trim();
    final queryVector = await provider.embedQuery(semanticQueryText, cancelToken: cancelToken);
    if (cancelToken?.isCancelled ?? false) throw const EmbeddingCancelledException();
    final needsPostFilter =
        effectiveFilter.subfolderFilters.isNotEmpty ||
        effectiveFilter.folderNameQueries.isNotEmpty ||
        effectiveFilter.hasSizeFilters ||
        effectiveFilter.excludedTerms.isNotEmpty;
    final candidates = await _vectorIndex.search(
      queryVector: queryVector,
      embeddingModelId: provider.modelId,
      folderIds: effectiveFilter.effectiveFolderIds,
      fileTypes: effectiveFilter.fileTypes,
      modifiedAfterEpochSec: effectiveFilter.modifiedAfter != null
          ? effectiveFilter.modifiedAfter!.toUtc().millisecondsSinceEpoch ~/ 1000
          : null,
      modifiedBeforeEpochSec: effectiveFilter.modifiedBefore != null
          ? effectiveFilter.modifiedBefore!.toUtc().millisecondsSinceEpoch ~/ 1000
          : null,
      tagIds: effectiveFilter.tags,
      collectionIds: effectiveFilter.collections,
      requireAnnotation: effectiveFilter.hasAnnotationFilters,
      topK: needsPostFilter ? poolSize * 2 : poolSize,
      minSimilarity: config.minSemanticSimilarity,
    );
    if (cancelToken?.isCancelled ?? false) throw const EmbeddingCancelledException();

    if (candidates.isEmpty) {
      // Check if the active model simply hasn't embedded any chunks yet.
      await _vectorIndex.warmModel(provider.modelId);
      final fallbackCheck = await _vectorIndex.search(
        queryVector: queryVector,
        embeddingModelId: provider.modelId,
        topK: 1,
        minSimilarity: -1.0,
      );
      if (fallbackCheck.isEmpty) {
        final fallback = await _keywordEngine.search(query.copyWith(mode: SearchMode.keyword));
        stopwatch.stop();
        return SearchResultSet(
          query: query,
          hits: fallback.hits,
          groups: fallback.groups,
          totalMatches: fallback.totalMatches,
          elapsed: stopwatch.elapsed,
          executedMode: SearchMode.keyword,
          fallbackNotice:
              'No chunks are embedded for this model yet. Showing keyword results — run "Re-embed library" in Settings or Models.',
        );
      }

      stopwatch.stop();
      return SearchResultSet(
        query: query,
        hits: const [],
        groups: const [],
        totalMatches: 0,
        elapsed: stopwatch.elapsed,
        executedMode: SearchMode.semantic,
      );
    }

    final parsedNeedles = _queryBuilder.parse(dsl.freeText).highlightNeedles;
    final hydratedAll = await _hydrateSemanticCandidates(candidates: candidates, highlightNeedles: parsedNeedles);
    if (cancelToken?.isCancelled ?? false) throw const EmbeddingCancelledException();
    final hydrated = needsPostFilter
        ? [
            for (final hit in hydratedAll)
              if (_passesExtendedPostFilter(hit, effectiveFilter)) hit,
          ]
        : hydratedAll;
    final deduped = _suppressNearDuplicates(hydrated, threshold: config.nearDuplicateThreshold);

    final rerankOutcome = await _maybeRerank(queryText: semanticQueryText, hits: deduped, config: config, cancelToken: cancelToken);

    return _finalizeResultSet(
      query: query,
      hits: rerankOutcome.hits,
      executedMode: SearchMode.semantic,
      rerankerApplied: rerankOutcome.applied,
      stopwatch: stopwatch,
    );
  }

  Future<SearchResultSet> _runHybridSearch({
    required SearchQuery query,
    required ParsedSearchDsl dsl,
    required SearchFilter effectiveFilter,
    required SearchQuery expandedKeywordQuery,
    required IEmbeddingProvider provider,
    required SearchRankingConfig config,
    required int poolSize,
    required Stopwatch stopwatch,
    EmbeddingCancellationToken? cancelToken,
  }) async {
    // Run FTS5 keyword retrieval and local ONNX query embedding + vector scan concurrently.
    final semanticQueryText = dsl.semanticQueryText.trim();
    final needsPostFilter =
        effectiveFilter.subfolderFilters.isNotEmpty ||
        effectiveFilter.folderNameQueries.isNotEmpty ||
        effectiveFilter.hasSizeFilters ||
        effectiveFilter.excludedTerms.isNotEmpty;
    final keywordFuture = _keywordEngine.search(expandedKeywordQuery.copyWith(mode: SearchMode.keyword));
    final semanticFuture = () async {
      final queryVector = await provider.embedQuery(semanticQueryText, cancelToken: cancelToken);
      if (cancelToken?.isCancelled ?? false) throw const EmbeddingCancelledException();
      final matches = await _vectorIndex.search(
        queryVector: queryVector,
        embeddingModelId: provider.modelId,
        folderIds: effectiveFilter.effectiveFolderIds,
        fileTypes: effectiveFilter.fileTypes,
        modifiedAfterEpochSec: effectiveFilter.modifiedAfter != null
            ? effectiveFilter.modifiedAfter!.toUtc().millisecondsSinceEpoch ~/ 1000
            : null,
        modifiedBeforeEpochSec: effectiveFilter.modifiedBefore != null
            ? effectiveFilter.modifiedBefore!.toUtc().millisecondsSinceEpoch ~/ 1000
            : null,
        tagIds: effectiveFilter.tags,
        collectionIds: effectiveFilter.collections,
        requireAnnotation: effectiveFilter.hasAnnotationFilters,
        topK: needsPostFilter ? poolSize * 2 : poolSize,
        minSimilarity: config.minSemanticSimilarity,
      );
      return (queryVector: queryVector, candidates: matches);
    }();

    final keywordResult = await keywordFuture;
    final semanticOut = await semanticFuture;
    if (cancelToken?.isCancelled ?? false) throw const EmbeddingCancelledException();
    final semanticCandidates = semanticOut.candidates;

    if (semanticCandidates.isEmpty) {
      // Distinguish "no embeddings exist yet" from "nothing semantically matched" without re-embedding.
      final probe = await _vectorIndex.search(
        queryVector: semanticOut.queryVector,
        embeddingModelId: provider.modelId,
        topK: 1,
        minSimilarity: -1.0,
      );
      if (probe.isEmpty) {
        final kwTrimmed = _finalizeResultSet(
          query: query,
          hits: keywordResult.hits,
          executedMode: SearchMode.keyword,
          rerankerApplied: false,
          fallbackNotice:
              'No chunks are embedded for this model yet. Showing keyword results — run "Re-embed library" in Settings or Models.',
          stopwatch: stopwatch,
        );
        return kwTrimmed;
      }
    }

    // Hydrate semantic candidates that were not already returned by FTS5.
    final keywordByKey = <String, ({SearchHit hit, int rank})>{};
    for (var i = 0; i < keywordResult.hits.length; i++) {
      final hit = keywordResult.hits[i];
      final key = _hitFusionKey(hit);
      keywordByKey.putIfAbsent(key, () => (hit: hit, rank: i + 1));
    }

    final missingSemanticCandidates = [
      for (final c in semanticCandidates)
        if (!keywordByKey.containsKey('chunk:${c.chunkId}')) c,
    ];

    final parsedNeedles = _queryBuilder.parse(dsl.freeText).highlightNeedles;
    final hydratedSemanticAll = await _hydrateSemanticCandidates(candidates: missingSemanticCandidates, highlightNeedles: parsedNeedles);
    final hydratedSemantic = needsPostFilter
        ? [
            for (final hit in hydratedSemanticAll)
              if (_passesExtendedPostFilter(hit, effectiveFilter)) hit,
          ]
        : hydratedSemanticAll;
    final semanticHitByChunkId = {
      for (final hit in hydratedSemantic)
        if (hit.chunkId != null) hit.chunkId!: hit,
    };

    final semanticRankByKey = <String, ({int rank, double similarity})>{};
    for (var i = 0; i < semanticCandidates.length; i++) {
      final c = semanticCandidates[i];
      semanticRankByKey['chunk:${c.chunkId}'] = (rank: i + 1, similarity: c.similarity);
    }

    final allKeys = <String>{...keywordByKey.keys, ...semanticRankByKey.keys};
    final rrfK = config.rrfK.clamp(1, 500);
    final wKw = config.keywordWeight;
    final wSem = config.clampedSemanticWeight;

    final fused = <SearchHit>[];
    for (final key in allKeys) {
      final kwEntry = keywordByKey[key];
      final semEntry = semanticRankByKey[key];

      final SearchHit? baseHit;
      if (kwEntry != null) {
        baseHit = kwEntry.hit;
      } else {
        final chunkId = key.startsWith('chunk:') ? key.substring(6) : key;
        baseHit = semanticHitByChunkId[chunkId];
      }
      if (baseHit == null) continue;

      var rrfScore = 0.0;
      if (kwEntry != null) {
        rrfScore += wKw / (rrfK + kwEntry.rank);
      }
      if (semEntry != null) {
        rrfScore += wSem / (rrfK + semEntry.rank);
      }

      // Preserve slight boost for exact filename matches without overwhelming semantic evidence.
      if (baseHit.matchedFilename) {
        rrfScore += (wKw * 0.35) / (rrfK + 1);
      }

      final origin = (kwEntry != null && semEntry != null)
          ? SearchMatchOrigin.hybrid
          : (semEntry != null ? SearchMatchOrigin.semantic : SearchMatchOrigin.keyword);

      fused.add(baseHit.copyWith(score: rrfScore, matchOrigin: origin, reranked: false));
    }

    fused.sort((a, b) => b.score.compareTo(a.score));

    final deduped = _suppressNearDuplicates(fused, threshold: config.nearDuplicateThreshold);
    final rerankOutcome = await _maybeRerank(queryText: semanticQueryText, hits: deduped, config: config, cancelToken: cancelToken);

    return _finalizeResultSet(
      query: query,
      hits: rerankOutcome.hits,
      executedMode: SearchMode.hybrid,
      rerankerApplied: rerankOutcome.applied,
      stopwatch: stopwatch,
    );
  }

  static bool _passesExtendedPostFilter(SearchHit hit, SearchFilter filter) {
    if (!filter.matchesDocumentMetadata(
      folderId: hit.folderId,
      relativePath: hit.relativePath,
      folderName: hit.folderName,
      lastModified: hit.lastModified,
      fileSize: hit.fileSize,
    )) {
      return false;
    }
    if (filter.containsExcludedTerm(hit.fileName) || filter.containsExcludedTerm(hit.excerpt)) {
      return false;
    }
    return true;
  }

  Future<List<SearchHit>> _hydrateSemanticCandidates({
    required List<VectorSearchCandidate> candidates,
    required List<String> highlightNeedles,
  }) async {
    if (candidates.isEmpty) return const [];
    final ids = [for (final c in candidates) c.chunkId];
    final rows = await _chunksDao.getJoinedChunksByIds(ids);
    final byId = {for (final row in rows) row.chunkId: row};

    final hits = <SearchHit>[];
    for (final candidate in candidates) {
      final row = byId[candidate.chunkId];
      if (row == null) continue;

      final excerptResult = _excerptBuilder.buildExcerpt(row.extractedText, highlightNeedles);
      final anchor = SourceAnchor.fromChunkMetadata(
        startOffset: row.startOffset,
        endOffset: row.endOffset,
        pageNumber: row.pageNumber,
        heading: row.heading,
        locationMetadataJson: row.locationMetadata,
      );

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
          heading: anchor.heading ?? row.heading,
          excerpt: excerptResult.excerpt,
          highlightSpans: excerptResult.spans,
          matchedTerms: highlightNeedles,
          anchor: anchor,
          score: candidate.similarity,
          matchedFilename: false,
          matchOrigin: SearchMatchOrigin.semantic,
        ),
      );
    }
    return hits;
  }

  /// Suppresses near-duplicate overlapping passages within the same document using
  /// normalized token-set Jaccard similarity while preserving up to 5 distinct passages per doc.
  List<SearchHit> _suppressNearDuplicates(List<SearchHit> orderedHits, {required double threshold}) {
    if (orderedHits.length <= 1) return orderedHits;
    final kept = <SearchHit>[];
    final keptTokensByDoc = <String, List<Set<String>>>{};

    for (final hit in orderedHits) {
      final docTokenSets = keptTokensByDoc.putIfAbsent(hit.documentId, () => <Set<String>>[]);
      if (docTokenSets.length >= _maxPassagesPerDocument) continue;

      final tokens = _tokenizeForDedup(hit.excerpt);
      var isNearDuplicate = false;
      if (tokens.isNotEmpty) {
        for (final existing in docTokenSets) {
          if (_jaccard(tokens, existing) >= threshold) {
            isNearDuplicate = true;
            break;
          }
        }
      }
      if (isNearDuplicate) continue;

      docTokenSets.add(tokens);
      kept.add(hit);
    }

    return kept;
  }

  Future<({List<SearchHit> hits, bool applied})> _maybeRerank({
    required String queryText,
    required List<SearchHit> hits,
    required SearchRankingConfig config,
    EmbeddingCancellationToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled ?? false) {
      throw const EmbeddingCancelledException();
    }
    if (!config.enableReranker || config.profile.rerankTopK <= 0 || hits.length <= 1) {
      return (hits: hits, applied: false);
    }

    final resolver = _rerankerProviderResolver;
    if (resolver == null) return (hits: hits, applied: false);

    final reranker = await resolver();
    if (cancelToken?.isCancelled ?? false) {
      throw const EmbeddingCancelledException();
    }
    if (reranker == null || !reranker.isReady) {
      return (hits: hits, applied: false);
    }

    final rerankCount = math.min(hits.length, config.profile.rerankTopK);
    final head = hits.sublist(0, rerankCount);
    final tail = hits.sublist(rerankCount);

    try {
      final passages = [
        for (final hit in head) (hit.heading != null && hit.heading!.isNotEmpty) ? '${hit.heading}\n${hit.excerpt}' : hit.excerpt,
      ];
      final scores = await reranker.scorePairs(queryText, passages, cancelToken: cancelToken);
      if (scores.length != head.length) {
        return (hits: hits, applied: false);
      }

      // Compute tail offset so reranked head passages stay cleanly ordered ahead of un-reranked tail.
      final tailMax = tail.isEmpty ? 0.0 : tail.first.score;
      final rerankedHead = <SearchHit>[];
      for (var i = 0; i < head.length; i++) {
        // Blend dominant cross-encoder relevance with tiny RRF tie-breaker.
        final combined = tailMax + 1.0 + (scores[i] * 10.0) + (head[i].score * 0.01);
        rerankedHead.add(head[i].copyWith(score: combined, reranked: true, matchOrigin: SearchMatchOrigin.reranked));
      }
      rerankedHead.sort((a, b) => b.score.compareTo(a.score));
      return (hits: [...rerankedHead, ...tail], applied: true);
    } on EmbeddingCancelledException {
      rethrow;
    } catch (e) {
      Log.w('Local cross-encoder reranker failed; preserving base ranking: $e');
      return (hits: hits, applied: false);
    }
  }

  SearchResultSet _finalizeResultSet({
    required SearchQuery query,
    required List<SearchHit> hits,
    required SearchMode executedMode,
    required bool rerankerApplied,
    String? fallbackNotice,
    required Stopwatch stopwatch,
  }) {
    final allGroups = SearchDocumentGroup.groupHits(hits);
    _sortGroups(allGroups, query.filter.sortOrder);

    final limitedGroups = allGroups.length > query.filter.limit ? allGroups.sublist(0, query.filter.limit) : allGroups;
    final flatOrderedHits = <SearchHit>[for (final g in limitedGroups) ...g.passages];

    stopwatch.stop();
    return SearchResultSet(
      query: query,
      hits: flatOrderedHits,
      groups: limitedGroups,
      totalMatches: allGroups.length,
      elapsed: stopwatch.elapsed,
      executedMode: executedMode,
      fallbackNotice: fallbackNotice,
      rerankerApplied: rerankerApplied,
    );
  }

  static String _hitFusionKey(SearchHit hit) {
    if (hit.chunkId != null && hit.chunkId!.isNotEmpty) {
      return 'chunk:${hit.chunkId}';
    }
    return 'doc:${hit.documentId}';
  }

  static Set<String> _tokenizeForDedup(String text) {
    final lower = text.toLowerCase();
    final tokens = <String>{};
    for (final match in RegExp(r'[\p{L}\p{N}]+', unicode: true).allMatches(lower)) {
      final token = match.group(0);
      if (token != null && token.length >= 2) {
        tokens.add(token);
      }
    }
    return tokens;
  }

  static double _jaccard(Set<String> a, Set<String> b) {
    if (a.isEmpty || b.isEmpty) return 0.0;
    final smaller = a.length <= b.length ? a : b;
    final larger = identical(smaller, a) ? b : a;
    var intersection = 0;
    for (final item in smaller) {
      if (larger.contains(item)) intersection += 1;
    }
    final union = a.length + b.length - intersection;
    return union == 0 ? 0.0 : intersection / union;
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
