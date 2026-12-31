import 'package:folio_agent/domain/common/progress_math.dart';
import 'package:folio_agent/domain/platform/i_power_monitor.dart';

/// Periodic background rescan interval preset.
enum BackgroundRescanInterval {
  off(0, 'Manual only'),
  every30Minutes(30, 'Every 30 minutes'),
  hourly(60, 'Every hour'),
  every6Hours(360, 'Every 6 hours'),
  daily(1440, 'Daily');

  const BackgroundRescanInterval(this.minutes, this.label);

  final int minutes;
  final String label;

  bool get isEnabled => minutes > 0;

  static BackgroundRescanInterval fromStorageKey(String? raw) {
    if (raw == null || raw.isEmpty) return BackgroundRescanInterval.off;
    for (final value in BackgroundRescanInterval.values) {
      if (value.name == raw || '${value.minutes}' == raw) return value;
    }
    return BackgroundRescanInterval.off;
  }
}

/// Persisted background indexing & watcher automation configuration.
class BackgroundSyncSettings {
  /// Enables real-time directory watching on Windows and Linux.
  final bool liveWatchingEnabled;

  /// Periodic background rescan schedule (Android WorkManager / Desktop timer).
  final BackgroundRescanInterval rescanInterval;

  /// Android battery constraint: run periodic rescans only while charging.
  final bool requireCharging;

  /// Android battery constraint: skip periodic rescans when battery is low.
  final bool requireBatteryNotLow;

  /// Configurable desktop indexing worker concurrency (1..8).
  final int desktopIndexingConcurrency;

  /// Enables OS completion/progress notifications for long indexing & downloads.
  final bool notificationsEnabled;

  /// Cross-platform low-battery & Power Saver protection policy for indexing
  /// and local AI model execution.
  final PowerGuardPolicy powerPolicy;

  const BackgroundSyncSettings({
    this.liveWatchingEnabled = true,
    this.rescanInterval = BackgroundRescanInterval.off,
    this.requireCharging = true,
    this.requireBatteryNotLow = true,
    this.desktopIndexingConcurrency = 4,
    this.notificationsEnabled = true,
    this.powerPolicy = const PowerGuardPolicy(),
  });

  int get clampedDesktopConcurrency => desktopIndexingConcurrency.clamp(1, 8);

  BackgroundSyncSettings copyWith({
    bool? liveWatchingEnabled,
    BackgroundRescanInterval? rescanInterval,
    bool? requireCharging,
    bool? requireBatteryNotLow,
    int? desktopIndexingConcurrency,
    bool? notificationsEnabled,
    PowerGuardPolicy? powerPolicy,
  }) {
    return BackgroundSyncSettings(
      liveWatchingEnabled: liveWatchingEnabled ?? this.liveWatchingEnabled,
      rescanInterval: rescanInterval ?? this.rescanInterval,
      requireCharging: requireCharging ?? this.requireCharging,
      requireBatteryNotLow: requireBatteryNotLow ?? this.requireBatteryNotLow,
      desktopIndexingConcurrency: desktopIndexingConcurrency ?? this.desktopIndexingConcurrency,
      notificationsEnabled: notificationsEnabled ?? this.notificationsEnabled,
      powerPolicy: powerPolicy ?? this.powerPolicy,
    );
  }

  Map<String, dynamic> toJson() => {
    'liveWatchingEnabled': liveWatchingEnabled,
    'rescanInterval': rescanInterval.name,
    'requireCharging': requireCharging,
    'requireBatteryNotLow': requireBatteryNotLow,
    'desktopIndexingConcurrency': clampedDesktopConcurrency,
    'notificationsEnabled': notificationsEnabled,
    'powerPolicy': powerPolicy.toJson(),
  };

