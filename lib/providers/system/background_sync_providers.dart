import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/services/platform/common/shared_preferences_service.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/domain/platform_info.dart';
import 'package:folio_agent/providers/core/core_providers.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/library/indexing_providers.dart';
import 'package:folio_agent/providers/ai/model_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/services/indexing/indexing_pipeline.dart' show IndexingPowerGuardCheck;
import 'package:folio_agent/services/indexing/live_library_sync_service.dart';

/// Persisted background sync, watcher, concurrency, and notification
/// settings.
class BackgroundSyncSettingsNotifier extends Notifier<BackgroundSyncSettings> {
  static const String storageKey = 'background_sync_settings_v1';

  bool _mutatedLocally = false;
  Future<BackgroundSyncSettings>? _loadFuture;

  @override
  BackgroundSyncSettings build() {
    _mutatedLocally = false;
    _loadFuture = _load();
    return const BackgroundSyncSettings();
  }

  /// Waits for persisted settings to finish loading from storage before
  /// returning the active [BackgroundSyncSettings].
  ///
  /// Prevents startup callers (such as `App._startBackgroundSync`) from
  /// transiently applying default settings (`rescanInterval = off`) and
  /// cancelling persisted OS periodic schedules before real settings load.
  Future<BackgroundSyncSettings> ensureLoaded() async {
    final pending = _loadFuture;
    if (pending != null) {
      await pending;
    }
    return ref.mounted ? state : const BackgroundSyncSettings();
  }

  SharedPreferencesService get _prefs => ref.read(sharedPreferencesServiceProvider);

  Future<BackgroundSyncSettings> _load() async {
    try {
      final raw = await _prefs.getData(storageKey);
      if (!ref.mounted) return const BackgroundSyncSettings();
      if (_mutatedLocally || raw == null || raw.trim().isEmpty) return state;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        final parsed = BackgroundSyncSettings.fromJson(decoded);
        state = parsed;
        await _pushToLiveSync(parsed);
        return parsed;
      }
    } catch (_) {
      // Keep safe defaults when preferences are unavailable (e.g. isolated unit tests).
    }
    return ref.mounted ? state : const BackgroundSyncSettings();
  }

  Future<void> applyAll(BackgroundSyncSettings next) async {
    _mutatedLocally = true;
    state = next;
    try {
      await _prefs.saveData(storageKey, jsonEncode(next.toJson()));
    } catch (_) {}
    await _pushToLiveSync(next);
  }

  Future<void> setLiveWatchingEnabled(bool enabled) => applyAll(state.copyWith(liveWatchingEnabled: enabled));

  Future<void> setRescanInterval(BackgroundRescanInterval interval) => applyAll(state.copyWith(rescanInterval: interval));

  Future<void> setRequireCharging(bool requireCharging) => applyAll(state.copyWith(requireCharging: requireCharging));

  Future<void> setRequireBatteryNotLow(bool requireBatteryNotLow) => applyAll(state.copyWith(requireBatteryNotLow: requireBatteryNotLow));

  Future<void> setDesktopIndexingConcurrency(int workers) => applyAll(state.copyWith(desktopIndexingConcurrency: workers.clamp(1, 8)));

  Future<void> setNotificationsEnabled(bool enabled) => applyAll(state.copyWith(notificationsEnabled: enabled));

  Future<void> setPowerPolicy(PowerGuardPolicy policy) => applyAll(state.copyWith(powerPolicy: policy));

  Future<void> setPauseIndexingOnLowBattery(bool enabled) => setPowerPolicy(state.powerPolicy.copyWith(pauseIndexingOnLowBattery: enabled));

  Future<void> setPauseIndexingInPowerSaveMode(bool enabled) =>
      setPowerPolicy(state.powerPolicy.copyWith(pauseIndexingInPowerSaveMode: enabled));

  Future<void> setGuardLocalModels(bool enabled) =>
      setPowerPolicy(state.powerPolicy.copyWith(guardLocalModelsOnLowBattery: enabled, guardLocalModelsInPowerSaveMode: enabled));

  Future<void> setLowBatteryThresholdPercent(int percent) =>
      setPowerPolicy(state.powerPolicy.copyWith(lowBatteryThresholdPercent: percent.clamp(10, 40)));

  Future<void> setReduceConcurrencyOnBattery(bool enabled) =>
      setPowerPolicy(state.powerPolicy.copyWith(reduceConcurrencyOnBattery: enabled));

  Future<void> _pushToLiveSync(BackgroundSyncSettings next) async {
    try {
      await ref.read(liveLibrarySyncServiceProvider).applySettings(next);
    } catch (_) {}
  }
}

final backgroundSyncSettingsProvider = NotifierProvider<BackgroundSyncSettingsNotifier, BackgroundSyncSettings>(
  BackgroundSyncSettingsNotifier.new,
);

/// Live host battery / Power Saver snapshot (emits immediately, then on every change).
final batteryPowerStateProvider = StreamProvider<BatteryPowerState>((ref) async* {
  final monitor = ref.watch(powerMonitorProvider);
  yield monitor.currentState;
  try {
    yield await monitor.refreshState();
  } catch (_) {}
  yield* monitor.stateStream;
});

