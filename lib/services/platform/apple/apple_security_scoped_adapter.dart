import 'dart:io';

import 'package:flutter/services.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/domain/platform_info.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';
import 'package:folio_agent/services/platform/runtimes/rust_engine_service.dart';

/// Shared MethodChannel name matching `AppleBookmarkFileSystemHandler` in Swift on macOS & iOS.
const String kAppleBookmarksChannelName = 'dev.folioagent.app/apple_bookmarks';

/// macOS & iOS/iPadOS implementation of [IFolderPicker] persisting security-scoped
/// bookmarks via `URL.bookmarkData` (`withSecurityScope` on macOS, minimal bookmark
/// on iOS).
class AppleSecurityScopedFolderPicker implements IFolderPicker {
  final MethodChannel _channel;

  AppleSecurityScopedFolderPicker({MethodChannel? channel}) : _channel = channel ?? const MethodChannel(kAppleBookmarksChannelName);

  @override
  Future<PickedFolder?> pickFolder({String? dialogTitle, DocumentLocator? initialLocator}) async {
    try {
      final args = <String, dynamic>{
        if (dialogTitle != null && dialogTitle.trim().isNotEmpty) 'dialogTitle': dialogTitle.trim(),
        if (initialLocator != null && (initialLocator.isAppleSecurityScoped || initialLocator.isNativePath))
          'initialPath': initialLocator.rawValue,
      };
      final result = await _channel.invokeMapMethod<String, dynamic>('pickFolder', args);
      if (result == null) return null;
      return _parsePickedFolder(result);
    } on PlatformException catch (e) {
      throw StorageAccessException(e.message ?? 'Could not select folder on Apple platform.', cause: e);
    } on MissingPluginException catch (e) {
      throw StorageAccessException('Apple folder picker bridge is unavailable.', cause: e);
    }
  }

  @override
  Future<List<PickedFolder>> pickFolders({String? dialogTitle}) async {
    try {
      final rawList = await _channel.invokeListMethod<dynamic>('pickFolders', {
        if (dialogTitle != null && dialogTitle.trim().isNotEmpty) 'dialogTitle': dialogTitle.trim(),
      });
      if (rawList == null || rawList.isEmpty) return const [];
      final folders = <PickedFolder>[];
      for (final item in rawList) {
        if (item is! Map) continue;
        final parsed = _parsePickedFolder(Map<String, dynamic>.from(item));
        if (parsed != null) folders.add(parsed);
      }
      return folders;
    } on PlatformException catch (e) {
      throw StorageAccessException(e.message ?? 'Could not select folders on Apple platform.', cause: e);
    } on MissingPluginException {
      final single = await pickFolder(dialogTitle: dialogTitle);
      return single == null ? const [] : [single];
    }
  }

  static PickedFolder? _parsePickedFolder(Map<String, dynamic> raw) {
    final path = (raw['path'] as String?)?.trim();
    if (path == null || path.isEmpty) return null;
    final locator = DocumentLocator.appleSecurityScopedFolder(path);
    final displayName = (raw['displayName'] as String?)?.trim();
    return PickedFolder(locator: locator, displayName: (displayName == null || displayName.isEmpty) ? locator.displayLabel : displayName);
  }
}

/// macOS & iOS/iPadOS implementation of [IFilePicker] returning security-scoped file locators.
class AppleSecurityScopedFilePicker implements IFilePicker {
  final MethodChannel _channel;

  AppleSecurityScopedFilePicker({MethodChannel? channel}) : _channel = channel ?? const MethodChannel(kAppleBookmarksChannelName);

  @override
  Future<PickedFile?> pickFile({List<FileTypeFilter> allowedTypes = const [], String? dialogTitle}) async {
    final files = await _pick(allowMultiple: false, allowedTypes: allowedTypes, dialogTitle: dialogTitle);
    return files.isEmpty ? null : files.first;
  }

  @override
  Future<List<PickedFile>> pickFiles({List<FileTypeFilter> allowedTypes = const [], String? dialogTitle}) {
    return _pick(allowMultiple: true, allowedTypes: allowedTypes, dialogTitle: dialogTitle);
  }

