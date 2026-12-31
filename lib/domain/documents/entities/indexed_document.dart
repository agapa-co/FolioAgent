import 'package:folio_agent/domain/common/document_locator.dart';

/// Lifecycle state of an [IndexedDocument] inside the indexing pipeline.
enum ExtractionStatus {
  /// File has been discovered and its metadata persisted; text extraction pending.
  pending,

  /// Parser / chunker is actively processing this document.
  indexing,

  /// Text extraction and FTS5 chunk indexing completed cleanly.
  indexed,

  /// Extraction failed; see [IndexedDocument.errorMessage].
  failed,

  /// Skipped due to unsupported format, empty content, or size limit.
  skipped,

  /// Original file is no longer reachable at its stored [DocumentLocator].
  missing;

  static ExtractionStatus fromStorageKey(String key) {
    return ExtractionStatus.values.firstWhere((v) => v.name == key, orElse: () => ExtractionStatus.pending);
  }
}

/// Discovered local document tied permanently to its original [DocumentLocator].
class IndexedDocument {
  final String id;
  final String folderId;
  final DocumentLocator locator;

  /// Path relative to the parent [IndexedFolder] root (normalized with `/`).
  final String relativePath;
  final String fileName;
  final String mimeType;
  final int fileSize;
  final DateTime lastModified;
  final String? contentHash;
  final ExtractionStatus extractionStatus;
  final DateTime? lastIndexedAt;
  final String? errorMessage;

  const IndexedDocument({
    required this.id,
    required this.folderId,
    required this.locator,
    required this.relativePath,
    required this.fileName,
    required this.mimeType,
    required this.fileSize,
    required this.lastModified,
    this.contentHash,
    this.extractionStatus = ExtractionStatus.pending,
    this.lastIndexedAt,
    this.errorMessage,
  });

  /// Lowercase file extension without leading dot, or empty string if none.
  String get fileExtension {
    final dot = fileName.lastIndexOf('.');
    if (dot <= 0 || dot == fileName.length - 1) return '';
    return fileName.substring(dot + 1).toLowerCase();
  }

  IndexedDocument copyWith({
    String? relativePath,
    String? fileName,
    String? mimeType,
    int? fileSize,
    DateTime? lastModified,
    String? contentHash,
    ExtractionStatus? extractionStatus,
    DateTime? lastIndexedAt,
    String? errorMessage,
    bool clearErrorMessage = false,
  }) {
    return IndexedDocument(
      id: id,
      folderId: folderId,
      locator: locator,
      relativePath: relativePath ?? this.relativePath,
      fileName: fileName ?? this.fileName,
      mimeType: mimeType ?? this.mimeType,
      fileSize: fileSize ?? this.fileSize,
      lastModified: lastModified ?? this.lastModified,
      contentHash: contentHash ?? this.contentHash,
      extractionStatus: extractionStatus ?? this.extractionStatus,
      lastIndexedAt: lastIndexedAt ?? this.lastIndexedAt,
      errorMessage: clearErrorMessage ? null : (errorMessage ?? this.errorMessage),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is IndexedDocument &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          folderId == other.folderId &&
          locator == other.locator &&
          relativePath == other.relativePath &&
          fileName == other.fileName &&
          mimeType == other.mimeType &&
          fileSize == other.fileSize &&
          lastModified == other.lastModified &&
          contentHash == other.contentHash &&
          extractionStatus == other.extractionStatus &&
          lastIndexedAt == other.lastIndexedAt &&
          errorMessage == other.errorMessage;

  @override
  int get hashCode => Object.hash(
    id,
    folderId,
    locator,
    relativePath,
    fileName,
    mimeType,
    fileSize,
    lastModified,
    contentHash,
    extractionStatus,
    lastIndexedAt,
    errorMessage,
  );
}
