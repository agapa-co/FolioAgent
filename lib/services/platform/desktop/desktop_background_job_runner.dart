import 'dart:async';

import 'package:folio_agent/domain/platform/i_background_job_runner.dart';
import 'package:folio_agent/services/platform/desktop/desktop_sleep_inhibitor.dart';

/// Desktop (Windows & Linux) implementation of [IBackgroundJobRunner].
///
/// Coordinates periodic library rescans via a non-blocking periodic timer,
/// tracks active monitored tasks (indexing, embedding, AI generation, downloads),
/// and prevents OS idle sleep while monitored tasks are running.
class DesktopBackgroundJobRunner implements IBackgroundJobRunner {
  final StreamController<BackgroundRescanTrigger> _triggerController = StreamController<BackgroundRescanTrigger>.broadcast();
  final StreamController<String> _cancelController = StreamController<String>.broadcast();
  final StreamController<List<BackgroundTaskDescriptor>> _activeTasksController =
      StreamController<List<BackgroundTaskDescriptor>>.broadcast();
  final Map<String, BackgroundTaskDescriptor> _activeTasks = {};
  final DesktopSleepInhibitor _sleepInhibitor;

  Timer? _periodicTimer;
  BackgroundSyncSettings _activeSettings = const BackgroundSyncSettings();
  bool _disposed = false;

  /// Optional custom timer interval override for fast deterministic tests.
  final Duration Function(BackgroundRescanInterval interval)? _intervalResolver;

  DesktopBackgroundJobRunner({
    Duration Function(BackgroundRescanInterval interval)? intervalResolver,
    DesktopSleepInhibitor? sleepInhibitor,
  }) : _intervalResolver = intervalResolver,
       _sleepInhibitor = sleepInhibitor ?? DesktopSleepInhibitor();

  BackgroundSyncSettings get activeSettings => _activeSettings;

  @override
  List<BackgroundTaskDescriptor> get activeTasks => List.unmodifiable(_activeTasks.values);

  @override
  Stream<List<BackgroundTaskDescriptor>> get activeTasksStream => _activeTasksController.stream;

  Map<String, BackgroundTaskDescriptor> get activeTasksById => Map.unmodifiable(_activeTasks);

  bool get isPeriodicScheduled => _periodicTimer != null && _periodicTimer!.isActive;

  @override
  Stream<BackgroundRescanTrigger> get rescanTriggers => _triggerController.stream;

  @override
  Stream<String> get cancelledTaskIds => _cancelController.stream;

  @override
  Future<BackgroundRunnerCapabilities> getCapabilities() async {
    return const BackgroundRunnerCapabilities(
      backendName: 'Desktop Isolate & Sleep-Guard Coordinator',
      supportsPeriodicWork: true,
      supportsBatteryConstraints: false,
      supportsForegroundService: false,
    );
  }

  @override
  Future<void> configurePeriodicRescan(BackgroundSyncSettings settings) async {
    if (_disposed) return;
    _activeSettings = settings;
    _periodicTimer?.cancel();
    _periodicTimer = null;

    if (!settings.rescanInterval.isEnabled) return;

    final duration = _intervalResolver?.call(settings.rescanInterval) ?? Duration(minutes: settings.rescanInterval.minutes);
    _periodicTimer = Timer.periodic(duration, (_) {
      if (_disposed || _triggerController.isClosed) return;
      _triggerController.add(
        BackgroundRescanTrigger(reason: 'periodic_${settings.rescanInterval.name}', triggeredAt: DateTime.now().toUtc()),
      );
    });
  }

  @override
  Future<void> cancelPeriodicRescan() async {
    _periodicTimer?.cancel();
    _periodicTimer = null;
    _activeSettings = _activeSettings.copyWith(rescanInterval: BackgroundRescanInterval.off);
  }

  @override
  Future<void> triggerImmediateRescan({String reason = 'manual'}) async {
    if (_disposed || _triggerController.isClosed) return;
    _triggerController.add(BackgroundRescanTrigger(reason: reason, triggeredAt: DateTime.now().toUtc()));
  }

  @override
  Future<void> startForegroundTask(BackgroundTaskDescriptor task) async {
    if (_disposed) return;
    _activeTasks[task.taskId] = task;
    _syncSleepGuardAndEmit();
  }

  @override
  Future<void> updateForegroundTask(BackgroundTaskDescriptor task) async {
    if (_disposed) return;
    _activeTasks[task.taskId] = task;
    _syncSleepGuardAndEmit();
  }

  @override
  Future<void> finishForegroundTask(String taskId, {String? completionMessage}) async {
    if (_activeTasks.remove(taskId) != null) {
      _syncSleepGuardAndEmit();
    }
  }

  @override
  Future<void> requestTaskCancellation(String taskId) async {
    if (_disposed) return;
    await finishForegroundTask(taskId);
    if (!_cancelController.isClosed) {
      _cancelController.add(taskId);
    }
  }

  void _syncSleepGuardAndEmit() {
    if (_disposed) return;
    unawaited(_sleepInhibitor.setKeepAwake(_activeTasks.isNotEmpty));
    if (!_activeTasksController.isClosed) {
      _activeTasksController.add(List.unmodifiable(_activeTasks.values));
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _periodicTimer?.cancel();
    _periodicTimer = null;
    _activeTasks.clear();
    await _sleepInhibitor.dispose();
    await _triggerController.close();
    await _cancelController.close();
    await _activeTasksController.close();
  }
}
