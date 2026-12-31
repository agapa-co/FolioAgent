import 'dart:io';

import 'package:folio_agent/domain/platform/i_notification_service.dart';
import 'package:folio_agent/domain/platform_info.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:path/path.dart' as p;

/// Injectable process executor so OS notification tests never spawn desktop popups.
typedef NotificationProcessRunner = Future<ProcessResult> Function(String executable, List<String> arguments);

/// Desktop (Windows Toast & Linux `libnotify`/`notify-send`) implementation of
/// [INotificationService].
///
/// Uses safe argument arrays with zero shell interpolation and degrades cleanly
/// to a silent no-op on headless systems or when desktop notification daemons
/// are unavailable.
class DesktopNotificationService implements INotificationService {
  static const String desktopEntryId = 'dev.agapa.folioagent';

  final NotificationProcessRunner _runProcess;
  final bool _targetWindows;
  final bool _targetLinux;
  final String? _iconPathOverride;

  DesktopNotificationService({
    NotificationProcessRunner? processRunner,
    bool? isWindowsOverride,
    bool? isLinuxOverride,
    String? iconPathOverride,
  }) : _runProcess = processRunner ?? _defaultRunProcess,
       _targetWindows = isWindowsOverride ?? isWindows,
       _targetLinux = isLinuxOverride ?? isLinux,
       _iconPathOverride = iconPathOverride;

  static Future<ProcessResult> _defaultRunProcess(String executable, List<String> arguments) async {
    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      return ProcessResult(0, 0, '', '');
    }
    return Process.run(executable, arguments, runInShell: false);
  }

  @override
  String get backendName => _targetWindows ? 'Windows Toast' : (_targetLinux ? 'Linux Desktop Notifications (libnotify)' : 'Desktop');

  @override
  Future<NotificationPermissionStatus> checkPermission() async {
    if (_targetWindows) return NotificationPermissionStatus.granted;
    if (_targetLinux) {
      try {
        final probe = await _runProcess('which', ['notify-send']);
        return probe.exitCode == 0 ? NotificationPermissionStatus.granted : NotificationPermissionStatus.unsupported;
      } catch (_) {
        return NotificationPermissionStatus.unsupported;
      }
    }
    return NotificationPermissionStatus.unsupported;
  }

  @override
  Future<bool> requestPermission() async {
    final status = await checkPermission();
    return status == NotificationPermissionStatus.granted;
  }

  @override
  Future<void> showNotification(AppNotification notification) async {
    final safeTitle = _sanitizeText(notification.title);
    final safeBody = _sanitizeText(notification.body);
    if (safeTitle.isEmpty && safeBody.isEmpty) return;

    try {
      if (_targetLinux) {
        await _showLinuxNotification(safeTitle, safeBody, notification);
      } else if (_targetWindows) {
        await _showWindowsToast(safeTitle, safeBody, notification);
      }
    } catch (e) {
      // Never crash or interrupt indexing if desktop notification daemon is absent.
      Log.d('Desktop notification skipped: $e');
    }
  }

  @override
  Future<void> showProgress(AppNotification notification) async {
    // Desktop toast daemons should not be spammed per-file; only show explicit
    // non-ongoing progress summaries or completions.
    if (notification.ongoing) return;
    await showNotification(notification);
  }

  @override
  Future<void> cancelNotification(int id) async {
    // Desktop toasts auto-dismiss cleanly.
  }

  @override
  Future<void> cancelAll() async {}

  @override
  Future<void> dispose() async {}

  Future<void> _showLinuxNotification(String title, String body, AppNotification notification) async {
    final urgency = notification.channel == NotificationChannelKind.watcherWarnings ? 'normal' : 'low';
    final category = _linuxCategoryFor(notification.channel);
    final iconArg = _resolveNotificationIconPath() ?? desktopEntryId;
    await _runProcess('notify-send', [
      '--app-name=FolioAgent',
      '--icon=$iconArg',
      '--urgency=$urgency',
      '--category=$category',
      '--hint=string:desktop-entry:$desktopEntryId',
      title,
      body,
    ]);
  }

  Future<void> _showWindowsToast(String title, String body, AppNotification notification) async {
    final xmlTitle = escapeXml(title);
    final xmlBody = escapeXml(body);
    final xmlAttribution = escapeXml('FolioAgent · ${notification.channel.displayName}');
    final iconPath = _resolveNotificationIconPath();
    final logoXml = iconPath != null ? '<image placement="appLogoOverride" src="${escapeXml(Uri.file(iconPath).toString())}"/>' : '';
    // Uses WinRT ToastNotificationManager directly without third-party PS modules.
    final script =
        r'''
[Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] | Out-Null
[Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime] | Out-Null
$xml = New-Object Windows.Data.Xml.Dom.XmlDocument
$xml.LoadXml('<toast><visual><binding template="ToastGeneric">''' +
        logoXml +
        r'''<text>''' +
        xmlTitle +
        r'''</text><text>''' +
        xmlBody +
        r'''</text><text placement="attribution">''' +
        xmlAttribution +
        r'''</text></binding></visual></toast>')
$toast = New-Object Windows.UI.Notifications.ToastNotification $xml
[Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier('dev.agapa.folioagent').Show($toast)
''';
    await _runProcess('powershell', ['-NoProfile', '-NonInteractive', '-WindowStyle', 'Hidden', '-Command', script]);
  }

  String? _resolveNotificationIconPath() {
    final override = _iconPathOverride?.trim();
    if (override != null && override.isNotEmpty) return override;
    if (Platform.environment.containsKey('FLUTTER_TEST')) return null;

    try {
      final exeDir = p.dirname(Platform.resolvedExecutable);
      final candidates = [
        p.join(exeDir, 'data', 'flutter_assets', 'assets', 'logos', 'folio_notification_icon.png'),
        p.join(exeDir, 'data', 'app_icon.png'),
        p.join(Directory.current.path, 'assets', 'logos', 'folio_notification_icon.png'),
      ];
      for (final candidate in candidates) {
        if (File(candidate).existsSync()) {
          return candidate;
        }
      }
    } catch (_) {
      // Fallback cleanly to desktop entry icon name / text-only toast.
    }
    return null;
  }

  static String _linuxCategoryFor(NotificationChannelKind channel) {
    return switch (channel) {
      NotificationChannelKind.indexing || NotificationChannelKind.embedding || NotificationChannelKind.downloads => 'transfer.complete',
      NotificationChannelKind.aiAssistant => 'im.received',
      NotificationChannelKind.watcherWarnings => 'device.error',
    };
  }

  /// Escapes XML and single-quote delimiters for safe PowerShell XML literal embedding.
  static String escapeXml(String input) {
    return input
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&apos;');
  }

  static String _sanitizeText(String input) {
    return input.replaceAll(RegExp(r'[\r\n\t]+'), ' ').trim();
  }
}
