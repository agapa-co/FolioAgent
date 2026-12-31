import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/knowledge/knowledge.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/services/platform/runtimes/rust_engine_service.dart';
import 'package:folio_agent/services/search/vector/vector_quantizer.dart';
import 'package:uuid/uuid.dart';

/// Deterministic local Knowledge Graph builder, "Related Across Library" query
/// service, and revision snapshot compression helper.
///
/// Works 100% locally with zero conversational LLM configured. Uses Rust
/// `folio_analytics::graph` when loaded, falling back transparently to a matching
/// pure-Dart 3-layer graph builder.
class KnowledgeGraphService {
  static const Uuid _uuid = Uuid();
  static final RegExp _mdLinkRe = RegExp(r'\[[^\]]+\]\(([^)#\s]+)');
  static final RegExp _emailRe = RegExp(r'\b[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}\b');
  static final RegExp _doiRe = RegExp(r'\b10\.\d{4,9}/[-._;()/:a-zA-Z0-9]+\b');
  static final RegExp _symbolRe = RegExp(r'\b(?:class|struct|interface|record|trait|enum|fn|def)\s+([A-Z][A-Za-z0-9_]{3,40})');

  final IDocumentRepository _documentRepository;
  final IFolderRepository _folderRepository;
  final IKnowledgeRepository _knowledgeRepository;
  final IEmbeddingRepository? _embeddingRepository;
  final RustEngineService? _rustEngine;

  const KnowledgeGraphService({
    required IDocumentRepository documentRepository,
    required IFolderRepository folderRepository,
    required IKnowledgeRepository knowledgeRepository,
    IEmbeddingRepository? embeddingRepository,
    RustEngineService? rustEngine,
  }) : _documentRepository = documentRepository,
       _folderRepository = folderRepository,
       _knowledgeRepository = knowledgeRepository,
       _embeddingRepository = embeddingRepository,
       _rustEngine = rustEngine;

  /// Builds the deterministic 3-layer local Knowledge Graph across indexed documents.
  Future<KnowledgeGraphData> buildGraph({
    String? activeEmbeddingModelId,
    double minCosine = 0.72,
    int topKSemantic = 5,
    int maxDocuments = 500,
    int maxEdges = 2500,
  }) async {
    final sw = Stopwatch()..start();
    final folders = await _folderRepository.getFolders();
    final folderNames = {for (final f in folders) f.id: f.displayName};
    final docs = (await _documentRepository.getAllDocuments()).take(maxDocuments).toList();
    if (docs.isEmpty) {
      return const KnowledgeGraphData();
    }

    // Gather document centroids if an embedding model is active.
    final centroidsByDoc = <String, List<double>>{};
    if (activeEmbeddingModelId != null && activeEmbeddingModelId.isNotEmpty && _embeddingRepository != null) {
      final vectors = await _embeddingRepository.loadVectorsForModel(activeEmbeddingModelId);
      final sumByDoc = <String, Float32List>{};
      final countByDoc = <String, int>{};
      for (final v in vectors) {
        final f32 = VectorQuantizer.decode(
          bytes: v.vectorData,
          dimensions: v.vectorDimensions,
          quantization: v.quantization,
          scale: v.vectorScale,
        );
        final acc = sumByDoc.putIfAbsent(v.documentId, () => Float32List(f32.length));
        if (acc.length == f32.length) {
          for (var i = 0; i < f32.length; i++) {
            acc[i] += f32[i];
          }
          countByDoc[v.documentId] = (countByDoc[v.documentId] ?? 0) + 1;
        }
      }
      for (final entry in sumByDoc.entries) {
        final norm = VectorQuantizer.l2Normalize(entry.value);
        centroidsByDoc[entry.key] = [for (final x in norm) x.toDouble()];
      }
    }

    // Build payload rows for Rust or Dart execution.
    final inputDocs = <Map<String, dynamic>>[];
    for (final doc in docs) {
      final chunks = await _documentRepository.getDocumentChunks(doc.id);
      final sampleBuf = StringBuffer();
      for (final c in chunks) {
        if (sampleBuf.length >= 6000) break;
        sampleBuf.writeln(c.extractedText);
      }
      final docTags = await _knowledgeRepository.getTagsForDocument(doc.id);
      final docCols = await _knowledgeRepository.getCollectionsForDocument(doc.id);
      inputDocs.add({
        'documentId': doc.id,
        'fileName': doc.fileName,
        'folderId': doc.folderId,
        'folderName': folderNames[doc.folderId] ?? 'Folder',
        'textSample': sampleBuf.toString(),
        'tags': [for (final t in docTags) t.name],
        'collections': [for (final c in docCols) c.name],
        'centroid': centroidsByDoc[doc.id] ?? const <double>[],
      });
    }

    // Fast path: Rust `folio_analytics::graph`
    final rustAnalytics = _rustEngine?.analytics;
    if (rustAnalytics != null) {
      try {
        final raw = rustAnalytics.buildKnowledgeGraphJson({
          'documents': inputDocs,
          'minCosine': minCosine,
          'topKSemantic': topKSemantic,
          'maxEdges': maxEdges,
        });
        if (raw != null) {
          return _parseGraphJson(raw);
        }
      } catch (_) {
        // Fall through cleanly to pure-Dart deterministic implementation.
      }
    }

    // Pure-Dart deterministic 3-layer fallback
    final graph = _buildGraphPureDart(inputDocs: inputDocs, minCosine: minCosine, topKSemantic: topKSemantic, maxEdges: maxEdges);
    sw.stop();
    return KnowledgeGraphData(nodes: graph.nodes, edges: graph.edges, buildDurationMs: sw.elapsedMilliseconds);
  }

