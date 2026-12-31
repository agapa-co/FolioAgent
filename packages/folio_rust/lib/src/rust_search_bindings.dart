import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:folio_rust/src/folio_rust_bindings.dart';
import 'package:folio_rust/src/rust_search_types.dart';

typedef _VecStoreNewNative = Pointer<Void> Function(Uint32 dims, Uint32 quant, Uint64 generation);
typedef _VecStoreNewDart = Pointer<Void> Function(int dims, int quant, int generation);

typedef _VecStoreOpenMmapNative = Int32 Function(Pointer<Uint8> pathPtr, Size pathLen, Pointer<Pointer<Void>> outHandle);
typedef _VecStoreOpenMmapDart = int Function(Pointer<Uint8> pathPtr, int pathLen, Pointer<Pointer<Void>> outHandle);

typedef _VecStoreSaveRemapNative = Int32 Function(Pointer<Void> handle, Pointer<Uint8> pathPtr, Size pathLen);
typedef _VecStoreSaveRemapDart = int Function(Pointer<Void> handle, Pointer<Uint8> pathPtr, int pathLen);

typedef _VecStoreUpsertBatchNative =
    Int32 Function(
      Pointer<Void> handle,
      Pointer<Uint8> metaPtr,
      Size metaLen,
      Pointer<Uint8> flatPtr,
      Size flatLen,
      Pointer<Float> scalesPtr,
      Size scalesLen,
    );
typedef _VecStoreUpsertBatchDart =
    int Function(
      Pointer<Void> handle,
      Pointer<Uint8> metaPtr,
      int metaLen,
      Pointer<Uint8> flatPtr,
      int flatLen,
      Pointer<Float> scalesPtr,
      int scalesLen,
    );

typedef _VecStoreRemoveChunksNative = Int32 Function(Pointer<Void> handle, Pointer<Uint8> idsPtr, Size idsLen);
typedef _VecStoreRemoveChunksDart = int Function(Pointer<Void> handle, Pointer<Uint8> idsPtr, int idsLen);

typedef _VecStoreSearchNative =
    Int32 Function(
      Pointer<Void> handle,
      Pointer<Float> queryPtr,
      Size queryLen,
      Pointer<Uint8> reqPtr,
      Size reqLen,
      Pointer<FolioBuf> outBuf,
    );
typedef _VecStoreSearchDart =
    int Function(Pointer<Void> handle, Pointer<Float> queryPtr, int queryLen, Pointer<Uint8> reqPtr, int reqLen, Pointer<FolioBuf> outBuf);

typedef _VecStoreStatsNative = Int32 Function(Pointer<Void> handle, Pointer<FolioBuf> outBuf);
typedef _VecStoreStatsDart = int Function(Pointer<Void> handle, Pointer<FolioBuf> outBuf);

typedef _VecStoreTrimNative = Int32 Function(Pointer<Void> handle);
typedef _VecStoreTrimDart = int Function(Pointer<Void> handle);

typedef _VecStoreFreeNative = Void Function(Pointer<Void> handle);
typedef _VecStoreFreeDart = void Function(Pointer<Void> handle);

typedef _PoolNormalizeNative =
    Int32 Function(
      Pointer<Float> hiddenPtr,
      Size hiddenLen,
      Pointer<Int64> maskPtr,
      Size maskLen,
      Size batchSize,
      Size seqLen,
      Size hiddenSize,
      Uint32 mode,
      Pointer<Float> outPtr,
      Size outLen,
    );
typedef _PoolNormalizeDart =
    int Function(
      Pointer<Float> hiddenPtr,
      int hiddenLen,
      Pointer<Int64> maskPtr,
      int maskLen,
      int batchSize,
      int seqLen,
      int hiddenSize,
      int mode,
      Pointer<Float> outPtr,
      int outLen,
    );

typedef _TokenizerNewJsonNative = Int32 Function(Pointer<Uint8> jsonPtr, Size jsonLen, Pointer<Pointer<Void>> outHandle);
typedef _TokenizerNewJsonDart = int Function(Pointer<Uint8> jsonPtr, int jsonLen, Pointer<Pointer<Void>> outHandle);

typedef _TokenizerEncodeNative = Int32 Function(Pointer<Void> handle, Pointer<Uint8> reqPtr, Size reqLen, Pointer<FolioBuf> outBuf);
typedef _TokenizerEncodeDart = int Function(Pointer<Void> handle, Pointer<Uint8> reqPtr, int reqLen, Pointer<FolioBuf> outBuf);

