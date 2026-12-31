import 'dart:async';

import 'package:flutter/services.dart';
import 'package:folio_agent/domain/platform/i_background_job_runner.dart';
import 'package:folio_agent/domain/platform/i_notification_service.dart';
import 'package:folio_agent/domain/platform_info.dart';
import 'package:folio_agent/services/logging/log.dart';

/// Shared MethodChannel name for Apple `BGTaskScheduler` background sync.
const String kAppleBackgroundSyncChannelName = 'dev.folioagent.app/background_sync';

/// Shared MethodChannel name for Apple `UNUserNotificationCenter` notifications.
const String kAppleNotificationsChannelName = 'dev.folioagent.app/notifications';

/// iOS / iPadOS implementation of [IBackgroundJobRunner] bridging Apple's
/// `BGProcessingTaskRequest` (`dev.agapa.folioagent.background_sync`) and
/// `UIApplication.beginBackgroundTask`.
class AppleBackgroundJobRunner implements IBackgroundJobRunner {
  final MethodChannel _channel;
  final StreamController<BackgroundRescanTrigger> _triggerController = StreamController<BackgroundRescanTrigger>.broadcast();
  final StreamController<String> _cancelController = StreamController<String>.broadcast();
  final StreamController<List<BackgroundTaskDescriptor>> _tasksController = StreamController<List<BackgroundTaskDescriptor>>.broadcast();
  final Map<String, BackgroundTaskDescriptor> _activeTasks = {};
  bool _periodicEnabled = false;
  bool _disposed = false;

  AppleBackgroundJobRunner({MethodChannel? channel}) : _channel = channel ?? const MethodChannel(kAppleBackgroundSyncChannelName) {
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  bool get isPeriodicSyncEnabled => _periodicEnabled;

  @override
  Stream<BackgroundRescanTrigger> get rescanTriggers => _triggerController.stream;

  @override
  Stream<String> get cancelledTaskIds => _cancelController.stream;

  @override
  List<BackgroundTaskDescriptor> get activeTasks => List.unmodifiable(_activeTasks.values);

  @override
  Stream<List<BackgroundTaskDescriptor>> get activeTasksStream => _tasksController.stream;

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (_disposed) return null;
    if (call.method == 'onBackgroundSyncRequested' && !_triggerController.isClosed) {
      final args = call.arguments is Map ? Map<Object?, Object?>.from(call.arguments as Map) : const <Object?, Object?>{};
      _triggerController.add(
        BackgroundRescanTrigger(
          reason: (args['source'] as String?) ?? 'ios_bg_processing_task',
          folderId: args['folderId'] as String?,
          triggeredAt: DateTime.now().toUtc(),
        ),
      );
    } else if (call.method == 'onTaskCancelled') {
      final taskId = call.arguments is Map ? (call.arguments as Map)['taskId']?.toString() : call.arguments?.toString();
      if (taskId != null && taskId.isNotEmpty) {
        await requestTaskCancellation(taskId);
      }
    }
    return null;
  }

  void _emitTasks() {
    if (!_disposed && !_tasksController.isClosed) {
      _tasksController.add(activeTasks);
    }
  }

  @override
  Future<BackgroundRunnerCapabilities> getCapabilities() async {
    return const BackgroundRunnerCapabilities(
      backendName: 'iOS BGTaskScheduler (BGProcessingTask)',
      supportsPeriodicWork: true,
      supportsBatteryConstraints: true,
      supportsForegroundService: false,
    );
  }

  @override
  Future<void> configurePeriodicRescan(BackgroundSyncSettings settings) async {
    final enabled = settings.rescanInterval.isEnabled;
    _periodicEnabled = enabled;
    final intervalSeconds = (settings.rescanInterval.minutes * 60).clamp(900, 86400);
    try {
      await _channel.invokeMethod<void>('configurePeriodicSync', {
        'enabled': enabled,
        'intervalSeconds': intervalSeconds,
        'requiresExternalPower': settings.requireCharging,
      });
    } on MissingPluginException {
      // Expected in VM tests without iOS host channel.
    } catch (e) {
      Log.d('Apple BGProcessingTask scheduling skipped: $e');
    }
  }

