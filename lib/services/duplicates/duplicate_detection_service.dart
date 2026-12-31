import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/platform/i_file_system_adapter.dart';
import 'package:folio_agent/domain/search/entities/document_embedding.dart';
import 'package:folio_agent/domain/search/contracts/i_embedding_repository.dart';
import 'package:folio_agent/services/indexing/text_normalizer.dart';
import 'package:folio_agent/services/platform/runtimes/rust_engine_service.dart';
import 'package:folio_agent/services/search/vector/vector_quantizer.dart';
import 'package:folio_rust/folio_rust.dart';

/// Multi-tier offline duplicate and near-duplicate file detector:
///
/// 1. **Exact Binary** — groups files with identical size + SHA-256 `contentHash`
/// (streaming on-demand SHA-256 only for unhashed same-size files).
/// 2. **Exact Text** — groups indexed documents with identical normalized extracted
/// text (catches re-exported PDFs, PDF vs DOCX copies, metadata-only differences).
/// 3. **Near-Duplicates** — executes text reconstruction, normalization, Unicode
/// word k-shingling, 128-hash MinHash, LSH banding, and exact shingle Jaccard /
/// Containment verification in a background isolate so minor edits (e.g. a few
/// changed words in a PDF) are detected fast without freezing the UI thread.
/// 4. **Opt-in Semantic Similarity** — when enabled and an embedding model is active,
/// decodes & mean-pools persisted `DocumentEmbeddings` in a background isolate
/// to detect paraphrased or re-OCR'd copies.
class DuplicateDetectionService {
  static const int _chunkLoadBatchSize = 40;
  static final RegExp _copyNamePenaltyRegex = RegExp(
    r'(?:^copy\s+of\b|\(\d+\)$|[-_\s]copy(?:\s*\d*)?$|\bdraft\b|\bold\b|\bbackup\b)',
    caseSensitive: false,
  );

  final IDocumentRepository _documentRepository;
  final IFolderRepository _folderRepository;
  final IFileSystemAdapter _fileSystem;
  final IEmbeddingRepository? _embeddingRepository;
  final RustEngineService? _rustEngine;
  final bool useIsolate;

  const DuplicateDetectionService({
    required IDocumentRepository documentRepository,
    required IFolderRepository folderRepository,
    required IFileSystemAdapter fileSystem,
    IEmbeddingRepository? embeddingRepository,
    RustEngineService? rustEngine,
    this.useIsolate = true,
  }) : _documentRepository = documentRepository,
       _folderRepository = folderRepository,
       _fileSystem = fileSystem,
       _embeddingRepository = embeddingRepository,
       _rustEngine = rustEngine;