/// Returns a recent power snapshot, refreshing the OS probe when the cached one is stale.
Future<BatteryPowerState> freshPowerState(IPowerMonitor monitor) async {
  final cached = monitor.currentState;
  final age = DateTime.now().toUtc().difference(cached.sampledAt);
  if (cached.powerSource != PowerSource.unknown && age < const Duration(seconds: 10)) return cached;
  try {
    return await monitor.refreshState();
  } catch (_) {
    return cached;
  }
}

/// Indexing power guard consumed by [IndexingPipeline] (pause on low battery / Power Saver).
final indexingPowerGuardProvider = Provider<IndexingPowerGuardCheck>((ref) {
  final monitor = ref.watch(powerMonitorProvider);
  return ({required int requestedConcurrency, required bool bypassPowerGuard}) async {
    if (bypassPowerGuard) return const PowerGuardDecision.allow();
    final policy = ref.read(backgroundSyncSettingsProvider).powerPolicy;
    final state = await freshPowerState(monitor);
    return PowerGuardEvaluator.evaluateIndexing(state: state, policy: policy, requestedConcurrency: requestedConcurrency);
  };
});

/// Embedding queue power guard (pause between batches on low battery / Power Saver).
final embeddingPowerGuardProvider = Provider<FutureOr<PowerGuardDecision> Function({required bool bypassPowerGuard})>((ref) {
  final monitor = ref.watch(powerMonitorProvider);
  return ({required bool bypassPowerGuard}) async {
    if (bypassPowerGuard) return const PowerGuardDecision.allow();
    final policy = ref.read(backgroundSyncSettingsProvider).powerPolicy;
    final state = await freshPowerState(monitor);
    return PowerGuardEvaluator.evaluateIndexing(state: state, policy: policy, requestedConcurrency: 1);
  };
});

/// Checks whether running a local AI model should be confirmed by the user.
///
/// Throws [PowerConstraintException] when constrained and [bypass] is false.
Future<void> assertLocalModelPowerAllowed(Ref ref, {required String operationName, bool bypass = false}) async {
  if (bypass) return;
  final policy = ref.read(backgroundSyncSettingsProvider).powerPolicy;
  final state = await freshPowerState(ref.read(powerMonitorProvider));
  final decision = PowerGuardEvaluator.evaluateModelExecution(state: state, policy: policy, operationName: operationName);
  if (decision.isBlocked) {
    throw PowerConstraintException(
      decision.reason ?? 'Battery is low.',
      operationName: operationName,
      batteryPercent: state.batteryPercent,
      isPowerSaveMode: state.isPowerSaveMode,
      isCharging: state.isCharging,
    );
  }
}

/// Orchestrates real-time directory watching, scheduled rescans, Android
/// foreground sync tasks, and long-operation OS notifications.
final liveLibrarySyncServiceProvider = Provider<LiveLibrarySyncService>((ref) {
  final service = LiveLibrarySyncService(
    folderRepository: ref.watch(folderRepositoryProvider),
    indexingPipeline: ref.watch(indexingPipelineProvider),
    fileWatcher: ref.watch(fileWatcherProvider),
    backgroundRunner: ref.watch(backgroundJobRunnerProvider),
    notifications: ref.watch(notificationServiceProvider),
    isDesktop: isDesktop,
    powerMonitor: ref.watch(powerMonitorProvider),
    embeddingQueue: ref.watch(embeddingQueueServiceProvider),
  );
  ref.onDispose(() {
    unawaited(service.dispose());
  });
  return service;
});

/// Live watcher status snapshot across all watched folders (including Linux `inotify` warnings).
final fileWatchSnapshotProvider = StreamProvider<FileWatchSnapshot>((ref) async* {
  final watcher = ref.watch(fileWatcherProvider);
  yield watcher.currentSnapshot;
  yield* watcher.snapshots;
});

/// Platform capabilities of the active [IBackgroundJobRunner].
final backgroundRunnerCapabilitiesProvider = FutureProvider<BackgroundRunnerCapabilities>((ref) {
  return ref.watch(backgroundJobRunnerProvider).getCapabilities();
});

/// Live list of all currently active monitored background tasks across
/// indexing, embedding, AI generation, and model downloads.
final activeBackgroundTasksProvider = StreamProvider<List<BackgroundTaskDescriptor>>((ref) async* {
  final runner = ref.watch(backgroundJobRunnerProvider);
  yield runner.activeTasks;
  yield* runner.activeTasksStream;
});

/// Tracks whether the FolioAgent window/activity is currently foregrounded.
class AppInForegroundNotifier extends Notifier<bool> {
  @override
  bool build() => true;

  void setForeground(bool inForeground) {
    if (state != inForeground) {
      state = inForeground;
    }
  }
}

final appInForegroundProvider = NotifierProvider<AppInForegroundNotifier, bool>(AppInForegroundNotifier.new);

/// Monotonically increasing signal bumped by `Ctrl/Cmd+K` so [SearchScreen] focuses its query input.
class SearchFocusRequestNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void requestFocus() {
    state = state + 1;
  }
}

final searchFocusRequestProvider = NotifierProvider<SearchFocusRequestNotifier, int>(SearchFocusRequestNotifier.new);

/// Monotonically increasing signal bumped by `Ctrl/Cmd+N` so [AiAssistantScreen] starts a fresh conversation.
class NewChatRequestNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void requestNewChat() {
    state = state + 1;
  }
}

final newChatRequestProvider = NotifierProvider<NewChatRequestNotifier, int>(NewChatRequestNotifier.new);
