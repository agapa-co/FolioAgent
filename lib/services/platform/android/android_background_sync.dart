import 'dart:async';

import 'package:flutter/services.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/entities/indexed_folder.dart';
import 'package:folio_agent/domain/platform/i_background_job_runner.dart';
import 'package:folio_agent/domain/platform/i_file_watcher.dart';
import 'package:folio_agent/domain/platform/i_notification_service.dart';
import 'package:folio_agent/services/logging/log.dart';

/// Shared MethodChannel names wired to Android Kotlin handlers (`MainActivity.kt`).
class AndroidSyncChannels {
  AndroidSyncChannels._();

  static const String backgroundSync = 'dev.folioagent.app/background_sync';
  static const String notifications = 'dev.folioagent.app/notifications';
}

/// Android implementation of [IFileWatcher].
///
/// Uses OS-compliant SAF `ContentObserver` hints (via `BackgroundSyncHandler.kt`)
/// paired with scheduled `WorkManager` / manual rescans rather than unsupported
/// raw filesystem `inotify` on scoped storage.
class AndroidFileWatcher implements IFileWatcher {
  final MethodChannel _channel;
  final Duration debounceDuration;

  final StreamController<FileWatchBatch> _batchController = StreamController<FileWatchBatch>.broadcast();
  final StreamController<FileWatchWarning> _warningController = StreamController<FileWatchWarning>.broadcast();
  final StreamController<FileWatchSnapshot> _snapshotController = StreamController<FileWatchSnapshot>.broadcast();

  final Map<String, IndexedFolder> _observedFolders = {};
  final Map<String, WatchedFolderState> _states = {};
  final Map<String, Timer> _debounceTimers = {};
  bool _disposed = false;

  FileWatchSnapshot _currentSnapshot = FileWatchSnapshot(updatedAt: DateTime.now().toUtc());

  AndroidFileWatcher({MethodChannel? channel, this.debounceDuration = const Duration(milliseconds: 800)})
    : _channel = channel ?? const MethodChannel(AndroidSyncChannels.backgroundSync);

  @override
  bool get supportsRealtimeWatching => false;

  @override
  FileWatchSnapshot get currentSnapshot => _currentSnapshot;

  @override
  Stream<FileWatchSnapshot> get snapshots => _snapshotController.stream;

  @override
  Stream<FileWatchBatch> get batches => _batchController.stream;

  @override
  Stream<FileWatchWarning> get warnings => _warningController.stream;

  /// Invoked when Android's `ContentObserver` signals a SAF tree change hint.
  void handleNativeTreeChangedHint({required String folderId, required String treeUri}) {
    if (_disposed) return;
    final folder = _observedFolders[folderId];
    if (folder == null || !folder.enabled) return;

    _debounceTimers[folderId]?.cancel();
    _debounceTimers[folderId] = Timer(debounceDuration, () {
      _debounceTimers.remove(folderId);
      if (_disposed || _batchController.isClosed) return;
      final now = DateTime.now().toUtc();
      _batchController.add(
        FileWatchBatch(
          folderId: folderId,
          events: [
            FileWatchEvent(
              folderId: folderId,
              locator: DocumentLocator.androidSafTree(treeUri),
              kind: FileWatchEventKind.modified,
              timestamp: now,
            ),
          ],
          emittedAt: now,
        ),
      );
    });
  }

  @override
  Future<void> watchFolder(IndexedFolder folder) async {
    if (_disposed) return;
    if (!folder.enabled) {
      await unwatchFolder(folder.id);
      return;
    }

    final existing = _observedFolders[folder.id];
    if (existing != null && existing.locator == folder.locator) {
      _observedFolders[folder.id] = folder;
      return;
    }

    _observedFolders[folder.id] = folder;
    if (folder.locator.isAndroidSaf) {
      try {
        await _channel.invokeMethod<void>('registerSafObserver', {'folderId': folder.id, 'treeUri': folder.locator.rawValue});
      } on MissingPluginException {
        // Expected in host unit tests.
      } catch (e) {
        Log.w('Could not register Android SAF ContentObserver for ${folder.displayName}: $e');
      }
    }

    _states[folder.id] = WatchedFolderState(
      folderId: folder.id,
      folderName: folder.displayName,
      status: FileWatchFolderStatus.scheduledOnly,
      statusMessage: 'SAF ContentObserver + scheduled WorkManager rescan',
      updatedAt: DateTime.now().toUtc(),
    );
    _emitSnapshot();
  }

