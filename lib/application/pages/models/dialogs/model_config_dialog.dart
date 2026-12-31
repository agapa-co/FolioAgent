import 'package:material_ui/material_ui.dart';
import 'package:folio_agent/application/core/utils/formatters.dart';
import 'package:folio_agent/application/core/widgets/overlays/app_dialog.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/i_hardware_detector.dart';
import 'package:folio_agent/domain/platform_info.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// One-tap presets (`Low memory`, `Balanced`, `High performance`) and advanced
/// runtime configuration dialog for an installed GGUF Chat LLM.
class ModelConfigDialog extends StatefulWidget {
  const ModelConfigDialog({
    super.key,
    required this.asset,
    required this.initialConfig,
    required this.hardware,
    required this.gpuSafeModeCpuOnly,
  });

  final ModelAsset asset;
  final LocalModelConfig initialConfig;
  final HardwareCapabilities hardware;
  final bool gpuSafeModeCpuOnly;

  @override
  State<ModelConfigDialog> createState() => _ModelConfigDialogState();
}

class _ModelConfigDialogState extends State<ModelConfigDialog> {
  late LocalModelConfig _config = widget.initialConfig;

  bool get _isMobile => isAndroid || isIOS;

  int get _maxContextLimit {
    final storedMax = widget.asset.ggufMetadata?.maxContextLength ?? widget.asset.maxSequenceLength;
    // Older imported.litertlm bundles stored the 4096 GGUF fallback; allow tuning
    // up to 32768 while the live RAM preview guards memory usage.
    if (widget.asset.format == ModelFormat.litertlm) {
      final effective = (storedMax == null || storedMax <= GgufModelMetadata.defaultContextFallback) ? 32768 : storedMax;
      return effective.clamp(1024, 32768);
    }
    final modelMax = storedMax ?? 8192;
    return modelMax.clamp(1024, 32768);
  }

  int get _maxGpuLayerSlider {
    final layers = widget.asset.ggufMetadata?.blockCount;
    if (layers != null && layers > 0) return layers;
    return 64;
  }

  void _applyPreset(LocalModelPreset preset) {
    setState(() {
      _config = LocalModelConfig.forPreset(
        preset,
        hardware: widget.hardware,
        metadata: widget.asset.ggufMetadata,
        format: widget.asset.format,
        isMobile: _isMobile,
        gpuSafeModeCpuOnly: widget.gpuSafeModeCpuOnly,
      ).copyWith(reasoningProfile: _config.reasoningProfile);
    });
  }

  void _updateCustom(LocalModelConfig Function(LocalModelConfig current) updater) {
    setState(() {
      _config = updater(_config).copyWith(preset: LocalModelPreset.custom);
    });
  }

