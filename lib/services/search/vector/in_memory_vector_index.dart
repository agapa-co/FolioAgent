import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:folio_agent/domain/documents/entities/source_code_language.dart';
import 'package:folio_agent/domain/search/entities/document_embedding.dart';
import 'package:folio_agent/domain/search/contracts/i_embedding_repository.dart';
import 'package:folio_agent/domain/search/contracts/i_vector_index.dart';
import 'package:folio_agent/services/search/vector/vector_quantizer.dart';

/// Compact flat typed-array vector index supporting Int8 quantized (4x lower RAM)
/// and SIMD `Float32x4` cosine retrieval with exact folder/file-type pre-filtering
///.
///
/// Memory footprint for 384-dim embeddings in Int8 mode:
/// - 10,000 chunks ≈ 3.9 MB
/// - 100,000 chunks ≈ 38.8 MB
/// - 250,000 chunks ≈ 97.0 MB
class InMemoryVectorIndex implements IVectorIndex {
  static const int _yieldStride = 20000;

  final IEmbeddingRepository _embeddingRepository;
  final Map<String, _ModelVectorStore> _stores = {};
  final Map<String, Completer<_ModelVectorStore>> _warming = {};

  InMemoryVectorIndex({required IEmbeddingRepository embeddingRepository}) : _embeddingRepository = embeddingRepository;

  /// Number of live vectors currently cached for [embeddingModelId] (for diagnostics/benchmarks).
  int cachedCountForModel(String embeddingModelId) => _stores[embeddingModelId]?.liveCount ?? 0;

  /// Estimated flat buffer bytes held in memory for [embeddingModelId].
  int estimatedMemoryBytesForModel(String embeddingModelId) => _stores[embeddingModelId]?.estimatedBufferBytes ?? 0;

  @override
  Future<void> warmModel(String embeddingModelId) async {
    await _ensureStore(embeddingModelId);
  }

  @override
  Future<void> upsertEntries(String embeddingModelId, List<IndexedVectorEntry> entries) async {
    if (entries.isEmpty) return;
    final store = _stores[embeddingModelId];
    if (store == null) {
      // Not warmed yet — next search will load directly from SQLite.
      return;
    }
    for (final entry in entries) {
      store.upsert(entry);
    }
  }

  @override
  Future<void> removeChunks(List<String> chunkIds, {String? embeddingModelId}) async {
    if (chunkIds.isEmpty) return;
    if (embeddingModelId != null) {
      _stores[embeddingModelId]?.removeAll(chunkIds);
      return;
    }
    for (final store in _stores.values) {
      store.removeAll(chunkIds);
    }
  }

  @override
  Future<void> invalidateModel(String embeddingModelId) async {
    _stores.remove(embeddingModelId);
    _warming.remove(embeddingModelId);
  }

  @override
  Future<void> clear() async {
    _stores.clear();
    _warming.clear();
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
    final store = await _ensureStore(embeddingModelId);
    if (store.liveCount == 0 || store.dimensions != queryVector.length) {
      return const [];
    }

    final normalizedQuery = VectorQuantizer.l2Normalize(queryVector);
    final expandedTypes = fileTypes.isEmpty ? const <String>{} : SourceCodeLanguageRegistry.expandFileTypeAliases(fileTypes);
    final normTags = {for (final t in tagIds) t.trim().toLowerCase()}..remove('');
    final normCols = {for (final c in collectionIds) c.trim().toLowerCase()}..remove('');
    final hasFolderFilter = folderIds.isNotEmpty;
    final hasTypeFilter = expandedTypes.isNotEmpty;
    final hasTagFilter = normTags.isNotEmpty;
    final hasColFilter = normCols.isNotEmpty;

    bool passesFilters(int i) {
      if (store.deleted[i] != 0) return false;
      if (hasFolderFilter && !folderIds.contains(store.folderIds[i])) return false;
      if (hasTypeFilter && !expandedTypes.contains(store.fileExtensions[i])) return false;
      if (modifiedAfterEpochSec != null && store.modifiedEpochs[i] < modifiedAfterEpochSec) return false;
      if (modifiedBeforeEpochSec != null && store.modifiedEpochs[i] > modifiedBeforeEpochSec) return false;
      if (requireAnnotation && !store.hasAnnotations[i]) return false;
      if (hasTagFilter && !store.tagIds[i].any(normTags.contains)) return false;
      if (hasColFilter && !store.collectionIds[i].any(normCols.contains)) return false;
      return true;
    }

    final heap = _MinScoreHeap(topK);
    final dims = store.dimensions;
    final count = store.length;

    if (store.quantization == VectorQuantization.int8) {
      final queryBlob = VectorQuantizer.encodeInt8(normalizedQuery);
      final queryInt8 = Int8List.view(queryBlob.bytes.buffer, queryBlob.bytes.offsetInBytes, dims);
      final queryScale = queryBlob.scale;
      final flat = store.flatInt8!;
      final scales = store.scales!;

      for (var i = 0; i < count; i++) {
        if (i > 0 && (i % _yieldStride) == 0) {
          await Future<void>.delayed(Duration.zero);
        }
        if (!passesFilters(i)) continue;

        final sim = VectorQuantizer.dotProductInt8Flat(queryInt8, queryScale, flat, i * dims, dims, scales[i]);
        if (sim < minSimilarity) continue;
        heap.consider(i, sim);
      }
    } else {
      final querySimd = VectorQuantizer.packFloat32x4(normalizedQuery);
      final lanes = store.simdLanes;
      final flatSimd = store.flatFloat32x4!;

      for (var i = 0; i < count; i++) {
        if (i > 0 && (i % _yieldStride) == 0) {
          await Future<void>.delayed(Duration.zero);
        }
        if (!passesFilters(i)) continue;

        final sim = VectorQuantizer.dotProductFloat32x4(querySimd, flatSimd, i * lanes, lanes);
        if (sim < minSimilarity) continue;
        heap.consider(i, sim);
      }
    }

    final ranked = heap.extractDescending();
    return [
      for (final item in ranked)
        VectorSearchCandidate(
          chunkId: store.chunkIds[item.slot],
          documentId: store.documentIds[item.slot],
          similarity: item.score.clamp(-1.0, 1.0),
        ),
    ];
  }

