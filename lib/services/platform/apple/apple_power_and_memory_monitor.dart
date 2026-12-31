import 'dart:async';

import 'package:flutter/services.dart';
import 'package:folio_agent/domain/platform/i_power_monitor.dart';
import 'package:folio_agent/domain/platform_info.dart';
import 'package:folio_agent/services/logging/log.dart';

/// Shared MethodChannel name matching `ApplePowerAndHardwareHandler` in Swift.
const String kApplePowerChannelName = 'dev.folioagent.app/power';

/// Snapshot of live iOS/macOS memory headroom reported by `os_proc_available_memory()`
/// (iOS Jetsam limit) or `vm_statistics64` (macOS).
class AppleMemoryHeadroomSnapshot {
  /// Bytes currently available to this process before Jetsam / memory pressure termination.
  final int availableBytes;

  /// Total physical device memory in bytes.
  final int totalBytes;

  /// `true` when iOS `didReceiveMemoryWarning` or DispatchSource memory pressure fired.
  final bool isWarning;

  /// `true` when remaining headroom is critically low (aggressive unload recommended).
  final bool isCritical;

  /// Apple thermal state string (`nominal`, `fair`, `serious`, `critical`).
  final String thermalState;

  final DateTime sampledAt;

  const AppleMemoryHeadroomSnapshot({
    required this.availableBytes,
    required this.totalBytes,
    this.isWarning = false,
    this.isCritical = false,
    this.thermalState = 'nominal',
    required this.sampledAt,
  });

  /// Default Jetsam safety floor on iOS (256 MB remaining headroom).
  static const int iosCriticalHeadroomFloorBytes = 256 * 1024 * 1024;

  /// Returns `true` when idle ONNX/LLM sessions should be aggressively unloaded.
  bool get shouldUnloadIdleSessions =>
      isCritical || isWarning || (availableBytes > 0 && availableBytes < iosCriticalHeadroomFloorBytes) || thermalState == 'critical';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppleMemoryHeadroomSnapshot &&
          runtimeType == other.runtimeType &&
          availableBytes == other.availableBytes &&
          totalBytes == other.totalBytes &&
          isWarning == other.isWarning &&
          isCritical == other.isCritical &&
          thermalState == other.thermalState;

  @override
  int get hashCode => Object.hash(availableBytes, totalBytes, isWarning, isCritical, thermalState);
}

/// Native macOS & iOS/iPadOS battery, Low Power Mode, and Jetsam memory-headroom
/// monitor implementing [IPowerMonitor].
///
/// - **macOS:** `IOPSCopyPowerSourcesInfo` + `ProcessInfo.isLowPowerModeEnabled`
/// + `NSProcessInfoPowerStateDidChange`.
/// - **iOS / iPadOS:** `UIDevice.batteryLevel` / `batteryState` +
/// `ProcessInfo.isLowPowerModeEnabled` + `os_proc_available_memory()` Jetsam
/// headroom monitor pushing events on [memoryHeadroomStream] so idle ONNX/LLM
/// sessions are aggressively unloaded before OS Jetsam termination.
class ApplePowerAndMemoryMonitor implements IPowerMonitor {
  final MethodChannel _channel;
  final bool _isIos;
  final StreamController<BatteryPowerState> _powerController = StreamController<BatteryPowerState>.broadcast();
  final StreamController<AppleMemoryHeadroomSnapshot> _memoryController = StreamController<AppleMemoryHeadroomSnapshot>.broadcast();

  BatteryPowerState _currentState = BatteryPowerState.unknown();
  AppleMemoryHeadroomSnapshot? _lastHeadroom;
  bool _disposed = false;
  bool _channelUnavailable = false;

  ApplePowerAndMemoryMonitor({MethodChannel? channel, bool? isIosOverride})
    : _channel = channel ?? const MethodChannel(kApplePowerChannelName),
      _isIos = isIosOverride ?? isIOS {
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  @override
  String get backendName => _isIos ? 'iOS UIDevice / ProcessInfo / Jetsam Monitor' : 'macOS IOKit Power Sources / ProcessInfo Monitor';

  @override
  BatteryPowerState get currentState => _currentState;

  @override
  Stream<BatteryPowerState> get stateStream => _powerController.stream;

  /// Latest probed or pushed Apple memory headroom snapshot (iOS Jetsam / macOS VM).
  AppleMemoryHeadroomSnapshot? get lastMemoryHeadroom => _lastHeadroom;

  /// Reactive stream emitting when iOS Jetsam / DispatchSource memory pressure changes.
  Stream<AppleMemoryHeadroomSnapshot> get memoryHeadroomStream => _memoryController.stream;

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (_disposed) return null;
    if (call.method == 'onPowerStateChanged' && call.arguments is Map) {
      final parsed = parsePowerMap(Map<Object?, Object?>.from(call.arguments as Map));
      final changed = parsed != _currentState;
      _currentState = parsed;
      if (changed && !_powerController.isClosed) {
        _powerController.add(parsed);
      }
    } else if (call.method == 'onMemoryPressure' && call.arguments is Map) {
      final snapshot = parseMemoryHeadroomMap(Map<Object?, Object?>.from(call.arguments as Map));
      _lastHeadroom = snapshot;
      if (!_memoryController.isClosed) {
        _memoryController.add(snapshot);
      }
    }
    return null;
  }