  Future<List<PickedFile>> _pick({required bool allowMultiple, required List<FileTypeFilter> allowedTypes, String? dialogTitle}) async {
    final extensions = <String>{for (final group in allowedTypes) ...group.extensions}.toList();
    final mimeTypes = <String>{for (final group in allowedTypes) ...group.mimeTypes}.toList();
    try {
      final rawList = await _channel.invokeListMethod<dynamic>('pickFiles', {
        'allowMultiple': allowMultiple,
        'extensions': extensions,
        'mimeTypes': mimeTypes,
        if (dialogTitle != null && dialogTitle.trim().isNotEmpty) 'dialogTitle': dialogTitle.trim(),
      });
      if (rawList == null || rawList.isEmpty) return const [];
      final picked = <PickedFile>[];
      for (final item in rawList) {
        if (item is! Map) continue;
        final path = (item['path'] as String?)?.trim();
        if (path == null || path.isEmpty) continue;
        final locator = DocumentLocator.appleSecurityScopedFile(path);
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
      throw StorageAccessException(e.message ?? 'Could not select file on Apple platform.', cause: e);
    } on MissingPluginException catch (e) {
      throw StorageAccessException('Apple file picker bridge is unavailable.', cause: e);
    }
  }
}

/// macOS & iOS/iPadOS security-scoped filesystem adapter implementing
/// [IFileSystemAdapter], [IFileDeleter], and [INativeFileDescriptorAdapter].
///
/// - For `appleSecurityScopedFolder` and `appleSecurityScopedFile` locators, resolves
/// persisted `URL.bookmarkData`, acquires `startAccessingSecurityScopedResource()`,
/// performs read-only traversal/streaming, and hands detached read-only POSIX file
/// descriptors (`openReadOnlyDetachedFd`) directly to `libfolio_rust` (`folio_fs` and
/// `folio_extract`), mirroring Android SAF without ever copying or mutating user files.
/// - For app-container `nativePath` locators (such as Share Extension `Inbox/` or scratch files),
/// delegates seamlessly to [DesktopFileSystemAdapter].
class AppleSecurityScopedFileSystemAdapter implements IFileSystemAdapter, IFileDeleter, INativeFileDescriptorAdapter {
  static const int _streamChunkBytes = 512 * 1024;

  final MethodChannel _channel;
  final DesktopFileSystemAdapter _nativeFallback;

  AppleSecurityScopedFileSystemAdapter({MethodChannel? channel, RustEngineService? rustEngine, DesktopFileSystemAdapter? nativeFallback})
    : _channel = channel ?? const MethodChannel(kAppleBookmarksChannelName),
      _nativeFallback = nativeFallback ?? DesktopFileSystemAdapter(caseSensitiveExclusions: false, rustEngine: rustEngine);

  Map<String, dynamic> _locatorArgs(DocumentLocator locator) => {
    'path': locator.rawValue,
    if (locator.rootTreeUri != null && locator.rootTreeUri!.isNotEmpty) 'rootFolderPath': locator.rootTreeUri,
  };

  /// Opens a detached read-only POSIX file descriptor (`O_RDONLY | O_CLOEXEC`)
  /// inside Swift while `startAccessingSecurityScopedResource()` is held, so
  /// `libfolio_rust` (`folio_fs::sha256_raw_fd` and `folio_extract::extract_and_chunk_raw_fd`)
  /// can read and close the fd directly with zero byte copies.
  Future<({int fd, int length})?> openReadOnlyDetachedFd(DocumentLocator documentLocator) async {
    if (!documentLocator.isAppleSecurityScoped) return null;
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('openReadOnlyFd', _locatorArgs(documentLocator));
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

  /// Reads a bounded byte range at [offset] (up to [length] bytes) from a security-scoped file.
  Future<Uint8List> readChunkAt(DocumentLocator documentLocator, {required int offset, required int length}) async {
    if (documentLocator.isNativePath) {
      final file = File(documentLocator.rawValue);
      final raf = await file.open(mode: FileMode.read);
      try {
        await raf.setPosition(offset);
        return await raf.read(length);
      } finally {
        await raf.close();
      }
    }
    if (!documentLocator.isAppleSecurityScoped) {
      throw StorageAccessException('Expected Apple security-scoped locator.', locator: documentLocator.rawValue);
    }
    try {
      final chunk = await _channel.invokeMethod<Uint8List>('readChunk', {
        ..._locatorArgs(documentLocator),
        'offset': offset,
        'length': length,
      });
      return chunk ?? Uint8List(0);
    } on PlatformException catch (e) {
      throw StorageAccessException(
        e.message ?? 'Failed to read Apple security-scoped file range.',
        locator: documentLocator.rawValue,
        cause: e,
      );
    }
  }

  /// Prompts the user on iOS/macOS to save/export [sourceFile] to a user-chosen destination.
  Future<String?> exportFileToUserDestination(
    File sourceFile, {
    required String suggestedName,
    String mimeType = 'application/octet-stream',
  }) async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('exportFile', {
        'sourcePath': sourceFile.path,
        'suggestedName': suggestedName,
        'mimeType': mimeType,
      });
      if (raw == null) return null;
      final label = (raw['displayName'] as String?)?.trim() ?? (raw['path'] as String?)?.trim();
      return (label == null || label.isEmpty) ? suggestedName : label;
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      throw StorageAccessException(e.message ?? 'Could not export file on Apple platform.', locator: sourceFile.path, cause: e);
    }
  }

