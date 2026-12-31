import 'package:shared_preferences/shared_preferences.dart';

/// Persistent crash-sentinel & CPU safe-mode flag store for native GPU
/// acceleration rollback if a native GPU backend crashes during initialization.
///
/// Before attempting native GPU layer offloading, the runtime persists an
/// `inProgress` sentinel. If the process terminates natively inside a buggy
/// Vulkan/CUDA driver, the next launch detects the leftover sentinel and forces
/// CPU-only safe mode automatically with a user-visible warning.
abstract interface class IGpuSafeModeStore {
  Future<bool> isSafeModeCpuOnly();

  Future<String?> getSafeModeReason();

  /// Checks whether a previous GPU init crashed uncleanly. If so, enables
  /// CPU-only safe mode, clears the in-progress sentinel, and returns the
  /// human-readable warning message to show the user.
  Future<String?> consumeUncleanCrashIfAny();

  /// Persists the pre-init crash sentinel immediately before GPU model loading.
  Future<void> markGpuInitStarted();

  /// Clears the pre-init crash sentinel immediately after GPU model load succeeds.
  Future<void> markGpuInitCompleted();

  /// Persists CPU-only safe mode after a caught GPU initialization error.
  Future<void> enableSafeModeCpuOnly(String reason);

  /// Explicitly re-enables GPU probing on user request (e.g. after a driver update).
  Future<void> clearSafeMode();
}

class SharedPreferencesGpuSafeModeStore implements IGpuSafeModeStore {
  static const String _inProgressKey = 'local_llm_gpu_init_in_progress';
  static const String _safeModeKey = 'local_llm_gpu_safe_mode_cpu_only';
  static const String _reasonKey = 'local_llm_gpu_safe_mode_reason';

  const SharedPreferencesGpuSafeModeStore();

  @override
  Future<bool> isSafeModeCpuOnly() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_safeModeKey) ?? false;
  }

  @override
  Future<String?> getSafeModeReason() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_reasonKey);
  }

  @override
  Future<String?> consumeUncleanCrashIfAny() async {
    final prefs = await SharedPreferences.getInstance();
    final crashed = prefs.getBool(_inProgressKey) ?? false;
    if (!crashed) return null;
    const reason = 'Previous GPU acceleration initialization terminated unexpectedly. Switched automatically to CPU safe mode.';
    await prefs.setBool(_inProgressKey, false);
    await prefs.setBool(_safeModeKey, true);
    await prefs.setString(_reasonKey, reason);
    return reason;
  }

  @override
  Future<void> markGpuInitStarted() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_inProgressKey, true);
  }

  @override
  Future<void> markGpuInitCompleted() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_inProgressKey, false);
  }

  @override
  Future<void> enableSafeModeCpuOnly(String reason) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_inProgressKey, false);
    await prefs.setBool(_safeModeKey, true);
    await prefs.setString(_reasonKey, reason);
  }

  @override
  Future<void> clearSafeMode() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_inProgressKey, false);
    await prefs.setBool(_safeModeKey, false);
    await prefs.remove(_reasonKey);
  }
}

/// Lightweight in-memory [IGpuSafeModeStore] for deterministic unit & widget tests.
class InMemoryGpuSafeModeStore implements IGpuSafeModeStore {
  bool gpuInitInProgress;
  bool safeModeCpuOnly;
  String? reason;

  InMemoryGpuSafeModeStore({this.gpuInitInProgress = false, this.safeModeCpuOnly = false, this.reason});

  @override
  Future<bool> isSafeModeCpuOnly() async => safeModeCpuOnly;

  @override
  Future<String?> getSafeModeReason() async => reason;

  @override
  Future<String?> consumeUncleanCrashIfAny() async {
    if (!gpuInitInProgress) return null;
    gpuInitInProgress = false;
    safeModeCpuOnly = true;
    reason = 'Previous GPU acceleration initialization terminated unexpectedly. Switched automatically to CPU safe mode.';
    return reason;
  }

  @override
  Future<void> markGpuInitStarted() async => gpuInitInProgress = true;

  @override
  Future<void> markGpuInitCompleted() async => gpuInitInProgress = false;

  @override
  Future<void> enableSafeModeCpuOnly(String newReason) async {
    gpuInitInProgress = false;
    safeModeCpuOnly = true;
    reason = newReason;
  }

  @override
  Future<void> clearSafeMode() async {
    gpuInitInProgress = false;
    safeModeCpuOnly = false;
    reason = null;
  }
}
