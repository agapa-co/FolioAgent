import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/services/platform/common/shared_preferences_service.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/model_role.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/domain/platform_info.dart';
import 'package:folio_agent/providers/system/background_sync_providers.dart';
import 'package:folio_agent/providers/core/core_providers.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/ai/model_providers.dart';
import 'package:folio_agent/services/indexing/folder_discovery_service.dart';
import 'package:folio_agent/services/indexing/document_removal_service.dart';
import 'package:folio_agent/services/models/inspectors/gguf_inspector.dart';
import 'package:folio_agent/services/models/inspectors/litert_lm_inspector.dart';
import 'package:folio_agent/services/models/managers/ocr_language_pack_manager.dart';
import 'package:folio_agent/services/platform/android/android_background_sync.dart';
import 'package:folio_agent/services/platform/android/android_ocr_engine.dart';
import 'package:folio_agent/services/platform/android/android_saf_adapter.dart';
import 'package:folio_agent/services/platform/common/app_temp_directory.dart';
import 'package:folio_agent/services/platform/apple/apple.dart';
import 'package:folio_agent/services/platform/desktop/desktop_background_job_runner.dart';
import 'package:folio_agent/services/platform/desktop/desktop_document_opener.dart';
import 'package:folio_agent/services/platform/desktop/desktop_drop_service.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_watcher.dart';
import 'package:folio_agent/services/platform/desktop/desktop_notification_service.dart';
import 'package:folio_agent/services/platform/desktop/desktop_pickers.dart';
import 'package:folio_agent/services/platform/common/flutter_secure_storage_adapter.dart';
import 'package:folio_agent/services/platform/android/android_hardware_detector.dart';
import 'package:folio_agent/services/platform/desktop/desktop_hardware_detector.dart';
import 'package:folio_agent/services/platform/runtimes/llama/gpu_safe_mode_store.dart';
import 'package:folio_agent/services/platform/runtimes/llama/llamadart_local_runtime.dart';
import 'package:folio_agent/services/platform/runtimes/llama/windows_cuda_pack_manager.dart';
import 'package:folio_agent/services/platform/ocr/composite_ocr_engine.dart';
import 'package:folio_agent/services/platform/ocr/ocria_nano_ocr_engine.dart';
import 'package:folio_agent/services/platform/ocr/tesseract_ocr_engine.dart';
import 'package:folio_agent/services/platform/ocr/vlm_gguf_ocr_engine.dart';
import 'package:folio_agent/services/platform/ocr/windows_ocr_engine.dart';
import 'package:folio_agent/services/platform/runtimes/flutter_onnx_runtime_backend.dart';
import 'package:folio_agent/services/platform/runtimes/pdfium_document_renderer.dart';
import 'package:folio_agent/services/platform/common/portable_mode_service.dart';
import 'package:folio_agent/services/platform/android/android_power_monitor.dart';
import 'package:folio_agent/services/platform/desktop/desktop_power_monitor.dart';
import 'package:folio_agent/services/platform/desktop/tray_hotkey_service.dart';
import 'package:folio_agent/services/platform/runtimes/rust_engine_service.dart';
import 'package:folio_rust/folio_rust.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// App-managed model storage root directory provider (portable-mode aware & overridable in tests).
final modelStorageRootProvider = Provider<Future<Directory> Function()>((ref) {
  final portable = ref.watch(portableModeConfigProvider);
  if (portable.isPortable && portable.modelsDirectory != null) {
    return () async {
      await portable.modelsDirectory!.create(recursive: true);
      return portable.modelsDirectory!;
    };
  }
  return getApplicationSupportDirectory;
});

/// Platform-dispatched folder picker (`IFolderPicker`).
final folderPickerProvider = Provider<IFolderPicker>((ref) {
  if (isAndroid) return AndroidSafFolderPicker();
  if (isMacOS || isIOS) return AppleSecurityScopedFolderPicker();
  return const DesktopFolderPicker();
});

/// Platform-dispatched file picker (`IFilePicker`).
final filePickerProvider = Provider<IFilePicker>((ref) {
  if (isAndroid) return AndroidSafFilePicker();
  if (isMacOS || isIOS) return AppleSecurityScopedFilePicker();
  return const DesktopFilePicker();
});