  @override
  Future<FolderAccessStatus> checkFolderAccess(DocumentLocator folderLocator) async {
    if (folderLocator.isNativePath) {
      return _nativeFallback.checkFolderAccess(folderLocator);
    }
    if (!folderLocator.isAppleSecurityScoped) return FolderAccessStatus.error;
    try {
      final status = await _channel.invokeMethod<String>('checkFolderAccess', _locatorArgs(folderLocator));
      return switch (status) {
        'accessible' => FolderAccessStatus.accessible,
        'permissionRevoked' => FolderAccessStatus.permissionRevoked,
        'missing' => FolderAccessStatus.missing,
        _ => FolderAccessStatus.error,
      };
    } on PlatformException {
      return FolderAccessStatus.error;
    } on MissingPluginException {
      return FolderAccessStatus.error;
    }
  }

  @override
  Future<FileAvailabilityStatus> checkFileAvailability(DocumentLocator documentLocator) async {
    if (documentLocator.isNativePath) {
      return _nativeFallback.checkFileAvailability(documentLocator);
    }
    if (!documentLocator.isAppleSecurityScoped) return FileAvailabilityStatus.error;
    try {
      final status = await _channel.invokeMethod<String>('checkFileAvailability', _locatorArgs(documentLocator));
      return switch (status) {
        'accessible' => FileAvailabilityStatus.accessible,
        'permissionRevoked' => FileAvailabilityStatus.permissionRevoked,
        'missing' => FileAvailabilityStatus.missing,
        _ => FileAvailabilityStatus.error,
      };
    } on PlatformException {
      return FileAvailabilityStatus.error;
    } on MissingPluginException {
      return FileAvailabilityStatus.error;
    }
  }

  @override
  Future<void> releaseFolderPermission(DocumentLocator folderLocator) async {
    if (!folderLocator.isAppleSecurityScoped) return;
    try {
      await _channel.invokeMethod<void>('releaseBookmark', _locatorArgs(folderLocator));
    } on PlatformException {
      // Safe to ignore if bookmark was already removed.
    } on MissingPluginException {
      // Ignore in headless tests.
    }
  }

