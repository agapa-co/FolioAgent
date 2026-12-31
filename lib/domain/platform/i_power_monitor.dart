import 'dart:math' as math;

/// Active host power source detected by [IPowerMonitor].
enum PowerSource {
  ac,
  battery,
  unknown;

  String get displayName => switch (this) {
    PowerSource.ac => 'AC power',
    PowerSource.battery => 'Battery',
    PowerSource.unknown => 'Unknown',
  };
}

/// Point-in-time snapshot of host battery charge and OS Power Saver / Low Power Mode.
class BatteryPowerState {
  /// Battery percentage in `0..100`, or `null` when the host has no battery or cannot report it.
  final int? batteryPercent;

  /// True when the device is plugged into AC/USB power or actively charging.
  final bool isCharging;

  /// True when the host hardware exposes a battery (phones, tablets, laptops).
  final bool hasBattery;

  /// True when OS Power Saver / Battery Saver / Low-Power profile is active.
  final bool isPowerSaveMode;

  final PowerSource powerSource;
  final DateTime sampledAt;

  const BatteryPowerState({
    this.batteryPercent,
    this.isCharging = false,
    this.hasBattery = false,
    this.isPowerSaveMode = false,
    this.powerSource = PowerSource.unknown,
    required this.sampledAt,
  });

  /// Convenience baseline representing a desktop host on AC power with no battery constraints.
  factory BatteryPowerState.acPower({DateTime? sampledAt}) => BatteryPowerState(
    batteryPercent: null,
    isCharging: true,
    hasBattery: false,
    isPowerSaveMode: false,
    powerSource: PowerSource.ac,
    sampledAt: sampledAt ?? DateTime.now().toUtc(),
  );

  /// Convenience baseline when host power telemetry is unavailable.
  factory BatteryPowerState.unknown({DateTime? sampledAt}) => BatteryPowerState(
    batteryPercent: null,
    isCharging: false,
    hasBattery: false,
    isPowerSaveMode: false,
    powerSource: PowerSource.unknown,
    sampledAt: sampledAt ?? DateTime.now().toUtc(),
  );

  /// Returns `true` when running unplugged on a battery at or below [thresholdPercent].
  bool isLowBattery({int thresholdPercent = PowerGuardPolicy.defaultLowBatteryThreshold}) {
    if (!hasBattery || isCharging || batteryPercent == null) return false;
    return batteryPercent! <= thresholdPercent.clamp(5, 50);
  }

  /// Returns `true` when unplugged at critical battery (<= 10%).
  bool isCriticalBattery({int thresholdPercent = 10}) => isLowBattery(thresholdPercent: thresholdPercent);

  /// Returns `true` when the device is unplugged and either low on battery or in Power Saver mode.
  bool isPowerConstrained({int thresholdPercent = PowerGuardPolicy.defaultLowBatteryThreshold}) {
    if (isCharging) return false;
    return isPowerSaveMode || isLowBattery(thresholdPercent: thresholdPercent);
  }

  /// Concise human-readable status label suitable for Settings & Hardware pills.
  String summaryLabel({int thresholdPercent = PowerGuardPolicy.defaultLowBatteryThreshold}) {
    if (isPowerSaveMode && !isCharging) {
      return batteryPercent != null ? '$batteryPercent% · Power Saver' : 'Power Saver';
    }
    if (!hasBattery) {
      return isPowerSaveMode ? 'AC · Power Saver' : 'AC power';
    }
    if (isCharging) {
      return batteryPercent != null ? '$batteryPercent% · Charging' : 'Charging';
    }
    if (isLowBattery(thresholdPercent: thresholdPercent)) {
      return '$batteryPercent% · Low battery';
    }
    if (batteryPercent != null) {
      return '$batteryPercent% · Battery';
    }
    return powerSource.displayName;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BatteryPowerState &&
          runtimeType == other.runtimeType &&
          batteryPercent == other.batteryPercent &&
          isCharging == other.isCharging &&
          hasBattery == other.hasBattery &&
          isPowerSaveMode == other.isPowerSaveMode &&
          powerSource == other.powerSource;

  @override
  int get hashCode => Object.hash(batteryPercent, isCharging, hasBattery, isPowerSaveMode, powerSource);
}

/// User-configurable battery & Power Saver protection rules for indexing and local AI models.
class PowerGuardPolicy {
  static const int defaultLowBatteryThreshold = 20;

  /// Pause or defer document indexing & background embedding when battery <= [lowBatteryThresholdPercent].
  final bool pauseIndexingOnLowBattery;

  /// Pause or defer document indexing & background embedding while OS Power Saver mode is active.
  final bool pauseIndexingInPowerSaveMode;

