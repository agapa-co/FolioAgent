import 'package:material_ui/material_ui.dart';
import 'package:folio_agent/application/core/utils/formatters.dart';
import 'package:folio_agent/application/core/widgets/status/live_pulse_dot.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/i_hardware_detector.dart';
import 'package:folio_agent/domain/platform/i_local_model_runtime.dart';
import 'package:folio_agent/domain/platform/i_power_monitor.dart';
import 'package:folio_agent/services/models/managers/local_llm_model_manager.dart';
import 'package:folio_agent/services/platform/runtimes/llama/windows_cuda_pack_manager.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// Collapsible device hardware & storage summary bar:
/// renders a compact 1-line summary by default and expands on tap to reveal
/// detailed hardware pills, storage breakdown, and models folder path actions.
/// Active loaded-model runtime and GPU safe-mode banners remain immediately visible.
class HardwareSummaryCard extends StatefulWidget {
  const HardwareSummaryCard({
    super.key,
    required this.hardware,
    required this.storageBreakdown,
    required this.runtimeState,
    required this.gpuSafeMode,
    required this.gpuSafeModeReason,
    required this.onRefresh,
    required this.onUnloadModel,
    required this.onResetGpuSafeMode,
    this.powerState,
    this.powerPolicy = const PowerGuardPolicy(),
    this.storagePath,
    this.isMobile = false,
    this.onCopyStoragePath,
    this.onOpenStorageFolder,
    this.initiallyExpanded = false,
    this.windowsCudaPackStatus,
    this.windowsCudaPackProgress,
    this.onInstallWindowsCudaPack,
    this.onCancelWindowsCudaPack,
    this.onUninstallWindowsCudaPack,
  });

  final BatteryPowerState? powerState;
  final PowerGuardPolicy powerPolicy;
  final String? storagePath;
  final bool isMobile;
  final VoidCallback? onCopyStoragePath;
  final VoidCallback? onOpenStorageFolder;
  final bool initiallyExpanded;
  final WindowsCudaPackStatus? windowsCudaPackStatus;
  final ModelDownloadProgress? windowsCudaPackProgress;
  final VoidCallback? onInstallWindowsCudaPack;
  final VoidCallback? onCancelWindowsCudaPack;
  final VoidCallback? onUninstallWindowsCudaPack;

  final HardwareCapabilities? hardware;
  final ModelStorageBreakdown? storageBreakdown;
  final LocalRuntimeState runtimeState;
  final bool gpuSafeMode;
  final String? gpuSafeModeReason;
  final VoidCallback onRefresh;
  final VoidCallback onUnloadModel;
  final VoidCallback onResetGpuSafeMode;

  @override
  State<HardwareSummaryCard> createState() => _HardwareSummaryCardState();
}

class _HardwareSummaryCardState extends State<HardwareSummaryCard> {
  late bool _expanded = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final hw = widget.hardware;
    final preferredGpu = hw?.preferredGpuBackend;
    final gpuLabel = widget.gpuSafeMode ? 'CPU safe mode' : (preferredGpu != null ? preferredGpu.type.displayName : 'CPU only');
    final gpuTone = widget.gpuSafeMode ? StatusPillTone.warning : (preferredGpu != null ? StatusPillTone.success : StatusPillTone.neutral);

    final preferredNpu = hw?.preferredNpuBackend;
    final hasAnyNpuEntry = hw != null && hw.npuBackends.isNotEmpty;
    final String? npuLabel;
    final StatusPillTone npuTone;
    if (widget.gpuSafeMode && preferredNpu != null) {
      npuLabel = '${preferredNpu.type.displayName} (safe mode)';
      npuTone = StatusPillTone.warning;
    } else if (preferredNpu != null) {
      npuLabel = preferredNpu.deviceName;
      npuTone = StatusPillTone.success;
    } else if (hasAnyNpuEntry) {
      npuLabel = '${hw.npuBackends.first.type.displayName} (unavailable)';
      npuTone = StatusPillTone.warning;
    } else {
      npuLabel = null;
      npuTone = StatusPillTone.neutral;
    }

