/// Extracted passage chunk retaining exact source-location anchors.
class DocumentChunk {
  final String id;
  final String documentId;
  final int chunkIndex;
  final String extractedText;
  final int? pageNumber;
  final String? heading;
  final int? startOffset;
  final int? endOffset;

  /// Optional JSON payload for format-specific anchors (DOCX paragraph ID,
  /// spreadsheet sheet/row/col, slide index, EPUB chapter, or OCR bbox).
  final String? locationMetadata;

  const DocumentChunk({
    required this.id,
    required this.documentId,
    required this.chunkIndex,
    required this.extractedText,
    this.pageNumber,
    this.heading,
    this.startOffset,
    this.endOffset,
    this.locationMetadata,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DocumentChunk &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          documentId == other.documentId &&
          chunkIndex == other.chunkIndex &&
          extractedText == other.extractedText &&
          pageNumber == other.pageNumber &&
          heading == other.heading &&
          startOffset == other.startOffset &&
          endOffset == other.endOffset &&
          locationMetadata == other.locationMetadata;

  @override
  int get hashCode => Object.hash(id, documentId, chunkIndex, extractedText, pageNumber, heading, startOffset, endOffset, locationMetadata);
}
