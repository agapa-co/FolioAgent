import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/routing/app_router.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/domain/platform_info.dart';
import 'package:folio_agent/providers/ai/ai_providers.dart';
import 'package:folio_agent/providers/ui/animations_enabled_provider.dart';
import 'package:folio_agent/providers/system/background_sync_providers.dart';
import 'package:folio_agent/providers/ai/model_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/providers/ui/theme_mode_notifier.dart';
import 'package:folio_agent/providers/system/update_providers.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:folio_agent/services/platform/runtimes/llama/llamadart_local_runtime.dart';
import 'package:folio_agent/services/platform/desktop/window_chrome_service.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:folio_rust/folio_rust.dart';
import 'package:go_router/go_router.dart';

class App extends ConsumerStatefulWidget {
  const App({super.key, this.routerConfig});

  /// Optional router override for isolated widget tests.
  final GoRouter? routerConfig;

  @override
  ConsumerState<App> createState() => _AppState();
}

class _AppState extends ConsumerState<App> with WidgetsBindingObserver {
  static const Duration _foregroundUpdateRecheckInterval = Duration(hours: 6);

  Brightness? _lastSyncedChromeBrightness;
  Timer? _updateRecheckTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_checkGpuSafeModeRecovery());
      unawaited(_startBackgroundSync());
      unawaited(_checkForAppUpdatesIfDue());
    });
    _updateRecheckTimer = Timer.periodic(_foregroundUpdateRecheckInterval, (_) {
      unawaited(_checkForAppUpdatesIfDue());
    });
  }

  @override
  void dispose() {
    _updateRecheckTimer?.cancel();
    _updateRecheckTimer = null;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didHaveMemoryPressure() {
    super.didHaveMemoryPressure();
    ref.read(rustEngineServiceProvider).trimMemory(RustMemoryPressureLevel.critical);
    final isStreaming = ref.read(chatSessionProvider).isStreaming;
    final runtime = ref.read(localModelRuntimeProvider);
    if (runtime.isModelLoaded && !isStreaming) {
      unawaited(runtime.handleMemoryPressure());
    }

    final isEmbeddingRunning = ref.read(embeddingQueueServiceProvider).currentSnapshot.isRunning;
    final onnxCoordinator = ref.read(activeOnnxCoordinatorProvider);
    if (isEmbeddingRunning) {
      // Keep the active ONNX embedding session alive across Android app switches; release idle reranker only.
      unawaited(
        onnxCoordinator.releaseIdleReranker().catchError((Object e) {
          Log.w('Failed to release idle ONNX reranker on memory pressure: $e');
        }),
      );
    } else {
      unawaited(
        onnxCoordinator.dispose().catchError((Object e) {
          Log.w('Failed to release ONNX sessions on memory pressure: $e');
        }),
      );
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      ref.read(appInForegroundProvider.notifier).setForeground(true);
      unawaited(_checkForAppUpdatesIfDue());
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden || state == AppLifecycleState.detached) {
      ref.read(appInForegroundProvider.notifier).setForeground(false);
    }

    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      ref.read(rustEngineServiceProvider).trimMemory(RustMemoryPressureLevel.background);
    }

    // Aggressive mobile memory protection: unload an
    // idle in-app GGUF model when mobile platforms background the app so the OS
    // does not OOM-kill the process while inactive.
    if ((isAndroid || isIOS) && (state == AppLifecycleState.paused || state == AppLifecycleState.hidden)) {
      final runtime = ref.read(localModelRuntimeProvider);
      final isStreaming = ref.read(chatSessionProvider).isStreaming;
      if (runtime.isModelLoaded && !isStreaming) {
        Log.w('App backgrounded with idle local LLM loaded — unloading model to protect memory.');
        unawaited(runtime.handleMemoryPressure());
      }
    }
  }

  Future<void> _startBackgroundSync() async {
    if (!mounted) return;
    try {
      ref.read(backgroundModelTaskBridgeProvider);
      final settings = await ref.read(backgroundSyncSettingsProvider.notifier).ensureLoaded();
      if (!mounted) return;
      await ref.read(liveLibrarySyncServiceProvider).start(settings);
    } catch (e) {
      Log.w('Live library sync startup deferred: $e');
    }
  }

  Future<void> _checkForAppUpdatesIfDue() async {
    if (!mounted) return;
    try {
      final newRelease = await ref.read(appUpdateProvider.notifier).checkIfDue();
      if (newRelease != null && mounted) {
        final label = newRelease.parsedVersion?.displayLabel ?? newRelease.tagName;
        showAppToast('FolioAgent $label is available — open Settings → Updates', type: ToastificationType.info);
      }
    } catch (e) {
      Log.d('Periodic app update check deferred: $e');
    }
  }

  Future<void> _checkGpuSafeModeRecovery() async {
    if (!mounted) return;
    final runtime = ref.read(localModelRuntimeProvider);
    if (runtime is LlamadartLocalRuntime) {
      final crashWarning = await runtime.checkStartupSafeModeRecovery();
      if (crashWarning != null && mounted) {
        showAppToast(crashWarning, type: ToastificationType.warning);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeModeProvider);
    final accentColor = ref.watch(accentColorProvider);
    final animationsEnabled = ref.watch(animationsEnabledProvider);

    // Critical battery (<= 10% unplugged): trim native caches and release an idle in-app GGUF model.
    ref.listen(batteryPowerStateProvider, (previous, next) {
      final power = next.asData?.value;
      if (power == null || !power.isCriticalBattery()) return;
      ref.read(rustEngineServiceProvider).trimMemory(RustMemoryPressureLevel.critical);
      final guardModels = ref.read(backgroundSyncSettingsProvider).powerPolicy.guardLocalModelsOnLowBattery;
      final runtime = ref.read(localModelRuntimeProvider);
      if (guardModels && runtime.isModelLoaded && !ref.read(chatSessionProvider).isStreaming) {
        Log.w('Critical battery (${power.batteryPercent}%) with idle local LLM loaded — unloading model.');
        unawaited(runtime.handleMemoryPressure());
      }
    });

    // Apple Jetsam / low memory headroom guard:
    // aggressively trim Rust caches and unload idle ONNX / GGUF sessions before iOS Jetsam termination.
    ref.listen(appleMemoryHeadroomStreamProvider, (previous, next) {
      final snapshot = next.asData?.value;
      if (snapshot == null || !snapshot.shouldUnloadIdleSessions) return;
      Log.w(
        'Apple memory headroom alert (${(snapshot.availableBytes / (1024 * 1024)).toStringAsFixed(0)} MB available, '
        'thermal=${snapshot.thermalState}) — releasing idle native sessions.',
      );
      didHaveMemoryPressure();
    });

    return ShadApp.router(
      theme: AppTheme.lightThemeFor(accentColor),
      darkTheme: AppTheme.darkThemeFor(accentColor),
      materialThemeBuilder: AppTheme.material,
      themeMode: themeMode,
      title: 'FolioAgent',
      debugShowCheckedModeBanner: false,
      routerConfig: widget.routerConfig ?? appRouter,
      scrollBehavior: const MaterialScrollBehavior(),
      builder: (context, child) => _buildAppShell(context, child!, animationsEnabled),
    );
  }

  Widget _buildAppShell(BuildContext context, Widget child, bool animationsEnabled) {
    final mediaQuery = MediaQuery.of(context);
    final shad = ShadTheme.of(context);
    final brightness = shad.brightness;
    if (_lastSyncedChromeBrightness != brightness) {
      _lastSyncedChromeBrightness = brightness;
      final cs = shad.colorScheme;
      unawaited(
        WindowChromeService.applyChromeStyle(
          isDark: brightness == Brightness.dark,
          background: cs.background,
          foreground: cs.foreground,
          border: cs.border,
          secondary: cs.secondary,
          accent: cs.accent,
        ),
      );
    }

    // Edge-to-edge: content draws under both system bars.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: _systemUiOverlayStyle(brightness),
      child: MediaQuery(
        data: mediaQuery.copyWith(disableAnimations: !animationsEnabled || mediaQuery.disableAnimations),
        // AppToastHost sits inside ShadApp.router so toasts inherit both themes
        // and MediaQuery insets.
        child: AppToastHost(child: child),
      ),
    );
  }

  static SystemUiOverlayStyle _systemUiOverlayStyle(Brightness brightness) {
    final iconBrightness = brightness == Brightness.dark ? Brightness.light : Brightness.dark;
    return SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarContrastEnforced: false,
      statusBarIconBrightness: iconBrightness,
      systemNavigationBarIconBrightness: iconBrightness,
      statusBarBrightness: brightness, // iOS reads the bar's brightness instead
    );
  }
}