  Future<_ModelVectorStore> _ensureStore(String embeddingModelId) async {
    final existing = _stores[embeddingModelId];
    if (existing != null) return existing;

    final inflight = _warming[embeddingModelId];
    if (inflight != null) return inflight.future;

    final completer = Completer<_ModelVectorStore>();
    _warming[embeddingModelId] = completer;
    try {
      final entries = await _embeddingRepository.loadVectorsForModel(embeddingModelId);
      final store = _ModelVectorStore.fromEntries(entries);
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
}

/// Flat contiguous typed-array storage for a single embedding model's vectors.
class _ModelVectorStore {
  int dimensions;
  int simdLanes;
  VectorQuantization quantization;
  int _capacity;
  int length = 0;
  int liveCount = 0;

  Int8List? flatInt8;
  Float32List? scales;
  Float32x4List? flatFloat32x4;

  Uint8List deleted;
  final List<String> chunkIds = [];
  final List<String> documentIds = [];
  final List<String> folderIds = [];
  final List<String> fileExtensions = [];
  final List<int> modifiedEpochs = [];
  final List<List<String>> tagIds = [];
  final List<List<String>> collectionIds = [];
  final List<bool> hasAnnotations = [];
  final Map<String, int> _slotByChunkId = {};

  _ModelVectorStore({required this.dimensions, required this.quantization, int initialCapacity = 64})
    : simdLanes = (dimensions + 3) ~/ 4,
      _capacity = math.max(16, initialCapacity),
      deleted = Uint8List(math.max(16, initialCapacity)) {
    if (dimensions > 0) {
      if (quantization == VectorQuantization.int8) {
        flatInt8 = Int8List(_capacity * dimensions);
        scales = Float32List(_capacity);
      } else {
        flatFloat32x4 = Float32x4List(_capacity * simdLanes);
      }
    }
  }

  factory _ModelVectorStore.fromEntries(List<IndexedVectorEntry> entries) {
    if (entries.isEmpty) {
      return _ModelVectorStore(dimensions: 0, quantization: VectorQuantization.int8, initialCapacity: 16);
    }
    final first = entries.first;
    final store = _ModelVectorStore(
      dimensions: first.vectorDimensions,
      quantization: first.quantization,
      initialCapacity: math.max(16, entries.length),
    );
    for (final entry in entries) {
      store.upsert(entry);
    }
    return store;
  }

  int get estimatedBufferBytes {
    if (quantization == VectorQuantization.int8) {
      return (flatInt8?.lengthInBytes ?? 0) + (scales?.lengthInBytes ?? 0) + deleted.lengthInBytes;
    }
    return (flatFloat32x4?.lengthInBytes ?? 0) + deleted.lengthInBytes;
  }

  void upsert(IndexedVectorEntry entry) {
    if (entry.vectorDimensions <= 0) return;

    if (dimensions == 0) {
      dimensions = entry.vectorDimensions;
      simdLanes = (dimensions + 3) ~/ 4;
      quantization = entry.quantization;
      if (quantization == VectorQuantization.int8) {
        flatInt8 = Int8List(_capacity * dimensions);
        scales = Float32List(_capacity);
      } else {
        flatFloat32x4 = Float32x4List(_capacity * simdLanes);
      }
    }

    if (entry.vectorDimensions != dimensions) return;

    final existingSlot = _slotByChunkId[entry.chunkId];
    final int slot;
    if (existingSlot != null) {
      slot = existingSlot;
      if (deleted[slot] != 0) {
        deleted[slot] = 0;
        liveCount += 1;
      }
      documentIds[slot] = entry.documentId;
      folderIds[slot] = entry.folderId;
      fileExtensions[slot] = entry.fileExtension;
      modifiedEpochs[slot] = entry.modifiedEpochSec;
      tagIds[slot] = [for (final t in entry.tagIds) t.toLowerCase()];
      collectionIds[slot] = [for (final c in entry.collectionIds) c.toLowerCase()];
      hasAnnotations[slot] = entry.hasAnnotation;
    } else {
      if (length >= _capacity) {
        _grow();
      }
      slot = length;
      length += 1;
      liveCount += 1;
      deleted[slot] = 0;
      chunkIds.add(entry.chunkId);
      documentIds.add(entry.documentId);
      folderIds.add(entry.folderId);
      fileExtensions.add(entry.fileExtension);
      modifiedEpochs.add(entry.modifiedEpochSec);
      tagIds.add([for (final t in entry.tagIds) t.toLowerCase()]);
      collectionIds.add([for (final c in entry.collectionIds) c.toLowerCase()]);
      hasAnnotations.add(entry.hasAnnotation);
      _slotByChunkId[entry.chunkId] = slot;
    }

    _writeVectorAtSlot(slot, entry);
  }

  void removeAll(List<String> ids) {
    for (final id in ids) {
      final slot = _slotByChunkId.remove(id);
      if (slot != null && deleted[slot] == 0) {
        deleted[slot] = 1;
        liveCount -= 1;
      }
    }
  }

  void _writeVectorAtSlot(int slot, IndexedVectorEntry entry) {
    if (quantization == VectorQuantization.int8) {
      if (entry.quantization == VectorQuantization.int8 && entry.vectorData.lengthInBytes >= dimensions) {
        final signed = Int8List.view(entry.vectorData.buffer, entry.vectorData.offsetInBytes, dimensions);
        flatInt8!.setRange(slot * dimensions, (slot + 1) * dimensions, signed);
        scales![slot] = entry.vectorScale;
      } else {
        final decoded = VectorQuantizer.decode(
          bytes: entry.vectorData,
          dimensions: dimensions,
          quantization: entry.quantization,
          scale: entry.vectorScale,
        );
        final quantized = VectorQuantizer.encodeInt8(decoded);
        final signed = Int8List.view(quantized.bytes.buffer, quantized.bytes.offsetInBytes, dimensions);
        flatInt8!.setRange(slot * dimensions, (slot + 1) * dimensions, signed);
        scales![slot] = quantized.scale;
      }
    } else {
      final decoded = VectorQuantizer.decode(
        bytes: entry.vectorData,
        dimensions: dimensions,
        quantization: entry.quantization,
        scale: entry.vectorScale,
      );
      final packed = VectorQuantizer.packFloat32x4(decoded);
      flatFloat32x4!.setRange(slot * simdLanes, (slot + 1) * simdLanes, packed);
    }
  }

  void _grow() {
    final nextCap = _capacity * 2;
    final nextDeleted = Uint8List(nextCap)..setRange(0, length, deleted);
    deleted = nextDeleted;

    if (quantization == VectorQuantization.int8) {
      final nextFlat = Int8List(nextCap * dimensions)..setRange(0, length * dimensions, flatInt8!);
      final nextScales = Float32List(nextCap)..setRange(0, length, scales!);
      flatInt8 = nextFlat;
      scales = nextScales;
    } else {
      final nextSimd = Float32x4List(nextCap * simdLanes)..setRange(0, length * simdLanes, flatFloat32x4!);
      flatFloat32x4 = nextSimd;
    }
    _capacity = nextCap;
  }
}

class _SlotScore {
  final int slot;
  final double score;

  const _SlotScore(this.slot, this.score);
}

/// Fixed-capacity min-heap retaining the top-K highest cosine scores in $O(N \log K)$.
class _MinScoreHeap {
  final int maxSize;
  final List<_SlotScore> _items = [];

  _MinScoreHeap(this.maxSize);

  void consider(int slot, double score) {
    if (_items.length < maxSize) {
      _items.add(_SlotScore(slot, score));
      _siftUp(_items.length - 1);
      return;
    }
    if (score <= _items[0].score) return;
    _items[0] = _SlotScore(slot, score);
    _siftDown(0);
  }

  List<_SlotScore> extractDescending() {
    final sorted = List<_SlotScore>.of(_items)..sort((a, b) => b.score.compareTo(a.score));
    return sorted;
  }

  void _siftUp(int index) {
    var i = index;
    while (i > 0) {
      final parent = (i - 1) >> 1;
      if (_items[i].score >= _items[parent].score) break;
      final tmp = _items[i];
      _items[i] = _items[parent];
      _items[parent] = tmp;
      i = parent;
    }
  }

  void _siftDown(int index) {
    var i = index;
    final n = _items.length;
    while (true) {
      final left = (i << 1) + 1;
      final right = left + 1;
      var smallest = i;
      if (left < n && _items[left].score < _items[smallest].score) {
        smallest = left;
      }
      if (right < n && _items[right].score < _items[smallest].score) {
        smallest = right;
      }
      if (smallest == i) break;
      final tmp = _items[i];
      _items[i] = _items[smallest];
      _items[smallest] = tmp;
      i = smallest;
    }
  }
}