/// Platform-dispatched filesystem adapter (`IFileSystemAdapter`).
final fileSystemAdapterProvider = Provider<IFileSystemAdapter>((ref) {
  if (isAndroid) return AndroidSafFileSystemAdapter();
  if (isMacOS || isIOS) {
    return AppleSecurityScopedFileSystemAdapter(rustEngine: ref.watch(rustEngineServiceProvider));
  }
  return DesktopFileSystemAdapter(caseSensitiveExclusions: isLinux, rustEngine: ref.watch(rustEngineServiceProvider));
});

/// Platform-dispatched destructive file deleter (`IFileDeleter`) backed by the active filesystem adapter.
final fileDeleterProvider = Provider<IFileDeleter?>((ref) {
  final fs = ref.watch(fileSystemAdapterProvider);
  return fs is IFileDeleter ? fs as IFileDeleter : null;
});

/// Platform-dispatched external document opener (`IDocumentOpener`).
final documentOpenerProvider = Provider<IDocumentOpener>((ref) {
  if (isAndroid) return AndroidSafDocumentOpener();
  if (isMacOS || isIOS) return AppleDocumentOpener();
  return const DesktopDocumentOpener();
});

/// Platform-dispatched native document renderer (`IDocumentRenderer`, PDFium).
final documentRendererProvider = Provider<IDocumentRenderer>((ref) {
  return const PdfiumDocumentRenderer();
});

/// Shared mutable holder for the active [OcrEnginePreference], updated by
/// `OcrSettingsNotifier` without creating circular provider imports.
class OcrEnginePreferenceHolder {
  OcrEnginePreference value = OcrEnginePreference.auto;
}

final ocrEnginePreferenceHolderProvider = Provider<OcrEnginePreferenceHolder>((ref) => OcrEnginePreferenceHolder());

/// Platform-dispatched 100% offline OCR engine (`IOcrEngine`).
///
/// Composes the in-app neural `OCRia-nano` ONNX engine (when installed by the user
/// in Models -> OCR) with platform-native OCR / Tesseract fallback, automatically
/// reading app-managed `.traineddata` packs alongside system OCR packs.
final ocrEngineProvider = Provider<IOcrEngine>((ref) {
  final storageRootProvider = ref.watch(modelStorageRootProvider);
  final preferenceHolder = ref.watch(ocrEnginePreferenceHolderProvider);

  Future<Directory?> managedTessdataProvider() async {
    try {
      final root = await storageRootProvider();
      final dir = Directory(p.join(root.path, 'models', 'ocr', 'tessdata'));
      return await dir.exists() ? dir : null;
    } catch (_) {
      return null;
    }
  }

  Future<Directory?> ocriaBundleDirProvider() async {
    try {
      final root = await storageRootProvider();
      final dir = Directory(p.join(root.path, 'models', 'ocr', 'ocria-nano'));
      return await dir.exists() ? dir : null;
    } catch (_) {
      return null;
    }
  }

  final modelRepo = ref.watch(modelRepositoryProvider);

  Future<Map<String, String>> externalTrainedDataPathsProvider() async {
    try {
      final root = await storageRootProvider();
      final managedRoot = p.normalize(p.join(root.path, 'models', 'ocr', 'tessdata'));
      final registered = await modelRepo.getModels(role: ModelRole.ocr);
      final map = <String, String>{};
      for (final asset in registered) {
        if (asset.format != ModelFormat.traineddata || asset.isAndroidSafModel) continue;
        if (p.isWithin(managedRoot, p.normalize(asset.modelPath))) continue;
        if (await File(asset.modelPath).exists()) {
          map[OcrLanguagePackManager.languageCodeForAsset(asset)] = asset.modelPath;
        }
      }
      return map;
    } catch (_) {
      return const {};
    }
  }

  final IOcrEngine platformEngine;
  if (isAndroid) {
    platformEngine = AndroidOcrEngine(managedTessdataDirProvider: managedTessdataProvider);
  } else if (isMacOS) {
    platformEngine = FallbackOcrEngine(
      primary: AppleVisionOcrEngine(platformLabel: 'macOS Vision OCR'),
      fallback: TesseractOcrEngine(
        managedTessdataDirProvider: managedTessdataProvider,
        externalTrainedDataPathsProvider: externalTrainedDataPathsProvider,
      ),
    );
  } else if (isIOS) {
    platformEngine = AppleVisionOcrEngine(platformLabel: 'iOS Vision OCR');
  } else if (isWindows) {
    platformEngine = FallbackOcrEngine(
      primary: WindowsOcrEngine(),
      fallback: TesseractOcrEngine(
        managedTessdataDirProvider: managedTessdataProvider,
        externalTrainedDataPathsProvider: externalTrainedDataPathsProvider,
      ),
    );
  } else {
    platformEngine = TesseractOcrEngine(
      managedTessdataDirProvider: managedTessdataProvider,
      externalTrainedDataPathsProvider: externalTrainedDataPathsProvider,
    );
  }

  final isMobileHost = isAndroid || isIOS;
  final ocriaEngine = OcriaNanoOcrEngine(
    backend: FlutterOnnxRuntimeBackend(),
    bundleDirProvider: ocriaBundleDirProvider,
    intraOpThreads: isMobileHost ? 2 : 4,
  );

  final vlmOcrEngine = VlmGgufOcrEngine(
    modelRepository: modelRepo,
    gpuSafeModeStore: ref.watch(gpuSafeModeStoreProvider),
    threads: isMobileHost ? 2 : 4,
  );

  final engine = CompositeOcrEngine(
    vlmOcrEngine: vlmOcrEngine,
    ocriaEngine: ocriaEngine,
    platformEngine: platformEngine,
    preferenceProvider: () => preferenceHolder.value,
  );
  ref.onDispose(() {
    unawaited(engine.dispose());
  });
  return engine;
});