  factory BackgroundSyncSettings.fromJson(Map<String, dynamic> json) {
    final rawConc = json['desktopIndexingConcurrency'];
    final conc = rawConc is int ? rawConc.clamp(1, 8) : (int.tryParse('$rawConc')?.clamp(1, 8) ?? 4);
    final rawPower = json['powerPolicy'];
    return BackgroundSyncSettings(
      liveWatchingEnabled: json['liveWatchingEnabled'] is bool ? json['liveWatchingEnabled'] as bool : true,
      rescanInterval: BackgroundRescanInterval.fromStorageKey(json['rescanInterval']?.toString()),
      requireCharging: json['requireCharging'] is bool ? json['requireCharging'] as bool : true,
      requireBatteryNotLow: json['requireBatteryNotLow'] is bool ? json['requireBatteryNotLow'] as bool : true,
      desktopIndexingConcurrency: conc,
      notificationsEnabled: json['notificationsEnabled'] is bool ? json['notificationsEnabled'] as bool : true,
      powerPolicy: rawPower is Map<String, dynamic>
          ? PowerGuardPolicy.fromJson(rawPower)
          : (rawPower is Map ? PowerGuardPolicy.fromJson(Map<String, dynamic>.from(rawPower)) : const PowerGuardPolicy()),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BackgroundSyncSettings &&
          runtimeType == other.runtimeType &&
          liveWatchingEnabled == other.liveWatchingEnabled &&
          rescanInterval == other.rescanInterval &&
          requireCharging == other.requireCharging &&
          requireBatteryNotLow == other.requireBatteryNotLow &&
          desktopIndexingConcurrency == other.desktopIndexingConcurrency &&
          notificationsEnabled == other.notificationsEnabled &&
          powerPolicy == other.powerPolicy;

  @override
  int get hashCode => Object.hash(
    liveWatchingEnabled,
    rescanInterval,
    requireCharging,
    requireBatteryNotLow,
    desktopIndexingConcurrency,
    notificationsEnabled,
    powerPolicy,
  );
}

/// Kind of long-running user-initiated task tracked by [IBackgroundJobRunner].
enum BackgroundTaskKind {
  indexing,
  embedding,
  aiGeneration,
  modelDownload;

  String get displayLabel => switch (this) {
    BackgroundTaskKind.indexing => 'Indexing',
    BackgroundTaskKind.embedding => 'Embedding',
    BackgroundTaskKind.aiGeneration => 'AI Assistant',
    BackgroundTaskKind.modelDownload => 'Download',
  };
}

/// Descriptor for an ongoing foreground/background user task.
class BackgroundTaskDescriptor {
  final String taskId;
  final BackgroundTaskKind kind;
  final String title;
  final String detail;
  final int progress;
  final int maxProgress;
  final bool indeterminate;
  final bool cancellable;

  const BackgroundTaskDescriptor({
    required this.taskId,
    required this.kind,
    required this.title,
    required this.detail,
    this.progress = 0,
    this.maxProgress = 100,
    this.indeterminate = false,
    this.cancellable = true,
  });

  double? get fraction => indeterminate || maxProgress <= 0 ? null : (progress / maxProgress).clamp(0.0, 1.0);

  /// Floored integer completion percentage (`0..100`), or `null` when indeterminate.
  /// Never returns `100` while [progress] < [maxProgress].
  int? get percent => indeterminate || maxProgress <= 0 ? null : flooredProgressPercentFromCounts(progress, maxProgress);
}

/// Event emitted by [IBackgroundJobRunner] when a scheduled or native rescan triggers.
class BackgroundRescanTrigger {
  final String reason;
  final DateTime triggeredAt;
  final String? folderId;

  const BackgroundRescanTrigger({required this.reason, required this.triggeredAt, this.folderId});
}

/// Platform capabilities reported by the active [IBackgroundJobRunner].
class BackgroundRunnerCapabilities {
  final String backendName;
  final bool supportsPeriodicWork;
  final bool supportsBatteryConstraints;
  final bool supportsForegroundService;

  const BackgroundRunnerCapabilities({
    required this.backendName,
    required this.supportsPeriodicWork,
    required this.supportsBatteryConstraints,
    required this.supportsForegroundService,
  });
}

/// Platform contract #11: background job scheduling & foreground service coordination.
///
/// - **Android:** `WorkManager` periodic/on-charge rescans respecting Doze/battery
/// constraints + `FolioForegroundSyncService` ongoing progress notification.
/// - **Windows & Linux:** Desktop background coordinator managing scheduled rescans
/// and non-blocking isolate jobs.
abstract interface class IBackgroundJobRunner {
  /// Fires whenever a scheduled periodic or OS-initiated rescan should execute.
  Stream<BackgroundRescanTrigger> get rescanTriggers;

  /// Fires when the user taps "Cancel" on a native foreground notification or
  /// the in-app monitored tasks monitor.
  Stream<String> get cancelledTaskIds;

  /// Current list of active monitored foreground/background tasks.
  List<BackgroundTaskDescriptor> get activeTasks;

  /// Broadcast stream emitting updates whenever monitored tasks start, update, or finish.
  Stream<List<BackgroundTaskDescriptor>> get activeTasksStream;

  Future<BackgroundRunnerCapabilities> getCapabilities();

  /// Registers or updates the periodic background library rescan schedule.
  Future<void> configurePeriodicRescan(BackgroundSyncSettings settings);

  /// Cancels any registered periodic background rescan work.
  Future<void> cancelPeriodicRescan();

  /// Enqueues an immediate background rescan run.
  Future<void> triggerImmediateRescan({String reason = 'manual'});

  /// Starts a foreground-service / long-running task notification (Android) or
  /// registers active background task tracking (Desktop).
  Future<void> startForegroundTask(BackgroundTaskDescriptor task);

  /// Updates progress on an active foreground/background task.
  Future<void> updateForegroundTask(BackgroundTaskDescriptor task);

  /// Finishes and clears an active foreground/background task.
  Future<void> finishForegroundTask(String taskId, {String? completionMessage});

  /// Requests cancellation of an active monitored task (emits [taskId] on [cancelledTaskIds]).
  Future<void> requestTaskCancellation(String taskId);

  Future<void> dispose();
}
