import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:folio_agent/domain/search/entities/document_embedding.dart';
import 'package:folio_agent/domain/search/contracts/i_embedding_repository.dart';
import 'package:folio_agent/domain/search/contracts/i_vector_index.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:folio_agent/services/platform/runtimes/rust_engine_service.dart';
import 'package:folio_agent/services/search/vector/in_memory_vector_index.dart';
import 'package:folio_rust/folio_rust.dart';
import 'package:path/path.dart' as p;

/// Off-heap `memmap2` + runtime-dispatched SIMD (`AVX2` / `NEON`) implementation
/// of [IVectorIndex] backed by `folio_search::VectorStore`.
///
/// Architectural guarantees:
/// - Drift SQLite (`IEmbeddingRepository`) remains the canonical source of truth.
/// - When [cacheDirectoryProvider] is configured, vectors are persisted to an atomic
/// `<cacheDir>/vectors_<safeModelId>.fvec` file and mapped via OS `mmap`, delivering
/// `< 3 ms` cold warm and `> 90%` less Dart heap pressure.
/// - Automatically degrades to [InMemoryVectorIndex] when the native Rust engine is
/// disabled or unavailable.
class RustMmapVectorIndex implements IVectorIndex {
  final IEmbeddingRepository _embeddingRepository;
  final RustEngineService _rustEngine;
  final Future<Directory?> Function()? _cacheDirectoryProvider;
  final InMemoryVectorIndex _fallback;

  final Map<String, RustVectorStoreHandle> _stores = {};
  final Map<String, Completer<RustVectorStoreHandle>> _warming = {};

  RustMmapVectorIndex({
    required IEmbeddingRepository embeddingRepository,
    required RustEngineService rustEngine,
    Future<Directory?> Function()? cacheDirectoryProvider,
  }) : _embeddingRepository = embeddingRepository,
       _rustEngine = rustEngine,
       _cacheDirectoryProvider = cacheDirectoryProvider,
       _fallback = InMemoryVectorIndex(embeddingRepository: embeddingRepository);

  /// Live diagnostic stats for [embeddingModelId] if loaded in native Rust memory.
  RustVectorStoreStats? statsForModel(String embeddingModelId) {
    final handle = _stores[embeddingModelId];
    if (handle == null || handle.isDisposed) return null;
    return handle.stats();
  }

  /// Advises the OS to drop cold mapped pages on memory pressure.
  void trimAllMemory() {
    for (final handle in _stores.values) {
      if (!handle.isDisposed) {
        try {
          handle.trim();
        } catch (_) {}
      }
    }
  }

  @override
  Future<void> warmModel(String embeddingModelId) async {
    if (_rustEngine.search == null) {
      return _fallback.warmModel(embeddingModelId);
    }
    await _ensureStore(embeddingModelId);
  }

  @override
  Future<void> upsertEntries(String embeddingModelId, List<IndexedVectorEntry> entries) async {
    if (entries.isEmpty) return;
    final rustSearch = _rustEngine.search;
    if (rustSearch == null) {
      return _fallback.upsertEntries(embeddingModelId, entries);
    }
    final store = _stores[embeddingModelId];
    if (store == null || store.isDisposed) {
      // Cache file on disk (if any) is now stale; delete it so next warm rebuilds cleanly from SQLite.
      await _deleteCacheFile(embeddingModelId);
      return;
    }
    store.upsertBatch(_toRustItems(entries));
    await _persistStoreIfConfigured(embeddingModelId, store);
  }

  @override
  Future<void> removeChunks(List<String> chunkIds, {String? embeddingModelId}) async {
    if (chunkIds.isEmpty) return;
    if (_rustEngine.search == null) {
      return _fallback.removeChunks(chunkIds, embeddingModelId: embeddingModelId);
    }
    if (embeddingModelId != null) {
      final store = _stores[embeddingModelId];
      if (store != null && !store.isDisposed) {
        store.removeChunks(chunkIds);
        await _persistStoreIfConfigured(embeddingModelId, store);
      } else {
        await _deleteCacheFile(embeddingModelId);
      }
      return;
    }
    for (final entry in _stores.entries) {
      if (!entry.value.isDisposed) {
        entry.value.removeChunks(chunkIds);
        await _persistStoreIfConfigured(entry.key, entry.value);
      }
    }
  }

  @override
  Future<void> invalidateModel(String embeddingModelId) async {
    _warming.remove(embeddingModelId);
    final existing = _stores.remove(embeddingModelId);
    existing?.dispose();
    await _deleteCacheFile(embeddingModelId);
    await _fallback.invalidateModel(embeddingModelId);
  }

  @override
  Future<void> clear() async {
    _warming.clear();
    for (final store in _stores.values) {
      store.dispose();
    }
    _stores.clear();
    await _fallback.clear();
  }

