import 'dart:async';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/services/platform/android/android_saf_adapter.dart';
import 'package:folio_agent/services/platform/apple/apple_security_scoped_adapter.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';
import 'package:folio_agent/services/platform/runtimes/rust_engine_service.dart';
import 'package:folio_rust/folio_rust.dart';
import 'package:uuid/uuid.dart';

/// Outcome summary of a folder discovery scan.
class FolderScanResult {
  final IndexedFolder folder;
  final int discoveredFiles;
  final int addedFiles;
  final int updatedFiles;
  final int removedFiles;

  /// Number of files detected as moved or renamed via SHA-256 content-hash
  /// matching during rescan, preserving their chunks & reading state.
  final int movedFiles;

  const FolderScanResult({
    required this.folder,
    required this.discoveredFiles,
    required this.addedFiles,
    required this.updatedFiles,
    required this.removedFiles,
    this.movedFiles = 0,
  });
}

/// Candidate replacement discovered when an indexed file is missing at its old
/// locator.
class MovedFileHint {
  final DocumentLocator locator;
  final String fileName;
  final String relativePath;
  final String mimeType;
  final int fileSize;
  final DateTime lastModified;

  /// Non-null if this candidate is already indexed as another [IndexedDocument] row.
  final String? existingDocumentId;

  const MovedFileHint({
    required this.locator,
    required this.fileName,
    required this.relativePath,
    required this.mimeType,
    required this.fileSize,
    required this.lastModified,
    this.existingDocumentId,
  });
}

/// Orchestrates adding folders, discovering files via [IFileSystemAdapter]
/// while honoring [FolderExclusion] rules, detecting moved/renamed files via
/// SHA-256 content-hash matching, checking access status, and reconciling
/// discovered metadata into Drift persistence.
class FolderDiscoveryService {
  final IFolderRepository _folderRepository;
  final IDocumentRepository _documentRepository;
  final IFileSystemAdapter _fileSystem;
  final Uuid _uuid;
  final RustEngineService? _rustEngine;

  /// Optional callback invoked with removed chunk IDs and document IDs whenever
  /// files or folders leave the index so live in-memory vector caches and
  /// background embedding queues stay synchronized.
  final FutureOr<void> Function(List<String> documentIds, List<String> chunkIds)? onDocumentsRemoved;

  const FolderDiscoveryService({
    required IFolderRepository folderRepository,
    required IDocumentRepository documentRepository,
    required IFileSystemAdapter fileSystem,
    Uuid uuid = const Uuid(),
    RustEngineService? rustEngine,
    this.onDocumentsRemoved,
  }) : _folderRepository = folderRepository,
       _documentRepository = documentRepository,
       _fileSystem = fileSystem,
       _uuid = uuid,
       _rustEngine = rustEngine;

  /// Persists [picked] folder (if not already present) and immediately scans its files.
  Future<FolderScanResult> addAndScanFolder(PickedFolder picked) async {
    final folder = await _folderRepository.addFolder(displayName: picked.displayName, locator: picked.locator);
    return scanFolder(folder.id);
  }

