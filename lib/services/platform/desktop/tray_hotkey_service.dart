import 'dart:async';

import 'package:flutter/services.dart';
import 'package:folio_agent/domain/platform_info.dart';

/// User configuration for optional desktop system tray & global Spotlight hotkey
///. Disabled by default so app startup stays instantaneous.
class TrayHotkeyConfig {
  final bool trayEnabled;
  final bool globalHotkeyEnabled;
  final String hotkeyAccelerator;

  const TrayHotkeyConfig({this.trayEnabled = false, this.globalHotkeyEnabled = false, this.hotkeyAccelerator = 'Alt+Space'});

  TrayHotkeyConfig copyWith({bool? trayEnabled, bool? globalHotkeyEnabled, String? hotkeyAccelerator}) {
    return TrayHotkeyConfig(
      trayEnabled: trayEnabled ?? this.trayEnabled,
      globalHotkeyEnabled: globalHotkeyEnabled ?? this.globalHotkeyEnabled,
      hotkeyAccelerator: hotkeyAccelerator ?? this.hotkeyAccelerator,
    );
  }
}

/// Cross-platform desktop bridge for resident tray/menu-bar icon (`StatusNotifierItem`,
/// `Shell_NotifyIconW`, `NSStatusItem`) and global Quick-Search hotkey.
class DesktopTrayHotkeyService {
  static const MethodChannel _channel = MethodChannel('dev.folioagent.app/tray_hotkey');

  final StreamController<String> _events = StreamController<String>.broadcast();
  bool _initialized = false;

  /// Emits `'show_quick_search'`, `'show_main_window'`, or `'quit'` from native tray/hotkey hooks.
  Stream<String> get events => _events.stream;

  void attachListener() {
    if (_initialized || !isDesktop) return;
    _initialized = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onTrayEvent' || call.method == 'onGlobalHotkey') {
        final action = call.arguments?.toString() ?? 'show_quick_search';
        if (!_events.isClosed) {
          _events.add(action);
        }
      }
    });
  }

  Future<bool> applyConfig(TrayHotkeyConfig config) async {
    if (!isDesktop) return false;
    attachListener();
    try {
      final result = await _channel.invokeMethod<bool>('configure', {
        'trayEnabled': config.trayEnabled,
        'globalHotkeyEnabled': config.globalHotkeyEnabled,
        'hotkeyAccelerator': config.hotkeyAccelerator,
      });
      return result ?? false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<void> dispose() async {
    await _events.close();
  }
}
