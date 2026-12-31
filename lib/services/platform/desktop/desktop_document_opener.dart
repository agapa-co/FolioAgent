import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/i_document_opener.dart';
import 'package:folio_agent/domain/platform_info.dart';
import 'package:path/path.dart' as p;

typedef _ShellExecuteWNative =
    ffi.IntPtr Function(
      ffi.IntPtr hwnd,
      ffi.Pointer<Utf16> lpOperation,
      ffi.Pointer<Utf16> lpFile,
      ffi.Pointer<Utf16> lpParameters,
      ffi.Pointer<Utf16> lpDirectory,
      ffi.Int32 nShowCmd,
    );

typedef _ShellExecuteWDart =
    int Function(
      int hwnd,
      ffi.Pointer<Utf16> lpOperation,
      ffi.Pointer<Utf16> lpFile,
      ffi.Pointer<Utf16> lpParameters,
      ffi.Pointer<Utf16> lpDirectory,
      int nShowCmd,
    );

/// Injectable external launch callback for unit testing [DesktopDocumentOpener].
typedef DesktopOpenLauncher = Future<void> Function(String nativePath, {String? mimeType});

/// Injectable reveal-in-explorer callback for unit testing [DesktopDocumentOpener].
typedef DesktopExplorerLauncher = Future<void> Function(String nativePath);

/// Windows (`ShellExecuteW`) and Linux (`xdg-open`) implementation of
/// [IDocumentOpener] opening the original file on disk.
class DesktopDocumentOpener implements IDocumentOpener {
  final DesktopOpenLauncher? _launcherOverride;
  final DesktopExplorerLauncher? _explorerLauncherOverride;

  const DesktopDocumentOpener({DesktopOpenLauncher? launcherOverride, DesktopExplorerLauncher? explorerLauncherOverride})
    : _launcherOverride = launcherOverride,
      _explorerLauncherOverride = explorerLauncherOverride;

  @override
  bool get supportsRevealInExplorer => isWindows || isLinux || isMacOS || _explorerLauncherOverride != null;

  @override
  Future<void> openExternally(DocumentLocator locator, {String? mimeType}) async {
    if (!locator.isNativePath) {
      throw StorageAccessException('Expected a native filesystem path.', locator: locator.rawValue);
    }

    final file = File(locator.rawValue);
    if (!await file.exists()) {
      throw StorageAccessException('Original file could not be found at its stored path.', locator: locator.rawValue);
    }

    if (_launcherOverride != null) {
      await _launcherOverride(locator.rawValue, mimeType: mimeType);
      return;
    }

    if (isWindows) {
      _openWithWindowsShell(locator.rawValue);
      return;
    }

    if (isLinux) {
      await _openWithXdgOpen(locator.rawValue);
      return;
    }

    if (isMacOS) {
      await _openWithMacOsOpen(locator.rawValue);
      return;
    }

    throw const UserFacingException('Opening external documents is not supported on this platform.');
  }

  @override
  Future<void> revealInExplorer(DocumentLocator locator) async {
    if (!locator.isNativePath) {
      throw StorageAccessException('Expected a native filesystem path.', locator: locator.rawValue);
    }

    final path = locator.rawValue;
    final file = File(path);
    final dir = Directory(path);
    if (!await file.exists() && !await dir.exists()) {
      throw StorageAccessException('Original file could not be found at its stored path.', locator: path);
    }

    if (_explorerLauncherOverride != null) {
      await _explorerLauncherOverride(path);
      return;
    }

    if (isWindows) {
      await _revealInWindowsExplorer(path);
      return;
    }

    if (isLinux) {
      await _revealInLinuxFileManager(path);
      return;
    }

    if (isMacOS) {
      await _revealInMacOsFinder(path);
      return;
    }

    throw const UserFacingException('Revealing files in explorer is not supported on this platform.');
  }

  Future<void> _revealInWindowsExplorer(String path) async {
    try {
      final normalized = path.replaceAll('/', r'\');
      await Process.start('explorer.exe', ['/select,$normalized'], mode: ProcessStartMode.detached);
    } on ProcessException catch (e) {
      throw UserFacingException('Could not open Windows Explorer: ${e.message}');
    }
  }

  Future<void> _revealInLinuxFileManager(String path) async {
    // Prefer freedesktop FileManager1 D-Bus ShowItems so Nautilus/Dolphin/Thunar
    // highlight the exact file; fall back to opening the parent directory via xdg-open.
    final fileUri = Uri.file(path).toString();
    try {
      final res = await Process.run('dbus-send', [
        '--session',
        '--dest=org.freedesktop.FileManager1',
        '--type=method_call',
        '/org/freedesktop/FileManager1',
        'org.freedesktop.FileManager1.ShowItems',
        'array:string:$fileUri',
        'string:',
      ]);
      if (res.exitCode == 0) return;
    } catch (_) {
      // Fall back to xdg-open on the parent folder.
    }

    final parentDir = p.dirname(path);
    try {
      await Process.start('xdg-open', [parentDir], mode: ProcessStartMode.detached);
    } on ProcessException catch (e) {
      throw UserFacingException('Could not open file manager: ${e.message}');
    }
  }

  void _openWithWindowsShell(String path) {
    final shell32 = ffi.DynamicLibrary.open('shell32.dll');
    final shellExecuteW = shell32.lookupFunction<_ShellExecuteWNative, _ShellExecuteWDart>('ShellExecuteW');

    final operation = 'open'.toNativeUtf16();
    final filePtr = path.toNativeUtf16();
    try {
      const swShowNormal = 1;
      final result = shellExecuteW(0, operation, filePtr, ffi.nullptr, ffi.nullptr, swShowNormal);
      // Win32 ShellExecuteW returns a value > 32 on success.
      if (result <= 32) {
        throw UserFacingException('Windows could not open this file (ShellExecuteW code $result).');
      }
    } finally {
      calloc.free(operation);
      calloc.free(filePtr);
    }
  }

  Future<void> _openWithXdgOpen(String path) async {
    try {
      await Process.start('xdg-open', [path], mode: ProcessStartMode.detached);
    } on ProcessException catch (e) {
      throw UserFacingException('Could not launch xdg-open: ${e.message}');
    }
  }

  Future<void> _openWithMacOsOpen(String path) async {
    try {
      await Process.start('open', [path], mode: ProcessStartMode.detached);
    } on ProcessException catch (e) {
      throw UserFacingException('Could not open document on macOS: ${e.message}');
    }
  }

  Future<void> _revealInMacOsFinder(String path) async {
    try {
      await Process.start('open', ['-R', path], mode: ProcessStartMode.detached);
    } on ProcessException catch (e) {
      throw UserFacingException('Could not reveal file in Finder: ${e.message}');
    }
  }
}