    final acceleratedOnnxEps = hw == null
        ? const <String>[]
        : [
            for (final ep in hw.onnxExecutionProviders)
              if (ep != 'CPU' && ep != 'XNNPACK') ep,
          ];

    final compactParts = <String>[
      if (hw != null) '${formatByteSize(hw.availableRamBytes)} / ${formatByteSize(hw.totalRamBytes)} RAM',
      if (hw != null) gpuLabel,
      if (widget.storageBreakdown != null && widget.storageBreakdown!.totalUsedBytes > 0)
        '${formatByteSize(widget.storageBreakdown!.totalUsedBytes)} app models',
      if (widget.storageBreakdown != null && widget.storageBreakdown!.linkedExternalCount > 0)
        '${widget.storageBreakdown!.linkedExternalCount} linked',
    ];
    final compactSummary = compactParts.isEmpty ? 'Inspecting local hardware...' : compactParts.join(' · ');

    return DecoratedBox(
      key: const Key('models_hardware_summary_card'),
      decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.xl)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            type: MaterialType.transparency,
            borderRadius: BorderRadius.circular(AppRadii.xl),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: const Key('hardware_summary_toggle'),
              onTap: () => setState(() => _expanded = !_expanded),
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 12, 12),
                child: Row(
                  children: [
                    Icon(Icons.developer_board_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Hardware & storage', style: textTheme.labelLarge!.copyWith(color: colors.foreground)),
                          const SizedBox(height: 2),
                          Text(
                            compactSummary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall!.copyWith(
                              color: colors.mutedForeground,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      _expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                      size: AppIconSize.control,
                      color: colors.mutedForeground,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_expanded)
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (hw != null)
                        Expanded(
                          child: Text(
                            hw.platformSummary,
                            style: textTheme.bodySmall!.copyWith(
                              color: colors.mutedForeground,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        )
                      else
                        const Spacer(),
                      IconButton(
                        key: const Key('hardware_refresh_button'),
                        tooltip: 'Refresh hardware capabilities',
                        onPressed: widget.onRefresh,
                        icon: Icon(Icons.refresh_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                      ),
                    ],
                  ),
                  if (hw != null) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        StatusPill(
                          key: const Key('hardware_ram_pill'),
                          label: '${formatByteSize(hw.availableRamBytes)} / ${formatByteSize(hw.totalRamBytes)} RAM',
                          icon: Icons.memory_rounded,
                        ),
                        if (hw.freeDiskBytes != null)
                          StatusPill(
                            key: const Key('hardware_disk_pill'),
                            label: '${formatByteSize(hw.freeDiskBytes!)} disk free',
                            icon: Icons.storage_rounded,
                          ),
                        StatusPill(
                          label: hw.simdFeatures.isEmpty ? '${hw.cpuCores} cores' : '${hw.cpuCores} cores · ${hw.simdSummary}',
                          icon: Icons.speed_rounded,
                        ),
                        StatusPill(
                          key: const Key('hardware_gpu_pill'),
                          label: gpuLabel,
                          icon: widget.gpuSafeMode ? Icons.shield_rounded : Icons.bolt_rounded,
                          tone: gpuTone,
                        ),
                        for (final gpu in hw.gpuBackends)
                          if (!gpu.isAvailable && gpu.type != GpuBackendType.none)
                            Tooltip(
                              message: gpu.unavailableReason ?? '${gpu.deviceName} runtime unavailable',
                              child: StatusPill(
                                key: Key('hardware_gpu_unavailable_${gpu.type.name}'),
                                label: '${gpu.type.displayName} (unavailable)',
                                icon: Icons.info_outline_rounded,
                                tone: StatusPillTone.warning,
                              ),
                            ),
                        if (npuLabel != null)
                          StatusPill(key: const Key('hardware_npu_pill'), label: npuLabel, icon: Icons.hub_rounded, tone: npuTone),
                        if (acceleratedOnnxEps.isNotEmpty)
                          StatusPill(
                            key: const Key('hardware_onnx_ep_pill'),
                            label: 'ONNX: ${acceleratedOnnxEps.take(3).join(', ')}',
                            icon: Icons.layers_rounded,
                            tone: StatusPillTone.success,
                          ),
                        if (widget.powerState != null && (widget.powerState!.hasBattery || widget.powerState!.isPowerSaveMode))
                          StatusPill(
                            key: const Key('hardware_power_pill'),
                            label: widget.powerState!.summaryLabel(thresholdPercent: widget.powerPolicy.clampedThreshold),
                            icon: widget.powerState!.isPowerConstrained(thresholdPercent: widget.powerPolicy.clampedThreshold)
                                ? Icons.battery_alert_rounded
                                : (widget.powerState!.isCharging ? Icons.battery_charging_full_rounded : Icons.battery_std_rounded),
                            tone: widget.powerState!.isPowerConstrained(thresholdPercent: widget.powerPolicy.clampedThreshold)
                                ? StatusPillTone.warning
                                : StatusPillTone.neutral,
                          ),
                      ],
                    ),
                  ],
                  if (widget.windowsCudaPackStatus?.isInstalled == true && widget.windowsCudaPackStatus!.isExternalPack) ...[
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Icon(Icons.bolt_rounded, size: AppIconSize.control, color: colors.success),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'CUDA 12 pack installed (${formatByteSize(widget.windowsCudaPackStatus!.installedBytes)} · preserved across app updates)',
                            key: const Key('hardware_cuda_pack_installed_text'),
                            style: textTheme.bodySmall!.copyWith(
                              color: colors.mutedForeground,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                        if (widget.onUninstallWindowsCudaPack != null) ...[
                          const SizedBox(width: 8),
                          ShadButton.ghost(
                            key: const Key('hardware_remove_cuda_pack_button'),
                            size: ShadButtonSize.sm,
                            onPressed: widget.onUninstallWindowsCudaPack,
                            child: const Text('Remove'),
                          ),
                        ],
                      ],
                    ),
                  ],
                  if (widget.storageBreakdown != null &&
                      (widget.storageBreakdown!.totalUsedBytes > 0 || widget.storageBreakdown!.linkedExternalCount > 0)) ...[
                    const SizedBox(height: 12),
                    Text(
                      'App model storage: ${formatByteSize(widget.storageBreakdown!.totalUsedBytes)}'
                      '${widget.storageBreakdown!.chatLlmBytes > 0 ? ' · Chat LLMs ${formatByteSize(widget.storageBreakdown!.chatLlmBytes)}' : ''}'
                      '${widget.storageBreakdown!.embeddingBytes > 0 ? ' · Embeddings ${formatByteSize(widget.storageBreakdown!.embeddingBytes)}' : ''}'
                      '${widget.storageBreakdown!.rerankerBytes > 0 ? ' · Rerankers ${formatByteSize(widget.storageBreakdown!.rerankerBytes)}' : ''}'
                      '${widget.storageBreakdown!.ocrBytes > 0 ? ' · OCR ${formatByteSize(widget.storageBreakdown!.ocrBytes)}' : ''}'
                      '${widget.storageBreakdown!.linkedExternalCount > 0 ? ' · ${widget.storageBreakdown!.linkedExternalCount} linked in place (${formatByteSize(widget.storageBreakdown!.linkedExternalBytes)}, 0 B copied)' : ''}',
                      key: const Key('models_storage_breakdown_text'),
                      style: textTheme.bodySmall!.copyWith(
                        color: colors.mutedForeground,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                  if (widget.storagePath != null && widget.storagePath!.trim().isNotEmpty) ...[
                    const SizedBox(height: 12),
                    DecoratedBox(
                      key: const Key('models_storage_path_box'),
                      decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.lg)),
                      child: Padding(
                        padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(Icons.folder_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Directionality(
                                    textDirection: TextDirection.ltr,
                                    child: Text(
                                      widget.storagePath!,
                                      key: const Key('models_storage_path_text'),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: textTheme.bodySmall!.copyWith(color: colors.foreground),
                                    ),
                                  ),
                                ),
                                if (widget.onCopyStoragePath != null)
                                  IconButton(
                                    key: const Key('models_copy_storage_path_button'),
                                    tooltip: 'Copy models folder path',
                                    icon: Icon(Icons.copy_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                                    onPressed: widget.onCopyStoragePath,
                                  ),
                                if (!widget.isMobile && widget.onOpenStorageFolder != null)
                                  ShadButton.outline(
                                    key: const Key('models_open_storage_folder_button'),
                                    size: ShadButtonSize.sm,
                                    leading: const Icon(Icons.open_in_new_rounded, size: AppIconSize.control),
                                    onPressed: widget.onOpenStorageFolder,
                                    child: const Text('Open folder'),
                                  ),
                              ],
                            ),
                            if (widget.isMobile) ...[
                              const SizedBox(height: 4),
                              Text(
                                'App-private storage for native inference. Use Export in a model\'s menu below to save a copy.',
                                style: textTheme.labelSmall!.copyWith(color: colors.mutedForeground),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          if (widget.runtimeState.status != LocalRuntimeStatus.unloaded)
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 12),
              child: DecoratedBox(
                key: const Key('models_runtime_status_banner'),
                decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.lg)),
                child: Padding(
                  padding: const EdgeInsetsDirectional.all(12),
                  child: Row(
                    children: [
                      LivePulseDot(
                        active: widget.runtimeState.isBusy,
                        color: widget.runtimeState.status == LocalRuntimeStatus.error
                            ? colors.destructive
                            : (widget.runtimeState.usedCpuFallback ? colors.warning : colors.success),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.runtimeState.loadedModelName != null
                                  ? '${widget.runtimeState.status.displayLabel}: ${widget.runtimeState.loadedModelName}'
                                  : 'Local runtime: ${widget.runtimeState.status.displayLabel}',
                              style: textTheme.titleSmall,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _runtimeSubtitle(widget.runtimeState),
                              style: textTheme.bodySmall!.copyWith(
                                color: widget.runtimeState.status == LocalRuntimeStatus.error ? colors.destructive : colors.mutedForeground,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (widget.runtimeState.isLoaded) ...[
                        const SizedBox(width: 8),
                        ShadButton.outline(
                          key: const Key('runtime_unload_button'),
                          size: ShadButtonSize.sm,
                          leading: const Icon(Icons.eject_rounded, size: AppIconSize.control),
                          onPressed: widget.onUnloadModel,
                          child: const Text('Unload'),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          if (widget.gpuSafeMode)
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 12),
              child: DecoratedBox(
                key: const Key('hardware_gpu_safe_mode_banner'),
                decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.lg)),
                child: Padding(
                  padding: const EdgeInsetsDirectional.all(12),
                  child: Row(
                    children: [
                      Icon(Icons.warning_amber_rounded, size: AppIconSize.control, color: colors.warning),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          widget.gpuSafeModeReason ?? 'GPU acceleration fell back to CPU safe mode to protect stability.',
                          style: textTheme.bodySmall!.copyWith(color: colors.foreground),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ShadButton.ghost(
                        key: const Key('hardware_reset_gpu_safe_mode_button'),
                        size: ShadButtonSize.sm,
                        onPressed: widget.onResetGpuSafeMode,
                        child: const Text('Re-enable GPU'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (_shouldShowCudaPackBanner(hw))
            Padding(padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 12), child: _buildCudaPackBanner(colors, textTheme)),
        ],
      ),
    );
  }

  bool _shouldShowCudaPackBanner(HardwareCapabilities? hw) {
    if (widget.windowsCudaPackProgress?.isActive ?? false) return true;
    final status = widget.windowsCudaPackStatus;
    if (status == null || !status.isSupportedHost || status.isInstalled) return false;
    if (widget.onInstallWindowsCudaPack == null) return false;
    return hw?.gpuBackends.any((g) => g.type == GpuBackendType.cuda && !g.isAvailable) ?? false;
  }

  Widget _buildCudaPackBanner(ShadColorScheme colors, TextTheme textTheme) {
    final progress = widget.windowsCudaPackProgress;
    final isActive = progress?.isActive ?? false;

    return DecoratedBox(
      key: const Key('hardware_cuda_pack_notice_banner'),
      decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.lg)),
      child: Padding(
        padding: const EdgeInsetsDirectional.all(12),
        child: isActive
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(Icons.downloading_rounded, size: AppIconSize.control, color: colors.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          progress!.stageMessage ?? 'Installing CUDA 12 acceleration pack...',
                          style: textTheme.labelLarge!.copyWith(color: colors.foreground),
                        ),
                      ),
                      if (progress.totalBytes > 0) ...[
                        const SizedBox(width: 8),
                        Text(
                          '${formatByteSize(progress.downloadedBytes)} / ${formatByteSize(progress.totalBytes)}',
                          style: textTheme.labelSmall!.copyWith(
                            color: colors.mutedForeground,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                      if (widget.onCancelWindowsCudaPack != null && progress.status == ModelDownloadStatus.downloading) ...[
                        const SizedBox(width: 8),
                        ShadButton.ghost(
                          key: const Key('hardware_cancel_cuda_pack_button'),
                          size: ShadButtonSize.sm,
                          onPressed: widget.onCancelWindowsCudaPack,
                          child: const Text('Cancel'),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: progress.status == ModelDownloadStatus.verifying || progress.totalBytes <= 0
                        ? null
                        : progress.fraction.clamp(0.0, 1.0),
                  ),
                ],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Icon(Icons.bolt_rounded, size: AppIconSize.control, color: colors.primary),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Optional NVIDIA CUDA 12 pack available', style: textTheme.labelLarge!.copyWith(color: colors.foreground)),
                        const SizedBox(height: 2),
                        Text(
                          'Vulkan already runs on your NVIDIA GPU so app updates stay light. Install the separate CUDA 12 pack once for native CUDA acceleration — it is saved outside the app and preserved across updates.',
                          style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  ShadButton.secondary(
                    key: const Key('hardware_install_cuda_pack_button'),
                    size: ShadButtonSize.sm,
                    leading: const Icon(Icons.download_rounded, size: AppIconSize.control),
                    onPressed: widget.onInstallWindowsCudaPack,
                    child: const Text('Install CUDA'),
                  ),
                ],
              ),
      ),
    );
  }

  static String _runtimeSubtitle(LocalRuntimeState state) {
    if (state.status == LocalRuntimeStatus.error) {
      return state.errorMessage ?? 'Could not initialize local runtime.';
    }
    final parts = <String>[];
    if (state.activeRuntimeName != null) {
      parts.add(state.activeRuntimeName!);
    }
    if (state.activeBackendName != null) {
      parts.add(state.activeBackendName!);
    }
    if (state.offloadedGpuLayers > 0 && state.activeNpuBackend == NpuBackendType.none) {
      parts.add('${state.offloadedGpuLayers} GPU layers');
    }
    if (state.activeContextSize != null) {
      parts.add('${state.activeContextSize} ctx');
    }
    if (state.estimatedMemoryBytes != null) {
      parts.add('~${formatByteSize(state.estimatedMemoryBytes!)} RAM');
    }
    if (state.usedCpuFallback && state.cpuFallbackReason != null) {
      parts.add('CPU fallback');
    }
    return parts.isEmpty ? 'In-app local runtime' : parts.join(' · ');
  }
}
