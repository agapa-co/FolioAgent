import 'dart:async';
import 'dart:io';

import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/platform/i_file_watcher.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:folio_agent/services/platform/runtimes/rust_engine_service.dart';
import 'package:folio_rust/folio_rust.dart';
import 'package:path/path.dart' as p;

/// Injectable directory watch stream factory (defaults to [Directory.watch]).
typedef DirectoryWatchStreamFactory = Stream<FileSystemEvent> Function(Directory directory, {required bool recursive});

class _ActiveFolderWatch {
  IndexedFolder folder;
  ExclusionMatcher matcher;
  final String normalizedRoot;
  StreamSubscription<FileSystemEvent>? subscription;
  RustFolderWatcherHandle? rustHandle;
  Timer? debounceTimer;
  final List<RawFileWatchEvent> pendingEvents = [];

  _ActiveFolderWatch({required this.folder, required this.matcher, required this.normalizedRoot});
}

class RawFileWatchEvent {
  final FileWatchEventKind kind;
  final String path;
  final String? destinationPath;
  final DateTime timestamp;

  const RawFileWatchEvent({required this.kind, required this.path, this.destinationPath, required this.timestamp});
}

/// Real-time Windows (`ReadDirectoryChangesW`) & Linux (`inotify`) directory
/// watcher.
///
/// Features:
/// - Configurable per-folder event debouncing to coalesce editor temp saves & bulk writes.
/// - Rename/move correlation (both native [FileSystemMoveEvent] and delete+create
/// heuristics within the debounce window).
/// - Exclusion filtering via [ExclusionMatcher] so noisy directories (e.g. `.git`,
/// `node_modules`, `*.tmp`) never thrash the indexer.
/// - Linux `inotify` watch-limit (`ENOSPC`) detection with graceful downgrade to
/// manual/scheduled rescan and an actionable remediation warning.
class DesktopFileWatcher implements IFileWatcher {
  final Duration debounceDuration;
  final bool caseSensitiveExclusions;
  final DirectoryWatchStreamFactory _watchStreamFactory;
  final bool _hasCustomWatchFactory;
  final RustEngineService? rustEngine;

  final StreamController<FileWatchBatch> _batchController = StreamController<FileWatchBatch>.broadcast();
  final StreamController<FileWatchWarning> _warningController = StreamController<FileWatchWarning>.broadcast();
  final StreamController<FileWatchSnapshot> _snapshotController = StreamController<FileWatchSnapshot>.broadcast();

  final Map<String, _ActiveFolderWatch> _watches = {};
  final Map<String, WatchedFolderState> _folderStates = {};
  final Map<String, FileWatchWarning> _activeWarningsByFolder = {};
  bool _disposed = false;

  FileWatchSnapshot _currentSnapshot = FileWatchSnapshot(updatedAt: DateTime.now().toUtc());

  DesktopFileWatcher({
    this.debounceDuration = const Duration(milliseconds: 600),
    this.caseSensitiveExclusions = false,
    DirectoryWatchStreamFactory? watchStreamFactory,
    this.rustEngine,
  }) : _watchStreamFactory = watchStreamFactory ?? _defaultWatchStream,
       _hasCustomWatchFactory = watchStreamFactory != null;

  static Stream<FileSystemEvent> _defaultWatchStream(Directory directory, {required bool recursive}) {
    return directory.watch(recursive: recursive);
  }

  @override
  bool get supportsRealtimeWatching => true;

  @override
  FileWatchSnapshot get currentSnapshot => _currentSnapshot;

  @override
  Stream<FileWatchSnapshot> get snapshots => _snapshotController.stream;

  @override
  Stream<FileWatchBatch> get batches => _batchController.stream;

  @override
  Stream<FileWatchWarning> get warnings => _warningController.stream;