  /// Fast `"Related Across Library"` query for the active document (< 20 ms via
  /// shared tags, entities, and vector centroid cosine similarity).
  Future<List<RelatedDocumentMatch>> findRelatedDocuments({
    required IndexedDocument sourceDocument,
    String? activeEmbeddingModelId,
    IVectorIndex? vectorIndex,
    int limit = 8,
  }) async {
    final folders = await _folderRepository.getFolders();
    final folderNames = {for (final f in folders) f.id: f.displayName};
    final scoreByDoc = <String, double>{};
    final reasonsByDoc = <String, List<String>>{};
    final topChunkByDoc = <String, String>{};

    // Signal 1: Shared tags
    final sourceTags = await _knowledgeRepository.getTagsForDocument(sourceDocument.id);
    if (sourceTags.isNotEmpty) {
      final tagNames = {for (final t in sourceTags) t.name};
      final matchingDocIds = await _knowledgeRepository.getDocumentIdsForTagNames(tagNames);
      for (final otherId in matchingDocIds) {
        if (otherId == sourceDocument.id) continue;
        scoreByDoc[otherId] = (scoreByDoc[otherId] ?? 0.0) + 0.65;
        (reasonsByDoc[otherId] ??= []).add('Shared tag');
      }
    }

    // Signal 2: Shared virtual collections
    final sourceCols = await _knowledgeRepository.getCollectionsForDocument(sourceDocument.id);
    for (final col in sourceCols) {
      final members = await _knowledgeRepository.getDocumentIdsInCollection(col.id);
      for (final otherId in members) {
        if (otherId == sourceDocument.id) continue;
        scoreByDoc[otherId] = (scoreByDoc[otherId] ?? 0.0) + 0.55;
        (reasonsByDoc[otherId] ??= []).add('Collection: ${col.name}');
      }
    }

    // Signal 3: Vector similarity via active IVectorIndex (Rust mmap or InMemory)
    if (vectorIndex != null && activeEmbeddingModelId != null && activeEmbeddingModelId.isNotEmpty && _embeddingRepository != null) {
      final sourceChunks = await _documentRepository.getDocumentChunks(sourceDocument.id);
      if (sourceChunks.isNotEmpty) {
        final sampleIds = [for (final c in sourceChunks.take(3)) c.id];
        final entries = await _embeddingRepository.loadVectorsForChunkIds(activeEmbeddingModelId, sampleIds);
        if (entries.isNotEmpty) {
          final v0 = entries.first;
          final queryVec = VectorQuantizer.decode(
            bytes: v0.vectorData,
            dimensions: v0.vectorDimensions,
            quantization: v0.quantization,
            scale: v0.vectorScale,
          );
          final candidates = await vectorIndex.search(
            queryVector: queryVec,
            embeddingModelId: activeEmbeddingModelId,
            topK: limit * 4,
            minSimilarity: 0.45,
          );
          for (final cand in candidates) {
            if (cand.documentId == sourceDocument.id) continue;
            final prev = scoreByDoc[cand.documentId] ?? 0.0;
            scoreByDoc[cand.documentId] = math.max(prev, cand.similarity);
            topChunkByDoc.putIfAbsent(cand.documentId, () => cand.chunkId);
            final reasons = reasonsByDoc[cand.documentId] ??= [];
            if (!reasons.any((r) => r.startsWith('Semantic'))) {
              reasons.add('Semantic ${(cand.similarity * 100).round()}%');
            }
          }
        }
      }
    }

    // Signal 4: Filename/keyword sibling fallback when no tags/embeddings yet
    if (scoreByDoc.isEmpty) {
      final folderDocs = await _documentRepository.getDocumentsByFolder(sourceDocument.folderId);
      for (final d in folderDocs) {
        if (d.id == sourceDocument.id) continue;
        scoreByDoc[d.id] = 0.25;
        reasonsByDoc[d.id] = ['Same folder'];
        if (scoreByDoc.length >= limit) break;
      }
    }

    final rankedIds = scoreByDoc.keys.toList()..sort((a, b) => (scoreByDoc[b] ?? 0).compareTo(scoreByDoc[a] ?? 0));
    final matches = <RelatedDocumentMatch>[];
    for (final docId in rankedIds.take(limit)) {
      final doc = await _documentRepository.getDocumentById(docId);
      if (doc == null) continue;
      final chunks = await _documentRepository.getDocumentChunks(docId);
      final snippet = chunks.isNotEmpty ? chunks.first.extractedText.replaceAll(RegExp(r'\s+'), ' ').trim() : null;
      matches.add(
        RelatedDocumentMatch(
          documentId: doc.id,
          fileName: doc.fileName,
          folderName: folderNames[doc.folderId] ?? 'Folder',
          score: scoreByDoc[docId] ?? 0.0,
          reasons: reasonsByDoc[docId] ?? const [],
          topChunkId: topChunkByDoc[docId] ?? chunks.firstOrNull?.id,
          topExcerpt: snippet != null && snippet.length > 140 ? '${snippet.substring(0, 137)}...' : snippet,
        ),
      );
    }
    return matches;
  }