/// Platform-dispatched OS-native encrypted credential storage (`ISecureStorage`).
///
/// Lazy by design: creates the adapter without touching OS keyrings until a user
/// explicitly configures or invokes a provider with credentials.
final secureStorageProvider = Provider<ISecureStorage>((ref) {
  return FlutterSecureStorageAdapter();
});

/// Platform-dispatched native hardware capability inspector (`IHardwareDetector`).
final hardwareDetectorProvider = Provider<IHardwareDetector>((ref) {
  Future<List<String>> probeOnnxProviders() => FlutterOnnxRuntimeBackend().getAvailableExecutionProviders();
  if (isAndroid) {
    return AndroidHardwareDetector(probeOnnxProviders: probeOnnxProviders);
  }
  if (isMacOS || isIOS) {
    return AppleHardwareDetector(probeOnnxProviders: probeOnnxProviders);
  }
  return DesktopHardwareDetector(probeOnnxProviders: probeOnnxProviders);
});

/// Platform-dispatched host battery & OS Power Saver monitor (`IPowerMonitor`).
final powerMonitorProvider = Provider<IPowerMonitor>((ref) {
  final IPowerMonitor monitor = isAndroid
      ? AndroidPowerMonitor()
      : (isMacOS || isIOS)
      ? ApplePowerAndMemoryMonitor()
      : DesktopPowerMonitor();
  ref.onDispose(() {
    unawaited(monitor.dispose());
  });
  return monitor;
});

/// Reactive Apple memory-headroom / iOS Jetsam pressure stream.
final appleMemoryHeadroomStreamProvider = StreamProvider<AppleMemoryHeadroomSnapshot>((ref) {
  final monitor = ref.watch(powerMonitorProvider);
  if (monitor is ApplePowerAndMemoryMonitor) {
    return monitor.memoryHeadroomStream;
  }
  return const Stream<AppleMemoryHeadroomSnapshot>.empty();
});

/// Binary GGUF header & KV metadata inspector.
final ggufInspectorProvider = Provider<GgufInspector>((ref) {
  return const GgufInspector();
});

/// Binary LiteRT-LM magic-header & bundle metadata inspector.
final liteRtLmInspectorProvider = Provider<LiteRtLmInspector>((ref) {
  return const LiteRtLmInspector();
});

/// Persistent GPU/NPU crash-sentinel and CPU safe-mode rollback store.
final gpuSafeModeStoreProvider = Provider<IGpuSafeModeStore>((ref) {
  return const SharedPreferencesGpuSafeModeStore();
});

/// Opt-in Windows x64 CUDA 12 native backend pack manager (stored outside the
/// app install directory so FolioAgent updates stay lightweight).
final windowsCudaPackManagerProvider = Provider<WindowsCudaPackManager>((ref) {
  final manager = WindowsCudaPackManager();
  ref.onDispose(() {
    unawaited(manager.dispose());
  });
  return manager;
});