  @override
  Future<void> unwatchFolder(String folderId) async {
    _debounceTimers.remove(folderId)?.cancel();
    _observedFolders.remove(folderId);
    _states.remove(folderId);
    try {
      await _channel.invokeMethod<void>('unregisterSafObserver', {'folderId': folderId});
    } on MissingPluginException {
      // Expected in host unit tests.
    } catch (_) {}
    _emitSnapshot();
  }

  @override
  Future<void> unwatchAll() async {
    final ids = _observedFolders.keys.toList();
    for (final id in ids) {
      await unwatchFolder(id);
    }
  }

  @override
  Future<void> syncWatchedFolders(List<IndexedFolder> enabledFolders) async {
    if (_disposed) return;
    final desired = {
      for (final f in enabledFolders)
        if (f.enabled) f.id,
    };
    for (final existing in _observedFolders.keys.toList()) {
      if (!desired.contains(existing)) {
        await unwatchFolder(existing);
      }
    }
    for (final folder in enabledFolders) {
      if (folder.enabled) {
        await watchFolder(folder);
      }
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final timer in _debounceTimers.values) {
      timer.cancel();
    }
    _debounceTimers.clear();
    await _batchController.close();
    await _warningController.close();
    await _snapshotController.close();
  }

  void _emitSnapshot() {
    if (_disposed || _snapshotController.isClosed) return;
    _currentSnapshot = FileWatchSnapshot(folders: Map.unmodifiable(_states), updatedAt: DateTime.now().toUtc());
    _snapshotController.add(_currentSnapshot);
  }
}

/// Android `WorkManager` + Foreground Service implementation of [IBackgroundJobRunner].
class AndroidBackgroundJobRunner implements IBackgroundJobRunner {
  final MethodChannel _channel;
  final AndroidFileWatcher? _fileWatcher;
  final Duration progressUpdateThrottle;
  final Future<void> Function()? _onFirstForegroundTaskStart;

  final StreamController<BackgroundRescanTrigger> _triggerController = StreamController<BackgroundRescanTrigger>.broadcast();
  final StreamController<String> _cancelController = StreamController<String>.broadcast();
  final StreamController<List<BackgroundTaskDescriptor>> _activeTasksController =
      StreamController<List<BackgroundTaskDescriptor>>.broadcast();

  final Map<String, BackgroundTaskDescriptor> _activeTasks = {};
  final Map<String, DateTime> _lastUpdateSentAt = {};
  final Map<String, Timer> _pendingUpdateTimers = {};
  final Map<String, BackgroundTaskDescriptor> _pendingUpdatePayloads = {};
  bool _permissionPrompted = false;
  bool _disposed = false;