  /// Unplugged battery percentage threshold treated as low battery (`10..40`, default `20`).
  final int lowBatteryThresholdPercent;

  /// Require explicit user confirmation before loading/running local AI models on low battery.
  final bool guardLocalModelsOnLowBattery;

  /// Require explicit user confirmation before loading/running local AI models in Power Saver mode.
  final bool guardLocalModelsInPowerSaveMode;

  /// Halve indexing worker concurrency while running unplugged on battery power.
  final bool reduceConcurrencyOnBattery;

  const PowerGuardPolicy({
    this.pauseIndexingOnLowBattery = true,
    this.pauseIndexingInPowerSaveMode = true,
    this.lowBatteryThresholdPercent = defaultLowBatteryThreshold,
    this.guardLocalModelsOnLowBattery = true,
    this.guardLocalModelsInPowerSaveMode = true,
    this.reduceConcurrencyOnBattery = true,
  });

  int get clampedThreshold => lowBatteryThresholdPercent.clamp(10, 40);

  PowerGuardPolicy copyWith({
    bool? pauseIndexingOnLowBattery,
    bool? pauseIndexingInPowerSaveMode,
    int? lowBatteryThresholdPercent,
    bool? guardLocalModelsOnLowBattery,
    bool? guardLocalModelsInPowerSaveMode,
    bool? reduceConcurrencyOnBattery,
  }) {
    return PowerGuardPolicy(
      pauseIndexingOnLowBattery: pauseIndexingOnLowBattery ?? this.pauseIndexingOnLowBattery,
      pauseIndexingInPowerSaveMode: pauseIndexingInPowerSaveMode ?? this.pauseIndexingInPowerSaveMode,
      lowBatteryThresholdPercent: lowBatteryThresholdPercent ?? this.lowBatteryThresholdPercent,
      guardLocalModelsOnLowBattery: guardLocalModelsOnLowBattery ?? this.guardLocalModelsOnLowBattery,
      guardLocalModelsInPowerSaveMode: guardLocalModelsInPowerSaveMode ?? this.guardLocalModelsInPowerSaveMode,
      reduceConcurrencyOnBattery: reduceConcurrencyOnBattery ?? this.reduceConcurrencyOnBattery,
    );
  }

  Map<String, dynamic> toJson() => {
    'pauseIndexingOnLowBattery': pauseIndexingOnLowBattery,
    'pauseIndexingInPowerSaveMode': pauseIndexingInPowerSaveMode,
    'lowBatteryThresholdPercent': clampedThreshold,
    'guardLocalModelsOnLowBattery': guardLocalModelsOnLowBattery,
    'guardLocalModelsInPowerSaveMode': guardLocalModelsInPowerSaveMode,
    'reduceConcurrencyOnBattery': reduceConcurrencyOnBattery,
  };

  factory PowerGuardPolicy.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const PowerGuardPolicy();
    final rawThresh = json['lowBatteryThresholdPercent'];
    final thresh = rawThresh is int ? rawThresh.clamp(10, 40) : (int.tryParse('$rawThresh')?.clamp(10, 40) ?? defaultLowBatteryThreshold);
    return PowerGuardPolicy(
      pauseIndexingOnLowBattery: json['pauseIndexingOnLowBattery'] is bool ? json['pauseIndexingOnLowBattery'] as bool : true,
      pauseIndexingInPowerSaveMode: json['pauseIndexingInPowerSaveMode'] is bool ? json['pauseIndexingInPowerSaveMode'] as bool : true,
      lowBatteryThresholdPercent: thresh,
      guardLocalModelsOnLowBattery: json['guardLocalModelsOnLowBattery'] is bool ? json['guardLocalModelsOnLowBattery'] as bool : true,
      guardLocalModelsInPowerSaveMode: json['guardLocalModelsInPowerSaveMode'] is bool
          ? json['guardLocalModelsInPowerSaveMode'] as bool
          : true,
      reduceConcurrencyOnBattery: json['reduceConcurrencyOnBattery'] is bool ? json['reduceConcurrencyOnBattery'] as bool : true,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PowerGuardPolicy &&
          runtimeType == other.runtimeType &&
          pauseIndexingOnLowBattery == other.pauseIndexingOnLowBattery &&
          pauseIndexingInPowerSaveMode == other.pauseIndexingInPowerSaveMode &&
          lowBatteryThresholdPercent == other.lowBatteryThresholdPercent &&
          guardLocalModelsOnLowBattery == other.guardLocalModelsOnLowBattery &&
          guardLocalModelsInPowerSaveMode == other.guardLocalModelsInPowerSaveMode &&
          reduceConcurrencyOnBattery == other.reduceConcurrencyOnBattery;

  @override
  int get hashCode => Object.hash(
    pauseIndexingOnLowBattery,
    pauseIndexingInPowerSaveMode,
    lowBatteryThresholdPercent,
    guardLocalModelsOnLowBattery,
    guardLocalModelsInPowerSaveMode,
    reduceConcurrencyOnBattery,
  );
}

/// Decision returned by [PowerGuardEvaluator] for indexing or local model workloads.
enum PowerGuardAction { allow, throttle, pauseOrBlock }

class PowerGuardDecision {
  final PowerGuardAction action;
  final String? reason;
  final int? recommendedMaxConcurrency;
  final BatteryPowerState? state;

