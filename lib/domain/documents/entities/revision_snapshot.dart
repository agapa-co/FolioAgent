import 'dart:typed_data';

/// Compressed historical text snapshot captured before re-indexing a modified
/// document.
class DocumentRevisionSnapshot {
  final String id;
  final String documentId;
  final String contentHash;
  final Uint8List compressedText;
  final DateTime capturedAt;

  const DocumentRevisionSnapshot({
    required this.id,
    required this.documentId,
    required this.contentHash,
    required this.compressedText,
    required this.capturedAt,
  });
}

/// Event kind surfaced in the Library Activity Timeline.
enum LibraryActivityKind {
  discovered,
  modified,
  ocrCompleted,
  annotated;

  String get label => switch (this) {
    LibraryActivityKind.discovered => 'Added',
    LibraryActivityKind.modified => 'Modified',
    LibraryActivityKind.ocrCompleted => 'OCR Completed',
    LibraryActivityKind.annotated => 'Annotated',
  };
}

/// Chronological library event for the Activity Timeline & "What Changed" feed.
class LibraryActivityEvent {
  final String id;
  final LibraryActivityKind kind;
  final String documentId;
  final String fileName;
  final String folderName;
  final String summary;
  final DateTime occurredAt;
  final String? snapshotId;

  const LibraryActivityEvent({
    required this.id,
    required this.kind,
    required this.documentId,
    required this.fileName,
    required this.folderName,
    required this.summary,
    required this.occurredAt,
    this.snapshotId,
  });
}

/// Repository port for bounded-retention document revision snapshots.
abstract interface class IRevisionSnapshotRepository {
  Future<void> saveSnapshot(DocumentRevisionSnapshot snapshot, {int maxSnapshotsPerDocument = 5});
  Future<List<DocumentRevisionSnapshot>> getSnapshotsForDocument(String documentId);
  Future<List<DocumentRevisionSnapshot>> getRecentSnapshots({int limit = 50});
  Future<void> pruneForDocument(String documentId, {int keepCount = 5});
}