typedef _TokenizerFreeNative = Void Function(Pointer<Void> handle);
typedef _TokenizerFreeDart = void Function(Pointer<Void> handle);

typedef _ExcerptJsonNative = Int32 Function(Pointer<Uint8> reqPtr, Size reqLen, Pointer<FolioBuf> outBuf);
typedef _ExcerptJsonDart = int Function(Pointer<Uint8> reqPtr, int reqLen, Pointer<FolioBuf> outBuf);

/// Opaque handle to a native Rust SIMD / `memmap2` [`VectorStore`].
class RustVectorStoreHandle implements Finalizable {
  static final Finalizer<void Function()> _finalizer = Finalizer<void Function()>((fn) => fn());

  final FolioRustSearch _search;
  Pointer<Void> _handle;
  bool _disposed = false;

  RustVectorStoreHandle._(this._search, this._handle) {
    final handle = _handle;
    final freeFn = _search._vecStoreFree;
    _finalizer.attach(this, () => freeFn(handle), detach: this);
  }

  bool get isDisposed => _disposed;

  Pointer<Void> get _liveHandle {
    if (_disposed || _handle == nullptr) {
      throw StateError('RustVectorStoreHandle has been disposed.');
    }
    return _handle;
  }

  /// Atomically compacts & persists the store to a `.fvec` file and remaps via OS `mmap`.
  void saveAndRemap(String fvecPath) {
    final pathBytes = utf8.encode(fvecPath);
    final pathPtr = malloc<Uint8>(pathBytes.length);
    try {
      pathPtr.asTypedList(pathBytes.length).setAll(0, pathBytes);
      final code = _search._vecStoreSaveRemap(_liveHandle, pathPtr, pathBytes.length);
      _search._engine.throwIfError(code);
    } finally {
      malloc.free(pathPtr);
    }
  }

  /// Batch-upserts vectors using one contiguous zero-copy byte buffer and scale array.
  void upsertBatch(List<RustVectorUpsertItem> items) {
    if (items.isEmpty) return;
    var totalBytes = 0;
    for (final item in items) {
      totalBytes += item.bytes.length;
    }

    final metaList = <Map<String, dynamic>>[];
    final flatPtr = totalBytes == 0 ? nullptr : malloc<Uint8>(totalBytes);
    final scalesPtr = malloc<Float>(items.length);
    try {
      final flatView = totalBytes == 0 ? null : flatPtr.asTypedList(totalBytes);
      final scalesView = scalesPtr.asTypedList(items.length);
      var offset = 0;
      for (var i = 0; i < items.length; i++) {
        final item = items[i];
        if (item.bytes.isNotEmpty) {
          flatView!.setRange(offset, offset + item.bytes.length, item.bytes);
        }
        scalesView[i] = item.scale;
        metaList.add({
          'chunk_id': item.chunkId,
          'document_id': item.documentId,
          'folder_id': item.folderId,
          'file_extension': item.fileExtension,
          'quantization': item.quantization.wireName,
          'byte_offset': offset,
          'byte_len': item.bytes.length,
          if (item.modifiedEpochSec > 0) 'modified_epoch': item.modifiedEpochSec,
          if (item.tagIds.isNotEmpty) 'tag_ids': item.tagIds,
          if (item.collectionIds.isNotEmpty) 'collection_ids': item.collectionIds,
          if (item.hasAnnotation) 'has_annotation': true,
        });
        offset += item.bytes.length;
      }

      final metaBytes = utf8.encode(jsonEncode(metaList));
      final metaPtr = malloc<Uint8>(metaBytes.length);
      try {
        metaPtr.asTypedList(metaBytes.length).setAll(0, metaBytes);
        final code = _search._vecStoreUpsertBatch(_liveHandle, metaPtr, metaBytes.length, flatPtr, totalBytes, scalesPtr, items.length);
        _search._engine.throwIfError(code);
      } finally {
        malloc.free(metaPtr);
      }
    } finally {
      if (flatPtr != nullptr) malloc.free(flatPtr);
      malloc.free(scalesPtr);
    }
  }

  /// Removes chunk IDs by marking tombstones in O(1) per chunk.
  void removeChunks(List<String> chunkIds) {
    if (chunkIds.isEmpty) return;
    final idsBytes = utf8.encode(jsonEncode(chunkIds));
    final idsPtr = malloc<Uint8>(idsBytes.length);
    try {
      idsPtr.asTypedList(idsBytes.length).setAll(0, idsBytes);
      final code = _search._vecStoreRemoveChunks(_liveHandle, idsPtr, idsBytes.length);
      _search._engine.throwIfError(code);
    } finally {
      malloc.free(idsPtr);
    }
  }