  AndroidBackgroundJobRunner({
    MethodChannel? channel,
    AndroidFileWatcher? fileWatcher,
    this.progressUpdateThrottle = const Duration(milliseconds: 300),
    Future<void> Function()? onFirstForegroundTaskStart,
  }) : _channel = channel ?? const MethodChannel(AndroidSyncChannels.backgroundSync),
       _fileWatcher = fileWatcher,
       _onFirstForegroundTaskStart = onFirstForegroundTaskStart {
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  @override
  Stream<BackgroundRescanTrigger> get rescanTriggers => _triggerController.stream;

  @override
  Stream<String> get cancelledTaskIds => _cancelController.stream;

  @override
  List<BackgroundTaskDescriptor> get activeTasks => List.unmodifiable(_activeTasks.values);

  @override
  Stream<List<BackgroundTaskDescriptor>> get activeTasksStream => _activeTasksController.stream;

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (_disposed) return null;
    switch (call.method) {
      case 'onWorkManagerRescanTriggered':
        final args = (call.arguments as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{};
        if (!_triggerController.isClosed) {
          _triggerController.add(
            BackgroundRescanTrigger(
              reason: args['reason']?.toString() ?? 'workmanager_periodic',
              folderId: args['folderId']?.toString(),
              triggeredAt: DateTime.now().toUtc(),
            ),
          );
        }
        return true;
      case 'onForegroundTaskCancelled':
        final taskId = (call.arguments as Map?)?['taskId']?.toString();
        if (taskId != null && taskId.isNotEmpty) {
          _clearTaskTimers(taskId);
          _activeTasks.remove(taskId);
          _emitActiveTasks();
          if (!_cancelController.isClosed) {
            _cancelController.add(taskId);
          }
        }
        return true;
      case 'onSafTreeChanged':
        final args = (call.arguments as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{};
        final folderId = args['folderId']?.toString();
        final treeUri = args['treeUri']?.toString();
        if (folderId != null && treeUri != null) {
          _fileWatcher?.handleNativeTreeChangedHint(folderId: folderId, treeUri: treeUri);
        }
        return true;
      default:
        return null;
    }
  }

  @override
  Future<BackgroundRunnerCapabilities> getCapabilities() async {
    return const BackgroundRunnerCapabilities(
      backendName: 'Android WorkManager + Foreground Service',
      supportsPeriodicWork: true,
      supportsBatteryConstraints: true,
      supportsForegroundService: true,
    );
  }

  @override
  Future<void> configurePeriodicRescan(BackgroundSyncSettings settings) async {
    if (!settings.rescanInterval.isEnabled) {
      await cancelPeriodicRescan();
      return;
    }
    try {
      await _channel.invokeMethod<void>('schedulePeriodicRescan', {
        'intervalMinutes': settings.rescanInterval.minutes,
        'requireCharging': settings.requireCharging,
        'requireBatteryNotLow': settings.requireBatteryNotLow,
      });
    } on MissingPluginException {
      // Expected in host unit tests.
    } catch (e, st) {
      Log.e('Failed to schedule Android WorkManager periodic rescan', error: e, stackTrace: st);
    }
  }

  @override
  Future<void> cancelPeriodicRescan() async {
    try {
      await _channel.invokeMethod<void>('cancelPeriodicRescan');
    } on MissingPluginException {
      // Expected in host unit tests.
    } catch (e, st) {
      Log.e('Failed to cancel Android WorkManager periodic rescan', error: e, stackTrace: st);
    }
  }

  @override
  Future<void> triggerImmediateRescan({String reason = 'manual'}) async {
    try {
      final handledNatively = await _channel.invokeMethod<bool>('triggerImmediateRescan', {'reason': reason});
      if (handledNatively == true) return;
    } on MissingPluginException {
      // Fall through to in-process trigger in unit tests.
    } catch (e) {
      Log.w('Android WorkManager immediate trigger fallback: $e');
    }
    if (!_disposed && !_triggerController.isClosed) {
      _triggerController.add(BackgroundRescanTrigger(reason: reason, triggeredAt: DateTime.now().toUtc()));
    }
  }

  @override
  Future<void> startForegroundTask(BackgroundTaskDescriptor task) async {
    if (_disposed) return;
    _clearTaskTimers(task.taskId);
    _activeTasks[task.taskId] = task;
    _lastUpdateSentAt[task.taskId] = DateTime.now().toUtc();
    _emitActiveTasks();

    if (!_permissionPrompted && _onFirstForegroundTaskStart != null) {
      _permissionPrompted = true;
      unawaited(_onFirstForegroundTaskStart().catchError((_) {}));
    }

    try {
      await _channel.invokeMethod<void>('startForegroundTask', _taskToMap(task));
    } on MissingPluginException {
      // Expected in host unit tests.
    } catch (e) {
      Log.w('Could not start Android foreground service task "${task.taskId}": $e');
    }
  }

  @override
  Future<void> updateForegroundTask(BackgroundTaskDescriptor task) async {
    if (_disposed) return;
    _activeTasks[task.taskId] = task;
    _emitActiveTasks();

    final now = DateTime.now().toUtc();
    final lastSent = _lastUpdateSentAt[task.taskId];
    if (progressUpdateThrottle <= Duration.zero || lastSent == null || now.difference(lastSent) >= progressUpdateThrottle) {
      _pendingUpdateTimers.remove(task.taskId)?.cancel();
      _pendingUpdatePayloads.remove(task.taskId);
      _lastUpdateSentAt[task.taskId] = now;
      await _sendNativeUpdate(task);
      return;
    }

    _pendingUpdatePayloads[task.taskId] = task;
    if (!_pendingUpdateTimers.containsKey(task.taskId)) {
      final remaining = progressUpdateThrottle - now.difference(lastSent);
      _pendingUpdateTimers[task.taskId] = Timer(remaining, () {
        _pendingUpdateTimers.remove(task.taskId);
        final latest = _pendingUpdatePayloads.remove(task.taskId);
        if (latest != null && !_disposed && _activeTasks.containsKey(task.taskId)) {
          _lastUpdateSentAt[task.taskId] = DateTime.now().toUtc();
          unawaited(_sendNativeUpdate(latest));
        }
      });
    }
  }

  Future<void> _sendNativeUpdate(BackgroundTaskDescriptor task) async {
    try {
      await _channel.invokeMethod<void>('updateForegroundTask', _taskToMap(task));
    } on MissingPluginException {
      // Expected in host unit tests.
    } catch (_) {}
  }

  @override
  Future<void> finishForegroundTask(String taskId, {String? completionMessage}) async {
    _clearTaskTimers(taskId);
    _lastUpdateSentAt.remove(taskId);
    _activeTasks.remove(taskId);
    _emitActiveTasks();
    try {
      await _channel.invokeMethod<void>('finishForegroundTask', {'taskId': taskId, 'completionMessage': completionMessage});
    } on MissingPluginException {
      // Expected in host unit tests.
    } catch (_) {}
  }

  @override
  Future<void> requestTaskCancellation(String taskId) async {
    if (_disposed) return;
    await finishForegroundTask(taskId);
    if (!_cancelController.isClosed) {
      _cancelController.add(taskId);
    }
  }

  void _clearTaskTimers(String taskId) {
    _pendingUpdateTimers.remove(taskId)?.cancel();
    _pendingUpdatePayloads.remove(taskId);
  }

  void _emitActiveTasks() {
    if (_disposed || _activeTasksController.isClosed) return;
    _activeTasksController.add(List.unmodifiable(_activeTasks.values));
  }

  static Map<String, Object?> _taskToMap(BackgroundTaskDescriptor task) => {
    'taskId': task.taskId,
    'kind': task.kind.name,
    'title': task.title,
    'detail': task.detail,
    'progress': task.progress,
    'maxProgress': task.maxProgress,
    'indeterminate': task.indeterminate,
    'cancellable': task.cancellable,
  };

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final timer in _pendingUpdateTimers.values) {
      timer.cancel();
    }
    _pendingUpdateTimers.clear();
    _pendingUpdatePayloads.clear();
    _activeTasks.clear();
    _channel.setMethodCallHandler(null);
    await _triggerController.close();
    await _cancelController.close();
    await _activeTasksController.close();
  }
}

