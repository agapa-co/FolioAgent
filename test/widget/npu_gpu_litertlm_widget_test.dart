import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/application/pages/models/widgets/hardware_summary_card.dart';
import 'package:folio_agent/application/pages/models/dialogs/model_config_dialog.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/i_hardware_detector.dart';
import 'package:folio_agent/domain/platform/i_local_model_runtime.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

Widget _wrapTestApp(Widget child) {
  return ShadApp(
    themeMode: ThemeMode.light,
    theme: AppTheme.lightTheme,
    materialThemeBuilder: AppTheme.material,
    home: Scaffold(body: SingleChildScrollView(child: child)),
  );
}

void main() {
  testWidgets('HardwareSummaryCard displays NPU, ONNX EP, and LiteRT-LM runtime status pills', (tester) async {
    final hw = HardwareCapabilities(
      totalRamBytes: 16 * 1024 * 1024 * 1024,
      availableRamBytes: 10 * 1024 * 1024 * 1024,
      cpuCores: 8,
      cpuArchitecture: 'arm64',
      simdFeatures: const ['NEON'],
      gpuBackends: const [GpuBackendInfo(type: GpuBackendType.vulkan, deviceName: 'Android Vulkan (1.3)', isAvailable: true)],
      npuBackends: const [
        NpuBackendInfo(
          type: NpuBackendType.liteRtLmDispatch,
          deviceName: 'Qualcomm NPU (LiteRT-LM)',
          vendor: 'Qualcomm',
          isAvailable: true,
          supportedFormats: {ModelFormat.litertlm},
        ),
      ],
      onnxExecutionProviders: const ['QNN', 'NNAPI', 'CPU'],
      platformSummary: 'Android (arm64) · SM8650 · 8 CPU cores',
      detectedAt: DateTime.utc(2026, 12, 8),
    );

    const runtimeState = LocalRuntimeState(
      status: LocalRuntimeStatus.loaded,
      loadedModelId: 'gemma-litertlm',
      loadedModelName: 'Gemma 3 1B INT4',
      activeRuntimeName: 'LiteRT-LM',
      activeBackendName: 'LiteRT-LM NPU',
      activeNpuBackend: NpuBackendType.liteRtLmDispatch,
      activeContextSize: 4096,
      estimatedMemoryBytes: 1200 * 1024 * 1024,
    );

    await tester.pumpWidget(
      _wrapTestApp(
        HardwareSummaryCard(
          hardware: hw,
          storageBreakdown: null,
          runtimeState: runtimeState,
          gpuSafeMode: false,
          gpuSafeModeReason: null,
          onRefresh: () {},
          onUnloadModel: () {},
          onResetGpuSafeMode: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Runtime status banner is visible immediately even while hardware details are collapsed.
    expect(find.byKey(const Key('models_runtime_status_banner')), findsOneWidget);
    expect(find.textContaining('LiteRT-LM · LiteRT-LM NPU'), findsOneWidget);

    // Expand collapsible hardware summary to inspect GPU, NPU, and ONNX EP pills.
    await tester.tap(find.byKey(const Key('hardware_summary_toggle')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('hardware_gpu_pill')), findsOneWidget);
    expect(find.byKey(const Key('hardware_npu_pill')), findsOneWidget);
    expect(find.text('Qualcomm NPU (LiteRT-LM)'), findsOneWidget);
    expect(find.byKey(const Key('hardware_onnx_ep_pill')), findsOneWidget);
    expect(find.text('ONNX: QNN, NNAPI'), findsOneWidget);
  });

  testWidgets('ModelConfigDialog selects NPU compute device and saves updated configuration', (tester) async {
    final hw = HardwareCapabilities(
      totalRamBytes: 16 * 1024 * 1024 * 1024,
      availableRamBytes: 10 * 1024 * 1024 * 1024,
      cpuCores: 8,
      cpuArchitecture: 'arm64',
      gpuBackends: const [
        GpuBackendInfo(type: GpuBackendType.vulkan, deviceName: 'Android Vulkan', isAvailable: true),
        GpuBackendInfo(type: GpuBackendType.opencl, deviceName: 'Android OpenCL', isAvailable: true),
      ],
      npuBackends: const [
        NpuBackendInfo(
          type: NpuBackendType.liteRtLmDispatch,
          deviceName: 'Google Tensor NPU (LiteRT-LM)',
          vendor: 'Google Tensor',
          isAvailable: true,
          supportedFormats: {ModelFormat.litertlm},
        ),
      ],
      platformSummary: 'Android (arm64) · 8 CPU cores',
      detectedAt: DateTime.utc(2026, 12, 8),
    );

    final asset = ModelAsset(
      id: 'gemma-npu',
      name: 'Gemma 3 1B LiteRT-LM',
      role: ModelRole.chatLlm,
      format: ModelFormat.litertlm,
      modelPath: '/tmp/gemma.litertlm',
      modelSize: 700 * 1024 * 1024,
      modelArchitecture: 'gemma',
      installedAt: DateTime.utc(2026, 12, 8),
    );

    LocalModelConfig? savedConfig;
    await tester.pumpWidget(
      ShadApp(
        themeMode: ThemeMode.light,
        theme: AppTheme.lightTheme,
        materialThemeBuilder: AppTheme.material,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ShadButton(
                key: const Key('open_dialog_btn'),
                onPressed: () async {
                  savedConfig = await showDialog<LocalModelConfig>(
                    context: context,
                    builder: (_) => ModelConfigDialog(
                      asset: asset,
                      initialConfig: const LocalModelConfig(computeDevice: LocalComputeDevice.auto, contextSize: 4096, cpuThreads: 4),
                      hardware: hw,
                      gpuSafeModeCpuOnly: false,
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('open_dialog_btn')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('compute_device_auto')), findsOneWidget);
    expect(find.byKey(const Key('compute_device_cpu')), findsOneWidget);
    expect(find.byKey(const Key('compute_device_gpu')), findsOneWidget);
    expect(find.byKey(const Key('compute_device_npu')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('compute_device_npu')));
    await tester.tap(find.byKey(const Key('compute_device_npu')));
    await tester.pumpAndSettle();

    expect(find.textContaining('Google Tensor NPU (LiteRT-LM)'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('model_config_save_button')));
    await tester.tap(find.byKey(const Key('model_config_save_button')));
    await tester.pumpAndSettle();

    expect(savedConfig, isNotNull);
    expect(savedConfig!.computeDevice, LocalComputeDevice.npu);
    expect(savedConfig!.gpuOffloadLayers, 0);
  });
}