  @override
  Future<void> watchFolder(IndexedFolder folder) async {
    if (_disposed) return;

    if (!folder.enabled) {
      await unwatchFolder(folder.id);
      return;
    }

    if (!folder.locator.isNativePath) {
      _setFolderState(folder, status: FileWatchFolderStatus.scheduledOnly, message: 'Real-time watching requires a native desktop path.');
      return;
    }

    final existing = _watches[folder.id];
    if (existing != null && existing.folder.locator == folder.locator) {
      // Refresh metadata and exclusions in-place without tearing down OS watch handles.
      existing.folder = folder;
      existing.matcher = ExclusionMatcher(folder.exclusions, caseSensitive: caseSensitiveExclusions);
      existing.rustHandle?.updateExclusions([
        for (final ex in folder.exclusions) RustExclusionRule(pattern: ex.pattern, isDirectory: ex.isDirectory),
      ], caseSensitive: caseSensitiveExclusions);
      return;
    }

    if (existing != null) {
      await unwatchFolder(folder.id);
    }

    final dir = Directory(folder.locator.rawValue);
    if (!await dir.exists()) {
      final warning = FileWatchWarning(
        folderId: folder.id,
        folderName: folder.displayName,
        kind: FileWatchWarningKind.pathMissing,
        message: 'Cannot watch "${folder.displayName}" because the directory no longer exists.',
        remediationHint: 'Reconnect the drive or relocate the folder in Folders.',
        timestamp: DateTime.now().toUtc(),
      );
      _recordWarning(folder, warning, FileWatchFolderStatus.error);
      return;
    }

    final normalizedRoot = p.normalize(dir.path);
    final active = _ActiveFolderWatch(
      folder: folder,
      matcher: ExclusionMatcher(folder.exclusions, caseSensitive: caseSensitiveExclusions),
      normalizedRoot: normalizedRoot,
    );

    // Prefer native Rust `folio_fs::FolderWatcher` (in-Rust `globset` filtering,
    // debouncing & move correlation) unless a custom test stream factory was injected.
    final rustFs = !_hasCustomWatchFactory ? rustEngine?.fs : null;
    if (rustFs != null) {
      try {
        active.rustHandle = rustFs.startFolderWatcher(
          folderId: folder.id,
          folderName: folder.displayName,
          rootPath: normalizedRoot,
          debounceMs: debounceDuration.inMilliseconds,
          caseSensitiveExclusions: caseSensitiveExclusions,
          exclusions: [for (final ex in folder.exclusions) RustExclusionRule(pattern: ex.pattern, isDirectory: ex.isDirectory)],
          onBatch: (batch) => _onRustBatch(batch),
          onWarning: (warning) => _onRustWarning(active, warning),
        );
        _watches[folder.id] = active;
        _activeWarningsByFolder.remove(folder.id);
        _setFolderState(folder, status: FileWatchFolderStatus.watching, message: 'Watching for live file changes');
        return;
      } catch (e, st) {
        _handleWatchError(active, e, st);
        return;
      }
    }

    try {
      final stream = _watchStreamFactory(dir, recursive: true);
      active.subscription = stream.listen(
        (event) => _onRawFsEvent(active, event),
        onError: (Object error, StackTrace stackTrace) {
          _handleWatchError(active, error, stackTrace);
        },
        cancelOnError: false,
      );
      _watches[folder.id] = active;
      _activeWarningsByFolder.remove(folder.id);
      _setFolderState(folder, status: FileWatchFolderStatus.watching, message: 'Watching for live file changes');
    } catch (e, st) {
      _handleWatchError(active, e, st);
    }
  }

  @override
  Future<void> unwatchFolder(String folderId) async {
    final active = _watches.remove(folderId);
    if (active != null) {
      active.debounceTimer?.cancel();
      active.pendingEvents.clear();
      active.rustHandle?.dispose();
      active.rustHandle = null;
      await active.subscription?.cancel();
    }
    final hadState = _folderStates.remove(folderId) != null;
    final hadWarning = _activeWarningsByFolder.remove(folderId) != null;
    if (hadState || hadWarning) {
      _emitSnapshot();
    }
  }

  @override
  Future<void> unwatchAll() async {
    final ids = _watches.keys.toList();
    for (final id in ids) {
      await unwatchFolder(id);
    }
    _folderStates.clear();
    _activeWarningsByFolder.clear();
    _emitSnapshot();
  }