  /// Runs runtime-dispatched AVX2/NEON SIMD top-K search with pre-filter bitsets.
  List<RustVectorSearchHit> search({
    required Float32List queryVector,
    List<String> folderIds = const [],
    List<String> fileTypes = const [],
    int topK = 100,
    double minSimilarity = 0.0,
    int? modifiedAfterEpochSec,
    int? modifiedBeforeEpochSec,
    List<String> tagIds = const [],
    List<String> collectionIds = const [],
    bool requireAnnotation = false,
  }) {
    if (queryVector.isEmpty || topK <= 0) return const [];
    final qPtr = malloc<Float>(queryVector.length);
    final reqBytes = utf8.encode(
      jsonEncode({
        'folder_ids': folderIds,
        'file_types': fileTypes,
        'top_k': topK,
        'min_similarity': minSimilarity,
        if (modifiedAfterEpochSec != null) 'modified_after_epoch': modifiedAfterEpochSec,
        if (modifiedBeforeEpochSec != null) 'modified_before_epoch': modifiedBeforeEpochSec,
        if (tagIds.isNotEmpty) 'tag_ids': tagIds,
        if (collectionIds.isNotEmpty) 'collection_ids': collectionIds,
        if (requireAnnotation) 'require_annotation': true,
      }),
    );
    final reqPtr = malloc<Uint8>(reqBytes.length);
    try {
      qPtr.asTypedList(queryVector.length).setAll(0, queryVector);
      reqPtr.asTypedList(reqBytes.length).setAll(0, reqBytes);
      final jsonStr = _search._engine.consumeJsonBuffer(
        (outBuf) => _search._vecStoreSearch(_liveHandle, qPtr, queryVector.length, reqPtr, reqBytes.length, outBuf),
      );
      final raw = jsonDecode(jsonStr) as List<dynamic>;
      return [
        for (final item in raw)
          if (item is Map<String, dynamic>) RustVectorSearchHit.fromJson(item),
      ];
    } finally {
      malloc.free(qPtr);
      malloc.free(reqPtr);
    }
  }

  /// Reads live store diagnostics (`liveCount`, `isMmapBacked`, `estimatedHeapBytes`).
  RustVectorStoreStats stats() {
    final jsonStr = _search._engine.consumeJsonBuffer((outBuf) => _search._vecStoreStats(_liveHandle, outBuf));
    return RustVectorStoreStats.fromJson(jsonDecode(jsonStr) as Map<String, dynamic>);
  }

  /// Advises OS to drop cold mapped pages (`MADV_DONTNEED`).
  void trim() {
    if (_disposed) return;
    final code = _search._vecStoreTrim(_liveHandle);
    _search._engine.throwIfError(code);
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _finalizer.detach(this);
    _search._vecStoreFree(_handle);
    _handle = nullptr;
  }
}

/// Opaque handle to a native Rust HuggingFace `tokenizer.json` tokenizer.
class RustTokenizerHandle implements Finalizable {
  static final Finalizer<void Function()> _finalizer = Finalizer<void Function()>((fn) => fn());

  final FolioRustSearch _search;
  Pointer<Void> _handle;
  bool _disposed = false;

  RustTokenizerHandle._(this._search, this._handle) {
    final handle = _handle;
    final freeFn = _search._tokenizerFree;
    _finalizer.attach(this, () => freeFn(handle), detach: this);
  }

  Pointer<Void> get _liveHandle {
    if (_disposed || _handle == nullptr) {
      throw StateError('RustTokenizerHandle has been disposed.');
    }
    return _handle;
  }

  RustEncodedBatch encodeBatch(List<String> texts, {int maxLength = 256}) {
    final reqBytes = utf8.encode(jsonEncode({'texts': texts, 'max_length': maxLength}));
    final reqPtr = malloc<Uint8>(reqBytes.length);
    try {
      reqPtr.asTypedList(reqBytes.length).setAll(0, reqBytes);
      final jsonStr = _search._engine.consumeJsonBuffer(
        (outBuf) => _search._tokenizerEncodeBatch(_liveHandle, reqPtr, reqBytes.length, outBuf),
      );
      return RustEncodedBatch.fromJson(jsonDecode(jsonStr) as Map<String, dynamic>);
    } finally {
      malloc.free(reqPtr);
    }
  }

