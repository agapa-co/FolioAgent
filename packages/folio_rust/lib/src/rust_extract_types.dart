/// Request payload passed to `folio_rust_extract_path_json` / `folio_rust_extract_bytes_json`.
class RustExtractionRequest {
  final String documentId;
  final String fileName;
  final String mimeType;
  final String? locator;
  final String? previousHash;
  final bool hasIndexedChunks;
  final int maxBytes;
  final int targetChunkChars;
  final int maxChunkChars;
  final int overlapChars;

  const RustExtractionRequest({
    required this.documentId,
    required this.fileName,
    required this.mimeType,
    this.locator,
    this.previousHash,
    this.hasIndexedChunks = false,
    this.maxBytes = 0,
    this.targetChunkChars = 900,
    this.maxChunkChars = 1300,
    this.overlapChars = 150,
  });

  Map<String, dynamic> toJson({String? path}) => {
    'path': ?path,
    'document_id': documentId,
    'file_name': fileName,
    'mime_type': mimeType,
    'locator': ?locator,
    'previous_hash': ?previousHash,
    'has_indexed_chunks': hasIndexedChunks,
    'max_bytes': maxBytes < 0 ? 0 : maxBytes,
    'target_chunk_chars': targetChunkChars,
    'max_chunk_chars': maxChunkChars,
    'overlap_chars': overlapChars,
  };
}

/// Chunk emitted by `folio_extract` with exact UTF-16 character offsets.
class RustExtractedChunk {
  final String id;
  final String documentId;
  final int chunkIndex;
  final String extractedText;
  final int? pageNumber;
  final String? heading;
  final int startOffset;
  final int endOffset;
  final String locationMetadata;

  const RustExtractedChunk({
    required this.id,
    required this.documentId,
    required this.chunkIndex,
    required this.extractedText,
    this.pageNumber,
    this.heading,
    required this.startOffset,
    required this.endOffset,
    required this.locationMetadata,
  });

  factory RustExtractedChunk.fromJson(Map<String, dynamic> json) {
    return RustExtractedChunk(
      id: json['id'] as String? ?? '',
      documentId: json['document_id'] as String? ?? '',
      chunkIndex: (json['chunk_index'] as num?)?.toInt() ?? 0,
      extractedText: json['extracted_text'] as String? ?? '',
      pageNumber: (json['page_number'] as num?)?.toInt(),
      heading: json['heading'] as String?,
      startOffset: (json['start_offset'] as num?)?.toInt() ?? 0,
      endOffset: (json['end_offset'] as num?)?.toInt() ?? 0,
      locationMetadata: json['location_metadata'] as String? ?? '{}',
    );
  }
}

/// Outcome returned by a single-pass `folio_extract` extraction call.
class RustExtractionOutcome {
  final String kind;
  final String? contentHash;
  final List<RustExtractedChunk> chunks;
  final String? message;

  const RustExtractionOutcome({required this.kind, this.contentHash, this.chunks = const [], this.message});

  factory RustExtractionOutcome.fromJson(Map<String, dynamic> json) {
    final rawChunks = json['chunks'] as List<dynamic>? ?? const [];
    return RustExtractionOutcome(
      kind: json['kind'] as String? ?? 'failed',
      contentHash: json['content_hash'] as String?,
      chunks: [
        for (final c in rawChunks)
          if (c is Map<String, dynamic>) RustExtractedChunk.fromJson(c),
      ],
      message: json['message'] as String?,
    );
  }
}