  /// Scans indexed documents for exact and near-duplicate files.
  Future<DuplicateScanResult> scan({
    DuplicateSensitivity sensitivity = DuplicateSensitivity.balanced,
    String? folderId,
    bool includeSemanticSimilarity = false,
    String? activeEmbeddingModelId,
    DuplicateScanCancellationToken? cancelToken,
    void Function(DuplicateScanProgress progress)? onProgress,
  }) async {
    void emit(DuplicateScanPhase phase, String message, {int processed = 0, int total = 0}) {
      onProgress?.call(DuplicateScanProgress(phase: phase, processedCount: processed, totalCount: total, stageMessage: message));
    }

    emit(DuplicateScanPhase.collecting, 'Loading indexed library...');
    final folders = await _folderRepository.getFolders();
    final folderNamesById = {for (final f in folders) f.id: f.displayName};
    final enabledFolderIds = {
      for (final f in folders)
        if (f.enabled) f.id,
    };

    final rawDocs = await _documentRepository.getAllDocuments(folderId: folderId);
    final docs = [
      for (final d in rawDocs)
        if (enabledFolderIds.contains(d.folderId) && d.extractionStatus != ExtractionStatus.missing) d,
    ];

    if (docs.length < 2 || (cancelToken?.isCancelled ?? false)) {
      emit(DuplicateScanPhase.done, 'Scan complete', processed: docs.length, total: docs.length);
      return DuplicateScanResult(
        groups: const [],
        totalScannedFiles: docs.length,
        usedSemanticAnalysis: includeSemanticSimilarity && activeEmbeddingModelId != null,
        sensitivity: sensitivity,
        scannedAt: DateTime.now().toUtc(),
      );
    }

    final docById = {for (final d in docs) d.id: d};

    // ── Tier 1: Exact Binary Duplicates (fileSize + SHA-256) ───────────────────
    emit(DuplicateScanPhase.hashingExact, 'Checking exact file hashes...', processed: 0, total: docs.length);
    final effectiveHashByDocId = <String, String>{};
    final unhashedBySize = <int, List<IndexedDocument>>{};

    for (final doc in docs) {
      final h = doc.contentHash?.trim().toLowerCase();
      if (h != null && h.isNotEmpty) {
        effectiveHashByDocId[doc.id] = h;
      } else if (doc.fileSize > 0) {
        unhashedBySize.putIfAbsent(doc.fileSize, () => []).add(doc);
      }
    }

    // Stream-hash only unhashed documents that share a byte size with >= 1 other document.
    final sizeCounts = <int, int>{};
    for (final doc in docs) {
      if (doc.fileSize > 0) {
        sizeCounts[doc.fileSize] = (sizeCounts[doc.fileSize] ?? 0) + 1;
      }
    }
    final toHashOnDemand = <IndexedDocument>[
      for (final entry in unhashedBySize.entries)
        if ((sizeCounts[entry.key] ?? 0) >= 2) ...entry.value,
    ];

    final rustAnalyticsEnabled = _rustEngine?.useRustAnalytics ?? false;
    final rustFs = _rustEngine?.fs;
    if (rustFs != null && toHashOnDemand.length >= 2) {
      final nativeDocs = [
        for (final doc in toHashOnDemand)
          if (doc.locator.isNativePath) doc,
      ];
      if (nativeDocs.isNotEmpty) {
        try {
          final results = rustFs.hashFilesBatch([for (final d in nativeDocs) d.locator.rawValue]);
          final byPath = {
            for (final r in results)
              if (r.sha256 != null && r.sha256!.isNotEmpty) r.path: r.sha256!.toLowerCase(),
          };
          for (final d in nativeDocs) {
            final h = byPath[d.locator.rawValue];
            if (h != null) effectiveHashByDocId[d.id] = h;
          }
        } catch (_) {
          // Fall back to streaming hash below for any unhashed items.
        }
      }
    }

    for (var i = 0; i < toHashOnDemand.length; i++) {
      if (cancelToken?.isCancelled ?? false) break;
      final doc = toHashOnDemand[i];
      if (effectiveHashByDocId.containsKey(doc.id)) continue;
      emit(
        DuplicateScanPhase.hashingExact,
        'Hashing "${doc.fileName}" (${i + 1}/${toHashOnDemand.length})...',
        processed: i + 1,
        total: toHashOnDemand.length,
      );
      final computed = await _computeStreamingSha256(doc);
      if (computed != null) {
        effectiveHashByDocId[doc.id] = computed;
      }
    }

    if (cancelToken?.isCancelled ?? false) {
      return DuplicateScanResult(
        groups: const [],
        totalScannedFiles: docs.length,
        sensitivity: sensitivity,
        scannedAt: DateTime.now().toUtc(),
      );
    }

    final exactBinaryBuckets = <String, List<IndexedDocument>>{};
    for (final doc in docs) {
      final hash = effectiveHashByDocId[doc.id];
      if (hash == null || hash.isEmpty) continue;
      final bucketKey = '${doc.fileSize}:$hash';
      exactBinaryBuckets.putIfAbsent(bucketKey, () => []).add(doc);
    }

    final exactBinaryGroups = <List<String>>[];
    final alreadyPairedKeys = <String>{};
    for (final bucket in exactBinaryBuckets.values) {
      if (bucket.length < 2) continue;
      final ids = [for (final d in bucket) d.id];
      exactBinaryGroups.add(ids);
      _recordAllPairs(ids, alreadyPairedKeys);
    }

    // ── Tier 2 & 3: Batch-Load Raw Chunks, Analyze in Background Isolate ──────
    final indexedDocIds = [
      for (final d in docs)
        if (d.extractionStatus == ExtractionStatus.indexed) d.id,
    ];

    final pageCountByDocId = <String, int?>{};
    final docChunkInputs = <_DocChunksInput>[];

    for (var start = 0; start < indexedDocIds.length; start += _chunkLoadBatchSize) {
      if (cancelToken?.isCancelled ?? false) break;
      final end = math.min(start + _chunkLoadBatchSize, indexedDocIds.length);
      final slice = indexedDocIds.sublist(start, end);

      emit(
        DuplicateScanPhase.fingerprinting,
        'Loading extracted text ($start/${indexedDocIds.length} documents)...',
        processed: start,
        total: indexedDocIds.length,
      );

      final chunksByDoc = await _documentRepository.getChunksForDocuments(slice);
      for (final docId in slice) {
        final chunks = chunksByDoc[docId];
        if (chunks == null || chunks.isEmpty) continue;

        int? maxPage;
        final rawSlices = <_RawChunkSlice>[];
        for (final c in chunks) {
          if (c.pageNumber != null && (maxPage == null || c.pageNumber! > maxPage)) {
            maxPage = c.pageNumber;
          }
          if (c.extractedText.isNotEmpty) {
            rawSlices.add(_RawChunkSlice(text: c.extractedText, startOffset: c.startOffset, endOffset: c.endOffset));
          }
        }
        pageCountByDocId[docId] = maxPage;
        if (rawSlices.isNotEmpty) {
          docChunkInputs.add(_DocChunksInput(docId: docId, chunks: rawSlices));
        }
      }

      // Yield between batches so Flutter renders progress smoothly and Cancel stays responsive.
      if (end < indexedDocIds.length) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    if (cancelToken?.isCancelled ?? false) {
      return DuplicateScanResult(
        groups: const [],
        totalScannedFiles: docs.length,
        sensitivity: sensitivity,
        scannedAt: DateTime.now().toUtc(),
      );
    }

    emit(
      DuplicateScanPhase.fingerprinting,
      'Analyzing text & near-duplicates (${docChunkInputs.length} documents)...',
      processed: docChunkInputs.length,
      total: docChunkInputs.length,
    );

    final lexicalInput = _LexicalAnalysisInput(
      documents: docChunkInputs,
      threshold: sensitivity.lexicalThreshold,
      excludedPairKeys: alreadyPairedKeys,
    );
    final lexicalResult = useIsolate
        ? await _runLexicalAnalysisInIsolate(lexicalInput, useRustAnalytics: rustAnalyticsEnabled)
        : _runLexicalAnalysisWithOptionalRust(lexicalInput, analytics: rustAnalyticsEnabled ? _rustEngine?.analytics : null);
    final wordCountByDocId = lexicalResult.wordCountByDocId;

    for (final group in lexicalResult.exactTextGroups) {
      _recordAllPairs(group, alreadyPairedKeys);
    }
    for (final group in lexicalResult.nearDuplicateGroups) {
      _recordAllPairs(group.docIds, alreadyPairedKeys);
    }

    // ── Tier 4 (Opt-in): Semantic Similarity via Stored Embeddings ─────────────
    var usedSemantic = false;
    final semanticGroups = <_WeightedCluster>[];
    if (includeSemanticSimilarity &&
        activeEmbeddingModelId != null &&
        activeEmbeddingModelId.isNotEmpty &&
        _embeddingRepository != null &&
        !(cancelToken?.isCancelled ?? false)) {
      emit(DuplicateScanPhase.semanticAnalysis, 'Comparing semantic document embeddings...');
      final vectors = await _embeddingRepository.loadVectorsForModel(activeEmbeddingModelId);
      if (vectors.isNotEmpty) {
        usedSemantic = true;
        final allowedDocIds = docById.keys.toSet();
        final filteredVectors = <_VectorWire>[
          for (final v in vectors)
            if (allowedDocIds.contains(v.documentId) && v.vectorDimensions > 0)
              _VectorWire(
                documentId: v.documentId,
                vectorData: v.vectorData,
                vectorDimensions: v.vectorDimensions,
                quantization: v.quantization,
                vectorScale: v.vectorScale,
              ),
        ];
        if (filteredVectors.length >= 2) {
          final semInput = _SemanticAnalysisInput(
            vectors: filteredVectors,
            threshold: sensitivity.semanticThreshold,
            excludedPairKeys: alreadyPairedKeys,
          );
          final found = useIsolate
              ? await _runSemanticAnalysisInIsolate(semInput, useRustAnalytics: rustAnalyticsEnabled)
              : _runSemanticAnalysisWithOptionalRust(semInput, analytics: rustAnalyticsEnabled ? _rustEngine?.analytics : null);
          semanticGroups.addAll(found);
        }
      }
    }

    if (cancelToken?.isCancelled ?? false) {
      return DuplicateScanResult(
        groups: const [],
        totalScannedFiles: docs.length,
        sensitivity: sensitivity,
        scannedAt: DateTime.now().toUtc(),
      );
    }

    // ── Assemble Final Ranked Duplicate Groups ─────────────────────────────────
    emit(DuplicateScanPhase.clustering, 'Building duplicate report...');
    final allGroups = <DuplicateGroup>[];
    var groupSeq = 0;

    DuplicateGroup buildGroup({required DuplicateMatchKind kind, required double similarity, required List<String> docIds}) {
      final members = <DuplicateMember>[];
      for (final id in docIds) {
        final doc = docById[id];
        if (doc == null) continue;
        members.add(
          DuplicateMember(
            document: doc,
            folderName: folderNamesById[doc.folderId] ?? 'Folder',
            wordCount: wordCountByDocId[id] ?? 0,
            pageCount: pageCountByDocId[id],
          ),
        );
      }
      final rankedMembers = _annotateRecommendedKeep(members, matchKind: kind);
      return DuplicateGroup(
        id: 'dup_${kind.name}_${groupSeq++}',
        matchKind: kind,
        similarity: similarity.clamp(0.0, 1.0),
        members: rankedMembers,
      );
    }

    for (final ids in exactBinaryGroups) {
      final group = buildGroup(kind: DuplicateMatchKind.exactBinary, similarity: 1.0, docIds: ids);
      if (group.members.length >= 2) allGroups.add(group);
    }
    for (final ids in lexicalResult.exactTextGroups) {
      final group = buildGroup(kind: DuplicateMatchKind.exactText, similarity: 1.0, docIds: ids);
      if (group.members.length >= 2) allGroups.add(group);
    }
    for (final cluster in lexicalResult.nearDuplicateGroups) {
      final group = buildGroup(kind: DuplicateMatchKind.nearDuplicate, similarity: cluster.similarity, docIds: cluster.docIds);
      if (group.members.length >= 2) allGroups.add(group);
    }
    for (final cluster in semanticGroups) {
      final group = buildGroup(kind: DuplicateMatchKind.semanticSimilar, similarity: cluster.similarity, docIds: cluster.docIds);
      if (group.members.length >= 2) allGroups.add(group);
    }

    // Sort: Exact binary first (largest reclaimable bytes first), then exact text, then near-duplicates by similarity desc.
    allGroups.sort((a, b) {
      final kindCmp = a.matchKind.index.compareTo(b.matchKind.index);
      if (kindCmp != 0) return kindCmp;
      if (a.matchKind.isExact) {
        return b.reclaimableBytes.compareTo(a.reclaimableBytes);
      }
      final simCmp = b.similarity.compareTo(a.similarity);
      if (simCmp != 0) return simCmp;
      return b.reclaimableBytes.compareTo(a.reclaimableBytes);
    });

    emit(DuplicateScanPhase.done, 'Scan complete', processed: docs.length, total: docs.length);
    return DuplicateScanResult(
      groups: allGroups,
      totalScannedFiles: docs.length,
      usedSemanticAnalysis: usedSemantic,
      sensitivity: sensitivity,
      scannedAt: DateTime.now().toUtc(),
    );
  }

  Future<String?> _computeStreamingSha256(IndexedDocument doc) async {
    try {
      final digestSink = _DigestHolder();
      final conv = sha256.startChunkedConversion(digestSink);
      await for (final chunk in _fileSystem.openReadStream(doc.locator)) {
        conv.add(chunk);
      }
      conv.close();
      return digestSink.digest?.toString().toLowerCase();
    } catch (_) {
      return null;
    }
  }

  static List<DuplicateMember> _annotateRecommendedKeep(List<DuplicateMember> members, {required DuplicateMatchKind matchKind}) {
    if (members.isEmpty) return members;

    int scoreMember(DuplicateMember m) {
      var score = 0;
      final name = m.document.fileName;
      final stem = name.contains('.') ? name.substring(0, name.lastIndexOf('.')) : name;
      if (!_copyNamePenaltyRegex.hasMatch(stem)) {
        score += 1000;
      }
      // Prefer shorter, cleaner relative paths (less nested backup/copy folders).
      final depth = m.document.relativePath.split('/').length;
      score -= depth * 10;
      return score;
    }

    final sorted = List<DuplicateMember>.of(members)
      ..sort((a, b) {
        if (!matchKind.isExact) {
          // For near-duplicates, strongly prefer more complete content + newer timestamp.
          final wordDiff = b.wordCount.compareTo(a.wordCount);
          if (wordDiff != 0 && (a.wordCount - b.wordCount).abs() > 5) return wordDiff;
        }
        final modCmp = b.document.lastModified.compareTo(a.document.lastModified);
        if (modCmp != 0) return modCmp;
        final nameCmp = scoreMember(b).compareTo(scoreMember(a));
        if (nameCmp != 0) return nameCmp;
        return a.document.relativePath.compareTo(b.document.relativePath);
      });

    final best = sorted.first;
    final hasWordAdvantage = !matchKind.isExact && sorted.skip(1).every((m) => best.wordCount > m.wordCount);
    final isNewest = sorted.skip(1).every((m) => !best.document.lastModified.isBefore(m.document.lastModified));
    final reason = hasWordAdvantage && isNewest
        ? 'Newest · Most complete'
        : (hasWordAdvantage ? 'Most complete' : (isNewest ? 'Newest' : 'Cleanest path'));

    return [
      best.copyWith(isRecommendedKeep: true, keepReason: reason),
      for (final other in sorted.skip(1)) other.copyWith(isRecommendedKeep: false),
    ];
  }
}

// ── Top-Level Isolate Launchers & Pure Compute Functions ─────────────────────
// Keeping these top-level ensures `Isolate.run` closures ONLY capture their
// explicit pure-data `input` parameter and NEVER capture an enclosing instance,
// Riverpod controller, or `onProgress` callback context.

const int _kMinHashCount = 128;
const int _kLshBands = 32;
const int _kLshRows = 4; // 32 * 4 = 128
const int _kMinWordsForNearDup = 8;
const double _kMinLengthRatio = 0.35;
const int _kMersennePrime = 2147483647; // 2^31 - 1

final RegExp _kWordRegex = RegExp(r'[\p{L}\p{N}]+', unicode: true);
final RegExp _kWhitespaceRegex = RegExp(r'\s+');

Future<_LexicalAnalysisResult> _runLexicalAnalysisInIsolate(_LexicalAnalysisInput input, {required bool useRustAnalytics}) {
  return Isolate.run(() {
    if (useRustAnalytics) {
      final engine = FolioRustEngine.tryLoad();
      if (engine != null) {
        return _runLexicalAnalysisWithOptionalRust(input, analytics: FolioRustAnalytics(engine));
      }
    }
    return _runLexicalAnalysis(input);
  });
}

Future<List<_WeightedCluster>> _runSemanticAnalysisInIsolate(_SemanticAnalysisInput input, {required bool useRustAnalytics}) {
  return Isolate.run(() {
    if (useRustAnalytics) {
      final engine = FolioRustEngine.tryLoad();
      if (engine != null) {
        return _runSemanticAnalysisWithOptionalRust(input, analytics: FolioRustAnalytics(engine));
      }
    }
    return _runSemanticAnalysis(input);
  });
}

_LexicalAnalysisResult _runLexicalAnalysisWithOptionalRust(_LexicalAnalysisInput input, {FolioRustAnalytics? analytics}) {
  if (analytics == null) return _runLexicalAnalysis(input);
  try {
    final raw = analytics.analyzeLexicalDuplicatesJson({
      'documents': [
        for (final doc in input.documents)
          {
            'docId': doc.docId,
            'chunks': [
              for (final c in doc.chunks) {'text': c.text, 'startOffset': ?c.startOffset, 'endOffset': ?c.endOffset},
            ],
          },
      ],
      'threshold': input.threshold,
      'excludedPairKeys': input.excludedPairKeys.toList(),
    });
    final exactGroups = <List<String>>[
      for (final g in (raw['exactTextGroups'] as List<dynamic>? ?? const [])) [for (final id in (g as List<dynamic>)) id as String],
    ];
    final nearGroups = <_WeightedCluster>[
      for (final g in (raw['nearDuplicateGroups'] as List<dynamic>? ?? const []))
        _WeightedCluster(
          docIds: [for (final id in ((g as Map<String, dynamic>)['docIds'] as List<dynamic>)) id as String],
          similarity: (g['similarity'] as num).toDouble(),
        ),
    ];
    final wordCounts = <String, int>{
      for (final entry in ((raw['wordCountByDocId'] as Map<String, dynamic>?) ?? const {}).entries) entry.key: (entry.value as num).toInt(),
    };
    return _LexicalAnalysisResult(exactTextGroups: exactGroups, nearDuplicateGroups: nearGroups, wordCountByDocId: wordCounts);
  } catch (_) {
    return _runLexicalAnalysis(input);
  }
}

List<_WeightedCluster> _runSemanticAnalysisWithOptionalRust(_SemanticAnalysisInput input, {FolioRustAnalytics? analytics}) {
  if (analytics == null) return _runSemanticAnalysis(input);
  try {
    var totalLen = 0;
    for (final v in input.vectors) {
      totalLen += v.vectorData.length;
    }
    final blob = Uint8List(totalLen);
    final entries = <Map<String, dynamic>>[];
    var offset = 0;
    for (final v in input.vectors) {
      blob.setRange(offset, offset + v.vectorData.length, v.vectorData);
      entries.add({
        'documentId': v.documentId,
        'offset': offset,
        'len': v.vectorData.length,
        'dimensions': v.vectorDimensions,
        'quantization': v.quantization == VectorQuantization.int8 ? 0 : 1,
        'scale': v.vectorScale,
      });
      offset += v.vectorData.length;
    }
    final raw = analytics.analyzeSemanticDuplicates(
      meta: {'entries': entries, 'threshold': input.threshold, 'excludedPairKeys': input.excludedPairKeys.toList()},
      vectorBlob: blob,
    );
    return [
      for (final g in raw)
        _WeightedCluster(
          docIds: [for (final id in (g['docIds'] as List<dynamic>)) id as String],
          similarity: (g['similarity'] as num).toDouble(),
        ),
    ];
  } catch (_) {
    return _runSemanticAnalysis(input);
  }
}

String _pairKey(String a, String b) => a.compareTo(b) <= 0 ? '$a|$b' : '$b|$a';

void _recordAllPairs(List<String> ids, Set<String> out) {
  for (var i = 0; i < ids.length; i++) {
    for (var j = i + 1; j < ids.length; j++) {
      out.add(_pairKey(ids[i], ids[j]));
    }
  }
}

/// Fast overlap-trimmed full-text reconstruction for lexical fingerprinting.
String _reconstructOverlapTrimmedText(List<_RawChunkSlice> chunks) {
  if (chunks.isEmpty) return '';
  final buffer = StringBuffer();
  String? prevRawText;
  int? prevEndOffset;

  for (final chunk in chunks) {
    final raw = chunk.text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    if (raw.trim().isEmpty) continue;

    var trimmed = raw;
    if (prevRawText != null) {
      trimmed = _trimChunkOverlapFast(
        previousText: prevRawText,
        currentText: raw,
        previousEndOffset: prevEndOffset,
        currentStartOffset: chunk.startOffset,
      );
    }

    prevRawText = raw;
    prevEndOffset = chunk.endOffset;

    if (trimmed.isEmpty) continue;
    if (buffer.isNotEmpty) buffer.write(' ');
    buffer.write(trimmed);
  }
  return buffer.toString();
}

String _trimChunkOverlapFast({
  required String previousText,
  required String currentText,
  required int? previousEndOffset,
  required int? currentStartOffset,
}) {
  if (previousEndOffset != null && currentStartOffset != null && currentStartOffset < previousEndOffset) {
    final overlap = previousEndOffset - currentStartOffset;
    if (overlap > 0 && overlap < currentText.length) {
      return currentText.substring(overlap);
    }
    if (overlap >= currentText.length) {
      return '';
    }
  }

  const minOverlap = 24;
  final maxCheck = math.min(240, math.min(previousText.length, currentText.length));
  if (maxCheck >= minOverlap) {
    final anchor = currentText.substring(0, minOverlap);
    var pos = previousText.indexOf(anchor, previousText.length - maxCheck);
    while (pos != -1) {
      final overlapLen = previousText.length - pos;
      if (overlapLen >= minOverlap && overlapLen <= currentText.length) {
        final suffix = previousText.substring(pos);
        if (currentText.startsWith(suffix)) {
          return currentText.substring(overlapLen);
        }
      }
      pos = previousText.indexOf(anchor, pos + 1);
    }
  }
  return currentText;
}

/// Top-level pure compute function for Tier 2 (Exact Text) and Tier 3 (MinHash + LSH + Jaccard).
_LexicalAnalysisResult _runLexicalAnalysis(_LexicalAnalysisInput input) {
  final docs = input.documents;
  final wordCountByDocId = <String, int>{};
  if (docs.isEmpty) {
    return const _LexicalAnalysisResult(exactTextGroups: [], nearDuplicateGroups: [], wordCountByDocId: {});
  }

  const normalizer = TextNormalizer();
  final excludedPairs = Set<String>.of(input.excludedPairKeys);

  final byTextHash = <String, List<String>>{};
  final eligible = <_PreparedDocWords>[];

  // Single-pass reconstruction, normalization, exact-text hashing, and word tokenization.
  for (final doc in docs) {
    final rawText = _reconstructOverlapTrimmedText(doc.chunks);
    final normalized = normalizer.normalize(rawText).text.replaceAll(_kWhitespaceRegex, ' ').trim().toLowerCase();
    if (normalized.isEmpty) {
      wordCountByDocId[doc.docId] = 0;
      continue;
    }

    final words = [for (final m in _kWordRegex.allMatches(normalized)) m.group(0)!];
    wordCountByDocId[doc.docId] = words.length;

    final digest = sha256.convert(utf8.encode(normalized)).toString();
    byTextHash.putIfAbsent(digest, () => []).add(doc.docId);

    if (words.length >= _kMinWordsForNearDup) {
      eligible.add(_PreparedDocWords(docId: doc.docId, words: words));
    }
  }

  if (docs.length < 2) {
    return _LexicalAnalysisResult(exactTextGroups: const [], nearDuplicateGroups: const [], wordCountByDocId: wordCountByDocId);
  }

  // ── Tier 2: Exact Normalized Text ──────────────────────────────────────────
  final exactTextGroups = <List<String>>[];
  for (final bucket in byTextHash.values) {
    if (bucket.length < 2) continue;
    var hasNewPair = false;
    for (var i = 0; i < bucket.length && !hasNewPair; i++) {
      for (var j = i + 1; j < bucket.length; j++) {
        if (!excludedPairs.contains(_pairKey(bucket[i], bucket[j]))) {
          hasNewPair = true;
          break;
        }
      }
    }
    if (hasNewPair) {
      exactTextGroups.add(bucket);
      _recordAllPairs(bucket, excludedPairs);
    }
  }

  // ── Tier 3: Word k-shingling + MinHash (128) + LSH (32x4) + Exact Jaccard ─
  if (eligible.length < 2) {
    return _LexicalAnalysisResult(exactTextGroups: exactTextGroups, nearDuplicateGroups: const [], wordCountByDocId: wordCountByDocId);
  }

  final coeffA = Int32List(_kMinHashCount);
  final coeffB = Int32List(_kMinHashCount);
  var seed = 0x5DEECE66D;
  for (var i = 0; i < _kMinHashCount; i++) {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    coeffA[i] = (seed | 1) % (_kMersennePrime - 1);
    if (coeffA[i] <= 0) coeffA[i] = 1;
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    coeffB[i] = seed % _kMersennePrime;
  }

  final shinglesByIdx = List<Set<int>>.filled(eligible.length, const {});
  final bandBuckets = <int, List<int>>{};

  for (var idx = 0; idx < eligible.length; idx++) {
    final words = eligible[idx].words;
    final k = words.length >= 300 ? 4 : (words.length >= 15 ? 3 : 2);
    final shingles = _buildWordShingleHashes(words, k: k);
    shinglesByIdx[idx] = shingles;
    if (shingles.isEmpty) continue;

    final sig = Int32List(_kMinHashCount);
    for (var h = 0; h < _kMinHashCount; h++) {
      sig[h] = _kMersennePrime;
    }

    for (final sh in shingles) {
      final x = sh & 0x7fffffff;
      for (var h = 0; h < _kMinHashCount; h++) {
        final v = (coeffA[h] * x + coeffB[h]) % _kMersennePrime;
        if (v < sig[h]) sig[h] = v;
      }
    }

    for (var band = 0; band < _kLshBands; band++) {
      var bucketHash = 2166136261 ^ band;
      final base = band * _kLshRows;
      for (var r = 0; r < _kLshRows; r++) {
        bucketHash = ((bucketHash ^ sig[base + r]) * 16777619) & 0x7fffffff;
      }
      final compositeKey = (band << 31) | bucketHash;
      bandBuckets.putIfAbsent(compositeKey, () => []).add(idx);
    }
  }

  // Collect deduplicated candidate pairs: exhaustive for small libraries (100% recall),
  // LSH-bucketed for larger libraries (near-linear scaling to 10k+ docs).
  final candidatePairs = <(int, int)>{};
  if (eligible.length <= 120) {
    for (var i = 0; i < eligible.length; i++) {
      for (var j = i + 1; j < eligible.length; j++) {
        candidatePairs.add((i, j));
      }
    }
  } else {
    for (final bucket in bandBuckets.values) {
      if (bucket.length < 2 || bucket.length > 250) continue;
      for (var i = 0; i < bucket.length; i++) {
        for (var j = i + 1; j < bucket.length; j++) {
          final a = bucket[i];
          final b = bucket[j];
          candidatePairs.add(a < b ? (a, b) : (b, a));
        }
      }
    }
  }

  final uf = _UnionFind(eligible.length);
  final pairSim = <String, double>{};
  final matchedEdgeIndices = <(int, int)>[];

  for (final pair in candidatePairs) {
    final i = pair.$1;
    final j = pair.$2;
    final idA = eligible[i].docId;
    final idB = eligible[j].docId;
    if (excludedPairs.contains(_pairKey(idA, idB))) continue;

    final wordsA = eligible[i].words.length;
    final wordsB = eligible[j].words.length;
    final minWords = math.min(wordsA, wordsB);
    final maxWords = math.max(wordsA, wordsB);
    if (maxWords == 0 || (minWords / maxWords) < _kMinLengthRatio) continue;

    final setA = shinglesByIdx[i];
    final setB = shinglesByIdx[j];
    if (setA.isEmpty || setB.isEmpty) continue;

    final small = setA.length <= setB.length ? setA : setB;
    final large = setA.length <= setB.length ? setB : setA;
    var intersection = 0;
    for (final h in small) {
      if (large.contains(h)) intersection += 1;
    }
    if (intersection == 0) continue;

    final union = setA.length + setB.length - intersection;
    final jaccard = intersection / union;
    final containment = intersection / small.length;
    final effectiveSim = math.max(jaccard, containment * 0.95);

    if (effectiveSim >= input.threshold) {
      uf.union(i, j);
      pairSim[_pairKey(idA, idB)] = effectiveSim;
      matchedEdgeIndices.add((i, j));
    }
  }

  final nearGroups = _extractWeightedClusters(indices: matchedEdgeIndices, uf: uf, idOf: (i) => eligible[i].docId, pairSim: pairSim);

  return _LexicalAnalysisResult(exactTextGroups: exactTextGroups, nearDuplicateGroups: nearGroups, wordCountByDocId: wordCountByDocId);
}

/// Top-level pure compute function for Tier 4 (Opt-in Semantic Similarity).
List<_WeightedCluster> _runSemanticAnalysis(_SemanticAnalysisInput input) {
  final sums = <String, Float32List>{};
  final counts = <String, int>{};

  for (final entry in input.vectors) {
    final decoded = VectorQuantizer.decode(
      bytes: entry.vectorData,
      dimensions: entry.vectorDimensions,
      quantization: entry.quantization,
      scale: entry.vectorScale,
    );
    final acc = sums.putIfAbsent(entry.documentId, () => Float32List(entry.vectorDimensions));
    if (acc.length != decoded.length) continue;
    for (var d = 0; d < decoded.length; d++) {
      acc[d] += decoded[d];
    }
    counts[entry.documentId] = (counts[entry.documentId] ?? 0) + 1;
  }

  final docIds = <String>[];
  final docVectors = <Float32List>[];
  for (final entry in sums.entries) {
    final count = counts[entry.key] ?? 1;
    final vec = entry.value;
    if (count > 1) {
      final inv = 1.0 / count;
      for (var d = 0; d < vec.length; d++) {
        vec[d] *= inv;
      }
    }
    docIds.add(entry.key);
    docVectors.add(VectorQuantizer.l2NormalizeInPlace(vec));
  }

  final n = docIds.length;
  if (n < 2) return const [];

  final uf = _UnionFind(n);
  final pairSim = <String, double>{};
  final matchedEdges = <(int, int)>[];

  for (var i = 0; i < n; i++) {
    final vecA = docVectors[i];
    final idA = docIds[i];
    for (var j = i + 1; j < n; j++) {
      final idB = docIds[j];
      if (input.excludedPairKeys.contains(_pairKey(idA, idB))) continue;
      final vecB = docVectors[j];
      if (vecA.length != vecB.length) continue;

      var dot = 0.0;
      for (var d = 0; d < vecA.length; d++) {
        dot += vecA[d] * vecB[d];
      }
      if (dot >= input.threshold) {
        uf.union(i, j);
        pairSim[_pairKey(idA, idB)] = dot.clamp(0.0, 1.0);
        matchedEdges.add((i, j));
      }
    }
  }

  return _extractWeightedClusters(indices: matchedEdges, uf: uf, idOf: (i) => docIds[i], pairSim: pairSim);
}

List<_WeightedCluster> _extractWeightedClusters({
  required List<(int, int)> indices,
  required _UnionFind uf,
  required String Function(int) idOf,
  required Map<String, double> pairSim,
}) {
  if (indices.isEmpty) return const [];
  final clusterMembers = <int, Set<int>>{};
  final simSumByRoot = <int, double>{};
  final simCountByRoot = <int, int>{};

  for (final edge in indices) {
    final root = uf.find(edge.$1);
    clusterMembers.putIfAbsent(root, () => <int>{})
      ..add(edge.$1)
      ..add(edge.$2);
    final sim = pairSim[_pairKey(idOf(edge.$1), idOf(edge.$2))];
    if (sim != null) {
      simSumByRoot[root] = (simSumByRoot[root] ?? 0.0) + sim;
      simCountByRoot[root] = (simCountByRoot[root] ?? 0) + 1;
    }
  }

  final result = <_WeightedCluster>[];
  for (final entry in clusterMembers.entries) {
    final memberSet = entry.value;
    if (memberSet.length < 2) continue;
    final list = memberSet.toList()..sort();
    final docIds = [for (final idx in list) idOf(idx)];
    final count = simCountByRoot[entry.key] ?? 0;
    final avgSim = count > 0 ? (simSumByRoot[entry.key]! / count) : 0.8;
    result.add(_WeightedCluster(docIds: docIds, similarity: avgSim));
  }
  return result;
}

Set<int> _buildWordShingleHashes(List<String> words, {required int k}) {
  final shingles = <int>{};
  if (words.length < k) {
    if (words.isNotEmpty) {
      shingles.add(_fnv1a31(words.join(' ')));
    }
    return shingles;
  }
  for (var i = 0; i <= words.length - k; i++) {
    var hash = 2166136261;
    for (var j = 0; j < k; j++) {
      final word = words[i + j];
      for (var c = 0; c < word.length; c++) {
        hash ^= word.codeUnitAt(c);
        hash = (hash * 16777619) & 0x7fffffff;
      }
      hash ^= 0x20;
      hash = (hash * 16777619) & 0x7fffffff;
    }
    shingles.add(hash);
  }
  return shingles;
}

int _fnv1a31(String input) {
  var hash = 2166136261;
  for (var i = 0; i < input.length; i++) {
    hash ^= input.codeUnitAt(i);
    hash = (hash * 16777619) & 0x7fffffff;
  }
  return hash;
}

class _DigestHolder implements Sink<Digest> {
  Digest? digest;