/// Singleton in-app local Chat LLM runtime (`llama.cpp` + `LiteRT-LM` via `llamadart`).
///
/// Never auto-loads any model on startup; only initializes native weights on
/// explicit user load or chat prompt.
final localModelRuntimeProvider = Provider<ILocalModelRuntime>((ref) {
  final fileSystem = ref.watch(fileSystemAdapterProvider);
  final runtime = LlamadartLocalRuntime(
    hardwareDetector: ref.watch(hardwareDetectorProvider),
    fileSystem: fileSystem,
    ggufInspector: ref.watch(ggufInspectorProvider),
    liteRtLmInspector: ref.watch(liteRtLmInspectorProvider),
    gpuSafeModeStore: ref.watch(gpuSafeModeStoreProvider),
    cacheRootProvider: ref.watch(modelStorageRootProvider),
  );
  ref.onDispose(() {
    unawaited(runtime.dispose());
  });
  return runtime;
});

/// Centralized document deletion / exclusion / index+embedding+vector cleanup service.
final documentRemovalServiceProvider = Provider<DocumentRemovalService>((ref) {
  return DocumentRemovalService(
    documentRepository: ref.watch(documentRepositoryProvider),
    folderRepository: ref.watch(folderRepositoryProvider),
    fileDeleter: ref.watch(fileDeleterProvider),
    vectorIndex: ref.watch(vectorIndexProvider),
    embeddingQueue: ref.watch(embeddingQueueServiceProvider),
  );
});

/// Folder discovery & reconciliation orchestrator.
final folderDiscoveryServiceProvider = Provider<FolderDiscoveryService>((ref) {
  return FolderDiscoveryService(
    folderRepository: ref.watch(folderRepositoryProvider),
    documentRepository: ref.watch(documentRepositoryProvider),
    fileSystem: ref.watch(fileSystemAdapterProvider),
    rustEngine: ref.watch(rustEngineServiceProvider),
    onDocumentsRemoved: (docIds, chunkIds) async {
      ref.read(embeddingQueueServiceProvider).cancelDocuments(docIds);
      if (chunkIds.isNotEmpty) {
        await ref.read(vectorIndexProvider).removeChunks(chunkIds);
      }
    },
  );
});

/// Platform-dispatched live folder watcher (`IFileWatcher`).
final fileWatcherProvider = Provider<IFileWatcher>((ref) {
  final IFileWatcher watcher = isAndroid
      ? AndroidFileWatcher()
      : DesktopFileWatcher(caseSensitiveExclusions: isLinux, rustEngine: ref.watch(rustEngineServiceProvider));
  ref.onDispose(() {
    unawaited(watcher.dispose());
  });
  return watcher;
});

/// Platform-dispatched background job runner (`IBackgroundJobRunner`).
final backgroundJobRunnerProvider = Provider<IBackgroundJobRunner>((ref) {
  final IBackgroundJobRunner runner;
  if (isAndroid) {
    final watcher = ref.watch(fileWatcherProvider);
    final notifications = ref.watch(notificationServiceProvider);
    runner = AndroidBackgroundJobRunner(
      fileWatcher: watcher is AndroidFileWatcher ? watcher : null,
      onFirstForegroundTaskStart: () async {
        final status = await notifications.checkPermission();
        if (status == NotificationPermissionStatus.denied) {
          await notifications.requestPermission();
        }
      },
    );
  } else if (isIOS) {
    runner = AppleBackgroundJobRunner();
  } else {
    runner = DesktopBackgroundJobRunner();
  }
  ref.onDispose(() {
    unawaited(runner.dispose());
  });
  return runner;
});

/// Platform-dispatched local OS notifications (`INotificationService`).
final notificationServiceProvider = Provider<INotificationService>((ref) {
  final INotificationService service = isAndroid
      ? AndroidNotificationService()
      : (isMacOS || isIOS)
      ? AppleNotificationService()
      : DesktopNotificationService();
  ref.onDispose(() {
    unawaited(service.dispose());
  });
  return service;
});

/// Native desktop drag-and-drop bridge.
final desktopDropServiceProvider = Provider<DesktopDropService>((ref) {
  final service = DesktopDropService();
  ref.onDispose(() {
    unawaited(service.dispose());
  });
  return service;
});

