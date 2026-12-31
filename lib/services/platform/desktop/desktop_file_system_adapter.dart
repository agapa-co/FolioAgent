import 'dart:collection';
import 'dart:io';
import 'dart:isolate';

import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/services/platform/runtimes/rust_engine_service.dart';
import 'package:folio_rust/folio_rust.dart';
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;

/// Desktop (Windows 10/11 & Linux) implementation of [IFileSystemAdapter] and [IFileDeleter].
///
/// Supports multi-drive Windows paths, UNC shares, and POSIX Linux paths with
/// iterative breadth-first traversal, canonical symlink-loop detection,
/// graceful per-directory permission-denied handling, and MIME sniffing.
class DesktopFileSystemAdapter implements IFileSystemAdapter, IFileDeleter {
  static final MimeTypeResolver _mimeResolver = MimeTypeResolver()
    ..addExtension('md', 'text/markdown')
    ..addExtension('markdown', 'text/markdown')
    ..addExtension('csv', 'text/csv')
    ..addExtension('tsv', 'text/tab-separated-values')
    ..addExtension('xlsx', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet')
    ..addExtension('xlsm', 'application/vnd.ms-excel.sheet.macroenabled.12')
    ..addExtension('pptx', 'application/vnd.openxmlformats-officedocument.presentationml.presentation')
    ..addExtension('epub', 'application/epub+zip')
    ..addExtension('odt', 'application/vnd.oasis.opendocument.text')
    ..addExtension('ods', 'application/vnd.oasis.opendocument.spreadsheet')
    ..addExtension('odp', 'application/vnd.oasis.opendocument.presentation')
    ..addExtension('rtf', 'application/rtf')
    ..addExtension('html', 'text/html')
    ..addExtension('htm', 'text/html')
    ..addExtension('xhtml', 'application/xhtml+xml')
    ..addExtension('mhtml', 'multipart/related')
    ..addExtension('mht', 'multipart/related')
    ..addExtension('eml', 'message/rfc822')
    ..addExtension('mbox', 'application/mbox')
    ..addExtension('mp3', 'audio/mpeg')
    ..addExtension('wav', 'audio/wav')
    ..addExtension('m4a', 'audio/mp4')
    ..addExtension('ogg', 'audio/ogg')
    ..addExtension('flac', 'audio/flac')
    ..addExtension('webp', 'image/webp')
    ..addExtension('bmp', 'image/bmp')
    ..addExtension('tif', 'image/tiff')
    ..addExtension('tiff', 'image/tiff')
    ..addExtension('cs', 'text/x-csharp')
    ..addExtension('csx', 'text/x-csharp')
    ..addExtension('razor', 'text/x-razor')
    ..addExtension('cshtml', 'text/x-razor')
    ..addExtension('fs', 'text/x-fsharp')
    ..addExtension('fsx', 'text/x-fsharp')
    ..addExtension('vb', 'text/x-vb')
    ..addExtension('csproj', 'application/xml')
    ..addExtension('fsproj', 'application/xml')
    ..addExtension('vbproj', 'application/xml')
    ..addExtension('xaml', 'application/xml')
    ..addExtension('dart', 'text/x-dart')
    ..addExtension('rs', 'text/x-rust')
    ..addExtension('ts', 'text/typescript')
    ..addExtension('tsx', 'text/typescript')
    ..addExtension('jsx', 'text/javascript')
    ..addExtension('kt', 'text/x-kotlin')
    ..addExtension('kts', 'text/x-kotlin')
    ..addExtension('swift', 'text/x-swift')
    ..addExtension('go', 'text/x-go')
    ..addExtension('py', 'text/x-python')
    ..addExtension('rb', 'text/x-ruby')
    ..addExtension('php', 'text/x-php')
    ..addExtension('scala', 'text/x-scala')
    ..addExtension('zig', 'text/x-zig')
    ..addExtension('lua', 'text/x-lua')
    ..addExtension('ps1', 'text/x-powershell')
    ..addExtension('toml', 'application/toml')
    ..addExtension('yaml', 'text/yaml')
    ..addExtension('yml', 'text/yaml')
    ..addExtension('sql', 'application/sql')
    ..addExtension('graphql', 'application/graphql')
    ..addExtension('proto', 'text/x-protobuf')
    ..addExtension('gguf', 'application/octet-stream')
    ..addExtension('onnx', 'application/octet-stream');

  final bool caseSensitiveExclusions;
  final RustEngineService? rustEngine;

  const DesktopFileSystemAdapter({this.caseSensitiveExclusions = false, this.rustEngine});

  @override
  Future<FolderAccessStatus> checkFolderAccess(DocumentLocator folderLocator) async {
    if (!folderLocator.isNativePath) return FolderAccessStatus.error;
    final dir = Directory(folderLocator.rawValue);
    try {
      if (!await dir.exists()) return FolderAccessStatus.missing;
      // Probe read permission by requesting the first child entry (if any).
      await dir.list(followLinks: false).take(1).drain<void>();
      return FolderAccessStatus.accessible;
    } on FileSystemException catch (e) {
      if (_isPermissionError(e)) return FolderAccessStatus.permissionRevoked;
      if (_isNotFoundError(e)) return FolderAccessStatus.missing;
      return FolderAccessStatus.error;
    } catch (_) {
      return FolderAccessStatus.error;
    }
  }

  @override
  Future<FileAvailabilityStatus> checkFileAvailability(DocumentLocator documentLocator) async {
    if (!documentLocator.isNativePath) return FileAvailabilityStatus.error;
    final file = File(documentLocator.rawValue);
    try {
      if (!await file.exists()) return FileAvailabilityStatus.missing;
      final handle = await file.open(mode: FileMode.read);
      await handle.close();
      return FileAvailabilityStatus.accessible;
    } on FileSystemException catch (e) {
      if (_isPermissionError(e)) return FileAvailabilityStatus.permissionRevoked;
      if (_isNotFoundError(e)) return FileAvailabilityStatus.missing;
      return FileAvailabilityStatus.error;
    } catch (_) {
      return FileAvailabilityStatus.error;
    }
  }

  @override
  Future<void> releaseFolderPermission(DocumentLocator folderLocator) async {
    // No persistent OS URI grant to release on desktop platforms.
  }

  @override
  Stream<FileEntryMetadata> listFilesRecursively(DocumentLocator folderLocator, {List<FolderExclusion> exclusions = const []}) async* {
    if (!folderLocator.isNativePath) {
      throw StorageAccessException('Expected native filesystem path.', locator: folderLocator.rawValue);
    }
    final rootDir = Directory(folderLocator.rawValue);
    if (!await rootDir.exists()) {
      throw StorageAccessException('Folder no longer exists.', locator: folderLocator.rawValue);
    }

    // Fast-path: parallel Rust `folio_fs::scan_folder` offloaded off the UI thread.
    final nativeEngine = rustEngine?.useRustFs == true ? rustEngine!.engine : null;
    if (nativeEngine != null) {
      final rootPath = folderLocator.rawValue;
      final libPath = nativeEngine.resolvedLibraryPath;
      final caseSensitive = caseSensitiveExclusions;
      final rawRules = [for (final ex in exclusions) (pattern: ex.pattern, isDirectory: ex.isDirectory)];
      try {
        final scanned = await Isolate.run(() {
          final eng = FolioRustEngine.tryLoad(overridePath: libPath);
          if (eng == null) return null;
          final fs = FolioRustFs(eng);
          final entries = fs.scanFolder(
            rootPath,
            exclusions: [for (final r in rawRules) RustExclusionRule(pattern: r.pattern, isDirectory: r.isDirectory)],
            caseSensitiveExclusions: caseSensitive,
          );
          return [
            for (final e in entries)
              (
                fullPath: e.fullPath,
                relativePath: e.relativePath,
                fileName: e.fileName,
                mimeType: e.mimeType,
                fileSize: e.fileSize,
                lastModifiedMs: e.lastModifiedMs,
              ),
          ];
        });
        if (scanned != null) {
          for (final item in scanned) {
            yield FileEntryMetadata(
              locator: DocumentLocator.nativePath(item.fullPath),
              relativePath: item.relativePath,
              fileName: item.fileName,
              mimeType: item.mimeType,
              fileSize: item.fileSize,
              lastModified: DateTime.fromMillisecondsSinceEpoch(item.lastModifiedMs, isUtc: true),
            );
          }
          return;
        }
      } on RustFfiException catch (e) {
        throw translateRustError(e);
      }
    }

    final matcher = ExclusionMatcher(exclusions, caseSensitive: caseSensitiveExclusions);
    final visitedCanonicalDirs = <String>{};
    final queue = Queue<({Directory dir, String relativePrefix})>();

    final rootCanonical = await _resolveCanonicalPath(rootDir);
    visitedCanonicalDirs.add(rootCanonical);
    queue.add((dir: rootDir, relativePrefix: ''));

    while (queue.isNotEmpty) {
      final current = queue.removeFirst();
      List<FileSystemEntity> children;
      try {
        children = await current.dir.list(followLinks: false).toList();
      } on FileSystemException {
        // Skip unreadable subdirectory without aborting the entire folder scan.
        continue;
      }

      children.sort((a, b) => a.path.compareTo(b.path));

      for (final entity in children) {
        final name = p.basename(entity.path);
        if (name.isEmpty) continue;
        final relativePath = current.relativePrefix.isEmpty ? name : '${current.relativePrefix}/$name';

        FileStat stat;
        try {
          stat = await FileStat.stat(entity.path);
        } on FileSystemException {
          continue;
        }

        if (stat.type == FileSystemEntityType.notFound) {
          // Broken symlink or concurrently deleted file.
          continue;
        }

        if (stat.type == FileSystemEntityType.directory) {
          if (matcher.isExcluded(relativePath, isDirectory: true)) continue;
          final childDir = Directory(entity.path);
          final canonical = await _resolveCanonicalPath(childDir);
          if (visitedCanonicalDirs.add(canonical)) {
            queue.add((dir: childDir, relativePrefix: relativePath));
          }
          continue;
        }

        if (stat.type == FileSystemEntityType.file) {
          if (matcher.isExcluded(relativePath, isDirectory: false)) continue;
          final mimeType = await _detectMimeType(entity.path);
          yield FileEntryMetadata(
            locator: DocumentLocator.nativePath(entity.path),
            relativePath: ExclusionMatcher.normalizeRelativePath(relativePath),
            fileName: name,
            mimeType: mimeType,
            fileSize: stat.size,
            lastModified: stat.modified.toUtc(),
          );
        }
      }
    }
  }

  @override
  Future<FileEntryMetadata?> getFileMetadata(DocumentLocator documentLocator) async {
    if (!documentLocator.isNativePath) return null;
    final path = documentLocator.rawValue;
    try {
      final stat = await FileStat.stat(path);
      if (stat.type == FileSystemEntityType.notFound) return null;
      final isDir = stat.type == FileSystemEntityType.directory;
      final name = p.basename(path);
      final mimeType = isDir ? 'inode/directory' : await _detectMimeType(path);
      return FileEntryMetadata(
        locator: documentLocator,
        relativePath: name,
        fileName: name.isEmpty ? documentLocator.displayLabel : name,
        mimeType: mimeType,
        fileSize: isDir ? 0 : stat.size,
        lastModified: stat.modified.toUtc(),
        isDirectory: isDir,
      );
    } on FileSystemException catch (e) {
      throw StorageAccessException('Unable to read file metadata.', locator: path, cause: e);
    }
  }

  @override
  Future<void> deleteFile(DocumentLocator documentLocator) async {
    if (!documentLocator.isNativePath) {
      throw StorageAccessException('Expected native filesystem path.', locator: documentLocator.rawValue);
    }
    final file = File(documentLocator.rawValue);
    try {
      if (!await file.exists()) return;
      await file.delete();
    } on FileSystemException catch (e) {
      if (_isNotFoundError(e)) return;
      throw StorageAccessException(
        _isPermissionError(e)
            ? 'Permission denied while deleting "${p.basename(documentLocator.rawValue)}". Ensure the file is not read-only or open in another app.'
            : 'Could not delete "${p.basename(documentLocator.rawValue)}" from disk.',
        locator: documentLocator.rawValue,
        cause: e,
        writePermissionRequired: _isPermissionError(e),
      );
    }
  }

  /// Computes hardware-accelerated SHA-256 of a native file path via `folio_fs` when available.
  Future<String?> computeSha256(DocumentLocator documentLocator) async {
    if (!documentLocator.isNativePath) return null;
    final nativeEngine = rustEngine?.useRustFs == true ? rustEngine!.engine : null;
    if (nativeEngine == null) return null;
    final filePath = documentLocator.rawValue;
    final libPath = nativeEngine.resolvedLibraryPath;
    try {
      return await Isolate.run(() {
        final eng = FolioRustEngine.tryLoad(overridePath: libPath);
        if (eng == null) return null;
        return FolioRustFs(eng).sha256File(filePath);
      });
    } on RustFfiException catch (e) {
      throw translateRustError(e);
    }
  }

  /// Parallel `rayon` batch SHA-256 hashing across multiple native file paths.
  Future<Map<String, String>> hashFilesBatch(List<String> paths) async {
    if (paths.isEmpty) return const {};
    final nativeEngine = rustEngine?.useRustFs == true ? rustEngine!.engine : null;
    if (nativeEngine == null) return const {};
    final libPath = nativeEngine.resolvedLibraryPath;
    final requested = List<String>.of(paths);
    final items = await Isolate.run(() {
      final eng = FolioRustEngine.tryLoad(overridePath: libPath);
      if (eng == null) return const <(String, String?)>[];
      final res = FolioRustFs(eng).hashFilesBatch(requested);
      return [for (final item in res) (item.path, item.sha256)];
    });
    return {
      for (final (path, digest) in items)
        if (digest != null && digest.isNotEmpty) path: digest,
    };
  }

  @override
  Stream<List<int>> openReadStream(DocumentLocator documentLocator) async* {
    if (!documentLocator.isNativePath) {
      throw StorageAccessException('Expected native filesystem path.', locator: documentLocator.rawValue);
    }
    final file = File(documentLocator.rawValue);
    if (!await file.exists()) {
      throw StorageAccessException('Original document could not be found.', locator: documentLocator.rawValue);
    }
    try {
      yield* file.openRead();
    } on FileSystemException catch (e) {
      throw StorageAccessException('Unable to read original document.', locator: documentLocator.rawValue, cause: e);
    }
  }

  Future<String> _resolveCanonicalPath(Directory dir) async {
    try {
      return await dir.resolveSymbolicLinks();
    } catch (_) {
      return p.canonicalize(dir.path);
    }
  }

  Future<String> _detectMimeType(String filePath) async {
    final byExtension = _mimeResolver.lookup(filePath);
    if (byExtension != null && byExtension.isNotEmpty) {
      return byExtension;
    }

    // Fallback to sniffing magic header bytes for extensionless files.
    try {
      final file = File(filePath);
      final raf = await file.open(mode: FileMode.read);
      try {
        final header = await raf.read(32);
        final byHeader = _mimeResolver.lookup(filePath, headerBytes: header);
        if (byHeader != null && byHeader.isNotEmpty) {
          return byHeader;
        }
      } finally {
        await raf.close();
      }
    } catch (_) {
      // Ignore unreadable header bytes and default to binary stream.
    }
    return 'application/octet-stream';
  }

  static bool _isPermissionError(FileSystemException e) {
    final code = e.osError?.errorCode;
    // POSIX EACCES (13), EPERM (1); Windows ERROR_ACCESS_DENIED (5).
    return code == 13 || code == 1 || code == 5;
  }

  static bool _isNotFoundError(FileSystemException e) {
    final code = e.osError?.errorCode;
    // POSIX ENOENT (2); Windows ERROR_FILE_NOT_FOUND (2), ERROR_PATH_NOT_FOUND (3).
    return code == 2 || code == 3;
  }
}