  @override
  Future<void> syncWatchedFolders(List<IndexedFolder> enabledFolders) async {
    if (_disposed) return;
    final desiredIds = {
      for (final folder in enabledFolders)
        if (folder.enabled) folder.id,
    };

    final staleIds = [
      for (final id in _watches.keys)
        if (!desiredIds.contains(id)) id,
      for (final id in _folderStates.keys)
        if (!desiredIds.contains(id)) id,
    ];
    for (final id in staleIds.toSet()) {
      await unwatchFolder(id);
    }

    for (final folder in enabledFolders) {
      if (folder.enabled) {
        await watchFolder(folder);
      }
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await unwatchAll();
    await _batchController.close();
    await _warningController.close();
    await _snapshotController.close();
  }

  void _onRustBatch(RustWatchBatch batch) {
    if (_disposed || batch.events.isEmpty || _batchController.isClosed) return;
    final mapped = <FileWatchEvent>[
      for (final ev in batch.events)
        FileWatchEvent(
          folderId: ev.folderId,
          locator: DocumentLocator.nativePath(ev.path),
          previousLocator: ev.previousPath != null ? DocumentLocator.nativePath(ev.previousPath!) : null,
          kind: switch (ev.kind) {
            'created' => FileWatchEventKind.created,
            'deleted' => FileWatchEventKind.deleted,
            'moved' => FileWatchEventKind.moved,
            _ => FileWatchEventKind.modified,
          },
          timestamp: DateTime.fromMillisecondsSinceEpoch(ev.timestampMs, isUtc: true),
        ),
    ];
    _batchController.add(
      FileWatchBatch(
        folderId: batch.folderId,
        events: List.unmodifiable(mapped),
        emittedAt: DateTime.fromMillisecondsSinceEpoch(batch.emittedAtMs, isUtc: true),
      ),
    );
  }

  void _onRustWarning(_ActiveFolderWatch active, RustWatchWarning raw) {
    if (_disposed) return;
    final kind = switch (raw.kind) {
      'inotify_watch_limit_reached' => FileWatchWarningKind.inotifyWatchLimitReached,
      'permission_revoked' => FileWatchWarningKind.permissionRevoked,
      _ => FileWatchWarningKind.pathMissing,
    };
    final status = kind == FileWatchWarningKind.permissionRevoked
        ? FileWatchFolderStatus.error
        : FileWatchFolderStatus.degradedManualRescan;
    final warning = FileWatchWarning(
      folderId: raw.folderId,
      folderName: raw.folderName,
      kind: kind,
      message: raw.message,
      remediationHint: raw.remediationHint,
      timestamp: DateTime.fromMillisecondsSinceEpoch(raw.timestampMs, isUtc: true),
    );
    _recordWarning(active.folder, warning, status);
  }

  void _onRawFsEvent(_ActiveFolderWatch active, FileSystemEvent event) {
    if (_disposed) return;
    final rawPath = event.path;
    if (rawPath.trim().isEmpty) return;

    final relativePath = _relativePathUnder(active.normalizedRoot, rawPath);
    if (relativePath != null && active.matcher.isExcluded(relativePath, isDirectory: event.isDirectory)) {
      return;
    }

    final now = DateTime.now().toUtc();
    if (event is FileSystemMoveEvent) {
      final dest = event.destination;
      if (dest != null && dest.trim().isNotEmpty) {
        final destRel = _relativePathUnder(active.normalizedRoot, dest);
        final destExcluded = destRel != null && active.matcher.isExcluded(destRel, isDirectory: event.isDirectory);
        if (destExcluded) {
          active.pendingEvents.add(RawFileWatchEvent(kind: FileWatchEventKind.deleted, path: rawPath, timestamp: now));
        } else {
          active.pendingEvents.add(RawFileWatchEvent(kind: FileWatchEventKind.moved, path: rawPath, destinationPath: dest, timestamp: now));
        }
      } else {
        active.pendingEvents.add(RawFileWatchEvent(kind: FileWatchEventKind.deleted, path: rawPath, timestamp: now));
      }
    } else if (event is FileSystemCreateEvent) {
      active.pendingEvents.add(RawFileWatchEvent(kind: FileWatchEventKind.created, path: rawPath, timestamp: now));
    } else if (event is FileSystemDeleteEvent) {
      active.pendingEvents.add(RawFileWatchEvent(kind: FileWatchEventKind.deleted, path: rawPath, timestamp: now));
    } else {
      active.pendingEvents.add(RawFileWatchEvent(kind: FileWatchEventKind.modified, path: rawPath, timestamp: now));
    }

    active.debounceTimer?.cancel();
    active.debounceTimer = Timer(debounceDuration, () => _flushFolderEvents(active));
  }

  void _flushFolderEvents(_ActiveFolderWatch active) {
    if (_disposed || active.pendingEvents.isEmpty) return;
    final raw = List<RawFileWatchEvent>.of(active.pendingEvents);
    active.pendingEvents.clear();

    final normalized = correlateAndCompactEvents(folderId: active.folder.id, rawEvents: raw);
    if (normalized.isEmpty) return;

    if (!_batchController.isClosed) {
      _batchController.add(FileWatchBatch(folderId: active.folder.id, events: normalized, emittedAt: DateTime.now().toUtc()));
    }
  }

  /// Coalesces duplicate path bursts and correlates delete + create pairs into
  /// logical [FileWatchEventKind.moved] events so rename/move bursts remain
  /// clean and preserve document identity.
  static List<FileWatchEvent> correlateAndCompactEvents({required String folderId, required List<RawFileWatchEvent> rawEvents}) {
    final result = <FileWatchEvent>[];
    final deletedIndices = <int>[];
    final createdIndices = <int>[];

    // Step 1: Collect explicit moves and compact repeated events on identical paths.
    final latestByPath = <String, RawFileWatchEvent>{};
    final explicitMoves = <RawFileWatchEvent>[];

    for (final ev in rawEvents) {
      if (ev.kind == FileWatchEventKind.moved && ev.destinationPath != null) {
        latestByPath.remove(ev.path);
        latestByPath.remove(ev.destinationPath!);
        explicitMoves.add(ev);
        continue;
      }
      final prev = latestByPath[ev.path];
      if (prev == null) {
        latestByPath[ev.path] = ev;
      } else if (prev.kind == FileWatchEventKind.created && ev.kind == FileWatchEventKind.modified) {
        // Create followed immediately by write stays a single created event.
        latestByPath[ev.path] = RawFileWatchEvent(kind: FileWatchEventKind.created, path: ev.path, timestamp: ev.timestamp);
      } else if (prev.kind == FileWatchEventKind.created && ev.kind == FileWatchEventKind.deleted) {
        // Ephemeral temp file created and deleted inside the debounce window: ignore completely.
        latestByPath.remove(ev.path);
      } else if (prev.kind == FileWatchEventKind.deleted && ev.kind == FileWatchEventKind.created) {
        // Atomic editor replace (unlink + write same path) -> modified.
        latestByPath[ev.path] = RawFileWatchEvent(kind: FileWatchEventKind.modified, path: ev.path, timestamp: ev.timestamp);
      } else {
        latestByPath[ev.path] = ev;
      }
    }

    for (final mv in explicitMoves) {
      result.add(
        FileWatchEvent(
          folderId: folderId,
          locator: DocumentLocator.nativePath(mv.destinationPath!),
          previousLocator: DocumentLocator.nativePath(mv.path),
          kind: FileWatchEventKind.moved,
          timestamp: mv.timestamp,
        ),
      );
    }

    final remaining = latestByPath.values.toList();
    for (var i = 0; i < remaining.length; i++) {
      if (remaining[i].kind == FileWatchEventKind.deleted) {
        deletedIndices.add(i);
      } else if (remaining[i].kind == FileWatchEventKind.created) {
        createdIndices.add(i);
      }
    }

    // Step 2: Correlate delete + create pairs (cross-directory move with same filename,
    // or single delete + single create rename in the same parent directory).
    final matchedIndices = <int>{};
    for (final delIdx in deletedIndices) {
      final delEv = remaining[delIdx];
      final delName = p.basename(delEv.path);
      final delParent = p.dirname(delEv.path);

      int? bestCreateIdx;
      for (final crIdx in createdIndices) {
        if (matchedIndices.contains(crIdx)) continue;
        final crEv = remaining[crIdx];
        if (p.basename(crEv.path) == delName && crEv.path != delEv.path) {
          bestCreateIdx = crIdx;
          break;
        }
      }
      if (bestCreateIdx == null && deletedIndices.length == 1 && createdIndices.length == 1) {
        final crIdx = createdIndices.single;
        if (!matchedIndices.contains(crIdx)) {
          final crEv = remaining[crIdx];
          if (p.dirname(crEv.path) == delParent && p.extension(crEv.path).toLowerCase() == p.extension(delEv.path).toLowerCase()) {
            bestCreateIdx = crIdx;
          }
        }
      }

      if (bestCreateIdx != null) {
        final crEv = remaining[bestCreateIdx];
        matchedIndices.add(delIdx);
        matchedIndices.add(bestCreateIdx);
        result.add(
          FileWatchEvent(
            folderId: folderId,
            locator: DocumentLocator.nativePath(crEv.path),
            previousLocator: DocumentLocator.nativePath(delEv.path),
            kind: FileWatchEventKind.moved,
            timestamp: crEv.timestamp,
          ),
        );
      }
    }

    for (var i = 0; i < remaining.length; i++) {
      if (matchedIndices.contains(i)) continue;
      final ev = remaining[i];
      result.add(FileWatchEvent(folderId: folderId, locator: DocumentLocator.nativePath(ev.path), kind: ev.kind, timestamp: ev.timestamp));
    }

    return List.unmodifiable(result);
  }

  void _handleWatchError(_ActiveFolderWatch active, Object error, StackTrace stackTrace) {
    final folder = active.folder;
    unawaited(active.subscription?.cancel());
    active.debounceTimer?.cancel();
    _watches.remove(folder.id);

    final now = DateTime.now().toUtc();
    if (isInotifyWatchLimitError(error)) {
      Log.w('Linux inotify watch limit reached for "${folder.displayName}" — downgrading to manual/scheduled rescan: $error');
      final warning = FileWatchWarning(
        folderId: folder.id,
        folderName: folder.displayName,
        kind: FileWatchWarningKind.inotifyWatchLimitReached,
        message: 'System file-watch limit reached while monitoring "${folder.displayName}". Falling back to manual and scheduled rescans.',
        remediationHint:
            'Raise Linux inotify watches (e.g. `sudo sysctl fs.inotify.max_user_watches=524288`) or add exclusion rules for large build directories.',
        timestamp: now,
      );
      _recordWarning(folder, warning, FileWatchFolderStatus.degradedManualRescan);
      return;
    }

    if (isPermissionDeniedError(error)) {
      Log.w('Permission denied while watching "${folder.displayName}": $error');
      final warning = FileWatchWarning(
        folderId: folder.id,
        folderName: folder.displayName,
        kind: FileWatchWarningKind.permissionRevoked,
        message: 'Read permission denied while watching "${folder.displayName}".',
        remediationHint: 'Verify folder permissions or re-select the folder in Folders.',
        timestamp: now,
      );
      _recordWarning(folder, warning, FileWatchFolderStatus.error);
      return;
    }

    Log.e('File watcher failed for "${folder.displayName}"', error: error, stackTrace: stackTrace);
    final warning = FileWatchWarning(
      folderId: folder.id,
      folderName: folder.displayName,
      kind: FileWatchWarningKind.pathMissing,
      message: 'Live watching stopped for "${folder.displayName}". Manual rescan remains available.',
      remediationHint: 'Verify the directory is mounted and try rescanning.',
      timestamp: now,
    );
    _recordWarning(folder, warning, FileWatchFolderStatus.degradedManualRescan);
  }

  /// Detects Linux `ENOSPC` (errno 28) / `EMFILE` (errno 24) inotify exhaustion.
  static bool isInotifyWatchLimitError(Object error) {
    if (error is FileSystemException) {
      final code = error.osError?.errorCode;
      if (code == 28 || code == 24) return true;
      final combined = '${error.message} ${error.osError?.message ?? ''}'.toLowerCase();
      if (combined.contains('no space left on device') ||
          combined.contains('inotify') ||
          combined.contains('watch limit') ||
          combined.contains('too many open files')) {
        return true;
      }
    }
    final text = error.toString().toLowerCase();
    return text.contains('inotify') && (text.contains('limit') || text.contains('enospc') || text.contains('no space'));
  }

  static bool isPermissionDeniedError(Object error) {
    if (error is FileSystemException) {
      final code = error.osError?.errorCode;
      return code == 13 || code == 1 || code == 5;
    }
    return false;
  }

  static String? _relativePathUnder(String normalizedRoot, String targetPath) {
    final normalizedTarget = p.normalize(targetPath);
    if (normalizedTarget == normalizedRoot) return '';
    final rel = p.relative(normalizedTarget, from: normalizedRoot);
    if (rel == '.' || rel.startsWith('..')) return null;
    return ExclusionMatcher.normalizeRelativePath(rel);
  }

  void _recordWarning(IndexedFolder folder, FileWatchWarning warning, FileWatchFolderStatus status) {
    _activeWarningsByFolder[folder.id] = warning;
    _folderStates[folder.id] = WatchedFolderState(
      folderId: folder.id,
      folderName: folder.displayName,
      status: status,
      statusMessage: warning.message,
      updatedAt: warning.timestamp,
    );
    if (!_warningController.isClosed) {
      _warningController.add(warning);
    }
    _emitSnapshot();
  }

  void _setFolderState(IndexedFolder folder, {required FileWatchFolderStatus status, String? message}) {
    _folderStates[folder.id] = WatchedFolderState(
      folderId: folder.id,
      folderName: folder.displayName,
      status: status,
      statusMessage: message,
      updatedAt: DateTime.now().toUtc(),
    );
    _emitSnapshot();
  }

  void _emitSnapshot() {
    if (_disposed || _snapshotController.isClosed) return;
    _currentSnapshot = FileWatchSnapshot(
      folders: Map.unmodifiable(_folderStates),
      activeWarnings: List.unmodifiable(_activeWarningsByFolder.values),
      updatedAt: DateTime.now().toUtc(),
    );
    _snapshotController.add(_currentSnapshot);
  }
}