/// Opt-in desktop system tray / menu-bar & global Spotlight Quick-Search hotkey bridge.
final desktopTrayHotkeyServiceProvider = Provider<DesktopTrayHotkeyService>((ref) {
  final service = DesktopTrayHotkeyService();
  ref.onDispose(() {
    unawaited(service.dispose());
  });
  return service;
});

/// Persisted configuration for optional desktop system tray & global Quick-Search hotkey.
/// Disabled by default so app startup stays instantaneous.
class TrayHotkeyConfigNotifier extends Notifier<TrayHotkeyConfig> {
  static const String storageKey = 'desktop_tray_hotkey_config_v1';

  bool _mutatedLocally = false;

  @override
  TrayHotkeyConfig build() {
    _mutatedLocally = false;
    unawaited(_load());
    return const TrayHotkeyConfig();
  }

  Future<void> _load() async {
    try {
      final raw = await ref.read(sharedPreferencesServiceProvider).getData(storageKey);
      if (!ref.mounted || _mutatedLocally || raw == null || raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        final next = TrayHotkeyConfig(
          trayEnabled: decoded['trayEnabled'] is bool ? decoded['trayEnabled'] as bool : false,
          globalHotkeyEnabled: decoded['globalHotkeyEnabled'] is bool ? decoded['globalHotkeyEnabled'] as bool : false,
          hotkeyAccelerator: (decoded['hotkeyAccelerator']?.toString().trim().isNotEmpty ?? false)
              ? decoded['hotkeyAccelerator'].toString().trim()
              : 'Alt+Space',
        );
        state = next;
        if (next.trayEnabled || next.globalHotkeyEnabled) {
          await ref.read(desktopTrayHotkeyServiceProvider).applyConfig(next);
        }
      }
    } catch (_) {}
  }

  Future<bool> _apply(TrayHotkeyConfig next) async {
    _mutatedLocally = true;
    state = next;
    try {
      await ref
          .read(sharedPreferencesServiceProvider)
          .saveData(
            storageKey,
            jsonEncode({
              'trayEnabled': next.trayEnabled,
              'globalHotkeyEnabled': next.globalHotkeyEnabled,
              'hotkeyAccelerator': next.hotkeyAccelerator,
            }),
          );
    } catch (_) {}
    return ref.read(desktopTrayHotkeyServiceProvider).applyConfig(next);
  }

  Future<bool> setTrayEnabled(bool enabled) => _apply(state.copyWith(trayEnabled: enabled));

  Future<bool> setGlobalHotkeyEnabled(bool enabled) => _apply(state.copyWith(globalHotkeyEnabled: enabled));
}

final trayHotkeyConfigProvider = NotifierProvider<TrayHotkeyConfigNotifier, TrayHotkeyConfig>(TrayHotkeyConfigNotifier.new);

/// Active Optional Windows Portable Mode configuration.
final portableModeConfigProvider = Provider<PortableModeConfig>((ref) {
  return PortableModeService.current;
});

/// Computes the effective Rust `rayon` worker thread cap (`1..8` desktop, `1..2` mobile,
/// `1` under Power Saver or power-guard block) synchronized with [PowerGuardEvaluator].
int computeEffectiveRustRayonThreads({
  required bool isMobile,
  required int configuredDesktopConcurrency,
  required BatteryPowerState powerState,
  required PowerGuardPolicy powerPolicy,
}) {
  final platformCap = isMobile ? 2 : 8;
  final baseRequested = isMobile ? 2 : configuredDesktopConcurrency.clamp(1, platformCap);
  if (powerState.isPowerSaveMode && !powerState.isCharging) {
    return 1;
  }
  final decision = PowerGuardEvaluator.evaluateIndexing(state: powerState, policy: powerPolicy, requestedConcurrency: baseRequested);
  if (decision.isBlocked) {
    return 1;
  }
  if (decision.isThrottled && decision.recommendedMaxConcurrency != null) {
    return decision.recommendedMaxConcurrency!.clamp(1, platformCap);
  }
  return baseRequested;
}

/// Persisted runtime feature flags controlling which subsystems delegate to `libfolio_rust`.
class RustEngineConfigNotifier extends Notifier<RustEngineConfig> {
  static const String storageKey = 'rust_engine_config_v1';

  bool _mutatedLocally = false;
  Future<RustEngineConfig>? _loadFuture;

  @override
  RustEngineConfig build() {
    _mutatedLocally = false;
    _loadFuture = _load();
    return const RustEngineConfig();
  }