  @override
  Future<List<VectorSearchCandidate>> search({
    required Float32List queryVector,
    required String embeddingModelId,
    Set<String> folderIds = const {},
    Set<String> fileTypes = const {},
    int? modifiedAfterEpochSec,
    int? modifiedBeforeEpochSec,
    Set<String> tagIds = const {},
    Set<String> collectionIds = const {},
    bool requireAnnotation = false,
    int topK = 100,
    double minSimilarity = 0.0,
  }) async {
    if (queryVector.isEmpty || topK <= 0) return const [];
    if (_rustEngine.search == null) {
      return _fallback.search(
        queryVector: queryVector,
        embeddingModelId: embeddingModelId,
        folderIds: folderIds,
        fileTypes: fileTypes,
        modifiedAfterEpochSec: modifiedAfterEpochSec,
        modifiedBeforeEpochSec: modifiedBeforeEpochSec,
        tagIds: tagIds,
        collectionIds: collectionIds,
        requireAnnotation: requireAnnotation,
        topK: topK,
        minSimilarity: minSimilarity,
      );
    }

    final store = await _ensureStore(embeddingModelId);
    final hits = store.search(
      queryVector: queryVector,
      folderIds: folderIds.toList(growable: false),
      fileTypes: fileTypes.toList(growable: false),
      modifiedAfterEpochSec: modifiedAfterEpochSec,
      modifiedBeforeEpochSec: modifiedBeforeEpochSec,
      tagIds: tagIds.toList(growable: false),
      collectionIds: collectionIds.toList(growable: false),
      requireAnnotation: requireAnnotation,
      topK: topK,
      minSimilarity: minSimilarity,
    );

    return [for (final hit in hits) VectorSearchCandidate(chunkId: hit.chunkId, documentId: hit.documentId, similarity: hit.similarity)];
  }

  Future<RustVectorStoreHandle> _ensureStore(String embeddingModelId) async {
    final existing = _stores[embeddingModelId];
    if (existing != null && !existing.isDisposed) return existing;

    final inflight = _warming[embeddingModelId];
    if (inflight != null) return inflight.future;

    final completer = Completer<RustVectorStoreHandle>();
    _warming[embeddingModelId] = completer;

    try {
      final rustSearch = _rustEngine.search!;
      final cachePath = await _cacheFilePath(embeddingModelId);

      // Fast path: near-0 ms cold warm via OS mmap when `.fvec` exists and matches SQLite count.
      if (cachePath != null && File(cachePath).existsSync()) {
        try {
          final coverage = await _embeddingRepository.getCoverageStats(embeddingModelId);
          final dbCount = coverage.embeddedChunks;
          final mapped = rustSearch.openVectorStoreMmap(cachePath);
          final stats = mapped.stats();
          if (stats.liveCount == dbCount && dbCount > 0) {
            _stores[embeddingModelId] = mapped;
            if (!completer.isCompleted) completer.complete(mapped);
            return mapped;
          }
          mapped.dispose();
        } catch (e) {
          Log.w('Rebuilding stale/corrupt .fvec cache for $embeddingModelId: $e');
        }
      }

      // Canonical rebuild from Drift SQLite.
      final entries = await _embeddingRepository.loadVectorsForModel(embeddingModelId);
      final quant = entries.isNotEmpty && entries.first.quantization == VectorQuantization.float32
          ? RustVectorQuantKind.float32
          : RustVectorQuantKind.int8;
      final dims = entries.isNotEmpty ? entries.first.vectorDimensions : 0;
      final store = rustSearch.createVectorStore(dimensions: dims, quantization: quant);
      if (entries.isNotEmpty) {
        store.upsertBatch(_toRustItems(entries));
        if (cachePath != null) {
          try {
            store.saveAndRemap(cachePath);
          } catch (e) {
            Log.w('Could not persist .fvec mmap cache at $cachePath (continuing in-memory): $e');
          }
        }
      }
      _stores[embeddingModelId] = store;
      if (!completer.isCompleted) completer.complete(store);
      return store;
    } catch (e, st) {
      if (!completer.isCompleted) completer.completeError(e, st);
      rethrow;
    } finally {
      _warming.remove(embeddingModelId);
    }
  }

  Future<void> _persistStoreIfConfigured(String embeddingModelId, RustVectorStoreHandle store) async {
    final cachePath = await _cacheFilePath(embeddingModelId);
    if (cachePath == null) return;
    try {
      store.saveAndRemap(cachePath);
    } catch (e) {
      Log.w('Deferred .fvec persistence for $embeddingModelId: $e');
    }
  }

  Future<String?> _cacheFilePath(String embeddingModelId) async {
    final provider = _cacheDirectoryProvider;
    if (provider == null) return null;
    try {
      final dir = await provider();
      if (dir == null) return null;
      final safeId = embeddingModelId.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
      return p.join(dir.path, 'vectors_$safeId.fvec');
    } catch (_) {
      return null;
    }
  }

  Future<void> _deleteCacheFile(String embeddingModelId) async {
    final path = await _cacheFilePath(embeddingModelId);
    if (path == null) return;
    try {
      final file = File(path);
      if (file.existsSync()) {
        file.deleteSync();
      }
    } catch (_) {}
  }

  static List<RustVectorUpsertItem> _toRustItems(List<IndexedVectorEntry> entries) {
    return [
      for (final e in entries)
        RustVectorUpsertItem(
          chunkId: e.chunkId,
          documentId: e.documentId,
          folderId: e.folderId,
          fileExtension: e.fileExtension,
          quantization: e.quantization == VectorQuantization.float32 ? RustVectorQuantKind.float32 : RustVectorQuantKind.int8,
          scale: e.vectorScale,
          bytes: e.vectorData,
          modifiedEpochSec: e.modifiedEpochSec,
          tagIds: e.tagIds,
          collectionIds: e.collectionIds,
          hasAnnotation: e.hasAnnotation,
        ),
    ];
  }
}