  @override
  Future<void> cancelPeriodicRescan() async {
    _periodicEnabled = false;
    try {
      await _channel.invokeMethod<void>('configurePeriodicSync', {'enabled': false});
    } on MissingPluginException {
      // Expected in VM tests.
    } catch (e) {
      Log.d('Apple BGProcessingTask cancel skipped: $e');
    }
  }

  @override
  Future<void> triggerImmediateRescan({String reason = 'manual'}) async {
    if (_disposed || _triggerController.isClosed) return;
    _triggerController.add(BackgroundRescanTrigger(reason: reason, triggeredAt: DateTime.now().toUtc()));
  }

  @override
  Future<void> startForegroundTask(BackgroundTaskDescriptor task) async {
    _activeTasks[task.taskId] = task;
    _emitTasks();
    try {
      await _channel.invokeMethod<void>('beginBackgroundTask', {
        'taskId': task.taskId,
        'title': task.title,
        'detail': task.detail,
        'processedItems': task.progress,
        'totalItems': task.maxProgress,
      });
    } on MissingPluginException {
      // Ignore in headless tests.
    } catch (e) {
      Log.d('Apple beginBackgroundTask skipped: $e');
    }
  }

  @override
  Future<void> updateForegroundTask(BackgroundTaskDescriptor task) async {
    _activeTasks[task.taskId] = task;
    _emitTasks();
    try {
      await _channel.invokeMethod<void>('updateBackgroundTask', {
        'taskId': task.taskId,
        'title': task.title,
        'detail': task.detail,
        'processedItems': task.progress,
        'totalItems': task.maxProgress,
      });
    } on MissingPluginException {
      // Ignore in headless tests.
    } catch (_) {}
  }

  @override
  Future<void> finishForegroundTask(String taskId, {String? completionMessage}) async {
    _activeTasks.remove(taskId);
    _emitTasks();
    try {
      await _channel.invokeMethod<void>('endBackgroundTask', {'taskId': taskId});
    } on MissingPluginException {
      // Ignore in headless tests.
    } catch (_) {}
  }

  @override
  Future<void> requestTaskCancellation(String taskId) async {
    if (!_disposed && !_cancelController.isClosed) {
      _cancelController.add(taskId);
    }
    await finishForegroundTask(taskId);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _channel.setMethodCallHandler(null);
    _activeTasks.clear();
    if (!_triggerController.isClosed) await _triggerController.close();
    if (!_cancelController.isClosed) await _cancelController.close();
    if (!_tasksController.isClosed) await _tasksController.close();
  }
}

/// macOS & iOS/iPadOS implementation of [INotificationService] backed by
/// Apple's `UNUserNotificationCenter`.
class AppleNotificationService implements INotificationService {
  final MethodChannel _channel;
  final bool _isIos;

  AppleNotificationService({MethodChannel? channel, bool? isIosOverride})
    : _channel = channel ?? const MethodChannel(kAppleNotificationsChannelName),
      _isIos = isIosOverride ?? isIOS;

  @override
  String get backendName => _isIos ? 'iOS UserNotifications' : 'macOS UserNotifications';

  @override
  Future<NotificationPermissionStatus> checkPermission() async {
    try {
      final status = await _channel.invokeMethod<String>('checkPermission');
      return switch (status) {
        'granted' => NotificationPermissionStatus.granted,
        'denied' || 'permanentlyDenied' => NotificationPermissionStatus.denied,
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
      return await _channel.invokeMethod<bool>('requestPermission') ?? false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> showNotification(AppNotification notification) async {
    try {
      await _channel.invokeMethod<void>('showNotification', {
        'id': notification.id,
        'channel': notification.channel.name,
        'title': notification.title,
        'body': notification.body,
      });
    } on MissingPluginException {
      // Ignore in VM tests.
    } catch (e) {
      Log.d('Apple local notification skipped: $e');
    }
  }

  @override
  Future<void> showProgress(AppNotification notification) async {
    if (notification.ongoing) return;
    await showNotification(notification);
  }

  @override
  Future<void> cancelNotification(int id) async {
    try {
      await _channel.invokeMethod<void>('cancelNotification', {'id': id});
    } on MissingPluginException {
      // Ignore in VM tests.
    } catch (_) {}
  }

  @override
  Future<void> cancelAll() async {
    try {
      await _channel.invokeMethod<void>('cancelAll');
    } on MissingPluginException {
      // Ignore in VM tests.
    } catch (_) {}
  }

  @override
  Future<void> dispose() async {}
}