  RustEncodedBatch encodePairBatch(List<(String, String)> pairs, {int maxLength = 512}) {
    final reqBytes = utf8.encode(
      jsonEncode({
        'pairs': [
          for (final (a, b) in pairs) [a, b],
        ],
        'max_length': maxLength,
      }),
    );
    final reqPtr = malloc<Uint8>(reqBytes.length);
    try {
      reqPtr.asTypedList(reqBytes.length).setAll(0, reqBytes);
      final jsonStr = _search._engine.consumeJsonBuffer(
        (outBuf) => _search._tokenizerEncodePairBatch(_liveHandle, reqPtr, reqBytes.length, outBuf),
      );
      return RustEncodedBatch.fromJson(jsonDecode(jsonStr) as Map<String, dynamic>);
    } finally {
      malloc.free(reqPtr);
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _finalizer.detach(this);
    _search._tokenizerFree(_handle);
    _handle = nullptr;
  }
}

/// Native search, mmap SIMD vector index, pooling, tokenizer, and excerpt facade.
class FolioRustSearch {
  final FolioRustEngine _engine;

  late final _VecStoreNewDart _vecStoreNew;
  late final _VecStoreOpenMmapDart _vecStoreOpenMmap;
  late final _VecStoreSaveRemapDart _vecStoreSaveRemap;
  late final _VecStoreUpsertBatchDart _vecStoreUpsertBatch;
  late final _VecStoreRemoveChunksDart _vecStoreRemoveChunks;
  late final _VecStoreSearchDart _vecStoreSearch;
  late final _VecStoreStatsDart _vecStoreStats;
  late final _VecStoreTrimDart _vecStoreTrim;
  late final _VecStoreFreeDart _vecStoreFree;
  late final _PoolNormalizeDart _poolNormalize;
  late final _TokenizerNewJsonDart _tokenizerNewJson;
  late final _TokenizerEncodeDart _tokenizerEncodeBatch;
  late final _TokenizerEncodeDart _tokenizerEncodePairBatch;
  late final _TokenizerFreeDart _tokenizerFree;
  late final _ExcerptJsonDart _excerptJson;

  FolioRustSearch(this._engine) {
    final lib = _engine.library;
    _vecStoreNew = lib.lookupFunction<_VecStoreNewNative, _VecStoreNewDart>('folio_rust_vec_store_new');
    _vecStoreOpenMmap = lib.lookupFunction<_VecStoreOpenMmapNative, _VecStoreOpenMmapDart>('folio_rust_vec_store_open_mmap');
    _vecStoreSaveRemap = lib.lookupFunction<_VecStoreSaveRemapNative, _VecStoreSaveRemapDart>('folio_rust_vec_store_save_and_remap');
    _vecStoreUpsertBatch = lib.lookupFunction<_VecStoreUpsertBatchNative, _VecStoreUpsertBatchDart>('folio_rust_vec_store_upsert_batch');
    _vecStoreRemoveChunks = lib.lookupFunction<_VecStoreRemoveChunksNative, _VecStoreRemoveChunksDart>(
      'folio_rust_vec_store_remove_chunks',
    );
    _vecStoreSearch = lib.lookupFunction<_VecStoreSearchNative, _VecStoreSearchDart>('folio_rust_vec_store_search');
    _vecStoreStats = lib.lookupFunction<_VecStoreStatsNative, _VecStoreStatsDart>('folio_rust_vec_store_stats');
    _vecStoreTrim = lib.lookupFunction<_VecStoreTrimNative, _VecStoreTrimDart>('folio_rust_vec_store_trim');
    _vecStoreFree = lib.lookupFunction<_VecStoreFreeNative, _VecStoreFreeDart>('folio_rust_vec_store_free');
    _poolNormalize = lib.lookupFunction<_PoolNormalizeNative, _PoolNormalizeDart>('folio_rust_search_pool_normalize');
    _tokenizerNewJson = lib.lookupFunction<_TokenizerNewJsonNative, _TokenizerNewJsonDart>('folio_rust_tokenizer_new_json');
    _tokenizerEncodeBatch = lib.lookupFunction<_TokenizerEncodeNative, _TokenizerEncodeDart>('folio_rust_tokenizer_encode_batch');
    _tokenizerEncodePairBatch = lib.lookupFunction<_TokenizerEncodeNative, _TokenizerEncodeDart>('folio_rust_tokenizer_encode_pair_batch');
    _tokenizerFree = lib.lookupFunction<_TokenizerFreeNative, _TokenizerFreeDart>('folio_rust_tokenizer_free');
    _excerptJson = lib.lookupFunction<_ExcerptJsonNative, _ExcerptJsonDart>('folio_rust_search_build_excerpt_json');
  }

