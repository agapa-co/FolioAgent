import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:folio_agent/domain/platform_info.dart';
import 'package:folio_agent/services/logging/log.dart';

/// Injectable process starter for unit-testing Linux `systemd-inhibit` cleanly.
typedef SleepInhibitProcessStarter = Future<Process> Function(String executable, List<String> arguments);

/// Coordinates OS idle-sleep prevention on Windows & Linux while monitored
/// background tasks (indexing, embedding, AI generation, downloads) are active.
///
/// - **Windows:** Calls Win32 `SetThreadExecutionState(ES_CONTINUOUS | ES_SYSTEM_REQUIRED)`
/// on the native runner UI thread via `dev.folioagent.app/power_assertion`,
/// allowing the display to sleep while preventing system suspend.
/// - **Linux:** Holds a `systemd-inhibit --what=sleep` block lock child process
/// while tasks are active (auto-released on close or crash; degrades silently
/// when `systemd-inhibit` is absent).
class DesktopSleepInhibitor {
  static const String windowsChannelName = 'dev.folioagent.app/power_assertion';

  final MethodChannel _channel;
  final SleepInhibitProcessStarter _startProcess;
  final bool _targetWindows;
  final bool _targetLinux;
  final bool _targetMacOS;
  final bool _skipOsCalls;

  bool _desiredActive = false;
  bool _windowsActive = false;
  bool _linuxUnavailable = false;
  bool _macUnavailable = false;
  bool _disposed = false;
  Process? _linuxProcess;
  Process? _macProcess;
  Future<void> _chain = Future<void>.value();

  DesktopSleepInhibitor({
    MethodChannel? windowsChannel,
    SleepInhibitProcessStarter? processStarter,
    bool? isWindowsOverride,
    bool? isLinuxOverride,
    bool? isMacOSOverride,
    bool? isTestOverride,
  }) : _channel = windowsChannel ?? const MethodChannel(windowsChannelName),
       _startProcess = processStarter ?? _defaultStartProcess,
       _targetWindows = isWindowsOverride ?? isWindows,
       _targetLinux = isLinuxOverride ?? isLinux,
       _targetMacOS = isMacOSOverride ?? isMacOS,
       _skipOsCalls =
           isTestOverride ?? (Platform.environment.containsKey('FLUTTER_TEST') && windowsChannel == null && processStarter == null);

  static Future<Process> _defaultStartProcess(String executable, List<String> arguments) {
    return Process.start(executable, arguments, runInShell: false);
  }

  bool get isActive => _desiredActive;

  Future<void> setKeepAwake(bool active) {
    if (_disposed && active) return Future<void>.value();
    _desiredActive = active;
    if (_skipOsCalls) return Future<void>.value();
    _chain = _chain.then((_) => _applyDesiredState());
    return _chain;
  }

  Future<void> _applyDesiredState() async {
    if (_skipOsCalls) return;
    final shouldKeepAwake = !_disposed && _desiredActive;

    if (_targetWindows) {
      if (_windowsActive == shouldKeepAwake) return;
      try {
        await _channel.invokeMethod<void>('setKeepAwake', {'active': shouldKeepAwake});
        _windowsActive = shouldKeepAwake;
      } on MissingPluginException {
        // Expected in host tests without Win32 runner channel.
      } catch (e) {
        Log.d('Windows sleep assertion skipped: $e');
      }
      return;
    }

    if (_targetLinux) {
      if (shouldKeepAwake) {
        if (_linuxProcess != null || _linuxUnavailable) return;
        try {
          final proc = await _startProcess('systemd-inhibit', const [
            '--what=sleep',
            '--who=FolioAgent',
            '--why=Running background document indexing, embedding, or AI task',
            '--mode=block',
            'cat',
          ]);
          if (_disposed || !_desiredActive) {
            _terminateLinuxProcess(proc);
            return;
          }
          _linuxProcess = proc;
          unawaited(
            proc.exitCode
                .then((_) {
                  if (identical(_linuxProcess, proc)) {
                    _linuxProcess = null;
                  }
                })
                .catchError((_) {}),
          );
        } on ProcessException {
          _linuxUnavailable = true;
        } catch (e) {
          _linuxUnavailable = true;
          Log.d('Linux sleep inhibitor skipped: $e');
        }
      } else {
        final proc = _linuxProcess;
        _linuxProcess = null;
        if (proc != null) {
          _terminateLinuxProcess(proc);
        }
      }
      return;
    }

    if (_targetMacOS) {
      if (shouldKeepAwake) {
        if (_macProcess != null || _macUnavailable) return;
        try {
          // `caffeinate -i -w <pid>` prevents macOS idle sleep while allowing display sleep
          // and auto-exits immediately if the parent process terminates.
          final proc = await _startProcess('caffeinate', ['-i', '-w', '$pid']);
          if (_disposed || !_desiredActive) {
            _terminateLinuxProcess(proc);
            return;
          }
          _macProcess = proc;
          unawaited(
            proc.exitCode
                .then((_) {
                  if (identical(_macProcess, proc)) {
                    _macProcess = null;
                  }
                })
                .catchError((_) {}),
          );
        } on ProcessException {
          _macUnavailable = true;
        } catch (e) {
          _macUnavailable = true;
          Log.d('macOS caffeinate sleep inhibitor skipped: $e');
        }
      } else {
        final proc = _macProcess;
        _macProcess = null;
        if (proc != null) {
          _terminateLinuxProcess(proc);
        }
      }
    }
  }

  void _terminateLinuxProcess(Process proc) {
    try {
      proc.stdin.close();
    } catch (_) {}
    try {
      proc.kill(ProcessSignal.sigterm);
    } catch (_) {}
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _desiredActive = false;
    if (_skipOsCalls && _linuxProcess == null && _macProcess == null && !_windowsActive) {
      return;
    }
    await _chain.then((_) => _applyDesiredState());
  }
}