  @override
  Stream<FileEntryMetadata> listFilesRecursively(DocumentLocator folderLocator, {List<FolderExclusion> exclusions = const []}) async* {
    if (folderLocator.isNativePath) {
      yield* _nativeFallback.listFilesRecursively(folderLocator, exclusions: exclusions);
      return;
    }
    if (!folderLocator.isAppleSecurityScoped) {
      throw StorageAccessException('Expected Apple security-scoped folder locator.', locator: folderLocator.rawValue);
    }
    final matcher = ExclusionMatcher(exclusions, caseSensitive: false);
    try {
      final rawEntries = await _channel.invokeListMethod<dynamic>('listFilesRecursively', _locatorArgs(folderLocator));
      if (rawEntries == null) return;
      for (final raw in rawEntries) {
        if (raw is! Map) continue;
        final path = raw['path'] as String?;
        final relativePath = raw['relativePath'] as String?;
        final fileName = raw['fileName'] as String?;
        if (path == null || relativePath == null || fileName == null) continue;
        if (matcher.isExcluded(relativePath)) continue;

        final lastModMs = (raw['lastModifiedMs'] as num?)?.toInt() ?? 0;
        yield FileEntryMetadata(
          locator: DocumentLocator.appleSecurityScopedFile(
            path,
            rootFolderPath: (raw['rootFolderPath'] as String?) ?? folderLocator.rawValue,
          ),
          relativePath: ExclusionMatcher.normalizeRelativePath(relativePath),
          fileName: fileName,
          mimeType: (raw['mimeType'] as String?) ?? 'application/octet-stream',
          fileSize: (raw['fileSize'] as num?)?.toInt() ?? 0,
          lastModified: DateTime.fromMillisecondsSinceEpoch(lastModMs, isUtc: true),
        );
      }
    } on PlatformException catch (e) {
      throw StorageAccessException(
        e.message ?? 'Could not list files in Apple security-scoped folder.',
        locator: folderLocator.rawValue,
        cause: e,
      );
    }
  }

  @override
  Future<FileEntryMetadata?> getFileMetadata(DocumentLocator documentLocator) async {
    if (documentLocator.isNativePath) {
      return _nativeFallback.getFileMetadata(documentLocator);
    }
    if (!documentLocator.isAppleSecurityScoped) return null;
    try {
      final map = await _channel.invokeMapMethod<String, dynamic>('getFileMetadata', _locatorArgs(documentLocator));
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
      throw StorageAccessException(e.message ?? 'Unable to inspect Apple document metadata.', locator: documentLocator.rawValue, cause: e);
    }
  }

  @override
  Stream<List<int>> openReadStream(DocumentLocator documentLocator) async* {
    if (documentLocator.isNativePath) {
      yield* _nativeFallback.openReadStream(documentLocator);
      return;
    }
    if (!documentLocator.isAppleSecurityScoped) {
      throw StorageAccessException('Expected Apple security-scoped file locator.', locator: documentLocator.rawValue);
    }
    var offset = 0;
    while (true) {
      try {
        final chunk = await _channel.invokeMethod<Uint8List>('readChunk', {
          ..._locatorArgs(documentLocator),
          'offset': offset,
          'length': _streamChunkBytes,
        });
        if (chunk == null || chunk.isEmpty) break;
        yield chunk;
        offset += chunk.length;
        if (chunk.length < _streamChunkBytes) break;
      } on PlatformException catch (e) {
        throw StorageAccessException(
          e.message ?? 'Failed to read Apple security-scoped document stream.',
          locator: documentLocator.rawValue,
          cause: e,
        );
      }
    }
  }

  @override
  Future<void> deleteFile(DocumentLocator documentLocator) async {
    if (documentLocator.isNativePath) {
      return _nativeFallback.deleteFile(documentLocator);
    }
    if (!documentLocator.isAppleSecurityScoped) {
      throw StorageAccessException('Expected Apple security-scoped file locator.', locator: documentLocator.rawValue);
    }
    try {
      await _channel.invokeMethod<bool>('deleteDocument', _locatorArgs(documentLocator));
    } on PlatformException catch (e) {
      if (e.code == 'PERMISSION_DENIED' || e.code == 'WRITE_PERMISSION_REQUIRED') {
        throw StorageAccessException(
          e.message ?? 'Write permission is required to delete this file. Re-grant folder access to allow deletion.',
          locator: documentLocator.rawValue,
          cause: e,
          writePermissionRequired: true,
        );
      }
      if (e.code == 'NOT_FOUND') return;
      throw StorageAccessException(e.message ?? 'Failed to delete Apple document.', locator: documentLocator.rawValue, cause: e);
    }
  }

