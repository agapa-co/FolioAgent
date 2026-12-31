import 'package:folio_agent/domain/common/document_locator.dart';

/// Filter group passed to [IFilePicker] dialogs.
class FileTypeFilter {
  final String label;
  final List<String> extensions;
  final List<String> mimeTypes;

  const FileTypeFilter({required this.label, this.extensions = const [], this.mimeTypes = const []});
}

/// Result returned when the user picks an individual file from the OS picker.
class PickedFile {
  final DocumentLocator locator;
  final String displayName;
  final String? mimeType;
  final int? sizeBytes;

  const PickedFile({required this.locator, required this.displayName, this.mimeType, this.sizeBytes});
}

/// Platform abstraction #1: native OS file selection (Android SAF
/// `ACTION_OPEN_DOCUMENT`, Windows Win32 dialog, Linux GTK/XDG Portal).
abstract interface class IFilePicker {
  Future<PickedFile?> pickFile({List<FileTypeFilter> allowedTypes = const [], String? dialogTitle});

  Future<List<PickedFile>> pickFiles({List<FileTypeFilter> allowedTypes = const [], String? dialogTitle});
}