  /// Compresses document text using zlib for bounded `document_revision_snapshots` storage.
  static DocumentRevisionSnapshot createCompressedSnapshot({
    required String documentId,
    required String contentHash,
    required String fullText,
    DateTime? capturedAt,
  }) {
    final encoded = utf8.encode(fullText);
    final compressed = Uint8List.fromList(zlib.encode(encoded));
    return DocumentRevisionSnapshot(
      id: _uuid.v4(),
      documentId: documentId,
      contentHash: contentHash,
      compressedText: compressed,
      capturedAt: (capturedAt ?? DateTime.now()).toUtc(),
    );
  }

  /// Decompresses a persisted [DocumentRevisionSnapshot] back to UTF-8 text for diff rendering.
  static String decompressSnapshotText(DocumentRevisionSnapshot snapshot) {
    final raw = zlib.decode(snapshot.compressedText);
    return utf8.decode(raw, allowMalformed: true);
  }

  KnowledgeGraphData _parseGraphJson(Map<String, dynamic> raw) {
    final nodes = <KnowledgeGraphNode>[
      for (final n in (raw['nodes'] as List<dynamic>? ?? const []))
        if (n is Map<String, dynamic>)
          KnowledgeGraphNode(
            documentId: n['documentId'] as String? ?? '',
            fileName: n['fileName'] as String? ?? '',
            folderId: n['folderId'] as String? ?? '',
            folderName: n['folderName'] as String? ?? '',
            tags: [for (final t in (n['tags'] as List<dynamic>? ?? const [])) t.toString()],
            collections: [for (final c in (n['collections'] as List<dynamic>? ?? const [])) c.toString()],
            degree: (n['degree'] as num?)?.toInt() ?? 0,
            clusterId: n['clusterId'] as String? ?? '',
          ),
    ];
    final edges = <KnowledgeGraphEdge>[
      for (final e in (raw['edges'] as List<dynamic>? ?? const []))
        if (e is Map<String, dynamic>)
          KnowledgeGraphEdge(
            sourceDocumentId: e['sourceDocumentId'] as String? ?? '',
            targetDocumentId: e['targetDocumentId'] as String? ?? '',
            kind: GraphEdgeKind.fromStorageKey(e['kind'] as String? ?? ''),
            weight: (e['weight'] as num?)?.toDouble() ?? 0.5,
            evidence: e['evidence'] as String? ?? '',
          ),
    ];
    return KnowledgeGraphData(nodes: nodes, edges: edges, buildDurationMs: (raw['buildDurationMs'] as num?)?.toInt() ?? 0);
  }

