import 'package:folio_agent/services/platform/common/shared_preferences_service.dart';
import 'package:folio_agent/client/dio_client.dart';
import 'package:folio_agent/domain/common/app_version_info.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:folio_agent/services/logging/production_error_logger.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

final dioClientProvider = Provider<DioClient>((ref) => DioClient());

final sharedPreferencesServiceProvider = Provider<SharedPreferencesService>((ref) => SharedPreferencesService());

final productionErrorLoggerProvider = Provider<ErrorLogStore>((ref) => ProductionErrorLogger());

/// Persisted release-mode gate controlling whether `/debug-logs` and the
/// Settings -> Backup & Diagnostics log viewer entry are accessible outside
/// `kDebugMode` (defaults to `false` in release builds).
class DiagnosticLogsEnabledNotifier extends Notifier<bool> {
  static const String storageKey = 'diagnostic_logs_viewer_enabled_v1';

  bool _mutatedLocally = false;
  Future<bool>? _loadFuture;

  @override
  bool build() {
    _mutatedLocally = false;
    _loadFuture = _load();
    return false;
  }

  Future<bool> ensureLoaded() async {
    final pending = _loadFuture;
    if (pending != null) {
      await pending;
    }
    return ref.mounted ? state : false;
  }

  Future<bool> _load() async {
    try {
      final saved = await ref.read(sharedPreferencesServiceProvider).getBool(storageKey);
      if (!ref.mounted) return false;
      if (!_mutatedLocally && saved != null) {
        state = saved;
      }
    } catch (_) {
      // Fail closed (disabled) if preferences are unavailable.
    }
    return ref.mounted ? state : false;
  }

  Future<void> setEnabled(bool enabled) async {
    _mutatedLocally = true;
    state = enabled;
    try {
      await ref.read(sharedPreferencesServiceProvider).saveBool(storageKey, enabled);
    } catch (_) {}
  }
}

final diagnosticLogsEnabledProvider = NotifierProvider<DiagnosticLogsEnabledNotifier, bool>(DiagnosticLogsEnabledNotifier.new);

/// Loads the installed application's version and build number from platform
/// package metadata (`pubspec.yaml`). Falls back gracefully to
/// [AppVersionInfo.unknown] when platform channels are unavailable.
final appVersionInfoProvider = FutureProvider<AppVersionInfo>((ref) async {
  try {
    final info = await PackageInfo.fromPlatform();
    return AppVersionInfo(
      appName: info.appName.trim().isNotEmpty ? info.appName.trim() : 'FolioAgent',
      packageName: info.packageName,
      version: info.version,
      buildNumber: info.buildNumber,
    );
  } catch (e) {
    Log.d('App version metadata unavailable: $e');
    return AppVersionInfo.unknown;
  }
});
