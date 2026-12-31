import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/entities/folder_exclusion.dart';
import 'package:folio_agent/domain/documents/entities/indexed_folder.dart';

/// Availability state of a single original document on disk or SAF storage.
enum FileAvailabilityStatus { accessible, missing, permissionRevoked, error }

/// Metadata for a discovered file inside an indexed folder.
class FileEntryMetadata {
  final DocumentLocator locator;

  /// Path relative to the root folder being traversed (normalized with `/`).
  final String relativePath;
  final String fileName;
  final String mimeType;
  final int fileSize;
  final DateTime lastModified;
  final bool isDirectory;

  const FileEntryMetadata({
    required this.locator,
    required this.relativePath,
    required this.fileName,
    required this.mimeType,
    required this.fileSize,
    required this.lastModified,
    this.isDirectory = false,
  });
}

/// Platform abstraction #3: uniform read-only filesystem operations over both
/// Android SAF `content://` URIs and Windows/Linux native paths.
abstract interface class IFileSystemAdapter {
  /// Checks whether an indexed folder still exists and remains readable.
  Future<FolderAccessStatus> checkFolderAccess(DocumentLocator folderLocator);

  /// Checks whether an individual original document is still reachable.
  Future<FileAvailabilityStatus> checkFileAvailability(DocumentLocator documentLocator);

  /// Releases OS-persisted folder permissions if applicable (Android SAF).
  /// No-op on desktop platforms.
  Future<void> releaseFolderPermission(DocumentLocator folderLocator);

  /// Recursively discovers files under [folderLocator], skipping anything
  /// matching [exclusions] and guarding against symlink loops.
  Stream<FileEntryMetadata> listFilesRecursively(DocumentLocator folderLocator, {List<FolderExclusion> exclusions = const []});

  /// Fetches fresh metadata for a single file, or `null` if unavailable.
  Future<FileEntryMetadata?> getFileMetadata(DocumentLocator documentLocator);

  /// Opens a byte stream of the original document for hashing, parsing, or
  /// internal viewers.
  Stream<List<int>> openReadStream(DocumentLocator documentLocator);
}

/// Explicit destructive file deletion capability implemented by platform filesystem
/// adapters for user-confirmed device cleanup (e.g. Duplicate removal).
abstract interface class IFileDeleter {
  /// Permanently deletes the file at [documentLocator] from device storage.
  ///
  /// Succeeds silently if the file is already missing on disk.
  /// Throws [StorageAccessException] if access or write permission is denied.
  Future<void> deleteFile(DocumentLocator documentLocator);
}

/// Handle referencing an open native POSIX file descriptor managed by the host
/// platform (e.g. Android `ParcelFileDescriptor` for zero-copy SAF model loading).
class NativeFileDescriptorHandle {
  final String handleId;
  final int fd;
  final int lengthBytes;

  const NativeFileDescriptorHandle({required this.handleId, required this.fd, required this.lengthBytes});
}

/// Optional platform bridge enabling zero-copy native model loading directly
/// from Android SAF `content://` URIs without duplicating multi-GB files into
/// app-managed storage.
abstract interface class INativeFileDescriptorAdapter {
  /// Opens a read-only seekable native file descriptor for [documentLocator].
  Future<NativeFileDescriptorHandle?> openFileDescriptor(DocumentLocator documentLocator);

  /// Closes a previously opened [handleId] returned by [openFileDescriptor].
  Future<void> closeFileDescriptor(String handleId);

  /// Returns `true` if the host OS holds a persistable read grant for [documentLocator].
  Future<bool> hasPersistedReadPermission(DocumentLocator documentLocator);

  /// Releases any OS-persisted read permission held for a single document URI.
  Future<void> releaseDocumentPermission(DocumentLocator documentLocator);
}
