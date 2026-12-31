import 'package:file_selector/file_selector.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:path/path.dart' as p;

/// Desktop (Windows 10/11 & Linux) implementation of [IFolderPicker] using
/// official `file_selector` (Win32 `IFileOpenDialog` / GTK & XDG Desktop Portal).
class DesktopFolderPicker implements IFolderPicker {
  const DesktopFolderPicker();

  @override
  Future<PickedFolder?> pickFolder({String? dialogTitle, DocumentLocator? initialLocator}) async {
    try {
      final initialDir = (initialLocator != null && initialLocator.isNativePath) ? initialLocator.rawValue : null;
      final path = await getDirectoryPath(confirmButtonText: dialogTitle ?? 'Select folder', initialDirectory: initialDir);
      if (path == null || path.trim().isEmpty) return null;
      return _toPickedFolder(path);
    } catch (e) {
      throw StorageAccessException('Could not open system folder picker.', cause: e);
    }
  }

  @override
  Future<List<PickedFolder>> pickFolders({String? dialogTitle}) async {
    try {
      final paths = await getDirectoryPaths(confirmButtonText: dialogTitle ?? 'Select folders');
      return [
        for (final path in paths)
          if (path != null && path.trim().isNotEmpty) _toPickedFolder(path),
      ];
    } catch (e) {
      throw StorageAccessException('Could not open system folder picker.', cause: e);
    }
  }

  PickedFolder _toPickedFolder(String rawPath) {
    final locator = DocumentLocator.nativePath(rawPath);
    final base = p.basename(rawPath).trim();
    return PickedFolder(locator: locator, displayName: base.isEmpty ? locator.displayLabel : base);
  }
}

/// Desktop (Windows 10/11 & Linux) implementation of [IFilePicker] using
/// official `file_selector`.
class DesktopFilePicker implements IFilePicker {
  const DesktopFilePicker();

  @override
  Future<PickedFile?> pickFile({List<FileTypeFilter> allowedTypes = const [], String? dialogTitle}) async {
    try {
      final file = await openFile(acceptedTypeGroups: _toTypeGroups(allowedTypes), confirmButtonText: dialogTitle);
      if (file == null || file.path.trim().isEmpty) return null;
      return await _toPickedFile(file);
    } catch (e) {
      throw StorageAccessException('Could not open system file picker.', cause: e);
    }
  }

  @override
  Future<List<PickedFile>> pickFiles({List<FileTypeFilter> allowedTypes = const [], String? dialogTitle}) async {
    try {
      final files = await openFiles(acceptedTypeGroups: _toTypeGroups(allowedTypes), confirmButtonText: dialogTitle);
      return [
        for (final file in files)
          if (file.path.trim().isNotEmpty) await _toPickedFile(file),
      ];
    } catch (e) {
      throw StorageAccessException('Could not open system file picker.', cause: e);
    }
  }

  List<XTypeGroup> _toTypeGroups(List<FileTypeFilter> filters) {
    return [
      for (final f in filters)
        XTypeGroup(
          label: f.label,
          extensions: f.extensions.isEmpty ? null : f.extensions,
          mimeTypes: f.mimeTypes.isEmpty ? null : f.mimeTypes,
        ),
    ];
  }

  Future<PickedFile> _toPickedFile(XFile file) async {
    final locator = DocumentLocator.nativePath(file.path);
    int? size;
    try {
      size = await file.length();
    } catch (_) {
      size = null;
    }
    return PickedFile(
      locator: locator,
      displayName: file.name.trim().isEmpty ? locator.displayLabel : file.name.trim(),
      mimeType: file.mimeType,
      sizeBytes: size,
    );
  }
}