  /// Scans an existing indexed folder, upserting new/modified file metadata,
  /// preserving moved/renamed documents via content-hash matching,
  /// and removing documents that were deleted on disk or excluded by updated rules.
  Future<FolderScanResult> scanFolder(String folderId) async {
    final folder = await _folderRepository.getFolderById(folderId);
    if (folder == null) {
      throw StorageAccessException('Folder is no longer registered.', locator: folderId);
    }

    final access = await _fileSystem.checkFolderAccess(folder.locator);
    if (access != FolderAccessStatus.accessible) {
      final reason = switch (access) {
        FolderAccessStatus.permissionRevoked =>
          'Read permission for "${folder.displayName}" was revoked. Re-select the folder to grant access.',
        FolderAccessStatus.missing => 'Folder "${folder.displayName}" could not be found at its original location.',
        _ => 'Unable to read "${folder.displayName}".',
      };
      throw StorageAccessException(reason, locator: folder.locator.rawValue);
    }

    final existingDocs = await _documentRepository.getDocumentsByFolder(folder.id);
    final existingByLocator = {for (final doc in existingDocs) doc.locator.rawValue: doc};

    final toUpsert = <IndexedDocument>[];
    final unseenNewEntries = <FileEntryMetadata>[];
    final seenLocators = <String>{};
    var discovered = 0;
    var updated = 0;

    await for (final entry in _fileSystem.listFilesRecursively(folder.locator, exclusions: folder.exclusions)) {
      discovered += 1;
      seenLocators.add(entry.locator.rawValue);

      final existing = existingByLocator[entry.locator.rawValue];
      if (existing == null) {
        unseenNewEntries.add(entry);
      } else {
        final metadataChanged =
            existing.fileSize != entry.fileSize ||
            _epochSeconds(existing.lastModified) != _epochSeconds(entry.lastModified) ||
            existing.relativePath != entry.relativePath ||
            existing.fileName != entry.fileName ||
            existing.mimeType != entry.mimeType;

        final wasSizeLimitSkipped =
            existing.extractionStatus == ExtractionStatus.skipped && (existing.errorMessage ?? '').toLowerCase().contains('size limit');

        if (metadataChanged || wasSizeLimitSkipped) {
          updated += 1;
          toUpsert.add(
            existing.copyWith(
              relativePath: entry.relativePath,
              fileName: entry.fileName,
              mimeType: entry.mimeType,
              fileSize: entry.fileSize,
              lastModified: entry.lastModified,
              extractionStatus: ExtractionStatus.pending,
              clearErrorMessage: true,
            ),
          );
        }
      }
    }

    final removedDocs = <IndexedDocument>[
      for (final existing in existingDocs)
        if (!seenLocators.contains(existing.locator.rawValue)) existing,
    ];

    // Detect moved/renamed files by matching exact file size + SHA-256 content hash.
    // Preserves the existing document ID, extracted chunks, FTS5 entries, and reading position.
    final matchedRemovedIds = <String>{};
    var moved = 0;
    var added = 0;

    final removedBySize = <int, List<IndexedDocument>>{};
    for (final doc in removedDocs) {
      if (doc.contentHash != null && doc.contentHash!.isNotEmpty) {
        removedBySize.putIfAbsent(doc.fileSize, () => []).add(doc);
      }
    }

    // Batch-hash all same-size native move candidates in parallel via `folio_fs`.
    final nativeCandidatePaths = <String>[
      for (final entry in unseenNewEntries)
        if (entry.locator.isNativePath && entry.fileSize > 0 && (removedBySize[entry.fileSize]?.isNotEmpty ?? false))
          entry.locator.rawValue,
    ];
    final precomputedHashes = await _hashNativeBatch(nativeCandidatePaths);

    for (final entry in unseenNewEntries) {
      IndexedDocument? matchedMoved;
      final sizeCandidates = removedBySize[entry.fileSize];
      if (sizeCandidates != null && sizeCandidates.isNotEmpty) {
        final candidateHash =
            precomputedHashes[entry.locator.rawValue] ?? await _computeContentHash(entry.locator, expectedSize: entry.fileSize);
        if (candidateHash != null) {
          for (var i = 0; i < sizeCandidates.length; i++) {
            if (sizeCandidates[i].contentHash == candidateHash) {
              matchedMoved = sizeCandidates.removeAt(i);
              break;
            }
          }
        }
      }

      if (matchedMoved != null) {
        moved += 1;
        matchedRemovedIds.add(matchedMoved.id);
        toUpsert.add(
          IndexedDocument(
            id: matchedMoved.id,
            folderId: folder.id,
            locator: entry.locator,
            relativePath: entry.relativePath,
            fileName: entry.fileName,
            mimeType: entry.mimeType,
            fileSize: entry.fileSize,
            lastModified: entry.lastModified,
            contentHash: matchedMoved.contentHash,
            extractionStatus: matchedMoved.extractionStatus == ExtractionStatus.missing
                ? ExtractionStatus.indexed
                : matchedMoved.extractionStatus,
            lastIndexedAt: matchedMoved.lastIndexedAt,
            errorMessage: null,
          ),
        );
      } else {
        added += 1;
        toUpsert.add(
          IndexedDocument(
            id: _uuid.v4(),
            folderId: folder.id,
            locator: entry.locator,
            relativePath: entry.relativePath,
            fileName: entry.fileName,
            mimeType: entry.mimeType,
            fileSize: entry.fileSize,
            lastModified: entry.lastModified,
            extractionStatus: ExtractionStatus.pending,
          ),
        );
      }
    }

    final removedIds = <String>[
      for (final doc in removedDocs)
        if (!matchedRemovedIds.contains(doc.id)) doc.id,
    ];

    if (toUpsert.isNotEmpty) {
      await _documentRepository.upsertDocuments(toUpsert);
    }
    if (removedIds.isNotEmpty) {
      final removedChunkIds = onDocumentsRemoved != null ? await _documentRepository.getChunkIdsForDocuments(removedIds) : const <String>[];
      await _documentRepository.deleteDocumentsByIds(removedIds);
      if (onDocumentsRemoved != null) {
        await onDocumentsRemoved!(removedIds, removedChunkIds);
      }
    }

    final scannedAt = DateTime.now().toUtc();
    await _folderRepository.updateLastScannedAt(folder.id, scannedAt);
    final refreshed = (await _folderRepository.getFolderById(folder.id))?.copyWith(accessStatus: FolderAccessStatus.accessible) ?? folder;

    return FolderScanResult(
      folder: refreshed,
      discoveredFiles: discovered,
      addedFiles: added,
      updatedFiles: updated,
      removedFiles: removedIds.length,
      movedFiles: moved,
    );
  }

