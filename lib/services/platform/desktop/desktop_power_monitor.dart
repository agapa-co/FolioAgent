import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:folio_agent/domain/platform/i_power_monitor.dart';
import 'package:folio_agent/domain/platform_info.dart';
import 'package:folio_agent/services/logging/log.dart';

/// Win32 `SYSTEM_POWER_STATUS` structure for `kernel32.dll!GetSystemPowerStatus`.
final class _Win32SystemPowerStatus extends Struct {
  @Uint8()
  external int acLineStatus;

  @Uint8()
  external int batteryFlag;

  @Uint8()
  external int batteryLifePercent;

  @Uint8()
  external int systemStatusFlag;

  @Uint32()
  external int batteryLifeTime;

  @Uint32()
  external int batteryFullLifeTime;
}

typedef _GetSystemPowerStatusNative = Int32 Function(Pointer<_Win32SystemPowerStatus> lpSystemPowerStatus);
typedef _GetSystemPowerStatusDart = int Function(Pointer<_Win32SystemPowerStatus> lpSystemPowerStatus);

/// Native Linux & Windows 10/11 battery and OS Power Saver monitor implementing
/// [IPowerMonitor] with zero network access.
///
/// - **Linux:** reads `/sys/class/power_supply/*` (`type`, `capacity`, `status`,
/// `online`) and Power Saver profile via `/sys/firmware/acpi/platform_profile`
/// or `powerprofilesctl get`.
/// - **Windows 10/11:** invokes Win32 `kernel32.dll!GetSystemPowerStatus` via
/// `dart:ffi` (reads `ACLineStatus`, `BatteryFlag`, `BatteryLifePercent`, and
/// `SystemStatusFlag` bit 0 for Windows Battery Saver).
///
/// Polling runs ONLY while [stateStream] has active subscribers and stops
/// automatically when listeners cancel or [dispose] is called.
class DesktopPowerMonitor implements IPowerMonitor {
  final Duration pollInterval;
  final String linuxPowerSupplyPath;
  final String linuxPlatformProfilePath;

  late final StreamController<BatteryPowerState> _controller;
  BatteryPowerState _currentState;
  Timer? _pollTimer;
  bool _disposed = false;
  bool _powerProfilesCtlMissing = false;

  DesktopPowerMonitor({
    this.pollInterval = const Duration(seconds: 30),
    this.linuxPowerSupplyPath = '/sys/class/power_supply',
    this.linuxPlatformProfilePath = '/sys/firmware/acpi/platform_profile',
  }) : _currentState = BatteryPowerState.unknown() {
    _controller = StreamController<BatteryPowerState>.broadcast(onListen: _startPolling, onCancel: _stopPolling);
  }

  @override
  String get backendName {
    if (isLinux) return 'Linux sysfs Power Monitor';
    if (isWindows) return 'Windows Win32 Power Monitor';
    return 'Desktop Power Monitor';
  }

  @override
  BatteryPowerState get currentState => _currentState;

  @override
  Stream<BatteryPowerState> get stateStream => _controller.stream;

  @override
  Future<BatteryPowerState> refreshState() async {
    if (_disposed) return _currentState;
    final next = _probeNow();
    final changed = next != _currentState;
    _currentState = next;
    if (changed && !_disposed && !_controller.isClosed && _controller.hasListener) {
      _controller.add(next);
    }
    return next;
  }