/// Android native notification channel implementation of [INotificationService].
class AndroidNotificationService implements INotificationService {
  final MethodChannel _channel;

  AndroidNotificationService({MethodChannel? channel}) : _channel = channel ?? const MethodChannel(AndroidSyncChannels.notifications);

  @override
  String get backendName => 'Android Notification Channels';

  @override
  Future<NotificationPermissionStatus> checkPermission() async {
    try {
      final raw = await _channel.invokeMethod<String>('checkPermission');
      return switch (raw) {
        'granted' => NotificationPermissionStatus.granted,
        'denied' => NotificationPermissionStatus.denied,
        _ => NotificationPermissionStatus.unsupported,
      };
    } on MissingPluginException {
      return NotificationPermissionStatus.unsupported;
    } catch (_) {
      return NotificationPermissionStatus.unsupported;
    }
  }

  @override
  Future<bool> requestPermission() async {
    try {
      return (await _channel.invokeMethod<bool>('requestPermission')) ?? false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> showNotification(AppNotification notification) async {
    try {
      await _channel.invokeMethod<void>('showNotification', _notificationToMap(notification));
    } on MissingPluginException {
      // Expected in host unit tests.
    } catch (e) {
      Log.w('Android notification failed: $e');
    }
  }

  @override
  Future<void> showProgress(AppNotification notification) async {
    try {
      await _channel.invokeMethod<void>('showProgress', _notificationToMap(notification));
    } on MissingPluginException {
      // Expected in host unit tests.
    } catch (_) {}
  }

  @override
  Future<void> cancelNotification(int id) async {
    try {
      await _channel.invokeMethod<void>('cancelNotification', {'id': id});
    } on MissingPluginException {
      // Expected in host unit tests.
    } catch (_) {}
  }

  @override
  Future<void> cancelAll() async {
    try {
      await _channel.invokeMethod<void>('cancelAll');
    } on MissingPluginException {
      // Expected in host unit tests.
    } catch (_) {}
  }

  @override
  Future<void> dispose() async {}

  static Map<String, Object?> _notificationToMap(AppNotification n) => {
    'id': n.id,
    'channelId': n.channel.channelId,
    'channelName': n.channel.displayName,
    'channelDescription': n.channel.description,
    'title': n.title,
    'body': n.body,
    'progress': n.progress,
    'maxProgress': n.maxProgress,
    'indeterminate': n.indeterminate,
    'ongoing': n.ongoing,
  };
}