  /// Waits for persisted Rust engine flags to finish loading from storage.
  Future<RustEngineConfig> ensureLoaded() async {
    final pending = _loadFuture;
    if (pending != null) {
      await pending;
    }
    return ref.mounted ? state : const RustEngineConfig();
  }

  SharedPreferencesService get _prefs => ref.read(sharedPreferencesServiceProvider);

  Future<RustEngineConfig> _load() async {
    try {
      final raw = await _prefs.getData(storageKey);
      if (!ref.mounted) return const RustEngineConfig();
      if (_mutatedLocally || raw == null || raw.trim().isEmpty) return state;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        final parsed = RustEngineConfig.fromJson(decoded);
        state = parsed;
        return parsed;
      }
    } catch (_) {
      // Keep safe defaults when preferences are unavailable (e.g. isolated unit tests).
    }
    return ref.mounted ? state : const RustEngineConfig();
  }

  Future<void> applyAll(RustEngineConfig next) async {
    _mutatedLocally = true;
    state = next;
    try {
      await _prefs.saveData(storageKey, jsonEncode(next.toJson()));
    } catch (_) {}
  }

  Future<void> setEnableNativeEngine(bool enabled) => applyAll(state.copyWith(enableNativeEngine: enabled));

  Future<void> setUseRustFs(bool enabled) => applyAll(state.copyWith(useRustFs: enabled));

  Future<void> setUseRustExtract(bool enabled) => applyAll(state.copyWith(useRustExtract: enabled));

  Future<void> setUseRustSearch(bool enabled) => applyAll(state.copyWith(useRustSearch: enabled));

  Future<void> setUseRustVision(bool enabled) => applyAll(state.copyWith(useRustVision: enabled));

  Future<void> setUseRustAnalytics(bool enabled) => applyAll(state.copyWith(useRustAnalytics: enabled));

  Future<void> resetDefaults() => applyAll(const RustEngineConfig());
}

/// Persisted runtime feature flags controlling which subsystems delegate to `libfolio_rust`.
final rustEngineConfigProvider = NotifierProvider<RustEngineConfigNotifier, RustEngineConfig>(RustEngineConfigNotifier.new);

/// Live effective Rust `rayon` thread cap combining desktop worker settings and OS power state.
final effectiveRustRayonThreadsProvider = Provider<int>((ref) {
  final syncSettings = ref.watch(backgroundSyncSettingsProvider);
  final powerState = ref.watch(batteryPowerStateProvider).asData?.value ?? ref.watch(powerMonitorProvider).currentState;
  return computeEffectiveRustRayonThreads(
    isMobile: isAndroid || isIOS,
    configuredDesktopConcurrency: syncSettings.clampedDesktopConcurrency,
    powerState: powerState,
    powerPolicy: syncSettings.powerPolicy,
  );
});

/// Singleton bridge to FolioAgent's native Rust compute engine.
final rustEngineServiceProvider = Provider<RustEngineService>((ref) {
  final service = RustEngineService(config: ref.read(rustEngineConfigProvider));
  service.setRayonThreads(ref.read(effectiveRustRayonThreadsProvider));

  ref.listen<RustEngineConfig>(rustEngineConfigProvider, (previous, next) {
    final reEnabled = !(previous?.enableNativeEngine ?? true) && next.enableNativeEngine;
    service.updateConfig(next);
    if (reEnabled) {
      service.setRayonThreads(ref.read(effectiveRustRayonThreadsProvider));
    }
  });

  ref.listen<int>(effectiveRustRayonThreadsProvider, (_, nextThreads) {
    service.setRayonThreads(nextThreads);
  });

  return service;
});

/// Live diagnostic snapshot of the Rust compute engine for Settings -> Backup & Diagnostics.
final rustEngineHealthProvider = Provider<RustEngineHealth>((ref) {
  ref.watch(rustEngineConfigProvider);
  ref.watch(effectiveRustRayonThreadsProvider);
  return ref.watch(rustEngineServiceProvider).probeHealth();
});

/// Resolved filesystem path where local models (`chatLlm`, `embedding`, `reranker`, `ocr`) reside.
final modelStorageDirectoryPathProvider = FutureProvider<String>((ref) async {
  final root = await ref.watch(modelStorageRootProvider)();
  return p.join(root.path, 'models');
});

