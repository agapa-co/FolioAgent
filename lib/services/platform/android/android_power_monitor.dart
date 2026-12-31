import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:folio_agent/domain/platform/i_power_monitor.dart';
import 'package:folio_agent/services/logging/log.dart';

/// Native Android battery & OS Power Saver monitor backed by `PowerHandler.kt`
/// (`BatteryManager` + `PowerManager.isPowerSaveMode`).
class AndroidPowerMonitor implements IPowerMonitor {
  static const MethodChannel _defaultChannel = MethodChannel('dev.folioagent.app/power');

  final MethodChannel _channel;
  final StreamController<BatteryPowerState> _controller = StreamController<BatteryPowerState>.broadcast();
  BatteryPowerState _currentState = BatteryPowerState.unknown();
  bool _disposed = false;
  bool _channelUnavailable = false;

  AndroidPowerMonitor({MethodChannel? channel}) : _channel = channel ?? _defaultChannel {
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  @override
  String get backendName => 'Android PowerManager / BatteryManager';

  @override
  BatteryPowerState get currentState => _currentState;

  @override
  Stream<BatteryPowerState> get stateStream => _controller.stream;

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (_disposed) return null;
    if (call.method == 'onPowerStateChanged' && call.arguments is Map) {
      final parsed = parseNativeMap(Map<Object?, Object?>.from(call.arguments as Map));
      final changed = parsed != _currentState;
      _currentState = parsed;
      if (changed && !_controller.isClosed) {
        _controller.add(parsed);
      }
    }
    return null;
  }

  @override
  Future<BatteryPowerState> refreshState() async {
    if (_disposed || _channelUnavailable) return _currentState;
    try {
      final timeout = Platform.isAndroid ? const Duration(seconds: 2) : const Duration(milliseconds: 60);
      final raw = await _channel.invokeMapMethod<Object?, Object?>('getPowerState').timeout(timeout);
      if (raw != null) {
        final parsed = parseNativeMap(raw);
        final changed = parsed != _currentState;
        _currentState = parsed;
        if (changed && !_controller.isClosed) {
          _controller.add(parsed);
        }
      }
    } on MissingPluginException {
      // Safe fallback in headless/widget tests without Android channel registration.
      _channelUnavailable = true;
    } on TimeoutException {
      if (!Platform.isAndroid) {
        _channelUnavailable = true;
      }
    } catch (e) {
      Log.d('Android power state probe failed: $e');
    }
    return _currentState;
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _channel.setMethodCallHandler(null);
    if (!_controller.isClosed) {
      await _controller.close();
    }
  }

  /// Parses the method-channel map returned by `PowerHandler.kt`.
  static BatteryPowerState parseNativeMap(Map<Object?, Object?> raw, {DateTime? sampledAt}) {
    final pctRaw = raw['batteryPercent'];
    final pct = pctRaw is int ? pctRaw.clamp(0, 100) : (pctRaw is num ? pctRaw.round().clamp(0, 100) : null);
    final isCharging = raw['isCharging'] == true;
    final hasBattery = raw['hasBattery'] == true;
    final isPowerSave = raw['isPowerSaveMode'] == true;

    final source = isCharging
        ? PowerSource.ac
        : hasBattery
        ? PowerSource.battery
        : PowerSource.unknown;

    return BatteryPowerState(
      batteryPercent: hasBattery ? pct : null,
      isCharging: isCharging,
      hasBattery: hasBattery,
      isPowerSaveMode: isPowerSave,
      powerSource: source,
      sampledAt: sampledAt ?? DateTime.now().toUtc(),
    );
  }
}