  @override
  Future<NativeFileDescriptorHandle?> openFileDescriptor(DocumentLocator documentLocator) async {
    if (!documentLocator.isAppleSecurityScoped) return null;
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('openFileDescriptor', _locatorArgs(documentLocator));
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
          e.message ?? 'Security-scoped bookmark access expired. Re-select the file or folder.',
          locator: documentLocator.rawValue,
          cause: e,
        );
      }
      throw StorageAccessException(e.message ?? 'Failed to open Apple file descriptor.', locator: documentLocator.rawValue, cause: e);
    }
  }

  @override
  Future<void> closeFileDescriptor(String handleId) async {
    if (handleId.trim().isEmpty) return;
    try {
      await _channel.invokeMethod<void>('closeFileDescriptor', {'handleId': handleId});
    } on MissingPluginException {
      // Ignore in headless tests.
    } on PlatformException {
      // Best-effort cleanup.
    }
  }

  @override
  Future<bool> hasPersistedReadPermission(DocumentLocator documentLocator) async {
    if (!documentLocator.isAppleSecurityScoped) return true;
    try {
      final persisted = await _channel.invokeMethod<bool>('hasPersistedBookmark', _locatorArgs(documentLocator));
      return persisted ?? false;
    } on MissingPluginException {
      return true;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<void> releaseDocumentPermission(DocumentLocator documentLocator) async {
    if (!documentLocator.isAppleSecurityScoped) return;
    try {
      await _channel.invokeMethod<void>('releaseBookmark', _locatorArgs(documentLocator));
    } on MissingPluginException {
      // Ignore in headless tests.
    } on PlatformException {
      // Safe to ignore if already removed.
    }
  }
}

/// macOS & iOS/iPadOS implementation of [IDocumentOpener] opening security-scoped
/// or sandboxed documents natively (`NSWorkspace` on macOS, `UIDocumentInteractionController`
/// on iOS).
class AppleDocumentOpener implements IDocumentOpener {
  final MethodChannel _channel;
  final bool _isMacOS;

  AppleDocumentOpener({MethodChannel? channel, bool? isMacOSOverride})
    : _channel = channel ?? const MethodChannel(kAppleBookmarksChannelName),
      _isMacOS = isMacOSOverride ?? isMacOS;

  @override
  bool get supportsRevealInExplorer => _isMacOS;

  @override
  Future<void> openExternally(DocumentLocator locator, {String? mimeType}) async {
    if (!locator.isAppleSecurityScoped && !locator.isNativePath) {
      throw StorageAccessException('Expected an Apple filesystem locator.', locator: locator.rawValue);
    }
    try {
      await _channel.invokeMethod<void>('openDocument', {
        'path': locator.rawValue,
        if (locator.rootTreeUri != null && locator.rootTreeUri!.isNotEmpty) 'rootFolderPath': locator.rootTreeUri,
        'mimeType': ?mimeType,
      });
    } on PlatformException catch (e) {
      if (e.code == 'PERMISSION_DENIED' || e.code == 'NOT_FOUND') {
        throw StorageAccessException(e.message ?? 'Original Apple document is not accessible.', locator: locator.rawValue, cause: e);
      }
      throw UserFacingException(e.message ?? 'Could not open document externally.');
    } on MissingPluginException {
      if (_isMacOS && locator.isNativePath) {
        await Process.start('open', [locator.rawValue], mode: ProcessStartMode.detached);
        return;
      }
      throw const UserFacingException('Opening external documents is unavailable in this environment.');
    }
  }

  @override
  Future<void> revealInExplorer(DocumentLocator locator) async {
    if (!_isMacOS) {
      throw const UserFacingException('Revealing files in Finder is only supported on macOS.');
    }
    if (!locator.isAppleSecurityScoped && !locator.isNativePath) {
      throw StorageAccessException('Expected a macOS filesystem locator.', locator: locator.rawValue);
    }
    try {
      await _channel.invokeMethod<void>('revealInFinder', {
        'path': locator.rawValue,
        if (locator.rootTreeUri != null && locator.rootTreeUri!.isNotEmpty) 'rootFolderPath': locator.rootTreeUri,
      });
    } on PlatformException catch (e) {
      if (e.code == 'PERMISSION_DENIED' || e.code == 'NOT_FOUND') {
        throw StorageAccessException(e.message ?? 'Original macOS document is not accessible.', locator: locator.rawValue, cause: e);
      }
      throw UserFacingException(e.message ?? 'Could not reveal document in Finder.');
    } on MissingPluginException {
      await Process.start('open', ['-R', locator.rawValue], mode: ProcessStartMode.detached);
    }
  }
}