/// Signature for streaming any local file (`.gguf`, `.onnx`, `.zip`, `.traineddata`)
/// to a user-selected OS destination (Android SAF `ACTION_CREATE_DOCUMENT` or Desktop Save dialog).
typedef LocalFileExportSaver =
    Future<String?> Function({
      required File sourceFile,
      required String suggestedName,
      String mimeType,
      List<String> extensions,
      void Function(int bytesCopied)? onProgress,
    });

/// Cross-platform file export saver (overridable in tests).
final localFileExportSaverProvider = Provider<LocalFileExportSaver>((ref) {
  final fileSystem = ref.watch(fileSystemAdapterProvider);
  return ({
    required File sourceFile,
    required String suggestedName,
    String mimeType = 'application/octet-stream',
    List<String> extensions = const [],
    void Function(int bytesCopied)? onProgress,
  }) async {
    if (!await sourceFile.exists()) {
      throw StorageAccessException('Source file not found for export: ${sourceFile.path}', locator: sourceFile.path);
    }

    if (isAndroid && fileSystem is AndroidSafFileSystemAdapter) {
      final transferId = 'export_${DateTime.now().microsecondsSinceEpoch}';
      final saved = await fileSystem.saveFileToUserDestination(
        sourceFile,
        suggestedName: suggestedName,
        mimeType: mimeType,
        transferId: transferId,
        onProgress: onProgress,
      );
      return saved?.destinationLabel;
    }

    if (isIOS && fileSystem is AppleSecurityScopedFileSystemAdapter) {
      return fileSystem.exportFileToUserDestination(sourceFile, suggestedName: suggestedName, mimeType: mimeType);
    }

    final location = await getSaveLocation(
      suggestedName: suggestedName,
      acceptedTypeGroups: [if (extensions.isNotEmpty) XTypeGroup(label: suggestedName, extensions: extensions)],
    );
    if (location == null || location.path.trim().isEmpty) return null;

    final destFile = File(location.path);
    await destFile.parent.create(recursive: true);
    final sink = destFile.openWrite();
    var totalWritten = 0;
    try {
      await for (final chunk in sourceFile.openRead()) {
        sink.add(chunk);
        totalWritten += chunk.length;
        onProgress?.call(totalWritten);
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
    return destFile.path;
  };
});

/// Signature for saving UTF-8 text content (`.json`, `.md`, etc.) to a
/// user-selected OS destination (Android SAF `ACTION_CREATE_DOCUMENT` or Desktop Save dialog).
typedef TextFileExportSaver =
    Future<String?> Function({required String suggestedName, required String content, String mimeType, List<String> extensions});

/// Cross-platform UTF-8 text export saver backed by [localFileExportSaverProvider].
final textFileExportSaverProvider = Provider<TextFileExportSaver>((ref) {
  final localSaver = ref.watch(localFileExportSaverProvider);
  return ({
    required String suggestedName,
    required String content,
    String mimeType = 'text/plain',
    List<String> extensions = const [],
  }) async {
    final tmpDir = await createAppTempDirectory('folio_text_export_');
    try {
      final safeBase = suggestedName.trim().isEmpty ? 'export.txt' : p.basename(suggestedName.trim());
      final tmpFile = File(p.join(tmpDir.path, safeBase));
      await tmpFile.writeAsString(content, encoding: utf8);
      return await localSaver(sourceFile: tmpFile, suggestedName: suggestedName, mimeType: mimeType, extensions: extensions);
    } finally {
      try {
        if (await tmpDir.exists()) {
          await tmpDir.delete(recursive: true);
        }
      } catch (_) {}
    }
  };
});

/// Opens a local directory in the OS file manager on desktop platforms (overridable in tests).
final openDirectoryInOsProvider = Provider<Future<void> Function(String directoryPath)>((ref) {
  return (String directoryPath) async {
    if (isAndroid || isIOS) return;
    final dir = Directory(directoryPath);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final result = await switch (Platform.operatingSystem) {
      'windows' => Process.run('explorer.exe', [dir.path]),
      'macos' => Process.run('open', [dir.path]),
      _ => Process.run('xdg-open', [dir.path]),
    };
    if (result.exitCode != 0 && !isWindows) {
      // explorer.exe often returns exit code 1 even on success; only check non-Windows.
      throw StorageAccessException('Unable to open folder ${dir.path}: ${result.stderr}'.trim(), locator: dir.path);
    }
  };
});
