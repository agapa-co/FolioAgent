import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/entities/indexed_folder.dart';

/// Type of filesystem mutation reported by [IFileWatcher].
enum FileWatchEventKind { created, modified, deleted, moved }

/// Single normalized filesystem event emitted for a watched [IndexedFolder].
class FileWatchEvent {
  final String folderId;
  final DocumentLocator locator;
  final DocumentLocator? previousLocator;
  final FileWatchEventKind kind;
  final DateTime timestamp;

  const FileWatchEvent({required this.folderId, required this.locator, this.previousLocator, required this.kind, required this.timestamp});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FileWatchEvent &&
          runtimeType == other.runtimeType &&
          folderId == other.folderId &&
          locator == other.locator &&
          previousLocator == other.previousLocator &&
          kind == other.kind &&
          timestamp == other.timestamp;

  @override
  int get hashCode => Object.hash(folderId, locator, previousLocator, kind, timestamp);

  @override
  String toString() => 'FileWatchEvent(${kind.name}, folder=$folderId, locator=${locator.rawValue})';
}

/// Debounced batch of filesystem events for one watched folder.
class FileWatchBatch {
  final String folderId;
  final List<FileWatchEvent> events;
  final DateTime emittedAt;

  const FileWatchBatch({required this.folderId, required this.events, required this.emittedAt});

  bool get hasDeletesOrMoves => events.any((e) => e.kind == FileWatchEventKind.deleted || e.kind == FileWatchEventKind.moved);
}

/// Degraded-mode warning emitted when OS-level watching encounters a limit or error.
enum FileWatchWarningKind {
  /// Linux `inotify` reached `fs.inotify.max_user_watches` (`ENOSPC`).
  inotifyWatchLimitReached,

  /// Folder permission was revoked (e.g., Android SAF or POSIX `EACCES`).
  permissionRevoked,

  /// Watched folder no longer exists on disk.
  pathMissing,

  /// Platform does not support real-time directory watching (manual/scheduled rescan used).
  unsupported,
}

class FileWatchWarning {
  final String folderId;
  final String folderName;
  final FileWatchWarningKind kind;
  final String message;
  final String? remediationHint;
  final DateTime timestamp;

  const FileWatchWarning({
    required this.folderId,
    required this.folderName,
    required this.kind,
    required this.message,
    this.remediationHint,
    required this.timestamp,
  });
}

/// Live watcher state for a single indexed folder.
enum FileWatchFolderStatus { idle, watching, degradedManualRescan, scheduledOnly, error }

class WatchedFolderState {
  final String folderId;
  final String folderName;
  final FileWatchFolderStatus status;
  final String? statusMessage;
  final DateTime updatedAt;

  const WatchedFolderState({
    required this.folderId,
    required this.folderName,
    required this.status,
    this.statusMessage,
    required this.updatedAt,
  });
}

/// Immutable snapshot of live folder watcher statuses across the library.
class FileWatchSnapshot {
  final Map<String, WatchedFolderState> folders;
  final List<FileWatchWarning> activeWarnings;
  final DateTime updatedAt;

  const FileWatchSnapshot({this.folders = const {}, this.activeWarnings = const [], required this.updatedAt});

  int get activeWatchCount => folders.values.where((f) => f.status == FileWatchFolderStatus.watching).length;

  bool get hasWatchLimitWarning => activeWarnings.any((w) => w.kind == FileWatchWarningKind.inotifyWatchLimitReached);
}

/// Platform contract #10: live folder monitoring.
///
/// - **Windows:** Win32 `ReadDirectoryChangesW` / `Directory.watch` with debounce & move correlation.
/// - **Linux:** `inotify` / `Directory.watch` with `ENOSPC` watch-limit detection & manual fallback.
/// - **Android:** OS-compliant SAF `ContentObserver` hints + scheduled/manual rescan.
abstract interface class IFileWatcher {
  bool get supportsRealtimeWatching;

  FileWatchSnapshot get currentSnapshot;

  Stream<FileWatchSnapshot> get snapshots;

  /// Debounced batches of file changes ready to trigger incremental indexing.
  Stream<FileWatchBatch> get batches;

  /// Stream of watcher warnings (e.g. Linux `inotify` limit reached).
  Stream<FileWatchWarning> get warnings;

  /// Starts or refreshes watching for [folder] (re-applying updated exclusions).
  Future<void> watchFolder(IndexedFolder folder);

  /// Stops watching [folderId] and releases OS handles/descriptors.
  Future<void> unwatchFolder(String folderId);

  /// Stops watching all currently tracked folders.
  Future<void> unwatchAll();

  /// Synchronizes active watches to match [enabledFolders].
  Future<void> syncWatchedFolders(List<IndexedFolder> enabledFolders);

  Future<void> dispose();
}
