import 'dart:io';

import 'package:flutter/services.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/platform.dart';

/// Shared MethodChannel name matching `SafHandler.CHANNEL_NAME` in Kotlin.
const String kAndroidSafChannelName = 'dev.folioagent.app/saf';

/// Android SAF implementation of [IFolderPicker] using `ACTION_OPEN_DOCUMENT_TREE`
/// with persistable read URI permissions.
class AndroidSafFolderPicker implements IFolderPicker {
  final MethodChannel _channel;

  AndroidSafFolderPicker({MethodChannel? channel}) : _channel = channel ?? const MethodChannel(kAndroidSafChannelName);

  @override
  Future<PickedFolder?> pickFolder({String? dialogTitle, DocumentLocator? initialLocator}) async {
    try {
      final args = (initialLocator != null && initialLocator.isAndroidSaf) ? {'initialUri': initialLocator.rawValue} : null;
      final result = await _channel.invokeMapMethod<String, dynamic>('pickFolder', args);
      if (result == null) return null;
      final uri = result['uri'] as String?;
      if (uri == null || uri.isEmpty) return null;
      final locator = DocumentLocator.androidSafTree(uri);
      final displayName = (result['displayName'] as String?)?.trim();
      return PickedFolder(locator: locator, displayName: (displayName == null || displayName.isEmpty) ? locator.displayLabel : displayName);
    } on PlatformException catch (e) {
      throw StorageAccessException(e.message ?? 'Could not select folder on Android.', cause: e);
    }
  }

  @override
  Future<List<PickedFolder>> pickFolders({String? dialogTitle}) async {
    final picked = await pickFolder(dialogTitle: dialogTitle);
    return picked == null ? const [] : [picked];
  }
}

/// Android SAF implementation of [IFilePicker] using `ACTION_OPEN_DOCUMENT`.
class AndroidSafFilePicker implements IFilePicker {
  final MethodChannel _channel;

  AndroidSafFilePicker({MethodChannel? channel}) : _channel = channel ?? const MethodChannel(kAndroidSafChannelName);

  @override
  Future<PickedFile?> pickFile({List<FileTypeFilter> allowedTypes = const [], String? dialogTitle}) async {
    final files = await _pick(allowMultiple: false, allowedTypes: allowedTypes);
    return files.isEmpty ? null : files.first;
  }

  @override
  Future<List<PickedFile>> pickFiles({List<FileTypeFilter> allowedTypes = const [], String? dialogTitle}) {
    return _pick(allowMultiple: true, allowedTypes: allowedTypes);
  }

  Future<List<PickedFile>> _pick({required bool allowMultiple, required List<FileTypeFilter> allowedTypes}) async {
    final mimeTypes = <String>{for (final group in allowedTypes) ...group.mimeTypes}.toList();
    try {
      final rawList = await _channel.invokeListMethod<dynamic>('pickFiles', {'allowMultiple': allowMultiple, 'mimeTypes': mimeTypes});
      if (rawList == null || rawList.isEmpty) return const [];
      final picked = <PickedFile>[];
      for (final item in rawList) {
        if (item is! Map) continue;
        final uri = item['uri'] as String?;
        if (uri == null || uri.isEmpty) continue;
        final locator = DocumentLocator.androidSafDocument(uri);
        final displayName = (item['displayName'] as String?)?.trim();
        picked.add(
          PickedFile(
            locator: locator,
            displayName: (displayName == null || displayName.isEmpty) ? locator.displayLabel : displayName,
            mimeType: item['mimeType'] as String?,
            sizeBytes: (item['sizeBytes'] as num?)?.toInt(),
          ),
        );
      }
      return picked;
    } on PlatformException catch (e) {
      throw StorageAccessException(e.message ?? 'Could not select file on Android.', cause: e);
    }
  }
}

/// Android SAF implementation of [IFileSystemAdapter], [IFileDeleter], and
/// [INativeFileDescriptorAdapter] over `ContentResolver` and `DocumentsContract`.
class AndroidSafFileSystemAdapter implements IFileSystemAdapter, IFileDeleter, INativeFileDescriptorAdapter {
  static const int _streamChunkBytes = 512 * 1024;

  final MethodChannel _channel;
  final Map<String, void Function(int bytesCopied)> _progressListeners = {};
  bool _handlerRegistered = false;

  AndroidSafFileSystemAdapter({MethodChannel? channel}) : _channel = channel ?? const MethodChannel(kAndroidSafChannelName);