  void _selectComputeDevice(LocalComputeDevice device, GpuBackendType preferredGpuType) {
    _updateCustom((c) {
      switch (device) {
        case LocalComputeDevice.cpu:
          return c.copyWith(computeDevice: LocalComputeDevice.cpu, gpuOffloadLayers: 0, preferredGpuBackend: GpuBackendType.none);
        case LocalComputeDevice.npu:
          return c.copyWith(computeDevice: LocalComputeDevice.npu, gpuOffloadLayers: 0, preferredGpuBackend: GpuBackendType.none);
        case LocalComputeDevice.gpu:
          final nextLayers = c.gpuOffloadLayers > 0
              ? c.gpuOffloadLayers
              : (widget.asset.format == ModelFormat.litertlm ? LocalModelConfig.allGpuLayersSentinel : _maxGpuLayerSlider);
          final nextBackend = c.preferredGpuBackend != GpuBackendType.none ? c.preferredGpuBackend : preferredGpuType;
          return c.copyWith(computeDevice: LocalComputeDevice.gpu, gpuOffloadLayers: nextLayers, preferredGpuBackend: nextBackend);
        case LocalComputeDevice.auto:
          final autoDefaults = LocalModelConfig.forPreset(
            _isMobile ? LocalModelPreset.lowMemory : LocalModelPreset.balanced,
            hardware: widget.hardware,
            metadata: widget.asset.ggufMetadata,
            format: widget.asset.format,
            isMobile: _isMobile,
            gpuSafeModeCpuOnly: widget.gpuSafeModeCpuOnly,
          );
          return c.copyWith(
            computeDevice: LocalComputeDevice.auto,
            gpuOffloadLayers: c.gpuOffloadLayers > 0 ? c.gpuOffloadLayers : autoDefaults.gpuOffloadLayers,
            preferredGpuBackend: c.preferredGpuBackend != GpuBackendType.none ? c.preferredGpuBackend : autoDefaults.preferredGpuBackend,
          );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final gpuAvailable = widget.hardware.hasGpuAcceleration && !widget.gpuSafeModeCpuOnly;
    final npuAvailable = widget.hardware.hasNpuForFormat(widget.asset.format) && !widget.gpuSafeModeCpuOnly;
    final availableGpus = widget.hardware.availableGpuBackends;
    final unavailableGpus = [
      for (final gpu in widget.hardware.gpuBackends)
        if (!gpu.isAvailable && gpu.type != GpuBackendType.none) gpu,
    ];
    final preferredGpuType = widget.hardware.preferredGpuBackend?.type ?? GpuBackendType.none;
    final activeGpuType =
        _config.preferredGpuBackend != GpuBackendType.none && availableGpus.any((g) => g.type == _config.preferredGpuBackend)
        ? _config.preferredGpuBackend
        : preferredGpuType;
    final preferredNpu = widget.hardware.preferredNpuForFormat(widget.asset.format);
    final unavailableNpuInfo = widget.hardware.npuBackends
        .where((n) => !n.isAvailable && n.supportsFormat(widget.asset.format))
        .firstOrNull;

    final assessment = ModelMemoryGuard.evaluateModelLoad(
      hardware: widget.hardware,
      fileSizeBytes: widget.asset.modelSize,
      metadata: widget.asset.ggufMetadata,
      contextLength: _config.contextSize,
      batchSize: _config.batchSize,
      isMobile: _isMobile,
      format: widget.asset.format,
    );

    final suitabilityTone = switch (assessment.suitability) {
      ModelHardwareSuitability.compatible => StatusPillTone.success,
      ModelHardwareSuitability.tightRam => StatusPillTone.warning,
      ModelHardwareSuitability.exceedsRam => StatusPillTone.warning,
    };

    final maxCores = widget.hardware.cpuCores.clamp(1, 32);
    final effectiveGpuLayers = _config.gpuOffloadLayers > _maxGpuLayerSlider ? _maxGpuLayerSlider : _config.gpuOffloadLayers;
    final showGpuBackendPicker =
        gpuAvailable &&
        availableGpus.length > 1 &&
        (_config.computeDevice == LocalComputeDevice.auto || _config.computeDevice == LocalComputeDevice.gpu);
    final allowGpuLayerSlider =
        gpuAvailable &&
        widget.asset.format == ModelFormat.gguf &&
        _config.computeDevice != LocalComputeDevice.cpu &&
        _config.computeDevice != LocalComputeDevice.npu;
    final reasoningInfo = ModelReasoningDetector.resolve(
      profile: _config.reasoningProfile,
      modelId: widget.asset.id,
      modelName: widget.asset.name,
      architecture: widget.asset.modelArchitecture,
      ggufMetadata: widget.asset.ggufMetadata,
    );

    final maxBodyHeight = (MediaQuery.sizeOf(context).height * 0.56).clamp(240.0, 520.0);

    return AppDialog(
      title: 'Model settings · ${widget.asset.name}',
      maxWidth: 520,
      actions: [
        ShadButton.ghost(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        ShadButton(
          key: const Key('model_config_save_button'),
          onPressed: () => Navigator.of(context).pop(_config),
          child: const Text('Save settings'),
        ),
      ],
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxBodyHeight),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Quality, generation speed, and RAM usage vary significantly with context window, batching, and GPU offloading.',
                style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
              ),
              const SizedBox(height: 12),
              Text('Preset profile', style: AppDialog.fieldLabelStyle(colors)),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (final preset in const [LocalModelPreset.lowMemory, LocalModelPreset.balanced, LocalModelPreset.highPerformance]) ...[
                    if (preset != LocalModelPreset.lowMemory) const SizedBox(width: 8),
                    Expanded(
                      child: _PresetOptionPill(
                        key: Key('preset_${preset.name}'),
                        label: preset.displayName,
                        selected: _config.preset == preset,
                        onTap: () => _applyPreset(preset),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              Text(
                _config.preset.summary,
                key: const Key('model_config_preset_summary'),
                style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
              ),
              const SizedBox(height: 12),
              DecoratedBox(
                key: const Key('model_config_memory_preview'),
                decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.lg)),
                child: Padding(
                  padding: const EdgeInsetsDirectional.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Estimated RAM: ~${formatByteSize(assessment.estimatedRequiredRamBytes)}',
                              style: textTheme.titleSmall!.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                            ),
                          ),
                          StatusPill(label: assessment.suitability.label, tone: suitabilityTone),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        assessment.canLoadSafely
                            ? assessment.summaryMessage
                            : '${assessment.summaryMessage} Loading is still allowed, though performance or stability may vary.',
                        style: textTheme.bodySmall!.copyWith(
                          color: assessment.canLoadSafely ? colors.mutedForeground : colors.warning,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text('Model reasoning type', style: AppDialog.fieldLabelStyle(colors)),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (final profile in ModelReasoningProfile.values) ...[
                    if (profile != ModelReasoningProfile.auto) const SizedBox(width: 8),
                    Expanded(
                      child: _PresetOptionPill(
                        key: Key('reasoning_profile_${profile.name}'),
                        label: profile.displayName,
                        selected: _config.reasoningProfile == profile,
                        onTap: () => setState(() => _config = _config.copyWith(reasoningProfile: profile)),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              Text(
                _reasoningHelperText(_config.reasoningProfile, reasoningInfo),
                key: const Key('model_config_reasoning_helper'),
                style: textTheme.bodySmall!.copyWith(
                  color: (_config.reasoningProfile == ModelReasoningProfile.auto && reasoningInfo.isUnknown)
                      ? colors.warning
                      : colors.mutedForeground,
                ),
              ),
              const SizedBox(height: 16),
              Text('Compute device', style: AppDialog.fieldLabelStyle(colors)),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (final device in LocalComputeDevice.values) ...[
                    if (device != LocalComputeDevice.auto) const SizedBox(width: 8),
                    Expanded(
                      child: _PresetOptionPill(
                        key: Key('compute_device_${device.name}'),
                        label: device.displayName,
                        selected: _config.computeDevice == device,
                        onTap: () => _selectComputeDevice(device, preferredGpuType),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              Text(
                _computeDeviceHelperText(
                  device: _config.computeDevice,
                  format: widget.asset.format,
                  gpuSafeModeCpuOnly: widget.gpuSafeModeCpuOnly,
                  gpuAvailable: gpuAvailable,
                  npuAvailable: npuAvailable,
                  preferredGpu: activeGpuType,
                  preferredNpu: preferredNpu,
                  unavailableNpu: unavailableNpuInfo,
                ),
                key: const Key('compute_device_helper'),
                style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
              ),
              if (showGpuBackendPicker) ...[
                const SizedBox(height: 12),
                Text('GPU backend', style: AppDialog.fieldLabelStyle(colors)),
                const SizedBox(height: 8),
                ShadSelect<GpuBackendType>(
                  key: const Key('config_gpu_backend_select'),
                  initialValue: availableGpus.any((g) => g.type == activeGpuType) ? activeGpuType : availableGpus.first.type,
                  onChanged: (nextBackend) {
                    if (nextBackend == null) return;
                    _updateCustom((c) => c.copyWith(preferredGpuBackend: nextBackend));
                  },
                  selectedOptionBuilder: (_, value) =>
                      Text(value.displayName, maxLines: 1, overflow: TextOverflow.ellipsis, style: textTheme.bodyMedium),
                  options: [
                    for (final gpu in availableGpus)
                      ShadOption(value: gpu.type, child: Text('${gpu.type.displayName} (${gpu.deviceName})')),
                  ],
                ),
              ],
              if (unavailableGpus.isNotEmpty &&
                  (_config.computeDevice == LocalComputeDevice.auto || _config.computeDevice == LocalComputeDevice.gpu)) ...[
                const SizedBox(height: 8),
                for (final gpu in unavailableGpus)
                  Text(
                    '${gpu.type.displayName} unavailable: ${gpu.unavailableReason ?? 'Required runtime libraries are missing.'}',
                    style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                  ),
              ],
              const SizedBox(height: 16),
              _SliderField(
                sliderKey: const Key('config_context_slider'),
                label: 'Context size',
                valueLabel: '${_config.contextSize} tokens',
                helper: 'Larger context retains longer documents & history but increases KV-cache RAM.',
                value: _config.contextSize.clamp(512, _maxContextLimit).toDouble(),
                min: 512,
                max: _maxContextLimit.toDouble(),
                divisions: ((_maxContextLimit - 512) ~/ 512).clamp(1, 64),
                onChanged: (v) => _updateCustom((c) => c.copyWith(contextSize: (v / 512).round() * 512)),
              ),
              const SizedBox(height: 12),
              _SliderField(
                sliderKey: const Key('config_threads_slider'),
                label: 'CPU threads',
                valueLabel: '${_config.cpuThreads} / $maxCores cores',
                helper: 'More threads accelerate prompt evaluation; leaving 1–2 cores free keeps search and UI responsive.',
                value: _config.cpuThreads.clamp(1, maxCores).toDouble(),
                min: 1,
                max: maxCores.toDouble(),
                divisions: maxCores > 1 ? maxCores - 1 : 1,
                onChanged: (v) => _updateCustom((c) => c.copyWith(cpuThreads: v.round())),
              ),
              const SizedBox(height: 12),
              _SliderField(
                sliderKey: const Key('config_batch_slider'),
                label: 'Batch size',
                valueLabel: '${_config.batchSize}',
                helper: 'Higher batch size speeds up prompt prefill at the cost of extra temporary scratch memory.',
                value: _config.batchSize.clamp(64, 1024).toDouble(),
                min: 64,
                max: 1024,
                divisions: 15,
                onChanged: (v) => _updateCustom((c) => c.copyWith(batchSize: (v / 64).round() * 64)),
              ),
              const SizedBox(height: 12),
              _SliderField(
                sliderKey: const Key('config_max_tokens_slider'),
                label: 'Max output tokens',
                valueLabel: '${_config.maxOutputTokens}',
                helper: 'Caps response length per turn so local generation finishes predictably.',
                value: _config.maxOutputTokens.clamp(128, 4096).toDouble(),
                min: 128,
                max: 4096,
                divisions: 31,
                onChanged: (v) => _updateCustom((c) => c.copyWith(maxOutputTokens: (v / 128).round() * 128)),
              ),
              const SizedBox(height: 12),
              _SliderField(
                sliderKey: const Key('config_temperature_slider'),
                label: 'Temperature',
                valueLabel: _config.temperature.toStringAsFixed(2),
                helper: 'Lower values (0.1–0.4) give focused factual answers; higher values increase creativity.',
                value: _config.temperature.clamp(0.0, 2.0),
                min: 0.0,
                max: 2.0,
                divisions: 40,
                onChanged: (v) => _updateCustom((c) => c.copyWith(temperature: double.parse(v.toStringAsFixed(2)))),
              ),
              const SizedBox(height: 12),
              _SliderField(
                sliderKey: const Key('config_top_p_slider'),
                label: 'Top-p sampling',
                valueLabel: _config.topP.toStringAsFixed(2),
                helper: 'Nucleus probability cutoff limiting candidate tokens at each decoding step.',
                value: _config.topP.clamp(0.1, 1.0),
                min: 0.1,
                max: 1.0,
                divisions: 18,
                onChanged: (v) => _updateCustom((c) => c.copyWith(topP: double.parse(v.toStringAsFixed(2)))),
              ),
              const SizedBox(height: 12),
              _SliderField(
                sliderKey: const Key('config_gpu_layers_slider'),
                label: 'GPU offload layers',
                valueLabel: widget.asset.format == ModelFormat.litertlm
                    ? (_config.computeDevice == LocalComputeDevice.cpu
                          ? 'CPU only'
                          : (_config.computeDevice == LocalComputeDevice.npu ? 'NPU' : 'LiteRT-LM auto'))
                    : (_config.computeDevice == LocalComputeDevice.npu
                          ? 'NPU offload'
                          : (!gpuAvailable || _config.computeDevice == LocalComputeDevice.cpu
                                ? 'CPU only'
                                : (effectiveGpuLayers == 0
                                      ? '0 (CPU only)'
                                      : '$effectiveGpuLayers layers (${activeGpuType.displayName})'))),
                helper: widget.asset.format == ModelFormat.litertlm
                    ? 'LiteRT-LM delegates the full model graph to the selected compute device.'
                    : (allowGpuLayerSlider
                          ? 'Offloads transformer layers to ${activeGpuType.displayName}. Automatic CPU fallback protects against driver errors.'
                          : (widget.gpuSafeModeCpuOnly
                                ? 'GPU safe mode is currently active after a previous accelerator error. Re-enable acceleration on the Models screen to unlock.'
                                : (_config.computeDevice == LocalComputeDevice.npu
                                      ? 'Layer slider applies to GPU offload; NPU execution manages partitioning automatically.'
                                      : (_config.computeDevice == LocalComputeDevice.cpu
                                            ? 'CPU-only compute mode selected above.'
                                            : 'No supported Vulkan/CUDA/OpenCL/HIP GPU backend was detected on this device; running safely on CPU.')))),
                value: allowGpuLayerSlider ? effectiveGpuLayers.toDouble() : 0.0,
                min: 0.0,
                max: _maxGpuLayerSlider.toDouble(),
                divisions: _maxGpuLayerSlider,
                enabled: allowGpuLayerSlider,
                onChanged: (v) {
                  final layers = v.round();
                  _updateCustom(
                    (c) => c.copyWith(gpuOffloadLayers: layers, preferredGpuBackend: layers > 0 ? activeGpuType : GpuBackendType.none),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _reasoningHelperText(ModelReasoningProfile selected, ResolvedReasoningClassification resolved) {
    if (selected == ModelReasoningProfile.nonReasoning) {
      return 'Non-reasoning mode active — uses the structured, step-ordered non-reasoning system prompt.';
    }
    if (selected == ModelReasoningProfile.reasoning) {
      return 'Reasoning mode active — uses the standard reasoning system prompt.';
    }
    if (resolved.isUnknown) {
      return 'Auto could not determine whether this model is reasoning or non-reasoning. Select Non-reasoning or Reasoning above.';
    }
    return 'Auto-detected as ${resolved.effectiveLabel} (${resolved.reason}). '
        '${resolved.isReasoning ? 'Uses the standard reasoning system prompt.' : 'Uses the structured non-reasoning system prompt.'}';
  }

  static String _computeDeviceHelperText({
    required LocalComputeDevice device,
    required ModelFormat format,
    required bool gpuSafeModeCpuOnly,
    required bool gpuAvailable,
    required bool npuAvailable,
    required GpuBackendType preferredGpu,
    required NpuBackendInfo? preferredNpu,
    required NpuBackendInfo? unavailableNpu,
  }) {
    if (gpuSafeModeCpuOnly && device != LocalComputeDevice.cpu) {
      return 'Safe mode is active after a previous accelerator failure — runtime will use CPU until re-enabled.';
    }
    return switch (device) {
      LocalComputeDevice.auto =>
        'Automatically chooses the best safe backend (${format.displayLabel}: '
            '${gpuAvailable ? preferredGpu.displayName : (npuAvailable && preferredNpu != null ? preferredNpu.deviceName : 'CPU')}).',
      LocalComputeDevice.cpu => 'Forces pure CPU execution with multi-threaded SIMD kernels.',
      LocalComputeDevice.gpu =>
        gpuAvailable
            ? 'Targets GPU acceleration (${preferredGpu.displayName}) with automatic CPU fallback if driver init fails.'
            : 'No GPU backend detected — runtime will fall back safely to CPU.',
      LocalComputeDevice.npu =>
        npuAvailable && preferredNpu != null
            ? 'Targets ${preferredNpu.deviceName} for ${format.displayLabel} with automatic CPU fallback.'
            : (unavailableNpu?.unavailableReason ??
                  'No supported NPU backend available for ${format.displayLabel} on this device — runtime will fall back to CPU.'),
    };
  }
}

class _PresetOptionPill extends StatelessWidget {
  const _PresetOptionPill({super.key, required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Material(
      color: selected ? colors.primary : colors.secondary,
      borderRadius: BorderRadius.circular(AppRadii.pill),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsetsDirectional.symmetric(horizontal: 8),
            child: Center(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.labelMedium!.copyWith(
                  color: selected ? colors.primaryForeground : colors.foreground,
                  leadingDistribution: TextLeadingDistribution.even,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SliderField extends StatelessWidget {
  const _SliderField({
    required this.sliderKey,
    required this.label,
    required this.valueLabel,
    required this.helper,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
    this.enabled = true,
  });

  final Key sliderKey;
  final String label;
  final String valueLabel;
  final String helper;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(label, style: textTheme.titleSmall)),
            Text(
              valueLabel,
              style: textTheme.labelMedium!.copyWith(color: colors.foreground, fontFeatures: const [FontFeature.tabularFigures()]),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text(helper, style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground)),
        Slider(
          key: sliderKey,
          value: value.clamp(min, max),
          min: min,
          max: max,
          divisions: divisions > 0 ? divisions : null,
          activeColor: colors.primary,
          inactiveColor: colors.secondary,
          onChanged: enabled ? onChanged : null,
        ),
      ],
    );
  }
}