  @override
  Future<BatteryPowerState> refreshState() async {
    if (_disposed || _channelUnavailable) return _currentState;
    try {
      final timeout = (isMacOS || isIOS) ? const Duration(seconds: 2) : const Duration(milliseconds: 60);
      final raw = await _channel.invokeMapMethod<Object?, Object?>('getPowerState').timeout(timeout);
      if (raw != null) {
        final parsed = parsePowerMap(raw);
        final changed = parsed != _currentState;
        _currentState = parsed;
        if (changed && !_powerController.isClosed) {
          _powerController.add(parsed);
        }
      }
    } on MissingPluginException {
      _channelUnavailable = true;
    } on TimeoutException {
      if (!isMacOS && !isIOS) {
        _channelUnavailable = true;
      }
    } catch (e) {
      Log.d('Apple power state probe failed: $e');
    }
    return _currentState;
  }

  /// Queries live `os_proc_available_memory()` (iOS) or VM headroom (macOS).
  Future<AppleMemoryHeadroomSnapshot?> probeMemoryHeadroom() async {
    if (_disposed || _channelUnavailable) return _lastHeadroom;
    try {
      final raw = await _channel.invokeMapMethod<Object?, Object?>('getMemoryHeadroom');
      if (raw != null) {
        final snapshot = parseMemoryHeadroomMap(raw);
        _lastHeadroom = snapshot;
        return snapshot;
      }
    } on MissingPluginException {
      _channelUnavailable = true;
    } catch (e) {
      Log.d('Apple memory headroom probe failed: $e');
    }
    return _lastHeadroom;
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _channel.setMethodCallHandler(null);
    if (!_powerController.isClosed) {
      await _powerController.close();
    }
    if (!_memoryController.isClosed) {
      await _memoryController.close();
    }
  }

  /// Parses the method-channel map returned by `ApplePowerAndHardwareHandler`.
  static BatteryPowerState parsePowerMap(Map<Object?, Object?> raw, {DateTime? sampledAt}) {
    final pctRaw = raw['batteryPercent'];
    final pct = pctRaw is int ? pctRaw.clamp(0, 100) : (pctRaw is num ? pctRaw.round().clamp(0, 100) : null);
    final isCharging = raw['isCharging'] == true;
    final hasBattery = raw['hasBattery'] == true;
    final isPowerSave = raw['isPowerSaveMode'] == true || raw['isLowPowerModeEnabled'] == true;

    final source = isCharging
        ? PowerSource.ac
        : hasBattery
        ? PowerSource.battery
        : PowerSource.ac;

    return BatteryPowerState(
      batteryPercent: hasBattery ? pct : null,
      isCharging: isCharging || !hasBattery,
      hasBattery: hasBattery,
      isPowerSaveMode: isPowerSave,
      powerSource: source,
      sampledAt: sampledAt ?? DateTime.now().toUtc(),
    );
  }

  /// Parses the memory headroom map returned by `os_proc_available_memory()` / `vm_statistics64`.
  static AppleMemoryHeadroomSnapshot parseMemoryHeadroomMap(Map<Object?, Object?> raw, {DateTime? sampledAt}) {
    final availableBytes = (raw['availableMemoryBytes'] as num?)?.toInt() ?? 0;
    final totalBytes = (raw['totalMemoryBytes'] as num?)?.toInt() ?? 0;
    final isWarning = raw['isWarning'] == true;
    final isCritical = raw['isCritical'] == true;
    final thermalState = (raw['thermalState'] as String?)?.trim().toLowerCase() ?? 'nominal';

    return AppleMemoryHeadroomSnapshot(
      availableBytes: availableBytes < 0 ? 0 : availableBytes,
      totalBytes: totalBytes < 0 ? 0 : totalBytes,
      isWarning: isWarning,
      isCritical: isCritical,
      thermalState: thermalState.isEmpty ? 'nominal' : thermalState,
      sampledAt: sampledAt ?? DateTime.now().toUtc(),
    );
  }
}
