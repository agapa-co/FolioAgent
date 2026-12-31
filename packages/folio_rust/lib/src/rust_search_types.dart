import 'dart:typed_data';

/// Vector quantization kind matching `folio_search::VectorQuantKind`.
enum RustVectorQuantKind {
  int8(0, 'int8'),
  float32(1, 'float32');

  final int code;
  final String wireName;
  const RustVectorQuantKind(this.code, this.wireName);
}

/// Pooling mode matching `folio_search::PoolingMode`.
enum RustPoolingMode {
  mean(0),
  cls(1),
  pooled2d(2);

  final int code;
  const RustPoolingMode(this.code);
}

/// Batch upsert item for `RustVectorStoreHandle.upsertBatch`.
class RustVectorUpsertItem {
  final String chunkId;
  final String documentId;
  final String folderId;
  final String fileExtension;
  final RustVectorQuantKind quantization;
  final double scale;
  final Uint8List bytes;
  final int modifiedEpochSec;
  final List<String> tagIds;
  final List<String> collectionIds;
  final bool hasAnnotation;

  const RustVectorUpsertItem({
    required this.chunkId,
    required this.documentId,
    required this.folderId,
    required this.fileExtension,
    required this.quantization,
    required this.scale,
    required this.bytes,
    this.modifiedEpochSec = 0,
    this.tagIds = const [],
    this.collectionIds = const [],
    this.hasAnnotation = false,
  });
}

/// Ranked candidate returned by `folio_rust_vec_store_search`.
class RustVectorSearchHit {
  final String chunkId;
  final String documentId;
  final double similarity;

  const RustVectorSearchHit({required this.chunkId, required this.documentId, required this.similarity});

  factory RustVectorSearchHit.fromJson(Map<String, dynamic> json) {
    return RustVectorSearchHit(
      chunkId: json['chunk_id'] as String? ?? '',
      documentId: json['document_id'] as String? ?? '',
      similarity: (json['similarity'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

/// Diagnostic stats returned by `folio_rust_vec_store_stats`.
class RustVectorStoreStats {
  final int dimensions;
  final int liveCount;
  final int totalSlots;
  final int generation;
  final bool isMmapBacked;
  final int estimatedHeapBytes;

  const RustVectorStoreStats({
    required this.dimensions,
    required this.liveCount,
    required this.totalSlots,
    required this.generation,
    required this.isMmapBacked,
    required this.estimatedHeapBytes,
  });

  factory RustVectorStoreStats.fromJson(Map<String, dynamic> json) {
    return RustVectorStoreStats(
      dimensions: (json['dimensions'] as num?)?.toInt() ?? 0,
      liveCount: (json['live_count'] as num?)?.toInt() ?? 0,
      totalSlots: (json['total_slots'] as num?)?.toInt() ?? 0,
      generation: (json['generation'] as num?)?.toInt() ?? 0,
      isMmapBacked: json['is_mmap_backed'] as bool? ?? false,
      estimatedHeapBytes: (json['estimated_heap_bytes'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Padded batch tensors returned by `RustTokenizerHandle`.
class RustEncodedBatch {
  final int batchSize;
  final int sequenceLength;
  final Int64List inputIds;
  final Int64List attentionMask;
  final Int64List tokenTypeIds;

  const RustEncodedBatch({
    required this.batchSize,
    required this.sequenceLength,
    required this.inputIds,
    required this.attentionMask,
    required this.tokenTypeIds,
  });

  factory RustEncodedBatch.fromJson(Map<String, dynamic> json) {
    Int64List toI64(String key) {
      final raw = json[key] as List<dynamic>? ?? const [];
      final out = Int64List(raw.length);
      for (var i = 0; i < raw.length; i++) {
        out[i] = (raw[i] as num).toInt();
      }
      return out;
    }

    return RustEncodedBatch(
      batchSize: (json['batch_size'] as num?)?.toInt() ?? 0,
      sequenceLength: (json['sequence_length'] as num?)?.toInt() ?? 0,
      inputIds: toI64('input_ids'),
      attentionMask: toI64('attention_mask'),
      tokenTypeIds: toI64('token_type_ids'),
    );
  }
}

/// Exact UTF-16 highlight span emitted by `folio_search::build_excerpt`.
class RustHighlightSpan {
  final int start;
  final int end;

  const RustHighlightSpan({required this.start, required this.end});

  factory RustHighlightSpan.fromJson(Map<String, dynamic> json) {
    return RustHighlightSpan(start: (json['start'] as num?)?.toInt() ?? 0, end: (json['end'] as num?)?.toInt() ?? 0);
  }
}

/// Highlighted excerpt returned by `folio_rust_search_build_excerpt_json`.
class RustExcerptResult {
  final String excerpt;
  final List<RustHighlightSpan> spans;
  final int? firstMatchOffset;
  final int? firstMatchLength;

  const RustExcerptResult({required this.excerpt, required this.spans, this.firstMatchOffset, this.firstMatchLength});

  factory RustExcerptResult.fromJson(Map<String, dynamic> json) {
    final rawSpans = json['spans'] as List<dynamic>? ?? const [];
    return RustExcerptResult(
      excerpt: json['excerpt'] as String? ?? '',
      spans: [
        for (final s in rawSpans)
          if (s is Map<String, dynamic>) RustHighlightSpan.fromJson(s),
      ],
      firstMatchOffset: (json['first_match_offset'] as num?)?.toInt(),
      firstMatchLength: (json['first_match_length'] as num?)?.toInt(),
    );
  }
}