  void _startPolling() {
    if (_disposed || _pollTimer != null || pollInterval <= Duration.zero) return;
    // Root-zone timer so widget tests (FakeAsync) never observe a leaked periodic timer.
    _pollTimer = Zone.root.createPeriodicTimer(pollInterval, (_) {
      unawaited(refreshState());
    });
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  BatteryPowerState _probeNow() {
    final now = DateTime.now().toUtc();
    if (isLinux) {
      return _probeLinux(now);
    }
    if (isWindows) {
      return _probeWindows(now);
    }
    return BatteryPowerState.acPower(sampledAt: now);
  }

  BatteryPowerState _probeLinux(DateTime now) {
    try {
      final dir = Directory(linuxPowerSupplyPath);
      final batteries = <({int? capacity, String status})>[];
      final mainsOnline = <bool>[];

      if (dir.existsSync()) {
        for (final entity in dir.listSync(followLinks: false)) {
          final entryPath = entity.path;
          final typeText = _readTrimmedFile('$entryPath/type');
          final lowerType = typeText?.toLowerCase() ?? '';
          final name = entryPath.split('/').last.toUpperCase();

          if (lowerType == 'battery' || name.startsWith('BAT')) {
            final capStr = _readTrimmedFile('$entryPath/capacity');
            final statusStr = _readTrimmedFile('$entryPath/status') ?? '';
            final cap = capStr != null ? int.tryParse(capStr) : null;
            if (cap != null || statusStr.isNotEmpty) {
              batteries.add((capacity: cap, status: statusStr));
            }
          } else if (lowerType == 'mains' || name.startsWith('AC') || name.startsWith('ADP')) {
            final onlineStr = _readTrimmedFile('$entryPath/online');
            if (onlineStr == '1') {
              mainsOnline.add(true);
            } else if (onlineStr == '0') {
              mainsOnline.add(false);
            }
          }
        }
      }

      final isPowerSave = _probeLinuxPowerSaver();
      return parseLinuxPowerSupplySnapshot(batteries: batteries, mainsOnline: mainsOnline, isPowerSaveMode: isPowerSave, sampledAt: now);
    } catch (e) {
      Log.d('Linux power supply probe failed: $e');
      return BatteryPowerState.unknown(sampledAt: now);
    }
  }

  bool _probeLinuxPowerSaver() {
    final acpiProfile = _readTrimmedFile(linuxPlatformProfilePath);
    if (acpiProfile != null && acpiProfile.isNotEmpty) {
      return parseLinuxPowerProfile(acpiProfile);
    }
    if (_powerProfilesCtlMissing) return false;
    try {
      final result = Process.runSync('powerprofilesctl', const ['get']);
      if (result.exitCode == 0 && result.stdout is String) {
        return parseLinuxPowerProfile(result.stdout as String);
      }
      _powerProfilesCtlMissing = true;
    } catch (_) {
      // powerprofilesctl is optional on Linux systems; do not retry every poll.
      _powerProfilesCtlMissing = true;
    }
    return false;
  }

  String? _readTrimmedFile(String path) {
    try {
      final file = File(path);
      if (!file.existsSync()) return null;
      return file.readAsStringSync().trim();
    } catch (_) {
      return null;
    }
  }

  BatteryPowerState _probeWindows(DateTime now) {
    Pointer<_Win32SystemPowerStatus>? statusPtr;
    try {
      final kernel32 = DynamicLibrary.open('kernel32.dll');
      final fn = kernel32.lookupFunction<_GetSystemPowerStatusNative, _GetSystemPowerStatusDart>('GetSystemPowerStatus');
      statusPtr = calloc<_Win32SystemPowerStatus>();
      final ok = fn(statusPtr);
      if (ok != 0) {
        return parseWin32PowerStatus(
          acLineStatus: statusPtr.ref.acLineStatus,
          batteryFlag: statusPtr.ref.batteryFlag,
          batteryLifePercent: statusPtr.ref.batteryLifePercent,
          systemStatusFlag: statusPtr.ref.systemStatusFlag,
          sampledAt: now,
        );
      }
    } catch (e) {
      Log.d('Win32 GetSystemPowerStatus failed: $e');
    } finally {
      if (statusPtr != null) calloc.free(statusPtr);
    }
    return BatteryPowerState.unknown(sampledAt: now);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _stopPolling();
    if (!_controller.isClosed) {
      await _controller.close();
    }
  }

  // ---------------------------------------------------------------------------
  // Pure testable parsers
  // ---------------------------------------------------------------------------

  /// Parses Linux `/sys/class/power_supply` battery & AC adapter snapshots into [BatteryPowerState].
  static BatteryPowerState parseLinuxPowerSupplySnapshot({
    required List<({int? capacity, String status})> batteries,
    required List<bool> mainsOnline,
    required bool isPowerSaveMode,
    DateTime? sampledAt,
  }) {
    final ts = sampledAt ?? DateTime.now().toUtc();
    if (batteries.isEmpty) {
      final anyAcOnline = mainsOnline.any((v) => v);
      return BatteryPowerState(
        batteryPercent: null,
        isCharging: anyAcOnline || mainsOnline.isEmpty,
        hasBattery: false,
        isPowerSaveMode: isPowerSaveMode,
        powerSource: PowerSource.ac,
        sampledAt: ts,
      );
    }

    final validCaps = [
      for (final b in batteries)
        if (b.capacity != null) b.capacity!.clamp(0, 100),
    ];
    final avgCapacity = validCaps.isEmpty ? null : (validCaps.reduce((a, b) => a + b) / validCaps.length).round();

    final anyBatteryCharging = batteries.any((b) {
      final s = b.status.toLowerCase();
      return s == 'charging' || s == 'full' || s == 'not charging';
    });
    final anyBatteryDischarging = batteries.any((b) => b.status.toLowerCase() == 'discharging');
    final anyAcOnline = mainsOnline.any((v) => v);

    final isCharging = anyAcOnline || (anyBatteryCharging && !anyBatteryDischarging);

    return BatteryPowerState(
      batteryPercent: avgCapacity,
      isCharging: isCharging,
      hasBattery: true,
      isPowerSaveMode: isPowerSaveMode,
      powerSource: isCharging ? PowerSource.ac : PowerSource.battery,
      sampledAt: ts,
    );
  }

  /// Parses Linux ACPI `platform_profile` or `powerprofilesctl get` output.
  static bool parseLinuxPowerProfile(String raw) {
    final normalized = raw.trim().toLowerCase();
    return normalized == 'power-saver' || normalized == 'low-power' || normalized == 'quiet';
  }

  /// Parses Win32 `SYSTEM_POWER_STATUS` byte fields into [BatteryPowerState].
  ///
  /// - `acLineStatus`: `0` = offline (battery), `1` = online (AC), `255` = unknown.
  /// - `batteryFlag`: bit `128` (`0x80`) = no system battery, `255` = unknown, bit `8` = charging.
  /// - `batteryLifePercent`: `0..100`, or `255` = unknown.
  /// - `systemStatusFlag`: bit `1` (`0x01`) = Windows Battery Saver is ON.
  static BatteryPowerState parseWin32PowerStatus({
    required int acLineStatus,
    required int batteryFlag,
    required int batteryLifePercent,
    required int systemStatusFlag,
    DateTime? sampledAt,
  }) {
    final ts = sampledAt ?? DateTime.now().toUtc();
    final isPowerSave = (systemStatusFlag & 0x01) != 0;
    final noBattery = batteryFlag != 255 && (batteryFlag & 0x80) != 0;
    final hasBattery = !noBattery && (batteryLifePercent <= 100 || (batteryFlag != 255 && batteryFlag != 0));
    final percent = batteryLifePercent <= 100 ? batteryLifePercent : null;

    final isAcOnline = acLineStatus == 1;
    final isChargingFlag = batteryFlag != 255 && (batteryFlag & 0x08) != 0;
    final isCharging = isAcOnline || isChargingFlag || (!hasBattery && acLineStatus != 0);

    final source = switch (acLineStatus) {
      1 => PowerSource.ac,
      0 => hasBattery ? PowerSource.battery : PowerSource.unknown,
      _ => hasBattery ? (isCharging ? PowerSource.ac : PowerSource.battery) : PowerSource.unknown,
    };

    return BatteryPowerState(
      batteryPercent: hasBattery ? percent : null,
      isCharging: isCharging,
      hasBattery: hasBattery,
      isPowerSaveMode: isPowerSave,
      powerSource: source,
      sampledAt: ts,
    );
  }
}