  @override
  void add(Digest data) => digest = data;

  @override
  void close() {}
}

class _UnionFind {
  final Int32List _parent;

  _UnionFind(int n) : _parent = Int32List.fromList(List<int>.generate(n, (i) => i));

  int find(int x) {
    var root = x;
    while (_parent[root] != root) {
      root = _parent[root];
    }
    var curr = x;
    while (_parent[curr] != root) {
      final next = _parent[curr];
      _parent[curr] = root;
      curr = next;
    }
    return root;
  }

  void union(int a, int b) {
    final ra = find(a);
    final rb = find(b);
    if (ra != rb) {
      _parent[rb] = ra;
    }
  }
}

class _RawChunkSlice {
  final String text;
  final int? startOffset;
  final int? endOffset;

  const _RawChunkSlice({required this.text, this.startOffset, this.endOffset});
}

class _DocChunksInput {
  final String docId;
  final List<_RawChunkSlice> chunks;

  const _DocChunksInput({required this.docId, required this.chunks});
}

class _PreparedDocWords {
  final String docId;
  final List<String> words;

  const _PreparedDocWords({required this.docId, required this.words});
}

class _LexicalAnalysisInput {
  final List<_DocChunksInput> documents;
  final double threshold;
  final Set<String> excludedPairKeys;

  const _LexicalAnalysisInput({required this.documents, required this.threshold, required this.excludedPairKeys});
}

class _WeightedCluster {
  final List<String> docIds;
  final double similarity;

  const _WeightedCluster({required this.docIds, required this.similarity});
}

class _LexicalAnalysisResult {
  final List<List<String>> exactTextGroups;
  final List<_WeightedCluster> nearDuplicateGroups;
  final Map<String, int> wordCountByDocId;

  const _LexicalAnalysisResult({required this.exactTextGroups, required this.nearDuplicateGroups, required this.wordCountByDocId});
}

class _VectorWire {
  final String documentId;
  final Uint8List vectorData;
  final int vectorDimensions;
  final VectorQuantization quantization;
  final double vectorScale;

  const _VectorWire({
    required this.documentId,
    required this.vectorData,
    required this.vectorDimensions,
    required this.quantization,
    required this.vectorScale,
  });
}

class _SemanticAnalysisInput {
  final List<_VectorWire> vectors;
  final double threshold;
  final Set<String> excludedPairKeys;

  const _SemanticAnalysisInput({required this.vectors, required this.threshold, required this.excludedPairKeys});
}
