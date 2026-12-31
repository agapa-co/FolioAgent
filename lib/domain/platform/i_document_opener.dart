import 'package:folio_agent/domain/common/document_locator.dart';

/// Platform abstraction #4: opens an original local document in the user's
/// installed OS application.
///
/// - **Android:** `Intent.ACTION_VIEW` with `FLAG_GRANT_READ_URI_PERMISSION` on the original SAF URI.
/// - **Windows:** Win32 `ShellExecuteW` (`open`) on the original path.
/// - **Linux:** `xdg-open` on the original path.
abstract interface class IDocumentOpener {
  /// Whether revealing the original file in the OS file explorer is supported
  /// on the current platform (true on Windows/Linux desktop, false on Android SAF).
  bool get supportsRevealInExplorer;

  Future<void> openExternally(DocumentLocator locator, {String? mimeType});

  /// Opens the host OS file manager with [locator] selected/highlighted.
  Future<void> revealInExplorer(DocumentLocator locator);
}