  /// Creates an in-memory Rust SIMD vector store (which can be saved & remapped to `.fvec`).
  RustVectorStoreHandle createVectorStore({
    int dimensions = 0,
    RustVectorQuantKind quantization = RustVectorQuantKind.int8,
    int generation = 1,
  }) {
    final handle = _vecStoreNew(dimensions, quantization.code, generation);
    if (handle == nullptr) {
      _engine.throwIfError(7);
    }
    return RustVectorStoreHandle._(this, handle);
  }

  /// Opens an existing `.fvec` vector cache via OS `mmap` in `< 3 ms`.
  RustVectorStoreHandle openVectorStoreMmap(String fvecPath) {
    final pathBytes = utf8.encode(fvecPath);
    final pathPtr = malloc<Uint8>(pathBytes.length);
    final outHandle = malloc<Pointer<Void>>();
    outHandle.value = nullptr;
    try {
      pathPtr.asTypedList(pathBytes.length).setAll(0, pathBytes);
      final code = _vecStoreOpenMmap(pathPtr, pathBytes.length, outHandle);
      _engine.throwIfError(code);
      return RustVectorStoreHandle._(this, outHandle.value);
    } finally {
      malloc.free(pathPtr);
      malloc.free(outHandle);
    }
  }

  /// Zero-copy SIMD attention-mask pooling + L2 normalization for ONNX output tensors.
  Float32List poolAndNormalize({
    required Float32List hidden,
    required Int64List attentionMask,
    required int batchSize,
    required int seqLen,
    required int hiddenSize,
    RustPoolingMode mode = RustPoolingMode.mean,
  }) {
    final outLen = batchSize * hiddenSize;
    if (outLen == 0) return Float32List(0);
    final hiddenPtr = malloc<Float>(hidden.length);
    final maskPtr = attentionMask.isEmpty ? nullptr : malloc<Int64>(attentionMask.length);
    final outPtr = malloc<Float>(outLen);
    try {
      hiddenPtr.asTypedList(hidden.length).setAll(0, hidden);
      if (attentionMask.isNotEmpty) {
        maskPtr.asTypedList(attentionMask.length).setAll(0, attentionMask);
      }
      final code = _poolNormalize(
        hiddenPtr,
        hidden.length,
        maskPtr,
        attentionMask.length,
        batchSize,
        seqLen,
        hiddenSize,
        mode.code,
        outPtr,
        outLen,
      );
      _engine.throwIfError(code);
      return Float32List.fromList(outPtr.asTypedList(outLen));
    } finally {
      malloc.free(hiddenPtr);
      if (maskPtr != nullptr) malloc.free(maskPtr);
      malloc.free(outPtr);
    }
  }

  /// Loads a HuggingFace `tokenizer.json` into a native Rust tokenizer handle.
  RustTokenizerHandle loadTokenizerJson(String rawJson) {
    final jsonBytes = utf8.encode(rawJson);
    final jsonPtr = malloc<Uint8>(jsonBytes.length);
    final outHandle = malloc<Pointer<Void>>();
    outHandle.value = nullptr;
    try {
      jsonPtr.asTypedList(jsonBytes.length).setAll(0, jsonBytes);
      final code = _tokenizerNewJson(jsonPtr, jsonBytes.length, outHandle);
      _engine.throwIfError(code);
      return RustTokenizerHandle._(this, outHandle.value);
    } finally {
      malloc.free(jsonPtr);
      malloc.free(outHandle);
    }
  }

  /// Builds a highlighted excerpt using native `aho-corasick` with exact UTF-16 spans.
  RustExcerptResult buildExcerpt(String text, List<String> needles, {int maxChars = 220}) {
    final reqBytes = utf8.encode(jsonEncode({'text': text, 'needles': needles, 'max_chars': maxChars}));
    final reqPtr = malloc<Uint8>(reqBytes.length);
    try {
      reqPtr.asTypedList(reqBytes.length).setAll(0, reqBytes);
      final jsonStr = _engine.consumeJsonBuffer((outBuf) => _excerptJson(reqPtr, reqBytes.length, outBuf));
      return RustExcerptResult.fromJson(jsonDecode(jsonStr) as Map<String, dynamic>);
    } finally {
      malloc.free(reqPtr);
    }
  }
}
