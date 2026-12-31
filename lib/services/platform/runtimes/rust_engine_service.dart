import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:folio_agent/services/logging/secret_redactor.dart';
import 'package:folio_rust/folio_rust.dart';

/// Translates a native [RustFfiException] into FolioAgent's typed domain exception
/// hierarchy (`lib/domain/errors.dart`).
Object translateRustError(RustFfiException error) {
  return switch (error.code) {
    RustErrorCode.storageAccess => StorageAccessException(error.message, locator: error.locator, cause: error),
    RustErrorCode.documentParse ||
    RustErrorCode.zipBombOrSecurity => DocumentParseException(error.message, locator: error.locator, format: error.format, cause: error),
    RustErrorCode.ocr => OcrException(error.message, cause: error),
    RustErrorCode.modelCompatibility => ModelCompatibilityException(
      error.message,
      modelId: error.modelId,
      architecture: error.architecture,
    ),
    RustErrorCode.insufficientMemory => InsufficientMemoryException(
      error.message,
      requiredBytes: error.requiredBytes,
      availableBytes: error.availableBytes,
    ),
    RustErrorCode.powerConstraint => PowerConstraintException(error.message, operationName: error.operationName ?? 'Rust engine task'),
    RustErrorCode.cancelled => UserFacingException(error.message),
    RustErrorCode.invalidArgument => ArgumentError(error.message),
    RustErrorCode.internalPanic || RustErrorCode.unknown || RustErrorCode.ok => StateError(error.message),
  };
}

/// Application-layer bridge to `packages/folio_rust` managing runtime feature
/// flags, thread caps, memory-pressure trimming, and diagnostic probes.
class RustEngineService {
  RustEngineConfig _config;
  final String? _overrideLibraryPath;
  FolioRustEngine? _engine;
  FolioRustFs? _fs;
  FolioRustExtract? _extract;
  FolioRustSearch? _search;
  FolioRustVision? _vision;
  FolioRustAnalytics? _analytics;
  String? _loadError;
  bool _probed = false;

  RustEngineService({RustEngineConfig config = const RustEngineConfig(), String? overrideLibraryPath})
    : _config = config,
      _overrideLibraryPath = overrideLibraryPath;

  RustEngineConfig get config => _config;

  void updateConfig(RustEngineConfig next) {
    _config = next;
    if (!_config.effectiveAnalytics) {
      SecretRedactor.bindNativeRedactor(null);
    }
  }

  /// Lazily loads and caches the underlying [FolioRustEngine], returning `null`
  /// when disabled via [RustEngineConfig.enableNativeEngine] or unavailable on host.
  FolioRustEngine? get engine {
    if (!_config.enableNativeEngine) return null;
    if (!_probed) {
      _probed = true;
      _engine = FolioRustEngine.tryLoad(overridePath: _overrideLibraryPath);
      _loadError = FolioRustEngine.lastLoadError;
      if (_engine == null && _loadError != null) {
        Log.w('Rust engine unavailable; falling back to pure-Dart paths: $_loadError');
      }
    }
    return _engine;
  }

  bool get isAvailable => engine != null;

  bool get useRustFs => _config.effectiveFs && isAvailable;
  bool get useRustExtract => _config.effectiveExtract && isAvailable;
  bool get useRustSearch => _config.effectiveSearch && isAvailable;
  bool get useRustVision => _config.effectiveVision && isAvailable;
  bool get useRustAnalytics => _config.effectiveAnalytics && isAvailable;

  /// Returns the native [FolioRustFs] bindings when enabled and loaded, else `null`.
  FolioRustFs? get fs {
    if (!useRustFs) return null;
    final active = engine;
    if (active == null) return null;
    return _fs ??= FolioRustFs(active);
  }

  /// Returns the native [FolioRustExtract] bindings when enabled and loaded, else `null`.
  FolioRustExtract? get extract {
    if (!useRustExtract) return null;
    final active = engine;
    if (active == null) return null;
    return _extract ??= FolioRustExtract(active);
  }

  /// Returns the native [FolioRustSearch] bindings when enabled and loaded, else `null`.
  FolioRustSearch? get search {
    if (!useRustSearch) return null;
    final active = engine;
    if (active == null) return null;
    return _search ??= FolioRustSearch(active);
  }

  /// Returns the native [FolioRustVision] bindings when enabled and loaded, else `null`.
  FolioRustVision? get vision {
    if (!useRustVision) return null;
    final active = engine;
    if (active == null) return null;
    return _vision ??= FolioRustVision(active);
  }

  /// Returns the native [FolioRustAnalytics] bindings when enabled and loaded, else `null`.
  FolioRustAnalytics? get analytics {
    if (!useRustAnalytics) return null;
    final active = engine;
    if (active == null) return null;
    final bound = _analytics ??= FolioRustAnalytics(active);
    SecretRedactor.bindNativeRedactor(bound.redactSecrets);
    return bound;
  }

  /// Returns a live [RustEngineHealth] snapshot for Settings -> About and diagnostics.
  RustEngineHealth probeHealth() {
    if (!_config.enableNativeEngine) {
      return RustEngineHealth(isAvailable: false, pingOk: false, config: _config);
    }
    final active = engine;
    if (active == null) {
      return RustEngineHealth(isAvailable: false, pingOk: false, config: _config, loadError: _loadError);
    }
    try {
      final pingOk = active.ping() >= 1;
      final info = active.getEngineInfo();
      return RustEngineHealth(isAvailable: true, pingOk: pingOk, info: info, config: _config);
    } on RustFfiException catch (e) {
      return RustEngineHealth(isAvailable: false, pingOk: false, config: _config, loadError: e.message);
    } catch (e) {
      return RustEngineHealth(isAvailable: false, pingOk: false, config: _config, loadError: '$e');
    }
  }

  /// Dynamically caps the Rust `rayon` worker pool (`1..64`) to obey `PowerGuardEvaluator`.
  void setRayonThreads(int maxThreads) {
    final active = engine;
    if (active == null) return;
    try {
      active.setRayonThreads(maxThreads.clamp(1, 64));
    } on RustFfiException catch (e) {
      Log.w('Failed to update Rust rayon thread cap ($maxThreads): ${e.message}');
    } catch (e) {
      Log.w('Failed to update Rust rayon thread cap ($maxThreads): $e');
    }
  }

  /// Invokes native memory-pressure cleanup hooks (`App.didHaveMemoryPressure` / lifecycle pause).
  void trimMemory(RustMemoryPressureLevel level) {
    final active = engine;
    if (active == null) return;
    try {
      active.trimMemory(level);
    } on RustFfiException catch (e) {
      Log.w('Failed to trim Rust engine memory (${level.name}): ${e.message}');
    } catch (e) {
      Log.w('Failed to trim Rust engine memory (${level.name}): $e');
    }
  }

  /// Runs a synchronous native call, converting [RustFfiException] into domain errors.
  T runGuarded<T>(T Function(FolioRustEngine engine) action) {
    final active = engine;
    if (active == null) {
      throw StateError('Rust engine is not available (${_loadError ?? 'disabled'})');
    }
    try {
      return action(active);
    } on RustFfiException catch (e) {
      throw translateRustError(e);
    }
  }
}