  KnowledgeGraphData _buildGraphPureDart({
    required List<Map<String, dynamic>> inputDocs,
    required double minCosine,
    required int topKSemantic,
    required int maxEdges,
  }) {
    final n = inputDocs.length;
    final nameToIdx = <String, List<int>>{};
    for (var i = 0; i < n; i++) {
      final name = (inputDocs[i]['fileName'] as String).toLowerCase();
      (nameToIdx[name] ??= []).add(i);
    }

    final edgesMap = <(int, int, GraphEdgeKind), (double, String)>{};
    void addEdge(int a, int b, GraphEdgeKind kind, double w, String ev) {
      if (a == b) return;
      final u = a < b ? a : b;
      final v = a < b ? b : a;
      final key = (u, v, kind);
      final prev = edgesMap[key];
      if (prev == null || w > prev.$1) {
        edgesMap[key] = (w, ev);
      }
    }

    final entityPostings = <String, List<int>>{};
    final tagPostings = <String, List<int>>{};

    for (var i = 0; i < n; i++) {
      final text = inputDocs[i]['textSample'] as String;
      for (final m in _mdLinkRe.allMatches(text)) {
        final target = (m.group(1) ?? '').split(RegExp(r'[/\\]')).last.toLowerCase();
        for (final tIdx in nameToIdx[target] ?? const <int>[]) {
          addEdge(i, tIdx, GraphEdgeKind.explicitReference, 1.0, 'Links to $target');
        }
      }
      final seenEnt = <String>{};
      for (final m in _emailRe.allMatches(text)) {
        final k = 'email:${m.group(0)!.toLowerCase()}';
        if (seenEnt.add(k)) (entityPostings[k] ??= []).add(i);
      }
      for (final m in _doiRe.allMatches(text)) {
        final k = 'doi:${m.group(0)!.toLowerCase()}';
        if (seenEnt.add(k)) (entityPostings[k] ??= []).add(i);
      }
      for (final m in _symbolRe.allMatches(text)) {
        final k = 'symbol:${m.group(1)!}';
        if (seenEnt.add(k)) (entityPostings[k] ??= []).add(i);
      }
      for (final t in inputDocs[i]['tags'] as List<String>) {
        final norm = t.trim().toLowerCase();
        if (norm.isNotEmpty) (tagPostings[norm] ??= []).add(i);
      }
    }

    for (final entry in entityPostings.entries) {
      final list = entry.value;
      if (list.length < 2 || list.length > 50) continue;
      for (var i = 0; i < list.length; i++) {
        for (var j = i + 1; j < list.length; j++) {
          addEdge(list[i], list[j], GraphEdgeKind.sharedEntity, 0.85, entry.key);
        }
      }
    }
    for (final entry in tagPostings.entries) {
      final list = entry.value;
      if (list.length < 2 || list.length > 80) continue;
      for (var i = 0; i < list.length; i++) {
        for (var j = i + 1; j < list.length; j++) {
          addEdge(list[i], list[j], GraphEdgeKind.sharedTag, 0.75, '#${entry.key}');
        }
      }
    }

    // Layer 3: Semantic similarity over centroids
    for (var i = 0; i < n; i++) {
      final va = inputDocs[i]['centroid'] as List<double>;
      if (va.isEmpty) continue;
      final best = <(double, int)>[];
      for (var j = 0; j < n; j++) {
        if (i == j) continue;
        final vb = inputDocs[j]['centroid'] as List<double>;
        if (vb.length != va.length) continue;
        var dot = 0.0;
        for (var k = 0; k < va.length; k++) {
          dot += va[k] * vb[k];
        }
        if (dot >= minCosine) best.add((dot, j));
      }
      best.sort((a, b) => b.$1.compareTo(a.$1));
      for (final (cos, j) in best.take(topKSemantic)) {
        addEdge(i, j, GraphEdgeKind.semanticSimilarity, cos, 'Cosine ${cos.toStringAsFixed(2)}');
      }
    }

    final sortedEntries = edgesMap.entries.toList()..sort((a, b) => b.value.$1.compareTo(a.value.$1));
    final limited = sortedEntries.take(maxEdges).toList();
    final degrees = List<int>.filled(n, 0);
    final edges = <KnowledgeGraphEdge>[];
    for (final e in limited) {
      degrees[e.key.$1] += 1;
      degrees[e.key.$2] += 1;
      edges.add(
        KnowledgeGraphEdge(
          sourceDocumentId: inputDocs[e.key.$1]['documentId'] as String,
          targetDocumentId: inputDocs[e.key.$2]['documentId'] as String,
          kind: e.key.$3,
          weight: e.value.$1,
          evidence: e.value.$2,
        ),
      );
    }

    final nodes = <KnowledgeGraphNode>[
      for (var i = 0; i < n; i++)
        KnowledgeGraphNode(
          documentId: inputDocs[i]['documentId'] as String,
          fileName: inputDocs[i]['fileName'] as String,
          folderId: inputDocs[i]['folderId'] as String,
          folderName: inputDocs[i]['folderName'] as String,
          tags: inputDocs[i]['tags'] as List<String>,
          collections: inputDocs[i]['collections'] as List<String>,
          degree: degrees[i],
          clusterId: (inputDocs[i]['tags'] as List<String>).firstOrNull ?? (inputDocs[i]['folderId'] as String),
        ),
    ];

    return KnowledgeGraphData(nodes: nodes, edges: edges);
  }
}
