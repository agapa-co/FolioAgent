import 'package:folio_agent/domain/common/document_locator.dart';

/// Result returned when the user picks a folder from the OS folder picker.
class PickedFolder {
  final DocumentLocator locator;
  final String displayName;

  const PickedFolder({required this.locator, required this.displayName});
}

/// Platform abstraction #2: native OS folder selection (Android SAF
/// `ACTION_OPEN_DOCUMENT_TREE` with persistable read permission, Windows
/// multi-drive folder picker, Linux GTK/XDG Portal folder picker).
abstract interface class IFolderPicker {
  /// Opens the native folder picker. When [initialLocator] is supplied (for
  /// example during an Android SAF permission re-grant flow), the platform
  /// picker opens near that location where supported.
  Future<PickedFolder?> pickFolder({String? dialogTitle, DocumentLocator? initialLocator});

  Future<List<PickedFolder>> pickFolders({String? dialogTitle});
}