  /// Searches for a moved or renamed copy of [missingDoc] by SHA-256 content hash
  /// first across already-indexed documents, then inside the parent folder on disk
  ///.
  Future<MovedFileHint?> findMovedFileHint(IndexedDocument missingDoc) async {
    final hash = missingDoc.contentHash;
    if (hash == null || hash.isEmpty) return null;

    // 1. Check already-indexed documents with the same content hash (e.g. moved across folders).
    final indexedMatches = await _documentRepository.findDocumentsByContentHash(hash);
    for (final candidate in indexedMatches) {
      if (candidate.id == missingDoc.id) continue;
      final status = await _fileSystem.checkFileAvailability(candidate.locator);
      if (status == FileAvailabilityStatus.accessible) {
        return MovedFileHint(
          locator: candidate.locator,
          fileName: candidate.fileName,
          relativePath: candidate.relativePath,
          mimeType: candidate.mimeType,
          fileSize: candidate.fileSize,
          lastModified: candidate.lastModified,
          existingDocumentId: candidate.id,
        );
      }
    }

    // 2. Probe parent folder on disk for an unindexed moved/renamed file with matching size + SHA-256.
    final folder = await _folderRepository.getFolderById(missingDoc.folderId);
    if (folder == null) return null;
    final access = await _fileSystem.checkFolderAccess(folder.locator);
    if (access != FolderAccessStatus.accessible) return null;

    try {
      await for (final entry in _fileSystem.listFilesRecursively(folder.locator, exclusions: folder.exclusions)) {
        if (entry.locator.rawValue == missingDoc.locator.rawValue) continue;
        if (entry.fileSize != missingDoc.fileSize) continue;
        final candidateHash = await _computeContentHash(entry.locator, expectedSize: entry.fileSize);
        if (candidateHash == hash) {
          final alreadyIndexed = await _documentRepository.getDocumentByLocator(entry.locator);
          return MovedFileHint(
            locator: entry.locator,
            fileName: entry.fileName,
            relativePath: entry.relativePath,
            mimeType: entry.mimeType,
            fileSize: entry.fileSize,
            lastModified: entry.lastModified,
            existingDocumentId: alreadyIndexed?.id,
          );
        }
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  /// Relinks [missingDoc] in-place to its verified moved [hint] location,
  /// preserving document ID, extracted chunks, and reading position.
  Future<IndexedDocument> relinkMovedDocument(IndexedDocument missingDoc, MovedFileHint hint) async {
    final updated = IndexedDocument(
      id: missingDoc.id,
      folderId: missingDoc.folderId,
      locator: hint.locator,
      relativePath: hint.relativePath,
      fileName: hint.fileName,
      mimeType: hint.mimeType,
      fileSize: hint.fileSize,
      lastModified: hint.lastModified,
      contentHash: missingDoc.contentHash,
      extractionStatus: missingDoc.extractionStatus == ExtractionStatus.missing ? ExtractionStatus.indexed : missingDoc.extractionStatus,
      lastIndexedAt: missingDoc.lastIndexedAt,
      errorMessage: null,
    );
    await _documentRepository.upsertDocuments([updated]);
    return updated;
  }

  /// Probes live OS access status for every indexed folder.
  Future<Map<String, FolderAccessStatus>> checkAllFoldersAccess() async {
    final folders = await _folderRepository.getFolders();
    final statuses = <String, FolderAccessStatus>{};
    for (final folder in folders) {
      statuses[folder.id] = await _fileSystem.checkFolderAccess(folder.locator);
    }
    return statuses;
  }

  /// Removes a folder from the index (cascading documents, chunks, exclusions,
  /// and jobs), notifies vector-index cleanup callbacks, and releases any
  /// OS-persisted permission (Android SAF).
  Future<void> removeFolder(IndexedFolder folder) async {
    var removedDocIds = const <String>[];
    var removedChunkIds = const <String>[];
    if (onDocumentsRemoved != null) {
      final docs = await _documentRepository.getDocumentsByFolder(folder.id);
      removedDocIds = [for (final d in docs) d.id];
      if (removedDocIds.isNotEmpty) {
        removedChunkIds = await _documentRepository.getChunkIdsForDocuments(removedDocIds);
      }
    }
    await _folderRepository.removeFolder(folder.id);
    if (onDocumentsRemoved != null && removedDocIds.isNotEmpty) {
      await onDocumentsRemoved!(removedDocIds, removedChunkIds);
    }
    await _fileSystem.releaseFolderPermission(folder.locator);
  }

  /// Converts [timestamp] to whole Unix epoch seconds, matching SQLite / Drift's
  /// persisted `DateTimeColumn` precision so filesystems that report sub-second
  /// `lastModified` milliseconds (e.g. Android ext4/F2FS SAF, Windows NTFS,
  /// macOS APFS) never appear perpetually modified on every scan.
  static int _epochSeconds(DateTime timestamp) => timestamp.toUtc().millisecondsSinceEpoch ~/ 1000;

  Future<Map<String, String>> _hashNativeBatch(List<String> paths) async {
    if (paths.isEmpty || _fileSystem is! DesktopFileSystemAdapter) return const {};
    final nativeEngine = _rustEngine?.useRustFs == true ? _rustEngine!.engine : null;
    if (nativeEngine == null) return const {};
    final libPath = nativeEngine.resolvedLibraryPath;
    try {
      final items = await Isolate.run(() {
        final eng = FolioRustEngine.tryLoad(overridePath: libPath);
        if (eng == null) return const <(String, String?)>[];
        final res = FolioRustFs(eng).hashFilesBatch(paths);
        return [for (final item in res) (item.path, item.sha256)];
      });
      return {
        for (final (path, digest) in items)
          if (digest != null && digest.isNotEmpty) path: digest,
      };
    } catch (_) {
      return const {};
    }
  }

  Future<String?> _computeContentHash(DocumentLocator locator, {required int expectedSize}) async {
    if (expectedSize <= 0) return null;

    // Hardware SHA-256 fast-paths via Rust (native path and Android SAF detached FD).
    final nativeEngine = _rustEngine?.useRustFs == true ? _rustEngine!.engine : null;
    if (nativeEngine != null) {
      final libPath = nativeEngine.resolvedLibraryPath;
      if (locator.isNativePath && _fileSystem is DesktopFileSystemAdapter) {
        try {
          final filePath = locator.rawValue;
          final digest = await Isolate.run(() {
            final eng = FolioRustEngine.tryLoad(overridePath: libPath);
            if (eng == null) return null;
            return FolioRustFs(eng).sha256File(filePath);
          });
          if (digest != null && digest.isNotEmpty) return digest;
        } catch (_) {
          // Fall through to streaming fallback.
        }
      } else if (locator.isAndroidSaf && _fileSystem is AndroidSafFileSystemAdapter) {
        try {
          final detached = await _fileSystem.openReadOnlyDetachedFd(locator);
          if (detached != null) {
            final fd = detached.fd;
            final digest = await Isolate.run(() {
              final eng = FolioRustEngine.tryLoad(overridePath: libPath);
              if (eng == null) return null;
              return FolioRustFs(eng).sha256OwnedFd(fd);
            });
            if (digest != null && digest.isNotEmpty) return digest;
          }
        } catch (_) {
          // Non-seekable or unsupported provider: fall through to chunked stream.
        }
      } else if (locator.isAppleSecurityScoped && _fileSystem is AppleSecurityScopedFileSystemAdapter) {
        try {
          final detached = await _fileSystem.openReadOnlyDetachedFd(locator);
          if (detached != null) {
            final fd = detached.fd;
            final digest = await Isolate.run(() {
              final eng = FolioRustEngine.tryLoad(overridePath: libPath);
              if (eng == null) return null;
              return FolioRustFs(eng).sha256OwnedFd(fd);
            });
            if (digest != null && digest.isNotEmpty) return digest;
          }
        } catch (_) {
          // Fall through to chunked security-scoped stream.
        }
      }
    }

    final sink = _SingleDigestSink();
    final input = sha256.startChunkedConversion(sink);
    try {
      await for (final chunk in _fileSystem.openReadStream(locator)) {
        input.add(chunk);
      }
      input.close();
      return sink.digest?.toString();
    } catch (_) {
      return null;
    }
  }
}

class _SingleDigestSink implements Sink<Digest> {
  Digest? digest;

  @override
  void add(Digest data) {
    digest = data;
  }

  @override
  void close() {}
}
