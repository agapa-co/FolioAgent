/// Persisted reading position for an [IndexedDocument] (Drift Schema v2).
///
/// Captures the user's last viewed PDF page / zoom factor or scrollable viewer
/// offset / paragraph anchor so reopening a document resumes cleanly where they left off.
class DocumentReadingState {
  final String documentId;

  /// 1-based page number for paginated formats (PDF).
  final int? pageNumber;

  /// Vertical scroll offset in logical pixels for continuous readers (TXT/MD/DOCX/CSV).
  final double? scrollOffset;

  /// Deterministic paragraph or section anchor identifier (e.g. DOCX `'p-12'`).
  final String? paragraphId;

  /// Last active zoom scale factor in paginated viewers (PDF).
  final double? zoomScale;

  final DateTime updatedAt;

  const DocumentReadingState({
    required this.documentId,
    this.pageNumber,
    this.scrollOffset,
    this.paragraphId,
    this.zoomScale,
    required this.updatedAt,
  });

  DocumentReadingState copyWith({
    int? pageNumber,
    bool clearPageNumber = false,
    double? scrollOffset,
    bool clearScrollOffset = false,
    String? paragraphId,
    bool clearParagraphId = false,
    double? zoomScale,
    bool clearZoomScale = false,
    DateTime? updatedAt,
  }) {
    return DocumentReadingState(
      documentId: documentId,
      pageNumber: clearPageNumber ? null : (pageNumber ?? this.pageNumber),
      scrollOffset: clearScrollOffset ? null : (scrollOffset ?? this.scrollOffset),
      paragraphId: clearParagraphId ? null : (paragraphId ?? this.paragraphId),
      zoomScale: clearZoomScale ? null : (zoomScale ?? this.zoomScale),
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DocumentReadingState &&
          runtimeType == other.runtimeType &&
          documentId == other.documentId &&
          pageNumber == other.pageNumber &&
          scrollOffset == other.scrollOffset &&
          paragraphId == other.paragraphId &&
          zoomScale == other.zoomScale &&
          updatedAt == other.updatedAt;

  @override
  int get hashCode => Object.hash(documentId, pageNumber, scrollOffset, paragraphId, zoomScale, updatedAt);
}
