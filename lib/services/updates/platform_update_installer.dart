import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform_info.dart';
import 'package:folio_agent/domain/updates/updates.dart';
import 'package:folio_agent/services/logging/log.dart';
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

/// Zero-extra-dependency cross-platform implementation of [IUpdateInstaller].
///
/// - **Android:** Uses native `dev.folioagent.app/app_update` [MethodChannel]
/// for browser URL intents, `Build.SUPPORTED_ABIS`, and `FileProvider`-backed
/// APK installation with `REQUEST_INSTALL_PACKAGES` permission handling.
/// - **Windows:** Uses `ShellExecuteW` (`shell32.dll`) and `explorer.exe /select`.
/// - **Linux:** Uses `xdg-open` and freedesktop `FileManager1.ShowItems`.
/// - **macOS:** Uses `open` and `open -R`.
class PlatformUpdateInstaller implements IUpdateInstaller {
  static const MethodChannel _defaultChannel = MethodChannel('dev.folioagent.app/app_update');

  const PlatformUpdateInstaller({MethodChannel? channel}) : _channel = channel ?? _defaultChannel;

  final MethodChannel _channel;

  @override
  bool get supportsRevealInFolder => isWindows || isLinux || isMacOS;

  @override
  bool get supportsDirectApkInstall => isAndroid;

  @override
  Future<void> openExternalUrl(String url) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http') || uri.host.isEmpty) {
      throw const UserFacingException('Cannot open an invalid or unsupported URL.');
    }

    if (isAndroid || isIOS) {
      try {
        await _channel.invokeMethod<void>('openUrl', {'url': uri.toString()});
        return;
      } on PlatformException catch (e) {
        throw UserFacingException(e.message ?? 'Could not open browser.');
      } on MissingPluginException {
        throw const UserFacingException('Opening external URLs is unavailable in this environment.');
      }
    }

    if (isWindows) {
      _shellExecuteWindows(uri.toString());
      return;
    }

    if (isLinux) {
      await _startProcess('xdg-open', [uri.toString()], errorLabel: 'browser');
      return;
    }

    if (isMacOS) {
      await _startProcess('open', [uri.toString()], errorLabel: 'browser');
      return;
    }

    throw const UserFacingException('Opening external links is not supported on this platform.');
  }

  @override
  Future<UpdateInstallOutcome> launchDownloadedUpdate(String filePath) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw const UserFacingException('Downloaded update file could not be found. Please download it again.');
    }

    final lower = filePath.toLowerCase();

    if (isAndroid && lower.endsWith('.apk')) {
      try {
        final canInstall = await _channel.invokeMethod<bool>('canInstallPackages') ?? true;
        if (!canInstall) {
          return UpdateInstallOutcome.permissionRequired;
        }
        await _channel.invokeMethod<void>('installApk', {'filePath': filePath});
        return UpdateInstallOutcome.launched;
      } on PlatformException catch (e) {
        throw UserFacingException(e.message ?? 'Could not launch Android APK installer.');
      } on MissingPluginException {
        throw const UserFacingException('APK installer channel is unavailable.');
      }
    }

    // Archive packages (Linux.tar.gz, Windows portable.zip) are revealed in
    // the file manager so users can extract/replace cleanly without surprises.
    final isArchive = lower.endsWith('.tar.gz') || lower.endsWith('.tgz') || lower.endsWith('.zip');
    if (isArchive && supportsRevealInFolder) {
      await revealDownloadedFile(filePath);
      return UpdateInstallOutcome.revealedInFolder;
    }

    if (isWindows) {
      _shellExecuteWindows(filePath);
      return UpdateInstallOutcome.launched;
    }

    if (isLinux) {
      if (lower.endsWith('.appimage')) {
        try {
          await Process.run('chmod', ['+x', filePath]);
        } catch (e) {
          Log.w('Could not mark AppImage executable: $e');
        }
      }
      await _startProcess('xdg-open', [filePath], errorLabel: 'update package');
      return UpdateInstallOutcome.launched;
    }

    if (isMacOS) {
      await _startProcess('open', [filePath], errorLabel: 'update package');
      return UpdateInstallOutcome.launched;
    }

    throw const UserFacingException('Launching downloaded updates is not supported on this platform.');
  }

  @override
  Future<void> revealDownloadedFile(String filePath) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw const UserFacingException('Downloaded update file no longer exists.');
    }

    if (isWindows) {
      final normalized = filePath.replaceAll('/', r'\');
      await _startProcess('explorer.exe', ['/select,$normalized'], errorLabel: 'Windows Explorer');
      return;
    }

    if (isLinux) {
      final fileUri = Uri.file(filePath).toString();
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
      } catch (_) {}
      await _startProcess('xdg-open', [p.dirname(filePath)], errorLabel: 'file manager');
      return;
    }

    if (isMacOS) {
      await _startProcess('open', ['-R', filePath], errorLabel: 'Finder');
      return;
    }

    throw const UserFacingException('Revealing files in folder is not supported on this platform.');
  }

  @override
  Future<void> openUnknownSourcesSettings() async {
    if (!isAndroid) return;
    try {
      await _channel.invokeMethod<void>('openUnknownSourcesSettings');
    } on PlatformException catch (e) {
      throw UserFacingException(e.message ?? 'Could not open Android install permission settings.');
    } on MissingPluginException {
      // Headless VM tests.
    }
  }

  @override
  Future<List<String>> getSupportedAbis() async {
    if (!isAndroid) return const [];
    try {
      final raw = await _channel.invokeListMethod<String>('getSupportedAbis');
      if (raw != null && raw.isNotEmpty) {
        return List<String>.unmodifiable(raw);
      }
    } on MissingPluginException {
      // Headless tests.
    } catch (e) {
      Log.d('Could not query Android ABIs: $e');
    }
    return const [];
  }

  void _shellExecuteWindows(String target) {
    final shell32 = ffi.DynamicLibrary.open('shell32.dll');
    final shellExecuteW = shell32.lookupFunction<_ShellExecuteWNative, _ShellExecuteWDart>('ShellExecuteW');

    final operation = 'open'.toNativeUtf16();
    final filePtr = target.toNativeUtf16();
    try {
      const swShowNormal = 1;
      final result = shellExecuteW(0, operation, filePtr, ffi.nullptr, ffi.nullptr, swShowNormal);
      if (result <= 32) {
        throw UserFacingException('Windows could not open target (ShellExecuteW code $result).');
      }
    } finally {
      calloc.free(operation);
      calloc.free(filePtr);
    }
  }

  Future<void> _startProcess(String executable, List<String> arguments, {required String errorLabel}) async {
    try {
      await Process.start(executable, arguments, mode: ProcessStartMode.detached);
    } on ProcessException catch (e) {
      throw UserFacingException('Could not launch $errorLabel: ${e.message}');
    }
  }
}