  void _ensureProgressHandler() {
    if (_handlerRegistered) return;
    _handlerRegistered = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onCopyProgress' && call.arguments is Map) {
        final args = call.arguments as Map;
        final id = args['transferId'] as String?;
        final bytes = (args['bytesCopied'] as num?)?.toInt();
        if (id != null && bytes != null) {
          _progressListeners[id]?.call(bytes);
        }
      }
    });
  }

  /// Streams [documentLocator] directly into [destination] in native Kotlin
  /// without per-chunk MethodChannel copies, computing SHA-256 in a single pass.
  Future<({int bytesCopied, String sha256})?> copyToFileWithSha256(
    DocumentLocator documentLocator,
    File destination, {
    String? transferId,
    void Function(int bytesCopied)? onProgress,
  }) async {
    if (!documentLocator.isAndroidSaf) {
      throw StorageAccessException('Expected Android SAF document URI.', locator: documentLocator.rawValue);
    }
    if (transferId != null && onProgress != null) {
      _ensureProgressHandler();
      _progressListeners[transferId] = onProgress;
    }
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('copyToFile', {
        'uri': documentLocator.rawValue,
        'destPath': destination.path,
        'transferId': ?transferId,
      });
      if (raw == null) return null;
      final bytesCopied = (raw['bytesCopied'] as num?)?.toInt() ?? 0;
      final sha = (raw['sha256'] as String?)?.trim().toLowerCase() ?? '';
      if (sha.isEmpty) return null;
      return (bytesCopied: bytesCopied, sha256: sha);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      if (e.code == 'UNSUPPORTED') return null;
      throw StorageAccessException(e.message ?? 'Failed to copy Android document.', locator: documentLocator.rawValue, cause: e);
    } finally {
      if (transferId != null) {
        _progressListeners.remove(transferId);
      }
    }
  }

  /// Streams and extracts a `.zip` SAF document directly into [destinationDir] in native Kotlin
  /// without loading the archive into RAM or creating a duplicate temporary copy of the zip.
  Future<({List<String> files, int totalBytes})?> extractZipToDirectory(
    DocumentLocator documentLocator,
    Directory destinationDir, {
    String? transferId,
    int maxEntries = 256,
    int maxTotalBytes = 32 * 1024 * 1024 * 1024,
    void Function(int bytesExtracted)? onProgress,
  }) async {
    if (!documentLocator.isAndroidSaf) {
      throw StorageAccessException('Expected Android SAF document URI.', locator: documentLocator.rawValue);
    }
    if (transferId != null && onProgress != null) {
      _ensureProgressHandler();
      _progressListeners[transferId] = onProgress;
    }
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('extractZipFromUri', {
        'uri': documentLocator.rawValue,
        'destDir': destinationDir.path,
        'transferId': ?transferId,
        'maxEntries': maxEntries,
        'maxTotalBytes': maxTotalBytes,
      });
      if (raw == null) return null;
      final rawFiles = raw['files'] as List<dynamic>? ?? const [];
      final files = [
        for (final item in rawFiles)
          if (item is String && item.isNotEmpty) item,
      ];
      final totalBytes = (raw['totalBytes'] as num?)?.toInt() ?? 0;
      return (files: files, totalBytes: totalBytes);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      if (e.code == 'UNSUPPORTED') return null;
      throw StorageAccessException(e.message ?? 'Failed to extract ZIP archive on Android.', locator: documentLocator.rawValue, cause: e);
    } finally {
      if (transferId != null) {
        _progressListeners.remove(transferId);
      }
    }
  }

  /// Prompts the user via Android `ACTION_CREATE_DOCUMENT` and streams [sourceFile]
  /// into the chosen public/SAF destination without loading the file into RAM.
  Future<({String destinationLabel, String uri, int bytesWritten})?> saveFileToUserDestination(
    File sourceFile, {
    required String suggestedName,
    String mimeType = 'application/octet-stream',
    String? transferId,
    void Function(int bytesCopied)? onProgress,
  }) async {
    if (transferId != null && onProgress != null) {
      _ensureProgressHandler();
      _progressListeners[transferId] = onProgress;
    }
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('saveFromFile', {
        'sourcePath': sourceFile.path,
        'suggestedName': suggestedName,
        'mimeType': mimeType,
        'transferId': ?transferId,
      });
      if (raw == null) return null;
      final uri = (raw['uri'] as String?)?.trim() ?? '';
      if (uri.isEmpty) return null;
      final displayName = (raw['displayName'] as String?)?.trim();
      final bytesWritten = (raw['bytesWritten'] as num?)?.toInt() ?? 0;
      return (
        destinationLabel: (displayName == null || displayName.isEmpty) ? suggestedName : displayName,
        uri: uri,
        bytesWritten: bytesWritten,
      );
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      if (e.code == 'UNSUPPORTED') return null;
      throw StorageAccessException(e.message ?? 'Failed to export file on Android.', locator: sourceFile.path, cause: e);
    } finally {
      if (transferId != null) {
        _progressListeners.remove(transferId);
      }
    }
  }

  /// Computes lowercase SHA-256 hex digest of an Android SAF document on a background Kotlin executor.
  Future<String?> computeSha256(DocumentLocator documentLocator) async {
    if (!documentLocator.isAndroidSaf) {
      throw StorageAccessException('Expected Android SAF document URI.', locator: documentLocator.rawValue);
    }
    try {
      final sha = await _channel.invokeMethod<String>('computeSha256', {'uri': documentLocator.rawValue});
      final trimmed = sha?.trim().toLowerCase() ?? '';
      return trimmed.isEmpty ? null : trimmed;
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      if (e.code == 'UNSUPPORTED') return null;
      throw StorageAccessException(e.message ?? 'Failed to hash Android document.', locator: documentLocator.rawValue, cause: e);
    }
  }

  /// Opens a detached read-only POSIX file descriptor (`ParcelFileDescriptor.detachFd()`) for
  /// zero-copy streaming/hashing/parsing inside `libfolio_rust`.
  ///
  /// Ownership of the returned `fd` transfers to the caller (Rust `File::from_raw_fd`), which MUST
  /// close it. Returns `null` if the provider or test harness does not support detached fds.
  Future<({int fd, int length})?> openReadOnlyDetachedFd(DocumentLocator documentLocator) async {
    if (!documentLocator.isAndroidSaf) return null;
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('openReadOnlyFd', {'uri': documentLocator.rawValue});
      if (raw == null) return null;
      final fd = (raw['fd'] as num?)?.toInt();
      if (fd == null || fd < 0) return null;
      final length = (raw['length'] as num?)?.toInt() ?? -1;
      return (fd: fd, length: length);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<FolderAccessStatus> checkFolderAccess(DocumentLocator folderLocator) async {
    if (!folderLocator.isAndroidSaf) return FolderAccessStatus.error;
    try {
      final status = await _channel.invokeMethod<String>('checkFolderAccess', {'uri': folderLocator.rawValue});
      return switch (status) {
        'accessible' => FolderAccessStatus.accessible,
        'permissionRevoked' => FolderAccessStatus.permissionRevoked,
        'missing' => FolderAccessStatus.missing,
        _ => FolderAccessStatus.error,
      };
    } on PlatformException {
      return FolderAccessStatus.error;
    }
  }

  @override
  Future<FileAvailabilityStatus> checkFileAvailability(DocumentLocator documentLocator) async {
    if (!documentLocator.isAndroidSaf) return FileAvailabilityStatus.error;
    try {
      final status = await _channel.invokeMethod<String>('checkFileAvailability', {'uri': documentLocator.rawValue});
      return switch (status) {
        'accessible' => FileAvailabilityStatus.accessible,
        'permissionRevoked' => FileAvailabilityStatus.permissionRevoked,
        'missing' => FileAvailabilityStatus.missing,
        _ => FileAvailabilityStatus.error,
      };
    } on PlatformException {
      return FileAvailabilityStatus.error;
    }
  }

  @override
  Future<void> releaseFolderPermission(DocumentLocator folderLocator) async {
    if (!folderLocator.isAndroidSaf) return;
    try {
      await _channel.invokeMethod<void>('releaseFolderPermission', {'uri': folderLocator.rawValue});
    } on PlatformException {
      // Safe to ignore if Android already revoked the URI permission.
    }
  }

  @override
  Stream<FileEntryMetadata> listFilesRecursively(DocumentLocator folderLocator, {List<FolderExclusion> exclusions = const []}) async* {
    if (!folderLocator.isAndroidSaf) {
      throw StorageAccessException('Expected Android SAF tree URI.', locator: folderLocator.rawValue);
    }
    final matcher = ExclusionMatcher(exclusions, caseSensitive: false);
    try {
      final rawEntries = await _channel.invokeListMethod<dynamic>('listFilesRecursively', {'treeUri': folderLocator.rawValue});
      if (rawEntries == null) return;
      for (final raw in rawEntries) {
        if (raw is! Map) continue;
        final uri = raw['uri'] as String?;
        final relativePath = raw['relativePath'] as String?;
        final fileName = raw['fileName'] as String?;
        if (uri == null || relativePath == null || fileName == null) continue;
        if (matcher.isExcluded(relativePath)) continue;

        final lastModMs = (raw['lastModifiedMs'] as num?)?.toInt() ?? 0;
        yield FileEntryMetadata(
          locator: DocumentLocator.androidSafDocument(uri, rootTreeUri: raw['rootTreeUri'] as String? ?? folderLocator.rawValue),
          relativePath: ExclusionMatcher.normalizeRelativePath(relativePath),
          fileName: fileName,
          mimeType: (raw['mimeType'] as String?) ?? 'application/octet-stream',
          fileSize: (raw['fileSize'] as num?)?.toInt() ?? 0,
          lastModified: DateTime.fromMillisecondsSinceEpoch(lastModMs, isUtc: true),
        );
      }
    } on PlatformException catch (e) {
      throw StorageAccessException(e.message ?? 'Could not read files from Android folder.', locator: folderLocator.rawValue, cause: e);
    }
  }

  @override
  Future<FileEntryMetadata?> getFileMetadata(DocumentLocator documentLocator) async {
    if (!documentLocator.isAndroidSaf) return null;
    try {
      final map = await _channel.invokeMapMethod<String, dynamic>('getFileMetadata', {'uri': documentLocator.rawValue});
      if (map == null) return null;
      final fileName = (map['fileName'] as String?) ?? documentLocator.displayLabel;
      final lastModMs = (map['lastModifiedMs'] as num?)?.toInt() ?? 0;
      return FileEntryMetadata(
        locator: documentLocator,
        relativePath: fileName,
        fileName: fileName,
        mimeType: (map['mimeType'] as String?) ?? 'application/octet-stream',
        fileSize: (map['fileSize'] as num?)?.toInt() ?? 0,
        lastModified: DateTime.fromMillisecondsSinceEpoch(lastModMs, isUtc: true),
        isDirectory: (map['isDirectory'] as bool?) ?? false,
      );
    } on PlatformException catch (e) {
      throw StorageAccessException(e.message ?? 'Unable to inspect Android document.', locator: documentLocator.rawValue, cause: e);
    }
  }

  /// Reads a bounded byte range at [offset] (up to [length] bytes) from an
  /// Android SAF document using seekable `FileChannel` on Kotlin when available.
  Future<Uint8List> readChunkAt(DocumentLocator documentLocator, {required int offset, required int length}) async {
    if (!documentLocator.isAndroidSaf) {
      throw StorageAccessException('Expected Android SAF document URI.', locator: documentLocator.rawValue);
    }
    try {
      final chunk = await _channel.invokeMethod<Uint8List>('readChunk', {
        'uri': documentLocator.rawValue,
        'offset': offset,
        'length': length,
      });
      return chunk ?? Uint8List(0);
    } on PlatformException catch (e) {
      throw StorageAccessException(e.message ?? 'Failed to read Android document range.', locator: documentLocator.rawValue, cause: e);
    }
  }

  @override
  Future<NativeFileDescriptorHandle?> openFileDescriptor(DocumentLocator documentLocator) async {
    if (!documentLocator.isAndroidSaf) {
      throw StorageAccessException('Expected Android SAF document URI.', locator: documentLocator.rawValue);
    }
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('openFileDescriptor', {'uri': documentLocator.rawValue});
      if (raw == null) return null;
      final handleId = (raw['handleId'] as String?)?.trim() ?? '';
      final fd = (raw['fd'] as num?)?.toInt();
      final length = (raw['length'] as num?)?.toInt() ?? -1;
      if (handleId.isEmpty || fd == null || fd < 0) return null;
      return NativeFileDescriptorHandle(handleId: handleId, fd: fd, lengthBytes: length);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      if (e.code == 'PERMISSION_DENIED') {
        throw StorageAccessException(
          e.message ?? 'Read permission for this model file was revoked. Re-import it from Android Files.',
          locator: documentLocator.rawValue,
          cause: e,
        );
      }
      throw StorageAccessException(e.message ?? 'Failed to open Android file descriptor.', locator: documentLocator.rawValue, cause: e);
    }
  }

  @override
  Future<void> closeFileDescriptor(String handleId) async {
    if (handleId.trim().isEmpty) return;
    try {
      await _channel.invokeMethod<void>('closeFileDescriptor', {'handleId': handleId});
    } on MissingPluginException {
      // Ignore in headless VM tests.
    } on PlatformException {
      // Best-effort native FD cleanup.
    }
  }

  @override
  Future<bool> hasPersistedReadPermission(DocumentLocator documentLocator) async {
    if (!documentLocator.isAndroidSaf) return true;
    try {
      final persisted = await _channel.invokeMethod<bool>('hasPersistedReadPermission', {'uri': documentLocator.rawValue});
      return persisted ?? false;
    } on MissingPluginException {
      return true;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<void> releaseDocumentPermission(DocumentLocator documentLocator) async {
    if (!documentLocator.isAndroidSaf) return;
    try {
      await _channel.invokeMethod<void>('releaseDocumentPermission', {'uri': documentLocator.rawValue});
    } on MissingPluginException {
      // Ignore in headless VM tests.
    } on PlatformException {
      // Safe to ignore if already revoked.
    }
  }

  @override
  Future<void> deleteFile(DocumentLocator documentLocator) async {
    if (!documentLocator.isAndroidSaf) {
      throw StorageAccessException('Expected Android SAF document URI.', locator: documentLocator.rawValue);
    }
    try {
      await _channel.invokeMethod<bool>('deleteDocument', {'uri': documentLocator.rawValue});
    } on PlatformException catch (e) {
      if (e.code == 'WRITE_PERMISSION_REQUIRED' || e.code == 'PERMISSION_DENIED') {
        throw StorageAccessException(
          e.message ?? 'Write permission is required to delete this file. Re-grant folder access to allow deletion.',
          locator: documentLocator.rawValue,
          cause: e,
          writePermissionRequired: true,
        );
      }
      if (e.code == 'NOT_FOUND') return;
      throw StorageAccessException(e.message ?? 'Failed to delete Android document.', locator: documentLocator.rawValue, cause: e);
    }
  }

  @override
  Stream<List<int>> openReadStream(DocumentLocator documentLocator) async* {
    if (!documentLocator.isAndroidSaf) {
      throw StorageAccessException('Expected Android SAF document URI.', locator: documentLocator.rawValue);
    }
    var offset = 0;
    while (true) {
      try {
        final chunk = await _channel.invokeMethod<Uint8List>('readChunk', {
          'uri': documentLocator.rawValue,
          'offset': offset,
          'length': _streamChunkBytes,
        });
        if (chunk == null || chunk.isEmpty) break;
        yield chunk;
        offset += chunk.length;
        if (chunk.length < _streamChunkBytes) break;
      } on PlatformException catch (e) {
        throw StorageAccessException(e.message ?? 'Failed to read Android document stream.', locator: documentLocator.rawValue, cause: e);
      }
    }
  }
}

/// Android SAF implementation of [IDocumentOpener] launching `Intent.ACTION_VIEW`
/// with `FLAG_GRANT_READ_URI_PERMISSION` on the original `content://` URI.
class AndroidSafDocumentOpener implements IDocumentOpener {
  final MethodChannel _channel;

  AndroidSafDocumentOpener({MethodChannel? channel}) : _channel = channel ?? const MethodChannel(kAndroidSafChannelName);

  @override
  bool get supportsRevealInExplorer => false;

  @override
  Future<void> openExternally(DocumentLocator locator, {String? mimeType}) async {
    if (!locator.isAndroidSaf) {
      throw StorageAccessException('Expected an Android SAF document URI.', locator: locator.rawValue);
    }
    try {
      await _channel.invokeMethod<void>('openDocument', {'uri': locator.rawValue, 'mimeType': mimeType});
    } on PlatformException catch (e) {
      if (e.code == 'PERMISSION_DENIED' || e.code == 'NOT_FOUND') {
        throw StorageAccessException(e.message ?? 'Original Android document is not accessible.', locator: locator.rawValue, cause: e);
      }
      throw UserFacingException(e.message ?? 'No installed app could open this document.');
    }
  }

  @override
  Future<void> revealInExplorer(DocumentLocator locator) {
    throw const UserFacingException('Revealing files in explorer is only supported on desktop.');
  }
}
