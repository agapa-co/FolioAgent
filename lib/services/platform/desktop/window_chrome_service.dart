import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:folio_agent/domain/platform_info.dart';

/// Platform bridge syncing Ink light/dark chrome tokens, active window title,
/// and native OS window context menus to Linux (GTK3), Windows (Win32 DWM),
/// and macOS (AppKit) so native window chrome matches the active Ink theme.
///
/// Safe no-op on mobile, web, and headless widget tests.
abstract final class WindowChromeService {
  static const MethodChannel _channel = MethodChannel('dev.folioagent.app/window_chrome');

  static bool get _isDesktopHost => !kIsWeb && (isLinux || isWindows || isMacOS);

  static String _hex(Color c) {
    final argb = c.toARGB32();
    final rgb = argb & 0x00FFFFFF;
    return '#${rgb.toRadixString(16).padLeft(6, '0')}';
  }

  /// Syncs the native desktop window titlebar/headerbar to the active Ink tokens.
  static Future<void> applyChromeStyle({
    required bool isDark,
    required Color background,
    required Color foreground,
    required Color border,
    required Color secondary,
    required Color accent,
  }) async {
    if (!_isDesktopHost) return;
    try {
      await _channel.invokeMethod<void>('applyChromeStyle', <String, Object>{
        'isDark': isDark,
        'background': _hex(background),
        'foreground': _hex(foreground),
        'border': _hex(border),
        'secondary': _hex(secondary),
        'accent': _hex(accent),
        'backgroundArgb': background.toARGB32(),
        'foregroundArgb': foreground.toARGB32(),
        'borderArgb': border.toARGB32(),
      });
    } on MissingPluginException {
      // Expected in widget tests or platforms without native chrome handler.
    } catch (_) {}
  }

  /// Updates the native desktop window title text.
  static Future<void> setWindowTitle(String title) async {
    if (!_isDesktopHost) return;
    try {
      await _channel.invokeMethod<void>('setWindowTitle', <String, Object>{'title': title});
    } on MissingPluginException {
      // Expected in widget tests or platforms without native chrome handler.
    } catch (_) {
      // Ignore native window title synchronization errors.
    }
  }

  /// Opens the native OS window system menu at logical window coordinates `(x, y)`.
  static Future<void> showWindowMenu({double? x, double? y}) async {
    if (!_isDesktopHost) return;
    try {
      await _channel.invokeMethod<void>('showWindowMenu', <String, Object>{'x': ?x, 'y': ?y});
    } on MissingPluginException {
      // Expected in widget tests or platforms without native chrome handler.
    } catch (_) {
      // Ignore native window menu invocation errors.
    }
  }
}