  const PowerGuardDecision({required this.action, this.reason, this.recommendedMaxConcurrency, this.state});

  const PowerGuardDecision.allow({this.state}) : action = PowerGuardAction.allow, reason = null, recommendedMaxConcurrency = null;

  bool get isAllowed => action == PowerGuardAction.allow;
  bool get isThrottled => action == PowerGuardAction.throttle;
  bool get isBlocked => action == PowerGuardAction.pauseOrBlock;
}

/// Pure-Dart policy engine evaluating whether indexing, embedding, or local AI
/// model inference should run normally, throttle concurrency, or pause/confirm.
abstract final class PowerGuardEvaluator {
  static PowerGuardDecision evaluateIndexing({
    required BatteryPowerState state,
    required PowerGuardPolicy policy,
    int requestedConcurrency = 4,
    bool userOverride = false,
  }) {
    if (userOverride) {
      return PowerGuardDecision.allow(state: state);
    }

    final threshold = policy.clampedThreshold;
    if (policy.pauseIndexingInPowerSaveMode && state.isPowerSaveMode && !state.isCharging) {
      final pctPart = state.batteryPercent != null ? ' (${state.batteryPercent}%)' : '';
      return PowerGuardDecision(
        action: PowerGuardAction.pauseOrBlock,
        reason: 'Power Saver mode is active$pctPart — indexing paused to preserve battery. Plug in or override to continue.',
        state: state,
      );
    }

    if (policy.pauseIndexingOnLowBattery && state.isLowBattery(thresholdPercent: threshold)) {
      return PowerGuardDecision(
        action: PowerGuardAction.pauseOrBlock,
        reason:
            'Battery is low (${state.batteryPercent}% ≤ $threshold%) — indexing paused to preserve battery. Plug in or override to continue.',
        state: state,
      );
    }

    if (policy.reduceConcurrencyOnBattery && state.hasBattery && !state.isCharging && requestedConcurrency > 1) {
      final reduced = math.max(1, requestedConcurrency ~/ 2);
      return PowerGuardDecision(
        action: PowerGuardAction.throttle,
        reason:
            'Running on battery (${state.batteryPercent ?? '?'}%) — limiting indexing concurrency to $reduced worker${reduced == 1 ? '' : 's'}.',
        recommendedMaxConcurrency: reduced,
        state: state,
      );
    }

    return PowerGuardDecision.allow(state: state);
  }

  static PowerGuardDecision evaluateModelExecution({
    required BatteryPowerState state,
    required PowerGuardPolicy policy,
    required String operationName,
    bool userOverride = false,
  }) {
    if (userOverride) {
      return PowerGuardDecision.allow(state: state);
    }

    final threshold = policy.clampedThreshold;
    if (policy.guardLocalModelsInPowerSaveMode && state.isPowerSaveMode && !state.isCharging) {
      final pctPart = state.batteryPercent != null ? ' (${state.batteryPercent}%)' : '';
      return PowerGuardDecision(
        action: PowerGuardAction.pauseOrBlock,
        reason:
            'Power Saver mode is active$pctPart. Running $operationName consumes significant battery — plug in or confirm override to run anyway.',
        state: state,
      );
    }

    if (policy.guardLocalModelsOnLowBattery && state.isLowBattery(thresholdPercent: threshold)) {
      return PowerGuardDecision(
        action: PowerGuardAction.pauseOrBlock,
        reason:
            'Battery is low (${state.batteryPercent}% ≤ $threshold%). Running $operationName consumes significant battery — plug in or confirm override to run anyway.',
        state: state,
      );
    }

    return PowerGuardDecision.allow(state: state);
  }
}

/// Platform contract for inspecting host battery level, AC/charging state, and
/// OS Power Saver / Low Power Mode without any network access.
abstract interface class IPowerMonitor {
  String get backendName;

  BatteryPowerState get currentState;

  /// Probes live OS battery and Power Saver state immediately.
  Future<BatteryPowerState> refreshState();

  /// Reactive stream emitting whenever battery level, charging state, or Power Saver mode changes.
  Stream<BatteryPowerState> get stateStream;

  Future<void> dispose();
}
