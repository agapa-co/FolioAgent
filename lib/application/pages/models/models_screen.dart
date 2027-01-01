import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/utils/formatters.dart';
import 'package:folio_agent/application/core/widgets/overlays/app_dialog.dart';
import 'package:folio_agent/application/core/widgets/layout/centered_page_body.dart';
import 'package:folio_agent/application/core/widgets/overlays/confirm_dialog.dart';
import 'package:folio_agent/application/core/widgets/status/empty_state.dart';
import 'package:folio_agent/application/core/widgets/components/file_drop_target.dart';
import 'package:folio_agent/application/core/widgets/components/horizontal_pill_strip.dart';
import 'package:folio_agent/application/core/widgets/status/live_pulse_dot.dart';
import 'package:folio_agent/application/core/widgets/status/power_guard.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/application/pages/models/dialogs/custom_ocr_dialogs.dart';
import 'package:folio_agent/application/pages/models/dialogs/custom_onnx_url_dialog.dart';
import 'package:folio_agent/application/pages/models/dialogs/custom_url_download_dialog.dart';
import 'package:folio_agent/application/pages/models/widgets/hardware_summary_card.dart';
import 'package:folio_agent/application/pages/models/dialogs/import_gguf_dialog.dart';
import 'package:folio_agent/application/pages/models/dialogs/model_config_dialog.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/i_file_picker.dart';
import 'package:folio_agent/domain/platform/i_hardware_detector.dart';
import 'package:folio_agent/domain/platform/i_local_model_runtime.dart';
import 'package:folio_agent/domain/platform/i_ocr_engine.dart';
import 'package:folio_agent/domain/platform_info.dart';
import 'package:folio_agent/domain/search/entities/document_embedding.dart';
import 'package:folio_agent/providers/system/background_sync_providers.dart';
import 'package:folio_agent/providers/ai/model_providers.dart';
import 'package:folio_agent/providers/ai/ocr_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/services/indexing/embedding_queue_service.dart';
import 'package:folio_agent/services/models/managers/embedding_model_manager.dart';
import 'package:folio_agent/services/models/managers/local_llm_model_manager.dart';
import 'package:folio_agent/services/models/managers/ocr_language_pack_manager.dart';
import 'package:folio_agent/services/platform/ocr/composite_ocr_engine.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:go_router/go_router.dart';

/// Dedicated Local Model Manager:
/// cleanly separates `Embedding`, `Chat LLM` (GGUF / in-app `llama.cpp`),
/// `Reranker`, and `OCR` roles with hardware capability & RAM guardrails,
/// catalog & custom-URL resumable downloads, SHA-256 verification, offline
/// `.gguf` and `.onnx` imports, presets/advanced settings, validation, and
/// live load/unload memory management.
class ModelsScreen extends ConsumerWidget {
  const ModelsScreen({super.key, this.embedded = false, this.onOpenSettingsMenu});

  /// When true, omits the standalone Back arrow and uses clean inline padding
  /// for rendering inside the desktop Settings split pane.
  final bool embedded;

  /// Optional callback shown as a leading menu trigger when embedded inside
  /// Settings on medium/narrow expanded screens where the category rail is
  /// presented as an inner drawer.
  final VoidCallback? onOpenSettingsMenu;

  Future<void> _refreshCatalog(WidgetRef ref) async {
    final result = await ref.read(modelManagerControllerProvider.notifier).refreshCatalog();
    if (!result.succeeded) {
      showAppToast(result.errorMessage ?? 'Could not refresh model catalog.', type: ToastificationType.error);
      return;
    }
    if (result.updatedCount > 0) {
      showAppToast(
        'Model catalog updated (${result.updatedCount} ${result.updatedCount == 1 ? 'model' : 'models'} refreshed)',
        type: ToastificationType.success,
      );
    } else {
      showAppToast('Model catalog is up to date', type: ToastificationType.info);
    }
  }

  Future<void> _downloadEntry(WidgetRef ref, ModelCatalogEntry entry, {ModelHardwareSuitability? suitability}) async {
    if (suitability == ModelHardwareSuitability.exceedsRam) {
      showAppToast(
        'Warning: "${entry.name}" may exceed this device\'s recommended RAM. Starting download anyway.',
        type: ToastificationType.warning,
      );
    }
    try {
      final asset = await ref.read(modelManagerControllerProvider.notifier).downloadCatalogModel(entry);
      if (asset != null) {
        showAppToast('Installed "${asset.name}"', type: ToastificationType.success);
      }
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    }
  }

  Future<void> _openCustomUrlDialog(BuildContext context, WidgetRef ref) async {
    final controller = ref.read(modelManagerControllerProvider.notifier);
    final request = await showDialog<CustomUrlGgufDownloadRequest>(context: context, builder: (_) => const CustomUrlDownloadDialog());
    if (request == null) return;
    try {
      final asset = await controller.downloadCustomUrlGguf(request);
      if (asset != null) {
        showAppToast('Installed "${asset.name}"', type: ToastificationType.success);
      }
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    }
  }

  Future<void> _resumeDownloadTask(WidgetRef ref, ModelDownloadTaskRecord task) async {
    try {
      final asset = await ref.read(modelManagerControllerProvider.notifier).resumeGgufDownloadTask(task);
      if (asset != null) {
        showAppToast('Installed "${asset.name}"', type: ToastificationType.success);
      }
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    }
  }

  Future<void> _activateModel(WidgetRef ref, ModelAsset asset) async {
    try {
      await ref.read(modelManagerControllerProvider.notifier).activateModel(asset);
      final msg = switch (asset.role) {
        ModelRole.embedding => 'Activated "${asset.name}". Re-embedding stored passages in background.',
        ModelRole.reranker => 'Activated reranker "${asset.name}".',
        ModelRole.chatLlm => 'Set "${asset.name}" as default on-device Chat LLM.',
        ModelRole.ocr => 'Activated OCR asset "${asset.name}".',
        ModelRole.speechToText => 'Activated offline speech-to-text model "${asset.name}".',
      };
      showAppToast(msg, type: ToastificationType.success);
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    }
  }

  Future<void> _loadChatModel(BuildContext context, WidgetRef ref, ModelAsset asset, {bool bypassPowerGuard = false}) async {
    // Capture providers before any await; model loading can outlive this screen
    // and `ref` must never be accessed after the widget unmounts.
    final runtime = ref.read(localModelRuntimeProvider);
    final controller = ref.read(modelManagerControllerProvider.notifier);

    Future<void> attemptLoad({required bool bypass}) async {
      try {
        await controller.loadChatModel(asset, bypassPowerGuard: bypass);
        final rt = runtime.currentState;
        if (rt.memoryWarning != null) {
          showAppToast('Loaded "${asset.name}" (${rt.activeBackendName ?? 'CPU'}) — ${rt.memoryWarning}', type: ToastificationType.warning);
        } else if (rt.usedCpuFallback && rt.cpuFallbackReason != null) {
          showAppToast(rt.cpuFallbackReason!, type: ToastificationType.warning);
        } else {
          showAppToast('Loaded "${asset.name}" (${rt.activeBackendName ?? 'CPU'})', type: ToastificationType.success);
        }
      } on PowerConstraintException catch (e) {
        if (!context.mounted) return;
        if (await showPowerOverrideDialog(context, e, confirmLabel: 'Load anyway')) {
          await attemptLoad(bypass: true);
        }
      } on UserFacingException catch (e) {
        showAppToast(e.message, type: ToastificationType.error);
      }
    }

    await attemptLoad(bypass: bypassPowerGuard);
  }

  Future<void> _unloadChatModel(WidgetRef ref) async {
    await ref.read(modelManagerControllerProvider.notifier).unloadChatModel();
    showAppToast('Unloaded local model and reclaimed memory');
  }

  Future<void> _unloadOcrModel(WidgetRef ref) async {
    final engine = ref.read(ocrEngineProvider);
    if (engine is CompositeOcrEngine) {
      await engine.unloadLoadedModels();
      ref.invalidate(ocrEngineStatusProvider);
      showAppToast('Unloaded OCR model from memory');
    }
  }

  Future<void> _validateModel(WidgetRef ref, ModelAsset asset) async {
    try {
      final result = await ref.read(modelManagerControllerProvider.notifier).validateModel(asset);
      showAppToast(result.message, type: result.isValid ? ToastificationType.success : ToastificationType.error);
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    }
  }

  Future<void> _openModelConfigDialog(BuildContext context, WidgetRef ref, ModelAsset asset) async {
    final controller = ref.read(modelManagerControllerProvider.notifier);
    final cachedHardware = ref.read(hardwareCapabilitiesProvider).asData?.value;
    final hardwareDetector = ref.read(hardwareDetectorProvider);
    final safeMode = ref.read(gpuSafeModeStatusProvider).asData?.value.isSafeMode ?? false;

    final currentConfig = await controller.getLocalModelConfig(asset);
    final hardware = cachedHardware ?? await hardwareDetector.detect();

    if (!context.mounted) return;
    final updated = await showDialog<LocalModelConfig>(
      context: context,
      builder: (_) => ModelConfigDialog(asset: asset, initialConfig: currentConfig, hardware: hardware, gpuSafeModeCpuOnly: safeMode),
    );
    if (updated == null) return;

    try {
      await controller.saveLocalModelConfig(asset, updated);
      showAppToast('Saved ${updated.preset.displayName} settings for "${asset.name}"', type: ToastificationType.success);
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    }
  }

  Future<void> _deleteModel(BuildContext context, WidgetRef ref, ModelAsset asset) async {
    final controller = ref.read(modelManagerControllerProvider.notifier);
    final modelsDir = ref.read(modelStorageDirectoryPathProvider).asData?.value;
    final isExternalLink =
        asset.isAndroidSafModel ||
        (asset.isImportedLocally &&
            (modelsDir == null || (!asset.modelPath.startsWith('$modelsDir/') && !asset.modelPath.startsWith('$modelsDir\\'))));
    final confirmed = await showConfirmDialog(
      context,
      title: isExternalLink ? 'Unlink local model?' : 'Delete local model?',
      message: isExternalLink
          ? (asset.role == ModelRole.embedding
                ? 'Unlinks "${asset.name}" from FolioAgent and removes its stored chunk vectors. The original model file on your device will not be deleted.'
                : 'Unlinks "${asset.name}" from FolioAgent. The original model file on your device will not be deleted.')
          : (asset.role == ModelRole.embedding
                ? 'Removes "${asset.name}" (${formatByteSize(asset.modelSize)}) from app storage and deletes its stored chunk vectors. Your documents and keyword index stay intact.'
                : 'Removes "${asset.name}" (${formatByteSize(asset.modelSize)}) from app storage.'),
      confirmLabel: isExternalLink ? 'Unlink' : 'Delete',
      destructive: true,
    );
    if (!confirmed) return;

    try {
      await controller.deleteModel(asset);
      showAppToast(isExternalLink ? 'Unlinked "${asset.name}"' : 'Removed "${asset.name}"');
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    }
  }

  Future<void> _exportModel(WidgetRef ref, ModelAsset asset) async {
    try {
      final exportedPath = await ref.read(modelManagerControllerProvider.notifier).exportInstalledModel(asset);
      if (exportedPath == null) return;
      showAppToast('Exported "${asset.name}" to $exportedPath', type: ToastificationType.success);
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    } catch (e) {
      showAppToast('Could not export "${asset.name}": $e', type: ToastificationType.error);
    }
  }

  Future<void> _importModelZip(WidgetRef ref, {ModelRole? preferredRole}) async {
    final filePicker = ref.read(filePickerProvider);
    final picked = await filePicker.pickFile(
      dialogTitle: 'Select exported model bundle (.zip)',
      allowedTypes: const [
        FileTypeFilter(
          label: 'Exported Model Bundle (.zip)',
          extensions: ['zip'],
          mimeTypes: ['application/zip', 'application/x-zip-compressed', 'application/octet-stream'],
        ),
      ],
    );
    if (picked == null) return;

    try {
      final asset = await ref
          .read(modelManagerControllerProvider.notifier)
          .importModelZip(zipLocator: picked.locator, fileName: picked.displayName, preferredRole: preferredRole);
      showAppToast('Imported "${asset.name}" from ZIP bundle', type: ToastificationType.success);
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    } catch (e) {
      showAppToast('Could not import model ZIP: $e', type: ToastificationType.error);
    }
  }

  Future<void> _copyModelsPath(String path) async {
    await Clipboard.setData(ClipboardData(text: path));
    showAppToast('Copied models folder path', type: ToastificationType.success);
  }

  Future<void> _openModelsFolder(WidgetRef ref) async {
    try {
      await ref.read(modelManagerControllerProvider.notifier).openModelsFolder();
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    } catch (e) {
      showAppToast('Could not open models folder: $e', type: ToastificationType.error);
    }
  }

  Future<void> _openImportOnnxDialog(
    BuildContext context,
    WidgetRef ref,
    ModelRole defaultRole, {
    PickedFile? initialModelFile,
    PickedFile? initialTokenizerFile,
  }) async {
    final filePicker = ref.read(filePickerProvider);
    final controller = ref.read(modelManagerControllerProvider.notifier);
    final initialRole = defaultRole == ModelRole.reranker ? ModelRole.reranker : ModelRole.embedding;
    final request = await showDialog<LocalOnnxImportRequest>(
      context: context,
      builder: (dialogContext) => _ImportLocalOnnxDialog(
        initialRole: initialRole,
        filePicker: filePicker,
        initialModelFile: initialModelFile,
        initialTokenizerFile: initialTokenizerFile,
        onImportZip: () {
          Navigator.of(dialogContext).pop();
          unawaited(_importModelZip(ref, preferredRole: initialRole));
        },
      ),
    );
    if (request == null) return;

    try {
      final asset = await controller.importLocalOnnxModel(request);
      showAppToast('Imported "${asset.name}" locally', type: ToastificationType.success);
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    } catch (e) {
      showAppToast('Could not import ONNX model: $e', type: ToastificationType.error);
    }
  }

  Future<void> _openCustomUrlOnnxDialog(BuildContext context, WidgetRef ref, ModelRole defaultRole) async {
    final controller = ref.read(modelManagerControllerProvider.notifier);
    final request = await showDialog<CustomUrlOnnxDownloadRequest>(
      context: context,
      builder: (_) => CustomUrlOnnxDownloadDialog(initialRole: defaultRole),
    );
    if (request == null) return;
    try {
      final asset = await controller.downloadCustomUrlOnnx(request);
      if (asset != null) {
        showAppToast('Installed "${asset.name}"', type: ToastificationType.success);
      }
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    }
  }

  Future<void> _openImportOcrDialog(
    BuildContext context,
    WidgetRef ref, {
    PickedFile? initialVlmModel,
    PickedFile? initialVlmMmproj,
    bool preferVlm = false,
  }) async {
    final filePicker = ref.read(filePickerProvider);
    final controller = ref.read(modelManagerControllerProvider.notifier);
    final result = await showDialog<OcrModelImportResult>(
      context: context,
      builder: (dialogContext) => ImportOcrModelDialog(
        filePicker: filePicker,
        initialVlmModel: initialVlmModel,
        initialVlmMmproj: initialVlmMmproj,
        preferVlm: preferVlm,
        onImportZip: () {
          Navigator.of(dialogContext).pop();
          unawaited(_importModelZip(ref, preferredRole: ModelRole.ocr));
        },
      ),
    );
    if (result == null) return;
    try {
      switch (result) {
        case TrainedDataOcrImportResult():
          final asset = await controller.importLocalOcrPack(
            locator: result.locator,
            fileName: result.fileName,
            languageCodeOverride: result.languageCodeOverride,
          );
          showAppToast('Installed "${asset.name}" offline', type: ToastificationType.success);
        case VlmGgufOcrImportResult():
          final asset = await controller.importLocalVlmOcrModel(result.request);
          showAppToast('Imported "${asset.name}" offline', type: ToastificationType.success);
      }
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    } catch (e) {
      showAppToast('Could not import OCR model: $e', type: ToastificationType.error);
    }
  }

  Future<void> _openCustomUrlOcrDialog(BuildContext context, WidgetRef ref) async {
    final controller = ref.read(modelManagerControllerProvider.notifier);
    final result = await showDialog<CustomUrlOcrDownloadResult>(context: context, builder: (_) => const CustomUrlOcrDownloadDialog());
    if (result == null) return;
    try {
      switch (result) {
        case CustomUrlTrainedDataResult():
          final asset = await controller.downloadCustomUrlTrainedData(
            url: result.url,
            languageCodeOverride: result.languageCodeOverride,
            displayName: result.displayName,
            expectedSha256: result.expectedSha256,
          );
          if (asset != null) {
            showAppToast('Installed "${asset.name}" offline', type: ToastificationType.success);
          }
        case CustomUrlVlmOcrResult():
          final asset = await controller.downloadCustomUrlVlmOcr(result.request);
          if (asset != null) {
            showAppToast('Installed "${asset.name}" offline', type: ToastificationType.success);
          }
      }
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    } catch (e) {
      showAppToast('Could not download OCR model: $e', type: ToastificationType.error);
    }
  }

  Future<void> _handleDroppedModelPaths(BuildContext context, WidgetRef ref, List<String> paths) async {
    final zipPaths = <String>[];
    final ggufPaths = <String>[];
    final onnxPaths = <String>[];
    final tokenizerPaths = <String>[];
    final trainedDataPaths = <String>[];

    for (final raw in paths) {
      final lower = raw.toLowerCase();
      if (lower.endsWith('.zip')) {
        zipPaths.add(raw);
      } else if (lower.endsWith('.gguf') || lower.endsWith('.litertlm')) {
        ggufPaths.add(raw);
      } else if (lower.endsWith('.onnx')) {
        onnxPaths.add(raw);
      } else if (lower.endsWith('.traineddata')) {
        trainedDataPaths.add(raw);
      } else if (lower.endsWith('.json') || lower.endsWith('.txt') || lower.endsWith('.model')) {
        tokenizerPaths.add(raw);
      }
    }

    if (zipPaths.isEmpty && ggufPaths.isEmpty && onnxPaths.isEmpty && trainedDataPaths.isEmpty) {
      showAppToast(
        'Drop .zip (exported model bundle), .gguf / .litertlm (Chat LLM), .onnx (Embedding/Reranker), or .traineddata (OCR) files to import.',
        type: ToastificationType.warning,
      );
      return;
    }

    final controller = ref.read(modelManagerControllerProvider.notifier);
    if (zipPaths.isNotEmpty) {
      final currentRole = ref.read(modelManagerControllerProvider);
      for (final path in zipPaths) {
        final locator = DocumentLocator.nativePath(path);
        try {
          final asset = await controller.importModelZip(zipLocator: locator, fileName: locator.displayLabel, preferredRole: currentRole);
          showAppToast('Imported "${asset.name}" from ZIP bundle', type: ToastificationType.success);
        } on UserFacingException catch (e) {
          showAppToast(e.message, type: ToastificationType.error);
        }
      }
      return;
    }
    if (trainedDataPaths.isNotEmpty) {
      controller.selectRoleTab(ModelRole.ocr);
      for (final path in trainedDataPaths) {
        final locator = DocumentLocator.nativePath(path);
        try {
          final asset = await controller.importLocalOcrPack(locator: locator, fileName: locator.displayLabel);
          showAppToast('Installed "${asset.name}" offline', type: ToastificationType.success);
        } on UserFacingException catch (e) {
          showAppToast(e.message, type: ToastificationType.error);
        }
      }
      return;
    }
    if (ggufPaths.isNotEmpty) {
      final currentRole = ref.read(modelManagerControllerProvider);
      if (currentRole == ModelRole.ocr && context.mounted) {
        String? mmprojPath;
        String? mainModelPath;
        for (final path in ggufPaths) {
          if (path.toLowerCase().contains('mmproj')) {
            mmprojPath ??= path;
          } else {
            mainModelPath ??= path;
          }
        }
        final modelLoc = mainModelPath != null ? DocumentLocator.nativePath(mainModelPath) : null;
        final mmprojLoc = mmprojPath != null ? DocumentLocator.nativePath(mmprojPath) : null;
        await _openImportOcrDialog(
          context,
          ref,
          preferVlm: true,
          initialVlmModel: modelLoc != null ? PickedFile(locator: modelLoc, displayName: modelLoc.displayLabel) : null,
          initialVlmMmproj: mmprojLoc != null ? PickedFile(locator: mmprojLoc, displayName: mmprojLoc.displayLabel) : null,
        );
        return;
      }
      controller.selectRoleTab(ModelRole.chatLlm);
      for (final path in ggufPaths) {
        final locator = DocumentLocator.nativePath(path);
        final fileName = locator.displayLabel;
        final displayName = fileName.replaceAll(RegExp(r'\.(gguf|litertlm)$', caseSensitive: false), '');
        try {
          final asset = await controller.importLocalGgufModel(
            LocalGgufImportRequest(displayName: displayName, ggufLocator: locator, fileName: fileName, setAsActive: true),
          );
          showAppToast('Imported "${asset.name}" locally', type: ToastificationType.success);
        } on UserFacingException catch (e) {
          showAppToast(e.message, type: ToastificationType.error);
        }
      }
      return;
    }

    if (onnxPaths.isNotEmpty && context.mounted) {
      final currentRole = ref.read(modelManagerControllerProvider);
      final targetRole = currentRole == ModelRole.reranker ? ModelRole.reranker : ModelRole.embedding;
      controller.selectRoleTab(targetRole);
      final modelLocator = DocumentLocator.nativePath(onnxPaths.first);
      final modelPicked = PickedFile(locator: modelLocator, displayName: modelLocator.displayLabel);
      final tokPicked = tokenizerPaths.isEmpty
          ? null
          : PickedFile(
              locator: DocumentLocator.nativePath(tokenizerPaths.first),
              displayName: DocumentLocator.nativePath(tokenizerPaths.first).displayLabel,
            );
      await _openImportOnnxDialog(context, ref, targetRole, initialModelFile: modelPicked, initialTokenizerFile: tokPicked);
    }
  }

  Future<void> _openImportGgufDialog(BuildContext context, WidgetRef ref) async {
    final filePicker = ref.read(filePickerProvider);
    final controller = ref.read(modelManagerControllerProvider.notifier);
    final request = await showDialog<LocalGgufImportRequest>(
      context: context,
      builder: (dialogContext) => ImportLocalGgufDialog(
        filePicker: filePicker,
        onImportZip: () {
          Navigator.of(dialogContext).pop();
          unawaited(_importModelZip(ref, preferredRole: ModelRole.chatLlm));
        },
      ),
    );
    if (request == null) return;

    try {
      final asset = await controller.importLocalGgufModel(request);
      showAppToast('Imported "${asset.name}" locally', type: ToastificationType.success);
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    } catch (e) {
      showAppToast('Could not import local LLM: $e', type: ToastificationType.error);
    }
  }

  Future<void> _reembedLibrary(WidgetRef ref, {bool forceReset = false}) async {
    try {
      final result = await ref.read(modelManagerControllerProvider.notifier).reembedActiveLibrary(forceResetExisting: forceReset);
      if (result != null && !result.isRunning && !result.isPaused && result.errorMessage == null && !result.hasPendingWork) {
        showAppToast('Library re-embedding complete', type: ToastificationType.success);
      }
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    }
  }

  Future<void> _installWindowsCudaPack(WidgetRef ref) async {
    final controller = ref.read(modelManagerControllerProvider.notifier);
    try {
      final status = await controller.installWindowsCudaPack();
      if (status.isInstalled) {
        showAppToast(
          'Installed CUDA 12 pack. Load (or reload) your model to use CUDA — restart FolioAgent if CUDA does not activate immediately.',
          type: ToastificationType.success,
        );
      }
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    } catch (e) {
      showAppToast('Could not install CUDA 12 pack: $e', type: ToastificationType.error);
    }
  }

  Future<void> _uninstallWindowsCudaPack(BuildContext context, WidgetRef ref) async {
    final controller = ref.read(modelManagerControllerProvider.notifier);
    final confirmed = await showConfirmDialog(
      context,
      title: 'Remove CUDA 12 pack?',
      message:
          'Removes the external CUDA 12 runtime libraries stored outside the app. FolioAgent will continue running on your GPU via Vulkan.',
      confirmLabel: 'Remove',
      destructive: true,
    );
    if (!confirmed) return;
    try {
      await controller.uninstallWindowsCudaPack();
      showAppToast('Removed CUDA 12 pack. Using Vulkan GPU.');
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final selectedRole = ref.watch(modelManagerControllerProvider);
    final allModels = ref.watch(installedModelsProvider).asData?.value ?? const <ModelAsset>[];
    final activeEmbedding = ref.watch(activeEmbeddingModelProvider).asData?.value;
    final activeReranker = ref.watch(activeRerankerModelProvider).asData?.value;
    final activeChatLlm = ref.watch(activeChatLlmModelProvider).asData?.value;
    final activeOcrModel = ref.watch(activeOcrModelProvider).asData?.value;
    final downloads = ref.watch(modelDownloadsSnapshotProvider).asData?.value ?? const <String, ModelDownloadProgress>{};
    final persistedTasks = ref.watch(modelDownloadTasksProvider).asData?.value ?? const <ModelDownloadTaskRecord>[];
    final queueSnapshot = ref.watch(embeddingQueueSnapshotProvider).asData?.value;
    final coverage = ref.watch(embeddingCoverageProvider).asData?.value ?? const EmbeddingCoverageStats();
    final hardware = ref.watch(hardwareCapabilitiesProvider).asData?.value;
    final availableRam = ref.watch(availableRamBytesProvider).asData?.value ?? (hardware?.availableRamBytes ?? 4 * 1024 * 1024 * 1024);
    final storageBreakdown = ref.watch(modelStorageBreakdownProvider).asData?.value;
    final storageDirectoryPath = ref.watch(modelStorageDirectoryPathProvider).asData?.value;
    final runtimeState = ref.watch(localRuntimeStateProvider).asData?.value ?? const LocalRuntimeState();
    final gpuSafeModeInfo = ref.watch(gpuSafeModeStatusProvider).asData?.value;
    final windowsCudaPackStatus = ref.watch(windowsCudaPackStatusProvider).asData?.value;
    final windowsCudaPackProgress = ref.watch(windowsCudaPackProgressProvider).asData?.value;
    final ocrConfig = ref.watch(ocrSettingsProvider);
    final ocrStatusAsync = ref.watch(ocrEngineStatusProvider);
    final powerState = ref.watch(batteryPowerStateProvider).asData?.value;
    final powerPolicy = ref.watch(backgroundSyncSettingsProvider.select((s) => s.powerPolicy));
    final activeImport = ref.watch(activeModelImportProvider);
    final activeGgufImportProgress = [
      for (final entry in downloads.entries)
        if (entry.key.startsWith('local_import_') && entry.value.isActive) entry.value,
    ];

    final allCatalogEntries = ref.watch(modelCatalogEntriesProvider).asData?.value ?? ModelCatalogRegistry.allEntries;
    final installedForRole = allModels.where((m) => m.role == selectedRole).toList();
    final installedIds = {for (final m in allModels) m.id};
    final catalogForRole = switch (selectedRole) {
      ModelRole.embedding || ModelRole.reranker => [
        for (final entry in allCatalogEntries)
          if (entry.role == selectedRole) entry,
      ],
      ModelRole.chatLlm => [
        for (final entry in allCatalogEntries)
          if (entry.role == ModelRole.chatLlm) entry,
      ],
      ModelRole.ocr => [
        for (final entry in allCatalogEntries)
          if (entry.role == ModelRole.ocr && entry.format == ModelFormat.traineddata) entry,
      ],
      ModelRole.speechToText => [
        for (final entry in allCatalogEntries)
          if (entry.role == ModelRole.speechToText) entry,
      ],
    };
    final neuralOcrEntries = [
      for (final entry in allCatalogEntries)
        if (entry.role == ModelRole.ocr && entry.format == ModelFormat.onnx && entry.isMultiFileBundle) entry,
    ];
    final vlmOcrEntries = [
      for (final entry in allCatalogEntries)
        if (entry.role == ModelRole.ocr && entry.format == ModelFormat.gguf) entry,
    ];
    final catalogIds = {for (final c in allCatalogEntries) c.id};
    final customPendingTasks = [
      for (final task in persistedTasks)
        if (task.role == selectedRole && !catalogIds.contains(task.id) && !installedIds.contains(task.id)) task,
    ];
    final isMobile = isAndroid || isIOS;
    final isShort = context.isShortViewport;
    final bottomPadding = isShort ? 24.0 : 32.0;

    return FileDropTarget(
      onPathsDropped: (paths) => _handleDroppedModelPaths(context, ref, paths),
      overlayTitle: 'Drop model files to import',
      overlaySubtitle:
          'Drop exported .zip model bundles, .gguf / .litertlm Chat LLMs, .onnx bundles, or .traineddata OCR packs to import offline.',
      overlayIcon: Icons.memory_rounded,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final normalScale = MediaQuery.textScalerOf(context).scale(1) <= 1.35;
          final showExpandedActions = constraints.maxWidth >= AppBreakpoints.compactMax && normalScale;

          return Scaffold(
            backgroundColor: colors.ground,
            appBar: AppBar(
              backgroundColor: colors.ground,
              toolbarHeight: isShort ? 48 : null,
              automaticallyImplyLeading: false,
              leading: onOpenSettingsMenu != null
                  ? IconButton(
                      key: const Key('settings_open_menu_button'),
                      tooltip: 'Settings menu',
                      icon: const Icon(Icons.menu_rounded),
                      onPressed: onOpenSettingsMenu,
                    )
                  : ((embedded || context.isExpanded)
                        ? null
                        : IconButton(
                            tooltip: 'Back',
                            icon: const Icon(Icons.arrow_back_rounded),
                            onPressed: () {
                              if (context.canPop()) {
                                context.pop();
                              } else {
                                context.go('/settings');
                              }
                            },
                          )),
              title: Text('Local Models', style: textTheme.titleLarge),
              actions: [
                IconButton(
                  key: const Key('models_refresh_catalog_button'),
                  tooltip: 'Refresh model catalog',
                  icon: const Icon(Icons.sync_rounded),
                  onPressed: () => unawaited(_refreshCatalog(ref)),
                ),
                if (showExpandedActions)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 8),
                    child: ShadButton.outline(
                      key: const Key('models_import_zip_button'),
                      size: ShadButtonSize.sm,
                      leading: const Icon(Icons.folder_zip_rounded, size: AppIconSize.control),
                      onPressed: () => unawaited(_importModelZip(ref, preferredRole: selectedRole)),
                      child: const Text('Import .zip'),
                    ),
                  )
                else
                  IconButton(
                    key: const Key('models_import_zip_button'),
                    tooltip: 'Import exported model (.zip)',
                    icon: const Icon(Icons.folder_zip_rounded),
                    onPressed: () => unawaited(_importModelZip(ref, preferredRole: selectedRole)),
                  ),
                if (selectedRole == ModelRole.embedding || selectedRole == ModelRole.reranker) ...[
                  if (showExpandedActions) ...[
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 8),
                      child: ShadButton.outline(
                        key: const Key('models_custom_url_onnx_button'),
                        size: ShadButtonSize.sm,
                        leading: const Icon(Icons.link_rounded, size: AppIconSize.control),
                        onPressed: () => unawaited(_openCustomUrlOnnxDialog(context, ref, selectedRole)),
                        child: const Text('URL'),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 16),
                      child: ShadButton.secondary(
                        key: const Key('models_import_onnx_button'),
                        size: ShadButtonSize.sm,
                        leading: const Icon(Icons.upload_file_rounded, size: AppIconSize.control),
                        onPressed: () => unawaited(_openImportOnnxDialog(context, ref, selectedRole)),
                        child: const Text('Import .onnx'),
                      ),
                    ),
                  ] else ...[
                    IconButton(
                      key: const Key('models_custom_url_onnx_button'),
                      tooltip: 'Download ONNX model from URL',
                      icon: const Icon(Icons.link_rounded),
                      onPressed: () => unawaited(_openCustomUrlOnnxDialog(context, ref, selectedRole)),
                    ),
                    IconButton(
                      key: const Key('models_import_onnx_button'),
                      tooltip: 'Import .onnx',
                      icon: const Icon(Icons.upload_file_rounded),
                      onPressed: () => unawaited(_openImportOnnxDialog(context, ref, selectedRole)),
                    ),
                  ],
                ] else if (selectedRole == ModelRole.chatLlm) ...[
                  if (showExpandedActions) ...[
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 8),
                      child: ShadButton.outline(
                        key: const Key('models_custom_url_button'),
                        size: ShadButtonSize.sm,
                        leading: const Icon(Icons.link_rounded, size: AppIconSize.control),
                        onPressed: () => unawaited(_openCustomUrlDialog(context, ref)),
                        child: const Text('URL'),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 16),
                      child: ShadButton.secondary(
                        key: const Key('models_import_gguf_button'),
                        size: ShadButtonSize.sm,
                        leading: const Icon(Icons.upload_file_rounded, size: AppIconSize.control),
                        onPressed: () => unawaited(_openImportGgufDialog(context, ref)),
                        child: const Text('Import LLM'),
                      ),
                    ),
                  ] else ...[
                    IconButton(
                      key: const Key('models_custom_url_button'),
                      tooltip: 'Download local LLM from URL',
                      icon: const Icon(Icons.link_rounded),
                      onPressed: () => unawaited(_openCustomUrlDialog(context, ref)),
                    ),
                    IconButton(
                      key: const Key('models_import_gguf_button'),
                      tooltip: 'Import .gguf or .litertlm',
                      icon: const Icon(Icons.upload_file_rounded),
                      onPressed: () => unawaited(_openImportGgufDialog(context, ref)),
                    ),
                  ],
                ] else if (selectedRole == ModelRole.ocr) ...[
                  if (showExpandedActions) ...[
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 8),
                      child: ShadButton.outline(
                        key: const Key('models_custom_url_ocr_button'),
                        size: ShadButtonSize.sm,
                        leading: const Icon(Icons.link_rounded, size: AppIconSize.control),
                        onPressed: () => unawaited(_openCustomUrlOcrDialog(context, ref)),
                        child: const Text('URL'),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 16),
                      child: ShadButton.secondary(
                        key: const Key('models_import_traineddata_button'),
                        size: ShadButtonSize.sm,
                        leading: const Icon(Icons.upload_file_rounded, size: AppIconSize.control),
                        onPressed: () => unawaited(_openImportOcrDialog(context, ref)),
                        child: const Text('Import OCR'),
                      ),
                    ),
                  ] else ...[
                    IconButton(
                      key: const Key('models_custom_url_ocr_button'),
                      tooltip: 'Download OCR model from URL',
                      icon: const Icon(Icons.link_rounded),
                      onPressed: () => unawaited(_openCustomUrlOcrDialog(context, ref)),
                    ),
                    IconButton(
                      key: const Key('models_import_traineddata_button'),
                      tooltip: 'Import local OCR model',
                      icon: const Icon(Icons.upload_file_rounded),
                      onPressed: () => unawaited(_openImportOcrDialog(context, ref)),
                    ),
                  ],
                ],
              ],
            ),
            body: CenteredListView(
              listKey: const Key('models_scroll_list'),
              padding: EdgeInsetsDirectional.fromSTEB(16, 8, 16, bottomPadding),
              children: [
                HorizontalPillStrip(
                  padding: EdgeInsetsDirectional.zero,
                  showScrollButtons: false,
                  children: [
                    _RoleFilterPill(
                      key: const Key('models_role_embedding'),
                      label: 'Embedding (${allModels.where((m) => m.role == ModelRole.embedding).length})',
                      selected: selectedRole == ModelRole.embedding,
                      onTap: () => ref.read(modelManagerControllerProvider.notifier).selectRoleTab(ModelRole.embedding),
                    ),
                    _RoleFilterPill(
                      key: const Key('models_role_chatLlm'),
                      label: 'Chat LLMs (${allModels.where((m) => m.role == ModelRole.chatLlm).length})',
                      selected: selectedRole == ModelRole.chatLlm,
                      onTap: () => ref.read(modelManagerControllerProvider.notifier).selectRoleTab(ModelRole.chatLlm),
                    ),
                    _RoleFilterPill(
                      key: const Key('models_role_reranker'),
                      label: 'Reranker (${allModels.where((m) => m.role == ModelRole.reranker).length})',
                      selected: selectedRole == ModelRole.reranker,
                      onTap: () => ref.read(modelManagerControllerProvider.notifier).selectRoleTab(ModelRole.reranker),
                    ),
                    _RoleFilterPill(
                      key: const Key('models_role_ocr'),
                      label: allModels.any((m) => m.role == ModelRole.ocr)
                          ? 'OCR (${allModels.where((m) => m.role == ModelRole.ocr).length})'
                          : 'OCR',
                      selected: selectedRole == ModelRole.ocr,
                      onTap: () => ref.read(modelManagerControllerProvider.notifier).selectRoleTab(ModelRole.ocr),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                HardwareSummaryCard(
                  powerState: powerState,
                  powerPolicy: powerPolicy,
                  hardware: hardware,
                  storageBreakdown: storageBreakdown,
                  storagePath: storageDirectoryPath,
                  isMobile: isMobile,
                  onCopyStoragePath: storageDirectoryPath == null ? null : () => unawaited(_copyModelsPath(storageDirectoryPath)),
                  onOpenStorageFolder: (!isMobile && storageDirectoryPath != null) ? () => unawaited(_openModelsFolder(ref)) : null,
                  runtimeState: runtimeState,
                  gpuSafeMode: gpuSafeModeInfo?.isSafeMode ?? false,
                  gpuSafeModeReason: gpuSafeModeInfo?.reason,
                  onRefresh: () => unawaited(ref.read(modelManagerControllerProvider.notifier).refreshHardware()),
                  onUnloadModel: () => unawaited(_unloadChatModel(ref)),
                  onResetGpuSafeMode: () => unawaited(ref.read(modelManagerControllerProvider.notifier).clearGpuSafeMode()),
                  windowsCudaPackStatus: windowsCudaPackStatus,
                  windowsCudaPackProgress: windowsCudaPackProgress,
                  onInstallWindowsCudaPack: () => unawaited(_installWindowsCudaPack(ref)),
                  onCancelWindowsCudaPack: () => ref.read(modelManagerControllerProvider.notifier).cancelWindowsCudaPackDownload(),
                  onUninstallWindowsCudaPack: () => unawaited(_uninstallWindowsCudaPack(context, ref)),
                ),
                const SizedBox(height: 16),
                if (queueSnapshot != null && (queueSnapshot.isRunning || queueSnapshot.isPaused)) ...[
                  _EmbeddingMigrationCard(
                    snapshot: queueSnapshot,
                    onPause: () => ref.read(modelManagerControllerProvider.notifier).pauseEmbedding(),
                    onResume: () => unawaited(_reembedLibrary(ref)),
                    onCancel: () => unawaited(ref.read(modelManagerControllerProvider.notifier).cancelEmbedding()),
                  ),
                  const SizedBox(height: 16),
                ],
                if (selectedRole == ModelRole.chatLlm && activeGgufImportProgress.isNotEmpty) ...[
                  for (final imp in activeGgufImportProgress) ...[
                    _ActiveModelImportCard(
                      title: imp.modelName,
                      stageMessage: imp.stageMessage ?? 'Importing local LLM...',
                      downloadedBytes: imp.downloadedBytes,
                      totalBytes: imp.totalBytes,
                    ),
                    const SizedBox(height: 12),
                  ],
                ],
                if (activeImport != null && activeImport.role == selectedRole) ...[
                  _ActiveModelImportCard(
                    title: activeImport.title,
                    stageMessage: activeImport.stageMessage,
                    downloadedBytes: activeImport.downloadedBytes,
                    totalBytes: activeImport.totalBytes,
                  ),
                  const SizedBox(height: 12),
                ],
                if (selectedRole == ModelRole.ocr)
                  _OcrRoleSection(
                    ocrConfig: ocrConfig,
                    ocrStatusAsync: ocrStatusAsync,
                    hardware: hardware,
                    isMobile: isMobile,
                    installedOcrAssets: installedForRole,
                    activeOcrModelId: activeOcrModel?.id,
                    vlmOcrEntries: vlmOcrEntries,
                    neuralOcrEntries: neuralOcrEntries,
                    catalogEntries: catalogForRole,
                    downloads: downloads,
                    onUnloadOcrModel: () => unawaited(_unloadOcrModel(ref)),
                    onActivateVlm: (asset) => unawaited(_activateModel(ref, asset)),
                    onDeactivateVlm: () => unawaited(ref.read(modelManagerControllerProvider.notifier).deactivateRole(ModelRole.ocr)),
                    onDownloadPack: (entry, suitability) => unawaited(_downloadEntry(ref, entry, suitability: suitability)),
                    onPauseDownload: (id) => ref.read(modelManagerControllerProvider.notifier).pauseDownload(id),
                    onCancelDownload: (id) => unawaited(ref.read(modelManagerControllerProvider.notifier).cancelDownload(id)),
                    onExportPack: (asset) => unawaited(_exportModel(ref, asset)),
                    onDeletePack: (asset) => unawaited(_deleteModel(context, ref, asset)),
                  )
                else ...[
                  if (customPendingTasks.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsetsDirectional.only(start: 4, bottom: 8),
                      child: Text('Paused & custom downloads', style: textTheme.titleSmall!.copyWith(color: colors.mutedForeground)),
                    ),
                    for (final task in customPendingTasks) ...[
                      _PersistedDownloadTaskCard(
                        task: task,
                        liveProgress: downloads[task.id],
                        onResume: () => unawaited(_resumeDownloadTask(ref, task)),
                        onPause: () => ref.read(modelManagerControllerProvider.notifier).pauseDownload(task.id),
                        onCancel: () => unawaited(ref.read(modelManagerControllerProvider.notifier).cancelDownload(task.id)),
                      ),
                      const SizedBox(height: 12),
                    ],
                    const SizedBox(height: 12),
                  ],
                  Padding(
                    padding: const EdgeInsetsDirectional.only(start: 4, bottom: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(switch (selectedRole) {
                            ModelRole.embedding => 'Installed embedding models',
                            ModelRole.chatLlm => 'Installed on-device Chat LLMs (GGUF / LiteRT-LM)',
                            ModelRole.reranker => 'Installed rerankers',
                            ModelRole.ocr => 'Installed OCR engines',
                            ModelRole.speechToText => 'Installed offline Speech-to-Text models',
                          }, style: textTheme.titleSmall!.copyWith(color: colors.mutedForeground)),
                        ),
                        if (selectedRole == ModelRole.embedding && activeEmbedding != null)
                          Text(
                            '${coverage.embeddedChunks}/${coverage.totalChunks} passages embedded',
                            style: textTheme.labelMedium!.copyWith(
                              color: colors.mutedForeground,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (installedForRole.isEmpty &&
                      !(selectedRole == ModelRole.chatLlm && activeGgufImportProgress.isNotEmpty) &&
                      !(activeImport != null && activeImport.role == selectedRole))
                    DecoratedBox(
                      decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.xl)),
                      child: EmptyState(
                        key: selectedRole == ModelRole.chatLlm
                            ? const Key('models_chat_llm_empty_state')
                            : (allModels.isEmpty ? const Key('models_empty_state') : Key('models_role_empty_${selectedRole.name}')),
                        icon: selectedRole == ModelRole.chatLlm ? Icons.smart_toy_rounded : Icons.memory_rounded,
                        title: switch (selectedRole) {
                          ModelRole.embedding => 'No local embedding model installed',
                          ModelRole.chatLlm => 'No local Chat LLM installed',
                          ModelRole.reranker => 'No local reranker installed',
                          ModelRole.ocr => 'No OCR pack installed',
                          ModelRole.speechToText => 'No Speech-to-Text pack installed',
                        },
                        subtitle: switch (selectedRole) {
                          ModelRole.embedding =>
                            'FolioAgent never downloads models automatically. Keyword search works offline right away — download a multilingual ONNX model below or import a local .onnx bundle for semantic & hybrid search.',
                          ModelRole.chatLlm =>
                            'Run GGUF and LiteRT-LM models 100% offline inside FolioAgent with zero external server (CPU, GPU, or NPU). Download a hardware-checked model below, paste a custom URL, or import a local .gguf / .litertlm file.',
                          ModelRole.reranker =>
                            'Optional cross-encoder rerankers improve precision in High quality search mode. Download one below or import a local ONNX reranker.',
                          ModelRole.ocr => '',
                          ModelRole.speechToText =>
                            'Optional quantized ONNX Whisper and Moonshine models transcribe local audio files (.mp3, .wav, .m4a, .ogg, .flac) 100% offline.',
                        },
                        action: selectedRole == ModelRole.chatLlm
                            ? Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                alignment: WrapAlignment.center,
                                children: [
                                  ShadButton.secondary(
                                    key: const Key('models_empty_import_gguf_button'),
                                    leading: const Icon(Icons.upload_file_rounded, size: AppIconSize.control),
                                    onPressed: () => unawaited(_openImportGgufDialog(context, ref)),
                                    child: const Text('Import local LLM'),
                                  ),
                                  ShadButton.outline(
                                    key: const Key('models_empty_custom_url_button'),
                                    leading: const Icon(Icons.link_rounded, size: AppIconSize.control),
                                    onPressed: () => unawaited(_openCustomUrlDialog(context, ref)),
                                    child: const Text('From URL'),
                                  ),
                                  ShadButton.outline(
                                    key: const Key('models_empty_import_zip_button'),
                                    leading: const Icon(Icons.folder_zip_rounded, size: AppIconSize.control),
                                    onPressed: () => unawaited(_importModelZip(ref, preferredRole: ModelRole.chatLlm)),
                                    child: const Text('Import .zip'),
                                  ),
                                ],
                              )
                            : Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                alignment: WrapAlignment.center,
                                children: [
                                  ShadButton.secondary(
                                    leading: const Icon(Icons.upload_file_rounded, size: AppIconSize.control),
                                    onPressed: () => unawaited(_openImportOnnxDialog(context, ref, selectedRole)),
                                    child: const Text('Import .onnx'),
                                  ),
                                  ShadButton.outline(
                                    key: const Key('models_empty_custom_url_onnx_button'),
                                    leading: const Icon(Icons.link_rounded, size: AppIconSize.control),
                                    onPressed: () => unawaited(_openCustomUrlOnnxDialog(context, ref, selectedRole)),
                                    child: const Text('From URL'),
                                  ),
                                  ShadButton.outline(
                                    key: const Key('models_empty_import_zip_button'),
                                    leading: const Icon(Icons.folder_zip_rounded, size: AppIconSize.control),
                                    onPressed: () => unawaited(_importModelZip(ref, preferredRole: selectedRole)),
                                    child: const Text('Import .zip'),
                                  ),
                                ],
                              ),
                      ),
                    )
                  else
                    for (final asset in installedForRole) ...[
                      if (selectedRole == ModelRole.chatLlm)
                        _InstalledChatLlmCard(
                          asset: asset,
                          isActive: activeChatLlm?.id == asset.id,
                          runtimeState: runtimeState,
                          assessment: hardware != null
                              ? ModelMemoryGuard.evaluateModelLoad(
                                  hardware: hardware,
                                  fileSizeBytes: asset.modelSize,
                                  metadata: asset.ggufMetadata,
                                  isMobile: isMobile,
                                  format: asset.format,
                                )
                              : null,
                          onLoad: () => unawaited(_loadChatModel(context, ref, asset)),
                          onUnload: () => unawaited(_unloadChatModel(ref)),
                          onActivate: () => unawaited(_activateModel(ref, asset)),
                          onDeactivate: () =>
                              unawaited(ref.read(modelManagerControllerProvider.notifier).deactivateRole(ModelRole.chatLlm)),
                          onConfigure: () => unawaited(_openModelConfigDialog(context, ref, asset)),
                          onValidate: () => unawaited(_validateModel(ref, asset)),
                          onExport: () => unawaited(_exportModel(ref, asset)),
                          onDelete: () => unawaited(_deleteModel(context, ref, asset)),
                        )
                      else
                        _InstalledModelCard(
                          asset: asset,
                          isActive: (selectedRole == ModelRole.embedding ? activeEmbedding?.id : activeReranker?.id) == asset.id,
                          coverage: selectedRole == ModelRole.embedding && activeEmbedding?.id == asset.id ? coverage : null,
                          isEmbeddingRunning: queueSnapshot?.isRunning ?? false,
                          onActivate: () => unawaited(_activateModel(ref, asset)),
                          onDeactivate: () => unawaited(ref.read(modelManagerControllerProvider.notifier).deactivateRole(asset.role)),
                          onReembed: () => unawaited(_reembedLibrary(ref, forceReset: false)),
                          onRebuildAllEmbeddings: () => unawaited(_reembedLibrary(ref, forceReset: true)),
                          onExport: () => unawaited(_exportModel(ref, asset)),
                          onDelete: () => unawaited(_deleteModel(context, ref, asset)),
                        ),
                      const SizedBox(height: 12),
                    ],
                  const SizedBox(height: 16),
                  Padding(
                    padding: const EdgeInsetsDirectional.only(start: 4, bottom: 8),
                    child: Text(switch (selectedRole) {
                      ModelRole.embedding => 'Curated multilingual ONNX catalog',
                      ModelRole.chatLlm => 'Curated offline Chat LLM catalog (llama.cpp / LiteRT-LM)',
                      ModelRole.reranker => 'Optional local reranker catalog',
                      ModelRole.ocr => 'Offline OCR packs',
                      ModelRole.speechToText => 'Optional offline Speech-to-Text catalog (Whisper / Moonshine ONNX)',
                    }, style: textTheme.titleSmall!.copyWith(color: colors.mutedForeground)),
                  ),
                  for (final entry in catalogForRole) ...[
                    Builder(
                      builder: (context) {
                        final entrySuitability = hardware != null
                            ? ModelMemoryGuard.evaluateCatalogEntry(hardware: hardware, entry: entry, isMobile: isMobile).suitability
                            : entry.evaluateSuitability(availableRamBytes: availableRam);
                        return _CatalogModelCard(
                          entry: entry,
                          isInstalled: installedIds.contains(entry.id),
                          suitability: entrySuitability,
                          downloadProgress: downloads[entry.id] ?? _progressFromPersistedTask(persistedTasks, entry.id),
                          onDownload: () => unawaited(_downloadEntry(ref, entry, suitability: entrySuitability)),
                          onPause: () => ref.read(modelManagerControllerProvider.notifier).pauseDownload(entry.id),
                          onCancel: () => unawaited(ref.read(modelManagerControllerProvider.notifier).cancelDownload(entry.id)),
                        );
                      },
                    ),
                    const SizedBox(height: 12),
                  ],
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  static ModelDownloadProgress? _progressFromPersistedTask(List<ModelDownloadTaskRecord> tasks, String catalogId) {
    for (final task in tasks) {
      if (task.id == catalogId && (task.status == ModelDownloadStatus.paused || task.status == ModelDownloadStatus.failed)) {
        return ModelDownloadProgress(
          catalogId: task.id,
          modelName: task.displayName,
          status: task.status,
          downloadedBytes: task.downloadedBytes,
          totalBytes: task.totalBytes,
          stageMessage: task.status == ModelDownloadStatus.paused ? 'Paused (resume available)' : null,
          errorMessage: task.errorMessage,
        );
      }
    }
    return null;
  }
}

class _ActiveModelImportCard extends StatelessWidget {
  const _ActiveModelImportCard({required this.title, required this.stageMessage, this.downloadedBytes = 0, this.totalBytes = 0});

  final String title;
  final String stageMessage;
  final int downloadedBytes;
  final int totalBytes;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final hasRatio = totalBytes > 0 && downloadedBytes > 0 && downloadedBytes <= totalBytes;
    final fraction = hasRatio ? (downloadedBytes / totalBytes).clamp(0.0, 1.0) : null;

    return Semantics(
      liveRegion: true,
      label: 'Importing $title: $stageMessage',
      child: DecoratedBox(
        key: const Key('models_active_import_card'),
        decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.xl)),
        child: Padding(
          padding: const EdgeInsetsDirectional.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const SizedBox.square(dimension: AppIconSize.control, child: CircularProgressIndicator(strokeWidth: 2)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(title, style: textTheme.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                  const SizedBox(width: 8),
                  const StatusPill(label: 'Importing', icon: Icons.hourglass_top_rounded, tone: StatusPillTone.warning),
                ],
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(AppRadii.pill),
                child: LinearProgressIndicator(
                  value: fraction,
                  minHeight: 8,
                  semanticsLabel: 'Import progress for $title',
                  backgroundColor: colors.secondary,
                  valueColor: AlwaysStoppedAnimation<Color>(colors.primary),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(stageMessage, style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground)),
                  ),
                  if (downloadedBytes > 0)
                    Text(
                      totalBytes > 0
                          ? '${formatByteSize(downloadedBytes)} / ${formatByteSize(totalBytes)}'
                          : formatByteSize(downloadedBytes),
                      style: textTheme.labelMedium!.copyWith(
                        color: colors.mutedForeground,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InstalledChatLlmCard extends StatelessWidget {
  const _InstalledChatLlmCard({
    required this.asset,
    required this.isActive,
    required this.runtimeState,
    required this.assessment,
    required this.onLoad,
    required this.onUnload,
    required this.onActivate,
    required this.onDeactivate,
    required this.onConfigure,
    required this.onValidate,
    required this.onExport,
    required this.onDelete,
  });

  final ModelAsset asset;
  final bool isActive;
  final LocalRuntimeState runtimeState;
  final ModelMemoryAssessment? assessment;
  final VoidCallback onLoad;
  final VoidCallback onUnload;
  final VoidCallback onActivate;
  final VoidCallback onDeactivate;
  final VoidCallback onConfigure;
  final VoidCallback onValidate;
  final VoidCallback onExport;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final meta = asset.ggufMetadata;

    final isThisLoaded = runtimeState.isLoaded && runtimeState.loadedModelId == asset.id;
    final isThisLoading = runtimeState.status == LocalRuntimeStatus.loading && runtimeState.loadedModelId == asset.id;
    final suitability = assessment?.suitability;
    final suitabilityTone = switch (suitability) {
      ModelHardwareSuitability.compatible => StatusPillTone.success,
      ModelHardwareSuitability.tightRam => StatusPillTone.warning,
      ModelHardwareSuitability.exceedsRam => StatusPillTone.warning,
      null => StatusPillTone.neutral,
    };

    return DecoratedBox(
      key: Key('installed_model_${asset.id}'),
      decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.xl)),
      child: Padding(
        padding: const EdgeInsetsDirectional.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.smart_toy_rounded, size: AppIconSize.standard, color: colors.foreground),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(asset.name, style: textTheme.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                      const SizedBox(height: 2),
                      Text(
                        '${asset.modelArchitecture} · ${formatByteSize(asset.modelSize)}'
                        '${asset.maxSequenceLength != null ? ' · ${asset.maxSequenceLength} max ctx' : ''}'
                        '${meta?.blockCount != null ? ' · ${meta!.blockCount} layers' : ''}',
                        style: textTheme.bodySmall!.copyWith(
                          color: colors.mutedForeground,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (isThisLoaded)
                  StatusPill(
                    key: Key('model_loaded_pill_${asset.id}'),
                    label: 'Loaded (${runtimeState.activeBackendName ?? 'CPU'})',
                    icon: Icons.bolt_rounded,
                    tone: StatusPillTone.success,
                    filled: true,
                  )
                else if (isThisLoading)
                  const StatusPill(label: 'Loading...', icon: Icons.hourglass_top_rounded, tone: StatusPillTone.warning)
                else if (isActive)
                  const StatusPill(label: 'Default', icon: Icons.check_circle_rounded, tone: StatusPillTone.success),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                StatusPill(label: asset.format.displayLabel),
                if (isThisLoaded && runtimeState.activeRuntimeName != null) StatusPill(label: runtimeState.activeRuntimeName!),
                if (asset.quantization != null) StatusPill(label: asset.quantization!),
                if (suitability != null) StatusPill(label: suitability.label, tone: suitabilityTone),
                if (assessment != null)
                  StatusPill(label: '~${formatByteSize(assessment!.estimatedRequiredRamBytes)} RAM', icon: Icons.memory_rounded),
                if (asset.isChecksumVerified)
                  const StatusPill(label: 'SHA-256 verified', icon: Icons.verified_rounded, tone: StatusPillTone.success),
                if (asset.isImportedLocally) const StatusPill(label: 'Linked', icon: Icons.link_rounded),
                if (asset.license != null) StatusPill(label: asset.license!),
              ],
            ),
            if (assessment != null && !assessment!.canLoadSafely) ...[
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.warning_amber_rounded, size: AppIconSize.inline, color: colors.warning),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${assessment!.summaryMessage} You can still load and run this model, though performance or stability may vary.',
                      style: textTheme.bodySmall!.copyWith(color: colors.warning, fontFeatures: const [FontFeature.tabularFigures()]),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (isThisLoaded)
                        ShadButton.outline(
                          key: Key('model_unload_${asset.id}'),
                          size: ShadButtonSize.sm,
                          leading: const Icon(Icons.eject_rounded, size: AppIconSize.control),
                          onPressed: onUnload,
                          child: const Text('Unload'),
                        )
                      else
                        ShadButton(
                          key: Key('model_load_${asset.id}'),
                          size: ShadButtonSize.sm,
                          enabled: !isThisLoading,
                          leading: const Icon(Icons.play_arrow_rounded, size: AppIconSize.control),
                          onPressed: onLoad,
                          child: Text(isThisLoading ? 'Loading...' : 'Load'),
                        ),
                      if (!isActive)
                        ShadButton.secondary(
                          key: Key('model_activate_${asset.id}'),
                          size: ShadButtonSize.sm,
                          leading: const Icon(Icons.check_rounded, size: AppIconSize.control),
                          onPressed: onActivate,
                          child: const Text('Set default'),
                        )
                      else
                        ShadButton.outline(
                          key: Key('model_deactivate_${asset.id}'),
                          size: ShadButtonSize.sm,
                          onPressed: onDeactivate,
                          child: const Text('Unset default'),
                        ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  key: Key('model_more_${asset.id}'),
                  useRootNavigator: true,
                  tooltip: 'Model actions',
                  icon: Icon(Icons.more_vert_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                  onSelected: (action) {
                    switch (action) {
                      case 'configure':
                        onConfigure();
                      case 'validate':
                        onValidate();
                      case 'export':
                        onExport();
                      case 'delete':
                        onDelete();
                    }
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      key: Key('model_configure_${asset.id}'),
                      value: 'configure',
                      child: Row(
                        children: [
                          Icon(Icons.tune_rounded, size: AppIconSize.control, color: colors.foreground),
                          const SizedBox(width: 8),
                          const Expanded(child: Text('Configure')),
                        ],
                      ),
                    ),
                    PopupMenuItem(
                      key: Key('model_validate_${asset.id}'),
                      value: 'validate',
                      child: Row(
                        children: [
                          Icon(Icons.verified_user_rounded, size: AppIconSize.control, color: colors.foreground),
                          const SizedBox(width: 8),
                          const Expanded(child: Text('Validate integrity')),
                        ],
                      ),
                    ),
                    PopupMenuItem(
                      key: Key('model_export_${asset.id}'),
                      value: 'export',
                      child: Row(
                        children: [
                          Icon(Icons.ios_share_rounded, size: AppIconSize.control, color: colors.foreground),
                          const SizedBox(width: 8),
                          const Expanded(child: Text('Export copy')),
                        ],
                      ),
                    ),
                    PopupMenuItem(
                      key: Key('model_delete_${asset.id}'),
                      value: 'delete',
                      child: Row(
                        children: [
                          Icon(Icons.delete_outline_rounded, size: AppIconSize.control, color: colors.destructive),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text('Delete', style: textTheme.bodyMedium!.copyWith(color: colors.destructive)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PersistedDownloadTaskCard extends StatelessWidget {
  const _PersistedDownloadTaskCard({
    required this.task,
    required this.liveProgress,
    required this.onResume,
    required this.onPause,
    required this.onCancel,
  });

  final ModelDownloadTaskRecord task;
  final ModelDownloadProgress? liveProgress;
  final VoidCallback onResume;
  final VoidCallback onPause;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isDownloading = liveProgress?.isActive ?? false;
    final received = liveProgress?.downloadedBytes ?? task.downloadedBytes;
    final total = liveProgress?.totalBytes ?? task.totalBytes;
    final fraction = total > 0 ? (received / total).clamp(0.0, 1.0) : null;

    return DecoratedBox(
      key: Key('download_task_${task.id}'),
      decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.xl)),
      child: Padding(
        padding: const EdgeInsetsDirectional.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(task.displayName, style: textTheme.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
                const SizedBox(width: 8),
                StatusPill(
                  label: isDownloading ? 'Downloading' : (task.status == ModelDownloadStatus.failed ? 'Failed' : 'Paused'),
                  tone: task.status == ModelDownloadStatus.failed ? StatusPillTone.destructive : StatusPillTone.warning,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Directionality(
              textDirection: TextDirection.ltr,
              child: Text(
                task.sourceUrl,
                style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadii.pill),
              child: LinearProgressIndicator(
                value: fraction,
                minHeight: 8,
                semanticsLabel: 'Download progress for ${task.displayName}',
                backgroundColor: colors.secondary,
                valueColor: AlwaysStoppedAnimation<Color>(isDownloading ? colors.primary : colors.warning),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              total > 0 ? '${formatByteSize(received)} / ${formatByteSize(total)}' : '${formatByteSize(received)} downloaded',
              style: textTheme.labelMedium!.copyWith(color: colors.mutedForeground, fontFeatures: const [FontFeature.tabularFigures()]),
            ),
            if (task.errorMessage != null && !isDownloading) ...[
              const SizedBox(height: 4),
              Text(task.errorMessage!, style: textTheme.bodySmall!.copyWith(color: colors.destructive)),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (isDownloading)
                  ShadButton.secondary(
                    size: ShadButtonSize.sm,
                    leading: const Icon(Icons.pause_rounded, size: AppIconSize.control),
                    onPressed: onPause,
                    child: const Text('Pause'),
                  )
                else
                  ShadButton(
                    size: ShadButtonSize.sm,
                    leading: const Icon(Icons.play_arrow_rounded, size: AppIconSize.control),
                    onPressed: onResume,
                    child: const Text('Resume'),
                  ),
                ShadButton.ghost(
                  size: ShadButtonSize.sm,
                  foregroundColor: colors.destructive,
                  onPressed: onCancel,
                  child: const Text('Cancel'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _OcrRoleSection extends StatefulWidget {
  const _OcrRoleSection({
    required this.ocrConfig,
    required this.ocrStatusAsync,
    required this.hardware,
    required this.isMobile,
    required this.installedOcrAssets,
    required this.activeOcrModelId,
    required this.vlmOcrEntries,
    required this.neuralOcrEntries,
    required this.catalogEntries,
    required this.downloads,
    required this.onUnloadOcrModel,
    required this.onActivateVlm,
    required this.onDeactivateVlm,
    required this.onDownloadPack,
    required this.onPauseDownload,
    required this.onCancelDownload,
    required this.onExportPack,
    required this.onDeletePack,
  });

  final OcrConfig ocrConfig;
  final AsyncValue<OcrEngineStatus> ocrStatusAsync;
  final HardwareCapabilities? hardware;
  final bool isMobile;
  final List<ModelAsset> installedOcrAssets;
  final String? activeOcrModelId;
  final List<ModelCatalogEntry> vlmOcrEntries;
  final List<ModelCatalogEntry> neuralOcrEntries;
  final List<ModelCatalogEntry> catalogEntries;
  final Map<String, ModelDownloadProgress> downloads;
  final VoidCallback onUnloadOcrModel;
  final ValueChanged<ModelAsset> onActivateVlm;
  final VoidCallback onDeactivateVlm;
  final void Function(ModelCatalogEntry entry, ModelHardwareSuitability? suitability) onDownloadPack;
  final ValueChanged<String> onPauseDownload;
  final ValueChanged<String> onCancelDownload;
  final ValueChanged<ModelAsset> onExportPack;
  final ValueChanged<ModelAsset> onDeletePack;

  @override
  State<_OcrRoleSection> createState() => _OcrRoleSectionState();
}

class _OcrRoleSectionState extends State<_OcrRoleSection> {
  final _packFilterController = TextEditingController();
  bool _showLicenseDetails = false;
  OcrHardwareTier? _selectedTier;
  String _packQuery = '';

  @override
  void dispose() {
    _packFilterController.dispose();
    super.dispose();
  }

  Map<OcrHardwareTier, List<ModelCatalogEntry>> _groupModelsByTier() {
    final grouped = <OcrHardwareTier, List<ModelCatalogEntry>>{
      for (final tier in OcrHardwareTier.values) tier: <ModelCatalogEntry>[],
    };
    for (final entry in widget.neuralOcrEntries) {
      final tier = entry.ocrTier ?? OcrHardwareTier.eco;
      grouped[tier]!.add(entry);
    }
    for (final entry in widget.vlmOcrEntries) {
      final tier = entry.ocrTier ?? OcrHardwareTier.low;
      grouped[tier]!.add(entry);
    }
    for (final list in grouped.values) {
      list.sort((a, b) {
        if (a.isTierPrimary != b.isTierPrimary) return a.isTierPrimary ? -1 : 1;
        return 0;
      });
    }
    return grouped;
  }

  ModelHardwareSuitability _evaluateSuitability(ModelCatalogEntry entry) {
    final hw = widget.hardware;
    if (hw != null) {
      return ModelMemoryGuard.evaluateCatalogEntry(hardware: hw, entry: entry, isMobile: widget.isMobile).suitability;
    }
    return ModelHardwareSuitability.compatible;
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final activeLangs = widget.ocrConfig.effectiveLanguages.toSet();
    final installedIds = {for (final a in widget.installedOcrAssets) a.id};
    final recommendedTier = ModelMemoryGuard.recommendOcrTier(hardware: widget.hardware, isMobile: widget.isMobile);
    final groupedByTier = _groupModelsByTier();
    final totalTieredCount = widget.neuralOcrEntries.length + widget.vlmOcrEntries.length;
    final visibleTiers = _selectedTier != null
        ? [_selectedTier!]
        : [
            for (final tier in OcrHardwareTier.values)
              if (groupedByTier[tier]!.isNotEmpty) tier,
          ];

    final normalizedQuery = _packQuery.trim().toLowerCase();
    final filteredCatalogEntries = normalizedQuery.isEmpty
        ? widget.catalogEntries
        : [
            for (final entry in widget.catalogEntries)
              if (entry.name.toLowerCase().contains(normalizedQuery) ||
                  entry.languagesSummary.toLowerCase().contains(normalizedQuery) ||
                  (entry.ocrLanguageCode?.toLowerCase().contains(normalizedQuery) ?? false))
                entry,
          ];

    return Column(
      key: const Key('models_ocr_section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ActiveOcrStatusCard(
          ocrStatusAsync: widget.ocrStatusAsync,
          ocrConfig: widget.ocrConfig,
          onUnloadModel: widget.onUnloadOcrModel,
        ),
        const SizedBox(height: 16),
        if (widget.installedOcrAssets.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 4, bottom: 8),
            child: Text(
              'Installed in-app OCR (${widget.installedOcrAssets.length})',
              style: textTheme.titleSmall!.copyWith(color: colors.mutedForeground),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.xl)),
            child: Column(
              children: [
                for (var i = 0; i < widget.installedOcrAssets.length; i++) ...[
                  if (i > 0) Divider(height: 1, thickness: 1, color: colors.border),
                  _CompactInstalledOcrRow(
                    asset: widget.installedOcrAssets[i],
                    isActive: widget.installedOcrAssets[i].format == ModelFormat.gguf
                        ? widget.activeOcrModelId == widget.installedOcrAssets[i].id
                        : (widget.installedOcrAssets[i].format == ModelFormat.onnx ||
                              activeLangs.contains(OcrLanguagePackManager.languageCodeForAsset(widget.installedOcrAssets[i]))),
                    onToggleActiveVlm: widget.installedOcrAssets[i].format == ModelFormat.gguf
                        ? () {
                            final item = widget.installedOcrAssets[i];
                            if (widget.activeOcrModelId == item.id) {
                              widget.onDeactivateVlm();
                            } else {
                              widget.onActivateVlm(item);
                            }
                          }
                        : null,
                    onExport: () => widget.onExportPack(widget.installedOcrAssets[i]),
                    onDelete: () => widget.onDeletePack(widget.installedOcrAssets[i]),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (totalTieredCount > 0) ...[
          Column(
            key: const Key('models_vlm_ocr_catalog_card'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 4, end: 4, bottom: 10),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('Offline OCR by hardware tier', style: textTheme.titleSmall!.copyWith(color: colors.mutedForeground)),
                    InkWell(
                      key: const Key('ocr_recommended_tier_chip'),
                      borderRadius: BorderRadius.circular(AppRadii.pill),
                      onTap: () => setState(() {
                        _selectedTier = _selectedTier == recommendedTier ? null : recommendedTier;
                      }),
                      child: StatusPill(
                        label: 'Recommended: ${recommendedTier.displayName}',
                        icon: Icons.auto_awesome_rounded,
                        tone: StatusPillTone.primary,
                      ),
                    ),
                  ],
                ),
              ),
              HorizontalPillStrip(
                padding: EdgeInsetsDirectional.zero,
                showScrollButtons: false,
                children: [
                  _OcrTierFilterChip(
                    key: const Key('ocr_tier_filter_all'),
                    label: 'All ($totalTieredCount)',
                    selected: _selectedTier == null,
                    onTap: () => setState(() => _selectedTier = null),
                  ),
                  for (final tier in OcrHardwareTier.values)
                    if (groupedByTier[tier]!.isNotEmpty)
                      _OcrTierFilterChip(
                        key: Key('ocr_tier_filter_${tier.name}'),
                        label: tier.displayName,
                        selected: _selectedTier == tier,
                        isRecommended: tier == recommendedTier,
                        onTap: () => setState(() {
                          _selectedTier = _selectedTier == tier ? null : tier;
                        }),
                      ),
                ],
              ),
              const SizedBox(height: 12),
              for (final tier in visibleTiers) ...[
                _buildTierSection(
                  context: context,
                  tier: tier,
                  entries: groupedByTier[tier]!,
                  isRecommendedTier: tier == recommendedTier,
                  installedIds: installedIds,
                ),
                const SizedBox(height: 14),
              ],
            ],
          ),
        ],
        const SizedBox(height: 2),
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 4, bottom: 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Tesseract language packs (${widget.catalogEntries.length})',
                  style: textTheme.titleSmall!.copyWith(color: colors.mutedForeground),
                ),
              ),
              Text('Apache-2.0 · Offline', style: textTheme.labelMedium!.copyWith(color: colors.mutedForeground)),
            ],
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.xl)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.all(12),
                child: ShadInput(
                  key: const Key('models_ocr_pack_search_input'),
                  controller: _packFilterController,
                  placeholder: const Text('Filter languages (e.g. Persian, English, fas)...'),
                  padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
                  constraints: const BoxConstraints(minHeight: 40),
                  leading: Padding(
                    padding: const EdgeInsetsDirectional.only(end: 8),
                    child: Icon(Icons.search_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                  ),
                  trailing: _packQuery.isNotEmpty
                      ? IconButton(
                          tooltip: 'Clear language filter',
                          icon: Icon(Icons.close_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                          onPressed: () {
                            _packFilterController.clear();
                            setState(() => _packQuery = '');
                          },
                        )
                      : null,
                  onChanged: (value) => setState(() => _packQuery = value),
                ),
              ),
              Divider(height: 1, thickness: 1, color: colors.border),
              if (filteredCatalogEntries.isEmpty)
                Padding(
                  padding: const EdgeInsetsDirectional.all(16),
                  child: Text(
                    'No language pack matched "$_packQuery". You can also import any .traineddata file.',
                    style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                  ),
                )
              else
                for (var i = 0; i < filteredCatalogEntries.length; i++) ...[
                  if (i > 0) Divider(height: 1, thickness: 1, color: colors.border),
                  _CompactOcrPackRow(
                    entry: filteredCatalogEntries[i],
                    isInstalled: installedIds.contains(filteredCatalogEntries[i].id),
                    suitability: ModelHardwareSuitability.compatible,
                    downloadProgress: widget.downloads[filteredCatalogEntries[i].id],
                    onDownload: () => widget.onDownloadPack(filteredCatalogEntries[i], ModelHardwareSuitability.compatible),
                    onPause: () => widget.onPauseDownload(filteredCatalogEntries[i].id),
                    onCancel: () => widget.onCancelDownload(filteredCatalogEntries[i].id),
                  ),
                ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildTierSection({
    required BuildContext context,
    required OcrHardwareTier tier,
    required List<ModelCatalogEntry> entries,
    required bool isRecommendedTier,
    required Set<String> installedIds,
  }) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isEco = tier == OcrHardwareTier.eco;

    return Column(
      key: Key('ocr_tier_group_${tier.name}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(4, 2, 4, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(tier.displayName, style: textTheme.titleSmall!.copyWith(color: colors.foreground)),
                    if (isRecommendedTier)
                      const StatusPill(label: 'For this device', icon: Icons.verified_rounded, tone: StatusPillTone.primary, filled: true),
                    Text(tier.hardwareSummary, style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground)),
                  ],
                ),
              ),
              if (isEco)
                ShadButton.ghost(
                  key: const Key('models_ocria_license_toggle'),
                  size: ShadButtonSize.sm,
                  leading: const Icon(Icons.info_outline_rounded, size: AppIconSize.inline),
                  onPressed: () => setState(() => _showLicenseDetails = !_showLicenseDetails),
                  child: Text(_showLicenseDetails ? 'Hide license' : 'RAIL-M'),
                ),
            ],
          ),
        ),
        if (isEco && _showLicenseDetails) ...[
          DecoratedBox(
            key: const Key('models_ocria_license_notice'),
            decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.lg)),
            child: Padding(
              padding: const EdgeInsetsDirectional.all(12),
              child: Text(
                '${OcriaNanoCatalog.licenseName}: ${OcriaNanoCatalog.licenseSummary}',
                style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
              ),
            ),
          ),
          const SizedBox(height: 8),
        ] else if (isEco)
          const SizedBox(key: Key('models_ocria_license_notice'), height: 0),
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors.card,
            borderRadius: BorderRadius.circular(AppRadii.xl),
            border: isRecommendedTier ? Border.all(color: colors.primary.withValues(alpha: 0.35), width: 1) : null,
          ),
          child: Column(
            children: [
              for (var i = 0; i < entries.length; i++) ...[
                if (i > 0) Divider(height: 1, thickness: 1, color: colors.border),
                Builder(
                  builder: (context) {
                    final entry = entries[i];
                    final suitability = _evaluateSuitability(entry);
                    return _CompactOcrPackRow(
                      entry: entry,
                      isInstalled: installedIds.contains(entry.id),
                      suitability: suitability,
                      emphasizePrimaryAction: isRecommendedTier && entry.isTierPrimary,
                      downloadProgress: widget.downloads[entry.id],
                      onDownload: () => widget.onDownloadPack(entry, suitability),
                      onPause: () => widget.onPauseDownload(entry.id),
                      onCancel: () => widget.onCancelDownload(entry.id),
                    );
                  },
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _ActiveOcrStatusCard extends StatelessWidget {
  const _ActiveOcrStatusCard({required this.ocrStatusAsync, required this.ocrConfig, required this.onUnloadModel});

  final AsyncValue<OcrEngineStatus> ocrStatusAsync;
  final OcrConfig ocrConfig;
  final VoidCallback onUnloadModel;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final status = ocrStatusAsync.asData?.value;
    final isLoading = ocrStatusAsync.isLoading && status == null;
    final hasError = ocrStatusAsync.hasError && status == null;

    final isAvailable = status?.isAvailable ?? false;
    final isProcessing = status?.isProcessing ?? false;
    final isLoaded = status?.isModelLoaded ?? false;

    final Color borderColor;
    if (isProcessing) {
      borderColor = colors.primary.withValues(alpha: 0.45);
    } else if (isLoaded) {
      borderColor = colors.success.withValues(alpha: 0.45);
    } else {
      borderColor = colors.border;
    }

    final String titleText;
    if (isLoading) {
      titleText = 'Checking active OCR engine...';
    } else if (hasError) {
      titleText = 'OCR engine check failed';
    } else if (!isAvailable) {
      titleText = 'No active OCR model';
    } else if (isProcessing) {
      titleText = 'Working: ${status!.engineName}';
    } else if (isLoaded) {
      titleText = 'Loaded: ${status!.engineName}';
    } else {
      titleText = 'Active OCR: ${status!.engineName}';
    }

    final String subtitleText;
    if (isLoading) {
      subtitleText = 'Inspecting installed VLM, ONNX, and platform OCR engines...';
    } else if (hasError) {
      subtitleText = '${ocrStatusAsync.error}';
    } else if (status != null) {
      final base = status.statusMessage ?? (isAvailable ? 'Ready offline' : 'Install an OCR model below to scan images & PDFs');
      subtitleText = '$base · Policy: ${ocrConfig.enginePreference.displayLabel}';
    } else {
      subtitleText = 'Install an OCR model below to enable offline document recognition.';
    }

    return Semantics(
      container: true,
      liveRegion: isProcessing,
      label: '$titleText. $subtitleText',
      child: DecoratedBox(
        key: const Key('models_active_ocr_status_card'),
        decoration: BoxDecoration(
          color: colors.card,
          borderRadius: BorderRadius.circular(AppRadii.xl),
          border: Border.all(color: borderColor, width: 1),
        ),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 12, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (isProcessing || isLoaded)
                Padding(
                  padding: const EdgeInsetsDirectional.all(4),
                  child: LivePulseDot(
                    active: isProcessing,
                    color: isProcessing ? colors.primary : colors.success,
                  ),
                )
              else
                Icon(
                  isAvailable ? Icons.check_circle_rounded : Icons.info_outline_rounded,
                  size: AppIconSize.control,
                  color: isAvailable ? colors.success : colors.warning,
                ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          titleText,
                          key: const Key('models_active_ocr_name'),
                          style: textTheme.titleSmall,
                        ),
                        if (status != null)
                          StatusPill(
                            key: const Key('models_active_ocr_state_pill'),
                            label: status.runtimeStateLabel,
                            tone: !isAvailable
                                ? StatusPillTone.warning
                                : (isProcessing ? StatusPillTone.primary : StatusPillTone.success),
                            filled: isProcessing || isLoaded,
                          ),
                        if (status?.activeBackend != null && status!.activeBackend!.isNotEmpty)
                          StatusPill(
                            key: const Key('models_active_ocr_backend_pill'),
                            label: status.activeBackend!,
                            tone: StatusPillTone.neutral,
                          ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitleText,
                      key: const Key('models_active_ocr_subtitle'),
                      style: textTheme.bodySmall!.copyWith(
                        color: hasError ? colors.destructive : colors.mutedForeground,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              if (isLoaded && !isProcessing) ...[
                const SizedBox(width: 8),
                ShadButton.outline(
                  key: const Key('models_ocr_unload_button'),
                  size: ShadButtonSize.sm,
                  leading: const Icon(Icons.eject_rounded, size: AppIconSize.control),
                  onPressed: onUnloadModel,
                  child: const Text('Unload'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _OcrTierFilterChip extends StatelessWidget {
  const _OcrTierFilterChip({
    super.key,
    required this.label,
    required this.selected,
    this.isRecommended = false,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool isRecommended;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Semantics(
      button: true,
      selected: selected,
      excludeSemantics: true,
      label: isRecommended ? '$label (recommended)' : label,
      child: Material(
        color: selected ? colors.primary : colors.card,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadii.pill),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 36, minWidth: 44),
            child: Padding(
              padding: const EdgeInsetsDirectional.symmetric(horizontal: 14, vertical: 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isRecommended) ...[
                    Icon(
                      Icons.auto_awesome_rounded,
                      size: 13,
                      color: selected ? colors.primaryForeground : colors.primary,
                    ),
                    const SizedBox(width: 5),
                  ],
                  Text(
                    label,
                    style: textTheme.labelMedium!.copyWith(
                      color: selected ? colors.primaryForeground : colors.foreground,
                      leadingDistribution: TextLeadingDistribution.even,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CompactInstalledOcrRow extends StatelessWidget {
  const _CompactInstalledOcrRow({
    required this.asset,
    required this.isActive,
    required this.onToggleActiveVlm,
    required this.onExport,
    required this.onDelete,
  });

  final ModelAsset asset;
  final bool isActive;
  final VoidCallback? onToggleActiveVlm;
  final VoidCallback onExport;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isNeural = asset.format == ModelFormat.onnx;
    final isVlm = asset.format == ModelFormat.gguf;
    final catalogEntry = ModelCatalogRegistry.findById(asset.id);
    final tierLabel = catalogEntry?.ocrTier?.displayName;

    return Padding(
      key: Key('installed_ocr_pack_${asset.id}'),
      padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 8, 12),
      child: Row(
        children: [
          Icon(
            isVlm ? Icons.visibility_rounded : (isNeural ? Icons.auto_awesome_rounded : Icons.translate_rounded),
            size: AppIconSize.control,
            color: colors.foreground,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(asset.name, style: textTheme.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 2),
                Text(
                  isVlm
                      ? '${formatByteSize(asset.modelSize)} · GGUF VLM${tierLabel != null ? ' · $tierLabel tier' : ''}'
                      : (isNeural
                            ? '${formatByteSize(asset.modelSize)} · ONNX · Eco tier'
                            : '${OcrLanguagePackManager.languageCodeForAsset(asset)} · ${formatByteSize(asset.modelSize)}'),
                  style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground, fontFeatures: const [FontFeature.tabularFigures()]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (isVlm)
            ShadButton.ghost(size: ShadButtonSize.sm, onPressed: onToggleActiveVlm, child: Text(isActive ? 'Active' : 'Set active'))
          else if (isNeural)
            const StatusPill(label: 'Active', icon: Icons.check_circle_rounded, tone: StatusPillTone.success, filled: true)
          else
            StatusPill(
              label: isActive ? 'Enabled' : 'Installed',
              icon: Icons.check_circle_rounded,
              tone: isActive ? StatusPillTone.success : StatusPillTone.neutral,
            ),
          IconButton(
            key: Key('model_export_${asset.id}'),
            tooltip: 'Export',
            icon: Icon(Icons.ios_share_rounded, size: AppIconSize.control, color: colors.mutedForeground),
            onPressed: onExport,
          ),
          IconButton(
            key: Key('model_delete_${asset.id}'),
            tooltip: 'Delete',
            icon: Icon(Icons.delete_outline_rounded, size: AppIconSize.control, color: colors.destructive),
            onPressed: onDelete,
          ),
        ],
      ),
    );
  }
}

class _CompactOcrPackRow extends StatelessWidget {
  const _CompactOcrPackRow({
    required this.entry,
    required this.isInstalled,
    required this.suitability,
    this.emphasizePrimaryAction = false,
    required this.downloadProgress,
    required this.onDownload,
    required this.onPause,
    required this.onCancel,
  });

  final ModelCatalogEntry entry;
  final bool isInstalled;
  final ModelHardwareSuitability suitability;
  final bool emphasizePrimaryAction;
  final ModelDownloadProgress? downloadProgress;
  final VoidCallback onDownload;
  final VoidCallback onPause;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isDownloading = downloadProgress?.isActive ?? false;
    final isPaused = downloadProgress?.isPaused ?? false;
    final isFailed = downloadProgress?.status == ModelDownloadStatus.failed;
    final isNeural = entry.format == ModelFormat.onnx;
    final isVlm = entry.format == ModelFormat.gguf;
    final isTieredModel = isVlm || isNeural;
    final variantBadge = isVlm
        ? (entry.parameterLabel ?? 'GGUF')
        : (entry.architecture.contains('best')
              ? 'Best'
              : (entry.architecture.contains('fast')
                    ? 'Fast'
                    : (entry.id == OcriaNanoCatalog.fullId ? 'Full' : (isNeural ? 'Core' : null))));
    final specsLine = isVlm
        ? '${formatByteSize(entry.sizeBytes)} · ~${formatByteSize(entry.estimatedRamBytes)} RAM · ${entry.license}'
        : (isNeural
              ? '${formatByteSize(entry.sizeBytes)} · ~${formatByteSize(entry.estimatedRamBytes)} RAM · INT8 ONNX'
              : '${entry.ocrLanguageCode ?? entry.architecture} · ${formatByteSize(entry.sizeBytes)} · ${entry.quantization}');

    return Padding(
      key: Key('catalog_model_${entry.id}'),
      padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.only(top: 2),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: entry.isTierPrimary ? colors.primary.withValues(alpha: 0.12) : colors.secondary,
                    borderRadius: BorderRadius.circular(AppRadii.md),
                  ),
                  child: Padding(
                    padding: const EdgeInsetsDirectional.all(7),
                    child: Icon(
                      isVlm ? Icons.visibility_rounded : (isNeural ? Icons.auto_awesome_rounded : Icons.translate_rounded),
                      size: AppIconSize.control,
                      color: entry.isTierPrimary ? colors.primary : colors.mutedForeground,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(entry.name, style: textTheme.titleSmall),
                        if (entry.isTierPrimary) const StatusPill(label: 'Default', tone: StatusPillTone.primary),
                        if (variantBadge != null) StatusPill(label: variantBadge, tone: StatusPillTone.neutral),
                        if (isVlm && suitability == ModelHardwareSuitability.tightRam)
                          const StatusPill(label: 'Tight RAM', tone: StatusPillTone.warning),
                        if (isVlm && suitability == ModelHardwareSuitability.exceedsRam)
                          const StatusPill(label: 'Exceeds RAM', tone: StatusPillTone.destructive),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      specsLine,
                      style: textTheme.labelMedium!.copyWith(
                        color: colors.mutedForeground,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (isTieredModel && entry.description.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        entry.description,
                        style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 10),
              if (isInstalled)
                const StatusPill(label: 'Installed', icon: Icons.check_circle_rounded, tone: StatusPillTone.success)
              else if (isDownloading) ...[
                IconButton(
                  tooltip: 'Pause download',
                  icon: Icon(Icons.pause_rounded, size: AppIconSize.control, color: colors.foreground),
                  onPressed: onPause,
                ),
                IconButton(
                  tooltip: 'Cancel download',
                  icon: Icon(Icons.close_rounded, size: AppIconSize.control, color: colors.destructive),
                  onPressed: onCancel,
                ),
              ] else if (isPaused) ...[
                ShadButton(size: ShadButtonSize.sm, onPressed: onDownload, child: const Text('Resume')),
                IconButton(
                  tooltip: 'Cancel download',
                  icon: Icon(Icons.close_rounded, size: AppIconSize.control, color: colors.destructive),
                  onPressed: onCancel,
                ),
              ] else if (emphasizePrimaryAction)
                ShadButton(
                  key: Key('catalog_download_${entry.id}'),
                  size: ShadButtonSize.sm,
                  leading: const Icon(Icons.download_rounded, size: AppIconSize.inline),
                  onPressed: onDownload,
                  child: const Text('Install'),
                )
              else
                ShadButton.secondary(
                  key: Key('catalog_download_${entry.id}'),
                  size: ShadButtonSize.sm,
                  leading: const Icon(Icons.download_rounded, size: AppIconSize.inline),
                  onPressed: onDownload,
                  child: const Text('Install'),
                ),
            ],
          ),
          if (isDownloading || isPaused) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    downloadProgress!.stageMessage ?? 'Downloading...',
                    style: textTheme.labelMedium!.copyWith(color: colors.mutedForeground),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(
                  '${formatByteSize(downloadProgress!.downloadedBytes)} / ${formatByteSize(downloadProgress!.totalBytes)}',
                  style: textTheme.labelMedium!.copyWith(color: colors.foreground, fontFeatures: const [FontFeature.tabularFigures()]),
                ),
              ],
            ),
            const SizedBox(height: 4),
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadii.pill),
              child: LinearProgressIndicator(
                value: downloadProgress!.status == ModelDownloadStatus.verifying ? null : downloadProgress!.fraction,
                minHeight: 4,
                backgroundColor: colors.secondary,
                valueColor: AlwaysStoppedAnimation<Color>(isPaused ? colors.warning : colors.primary),
              ),
            ),
          ],
          if (isFailed && downloadProgress?.errorMessage != null) ...[
            const SizedBox(height: 4),
            Text(downloadProgress!.errorMessage!, style: textTheme.bodySmall!.copyWith(color: colors.destructive)),
          ],
        ],
      ),
    );
  }
}

class _RoleFilterPill extends StatelessWidget {
  const _RoleFilterPill({super.key, required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Semantics(
      button: true,
      selected: selected,
      excludeSemantics: true,
      label: label,
      child: Material(
        color: selected ? colors.primary : colors.card,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadii.pill),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
            child: Padding(
              padding: const EdgeInsetsDirectional.symmetric(horizontal: 16, vertical: 8),
              child: Center(
                child: Text(
                  label,
                  style: textTheme.labelLarge!.copyWith(
                    color: selected ? colors.primaryForeground : colors.foreground,
                    leadingDistribution: TextLeadingDistribution.even,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EmbeddingMigrationCard extends StatelessWidget {
  const _EmbeddingMigrationCard({required this.snapshot, required this.onPause, required this.onResume, required this.onCancel});

  final EmbeddingQueueSnapshot snapshot;
  final VoidCallback onPause;
  final VoidCallback onResume;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final percent = '${snapshot.progressPercent}%';

    return Semantics(
      liveRegion: true,
      label: '${snapshot.isPaused ? 'Chunk embedding paused' : 'Embedding stored passages'} $percent',
      child: DecoratedBox(
        key: const Key('models_embedding_progress_card'),
        decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.xl)),
        child: Padding(
          padding: const EdgeInsetsDirectional.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  LivePulseDot(active: snapshot.isRunning, color: snapshot.isPaused ? colors.warning : colors.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(snapshot.isPaused ? 'Chunk embedding paused' : 'Embedding stored passages', style: textTheme.titleMedium),
                  ),
                  Text(
                    percent,
                    style: textTheme.labelLarge!.copyWith(color: colors.foreground, fontFeatures: const [FontFeature.tabularFigures()]),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '${snapshot.modelName ?? 'Active model'} · ${snapshot.embeddedChunks}/${snapshot.totalChunks} chunks'
                '${snapshot.isRunning ? ' · ${formatEtaDuration(snapshot.estimatedTimeRemaining)}' : ''}'
                '${snapshot.chunksPerSecond > 0.1 ? ' (${snapshot.chunksPerSecond.toStringAsFixed(1)}/s)' : ''}',
                style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground, fontFeatures: const [FontFeature.tabularFigures()]),
              ),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(AppRadii.pill),
                child: LinearProgressIndicator(
                  value: snapshot.progress,
                  minHeight: 8,
                  semanticsLabel: 'Chunk embedding progress',
                  backgroundColor: colors.secondary,
                  valueColor: AlwaysStoppedAnimation<Color>(snapshot.isPaused ? colors.warning : colors.primary),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (snapshot.isRunning)
                    ShadButton.secondary(
                      size: ShadButtonSize.sm,
                      leading: const Icon(Icons.pause_rounded, size: AppIconSize.control),
                      onPressed: onPause,
                      child: const Text('Pause'),
                    ),
                  if (snapshot.isPaused)
                    ShadButton(
                      size: ShadButtonSize.sm,
                      leading: const Icon(Icons.play_arrow_rounded, size: AppIconSize.control),
                      onPressed: onResume,
                      child: const Text('Resume'),
                    ),
                  ShadButton.ghost(
                    size: ShadButtonSize.sm,
                    foregroundColor: colors.destructive,
                    leading: Icon(Icons.stop_rounded, size: AppIconSize.control, color: colors.destructive),
                    onPressed: onCancel,
                    child: const Text('Cancel'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InstalledModelCard extends StatelessWidget {
  const _InstalledModelCard({
    required this.asset,
    required this.isActive,
    required this.coverage,
    required this.isEmbeddingRunning,
    required this.onActivate,
    required this.onDeactivate,
    required this.onReembed,
    required this.onRebuildAllEmbeddings,
    required this.onExport,
    required this.onDelete,
  });

  final ModelAsset asset;
  final bool isActive;
  final EmbeddingCoverageStats? coverage;
  final bool isEmbeddingRunning;
  final VoidCallback onActivate;
  final VoidCallback onDeactivate;
  final VoidCallback onReembed;
  final VoidCallback onRebuildAllEmbeddings;
  final VoidCallback onExport;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return DecoratedBox(
      key: Key('installed_model_${asset.id}'),
      decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.xl)),
      child: Padding(
        padding: const EdgeInsetsDirectional.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  asset.role == ModelRole.reranker ? Icons.tune_rounded : Icons.hub_rounded,
                  size: AppIconSize.standard,
                  color: colors.foreground,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(asset.name, style: textTheme.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                      const SizedBox(height: 2),
                      Text(
                        '${asset.modelArchitecture} · ${formatByteSize(asset.modelSize)}'
                        '${asset.embeddingDimensions != null ? ' · ${asset.embeddingDimensions}d' : ''}',
                        style: textTheme.bodySmall!.copyWith(
                          color: colors.mutedForeground,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (isActive)
                  const StatusPill(label: 'Active', icon: Icons.check_circle_rounded, tone: StatusPillTone.success, filled: true),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                StatusPill(label: asset.format.displayLabel),
                if (asset.quantization != null) StatusPill(label: asset.quantization!),
                if (asset.isChecksumVerified)
                  const StatusPill(label: 'SHA-256 verified', icon: Icons.verified_rounded, tone: StatusPillTone.success),
                if (asset.isImportedLocally) const StatusPill(label: 'Linked', icon: Icons.link_rounded),
                if (asset.license != null) StatusPill(label: asset.license!),
              ],
            ),
            if (coverage != null && coverage!.totalChunks > 0) ...[
              const SizedBox(height: 12),
              Text(
                'Library vectors: ${coverage!.embeddedChunks} / ${coverage!.totalChunks} passages'
                '${coverage!.pendingChunks > 0 ? ' (${coverage!.pendingChunks} pending)' : ' · Complete'}',
                style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground, fontFeatures: const [FontFeature.tabularFigures()]),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (!isActive)
                        ShadButton(
                          key: Key('model_activate_${asset.id}'),
                          size: ShadButtonSize.sm,
                          leading: const Icon(Icons.check_rounded, size: AppIconSize.control),
                          onPressed: onActivate,
                          child: const Text('Set active'),
                        )
                      else ...[
                        if (asset.role == ModelRole.embedding)
                          ShadButton.secondary(
                            key: Key('model_reembed_${asset.id}'),
                            size: ShadButtonSize.sm,
                            enabled: !isEmbeddingRunning,
                            leading: const Icon(Icons.sync_rounded, size: AppIconSize.control),
                            onPressed: (coverage?.pendingChunks ?? 0) > 0 ? onReembed : onRebuildAllEmbeddings,
                            child: Text((coverage?.pendingChunks ?? 0) > 0 ? 'Embed pending' : 'Re-embed all'),
                          ),
                        ShadButton.outline(
                          key: Key('model_deactivate_${asset.id}'),
                          size: ShadButtonSize.sm,
                          onPressed: onDeactivate,
                          child: const Text('Deactivate'),
                        ),
                      ],
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  key: Key('model_more_${asset.id}'),
                  useRootNavigator: true,
                  tooltip: 'Model actions',
                  icon: Icon(Icons.more_vert_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                  onSelected: (action) {
                    switch (action) {
                      case 'rebuild':
                        onRebuildAllEmbeddings();
                      case 'export':
                        onExport();
                      case 'delete':
                        onDelete();
                    }
                  },
                  itemBuilder: (_) => [
                    if (isActive && asset.role == ModelRole.embedding && (coverage?.pendingChunks ?? 0) > 0)
                      PopupMenuItem(
                        key: Key('model_rebuild_embeddings_${asset.id}'),
                        value: 'rebuild',
                        enabled: !isEmbeddingRunning,
                        child: Row(
                          children: [
                            Icon(Icons.restart_alt_rounded, size: AppIconSize.control, color: colors.foreground),
                            const SizedBox(width: 8),
                            const Expanded(child: Text('Rebuild all embeddings')),
                          ],
                        ),
                      ),
                    PopupMenuItem(
                      key: Key('model_export_${asset.id}'),
                      value: 'export',
                      child: Row(
                        children: [
                          Icon(Icons.ios_share_rounded, size: AppIconSize.control, color: colors.foreground),
                          const SizedBox(width: 8),
                          const Expanded(child: Text('Export copy')),
                        ],
                      ),
                    ),
                    PopupMenuItem(
                      key: Key('model_delete_${asset.id}'),
                      value: 'delete',
                      child: Row(
                        children: [
                          Icon(Icons.delete_outline_rounded, size: AppIconSize.control, color: colors.destructive),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text('Delete', style: textTheme.bodyMedium!.copyWith(color: colors.destructive)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _CatalogModelCard extends StatelessWidget {
  const _CatalogModelCard({
    required this.entry,
    required this.isInstalled,
    required this.suitability,
    required this.downloadProgress,
    required this.onDownload,
    required this.onPause,
    required this.onCancel,
  });

  final ModelCatalogEntry entry;
  final bool isInstalled;
  final ModelHardwareSuitability suitability;
  final ModelDownloadProgress? downloadProgress;
  final VoidCallback onDownload;
  final VoidCallback onPause;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final suitabilityTone = switch (suitability) {
      ModelHardwareSuitability.compatible => StatusPillTone.success,
      ModelHardwareSuitability.tightRam => StatusPillTone.warning,
      ModelHardwareSuitability.exceedsRam => StatusPillTone.warning,
    };

    final isDownloading = downloadProgress?.isActive ?? false;
    final isPaused = downloadProgress?.isPaused ?? false;

    return DecoratedBox(
      key: Key('catalog_model_${entry.id}'),
      decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.xl)),
      child: Padding(
        padding: const EdgeInsetsDirectional.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(entry.name, style: textTheme.titleMedium),
                      const SizedBox(height: 4),
                      Text(entry.description, style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground)),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                StatusPill(label: suitability.label, tone: suitabilityTone),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                StatusPill(label: entry.format.displayLabel),
                StatusPill(label: entry.quantization),
                if (entry.parameterLabel != null) StatusPill(label: entry.parameterLabel!),
                StatusPill(label: entry.architecture),
                StatusPill(label: formatByteSize(entry.sizeBytes), icon: Icons.download_rounded),
                StatusPill(label: '~${formatByteSize(entry.estimatedRamBytes)} RAM', icon: Icons.memory_rounded),
                if (entry.embeddingDimensions != null) StatusPill(label: '${entry.embeddingDimensions}d'),
                StatusPill(label: entry.license),
              ],
            ),
            const SizedBox(height: 8),
            Text(entry.languagesSummary, style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground)),
            if (suitability == ModelHardwareSuitability.exceedsRam && !isInstalled) ...[
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.warning_amber_rounded, size: AppIconSize.inline, color: colors.warning),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Warning: Estimated RAM (~${formatByteSize(entry.estimatedRamBytes)}) exceeds this device\'s recommended budget. You can still download and run it.',
                      style: textTheme.bodySmall!.copyWith(color: colors.warning, fontFeatures: const [FontFeature.tabularFigures()]),
                    ),
                  ),
                ],
              ),
            ],
            if (isDownloading || isPaused) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      downloadProgress!.stageMessage ?? 'Downloading...',
                      style: textTheme.labelMedium!.copyWith(color: colors.mutedForeground),
                    ),
                  ),
                  Text(
                    '${formatByteSize(downloadProgress!.downloadedBytes)} / ${formatByteSize(downloadProgress!.totalBytes)}',
                    style: textTheme.labelMedium!.copyWith(color: colors.foreground, fontFeatures: const [FontFeature.tabularFigures()]),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(AppRadii.pill),
                child: LinearProgressIndicator(
                  value: downloadProgress!.status == ModelDownloadStatus.verifying ? null : downloadProgress!.fraction,
                  minHeight: 8,
                  backgroundColor: colors.secondary,
                  valueColor: AlwaysStoppedAnimation<Color>(isPaused ? colors.warning : colors.primary),
                ),
              ),
            ],
            if (downloadProgress?.errorMessage != null && downloadProgress!.status == ModelDownloadStatus.failed) ...[
              const SizedBox(height: 8),
              Text(downloadProgress!.errorMessage!, style: textTheme.bodySmall!.copyWith(color: colors.destructive)),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (isInstalled)
                  const StatusPill(label: 'Installed', icon: Icons.check_circle_rounded, tone: StatusPillTone.success)
                else if (isDownloading) ...[
                  ShadButton.secondary(
                    size: ShadButtonSize.sm,
                    leading: const Icon(Icons.pause_rounded, size: AppIconSize.control),
                    onPressed: onPause,
                    child: const Text('Pause'),
                  ),
                  ShadButton.ghost(
                    size: ShadButtonSize.sm,
                    foregroundColor: colors.destructive,
                    onPressed: onCancel,
                    child: const Text('Cancel'),
                  ),
                ] else if (isPaused) ...[
                  ShadButton(
                    size: ShadButtonSize.sm,
                    leading: const Icon(Icons.play_arrow_rounded, size: AppIconSize.control),
                    onPressed: onDownload,
                    child: const Text('Resume'),
                  ),
                  ShadButton.ghost(
                    size: ShadButtonSize.sm,
                    foregroundColor: colors.destructive,
                    onPressed: onCancel,
                    child: const Text('Cancel'),
                  ),
                ] else
                  ShadButton.secondary(
                    key: Key('catalog_download_${entry.id}'),
                    size: ShadButtonSize.sm,
                    leading: const Icon(Icons.download_rounded, size: AppIconSize.control),
                    onPressed: onDownload,
                    child: const Text('Download'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

enum _OnnxPreset { e5Multilingual, miniLmMultilingual, custom }

class _ImportLocalOnnxDialog extends StatefulWidget {
  const _ImportLocalOnnxDialog({
    required this.initialRole,
    required this.filePicker,
    this.initialModelFile,
    this.initialTokenizerFile,
    this.onImportZip,
  });

  final ModelRole initialRole;
  final IFilePicker filePicker;
  final PickedFile? initialModelFile;
  final PickedFile? initialTokenizerFile;
  final VoidCallback? onImportZip;

  @override
  State<_ImportLocalOnnxDialog> createState() => _ImportLocalOnnxDialogState();
}

class _ImportLocalOnnxDialogState extends State<_ImportLocalOnnxDialog> {
  final _nameController = TextEditingController();
  final _shaController = TextEditingController();

  late ModelRole _role = widget.initialRole;
  _OnnxPreset _preset = _OnnxPreset.e5Multilingual;
  PickedFile? _modelFile;
  PickedFile? _tokenizerFile;

  @override
  void initState() {
    super.initState();
    _modelFile = widget.initialModelFile;
    _tokenizerFile = widget.initialTokenizerFile;
    if (_modelFile != null) {
      _nameController.text = _modelFile!.displayName.replaceAll(RegExp(r'\.onnx$', caseSensitive: false), '');
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _shaController.dispose();
    super.dispose();
  }

  Future<void> _pickOnnxFile() async {
    final picked = await widget.filePicker.pickFile(
      dialogTitle: 'Select ONNX model (.onnx)',
      allowedTypes: const [
        FileTypeFilter(label: 'ONNX Models', extensions: ['onnx']),
      ],
    );
    if (picked == null || !mounted) return;
    setState(() {
      _modelFile = picked;
      if (_nameController.text.trim().isEmpty) {
        _nameController.text = picked.displayName.replaceAll(RegExp(r'\.onnx$', caseSensitive: false), '');
      }
    });
  }

  Future<void> _pickTokenizerFile() async {
    final picked = await widget.filePicker.pickFile(
      dialogTitle: 'Select tokenizer (tokenizer.json or vocab.txt)',
      allowedTypes: const [
        FileTypeFilter(label: 'Tokenizer files', extensions: ['json', 'txt']),
      ],
    );
    if (picked == null || !mounted) return;
    setState(() => _tokenizerFile = picked);
  }

  void _submit() {
    if (_modelFile == null || _tokenizerFile == null) return;
    final queryPrefix = _role == ModelRole.embedding && _preset == _OnnxPreset.e5Multilingual ? 'query: ' : null;
    final passagePrefix = _role == ModelRole.embedding && _preset == _OnnxPreset.e5Multilingual ? 'passage: ' : null;
    final arch = switch (_preset) {
      _OnnxPreset.e5Multilingual => 'xlm-roberta-e5',
      _OnnxPreset.miniLmMultilingual => 'bert-minilm',
      _OnnxPreset.custom => 'onnx-transformer',
    };

    Navigator.of(context).pop(
      LocalOnnxImportRequest(
        displayName: _nameController.text.trim(),
        role: _role,
        onnxModelLocator: _modelFile!.locator,
        onnxFileName: _modelFile!.displayName,
        tokenizerLocator: _tokenizerFile!.locator,
        tokenizerFileName: _tokenizerFile!.displayName,
        architecture: arch,
        queryPrefix: queryPrefix,
        passagePrefix: passagePrefix,
        maxSequenceLength: _preset == _OnnxPreset.miniLmMultilingual ? 128 : 512,
        expectedSha256: _shaController.text.trim().isEmpty ? null : _shaController.text.trim(),
        setAsActive: true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final canSubmit = _modelFile != null && _tokenizerFile != null;

    return AppDialog(
      title: 'Import local ONNX model',
      maxWidth: 460,
      actions: [
        ShadButton.ghost(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        ShadButton(key: const Key('import_onnx_submit_button'), enabled: canSubmit, onPressed: _submit, child: const Text('Import')),
      ],
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Link an offline .onnx model alongside its HuggingFace tokenizer.json or vocab.txt bundle. Files are verified and referenced directly in place without making a copy.',
              style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
            ),
            if (widget.onImportZip != null) ...[
              const SizedBox(height: 12),
              ShadButton.outline(
                key: const Key('import_onnx_from_zip_button'),
                width: double.infinity,
                leading: const Icon(Icons.folder_zip_rounded, size: AppIconSize.control),
                onPressed: widget.onImportZip,
                child: const Text('Import exported .zip bundle instead'),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _RoleFilterPill(
                    key: const Key('import_role_embedding'),
                    label: 'Embedding',
                    selected: _role == ModelRole.embedding,
                    onTap: () => setState(() => _role = ModelRole.embedding),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _RoleFilterPill(
                    key: const Key('import_role_reranker'),
                    label: 'Reranker',
                    selected: _role == ModelRole.reranker,
                    onTap: () => setState(() => _role = ModelRole.reranker),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ShadInput(key: const Key('import_onnx_name_input'), controller: _nameController, placeholder: const Text('Model display name')),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text(
                    _modelFile?.displayName ?? 'No .onnx file selected',
                    style: textTheme.bodyMedium!.copyWith(color: _modelFile == null ? colors.mutedForeground : colors.foreground),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                ShadButton.secondary(
                  key: const Key('import_pick_onnx_button'),
                  size: ShadButtonSize.sm,
                  onPressed: () => unawaited(_pickOnnxFile()),
                  child: const Text('Pick .onnx'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text(
                    _tokenizerFile?.displayName ?? 'No tokenizer file selected',
                    style: textTheme.bodyMedium!.copyWith(color: _tokenizerFile == null ? colors.mutedForeground : colors.foreground),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                ShadButton.secondary(
                  key: const Key('import_pick_tokenizer_button'),
                  size: ShadButtonSize.sm,
                  onPressed: () => unawaited(_pickTokenizerFile()),
                  child: const Text('Pick tokenizer'),
                ),
              ],
            ),
            if (_role == ModelRole.embedding) ...[
              const SizedBox(height: 16),
              Text('Prompt & pooling preset', style: textTheme.labelLarge),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _RoleFilterPill(
                    label: 'Multilingual E5',
                    selected: _preset == _OnnxPreset.e5Multilingual,
                    onTap: () => setState(() => _preset = _OnnxPreset.e5Multilingual),
                  ),
                  _RoleFilterPill(
                    label: 'MiniLM',
                    selected: _preset == _OnnxPreset.miniLmMultilingual,
                    onTap: () => setState(() => _preset = _OnnxPreset.miniLmMultilingual),
                  ),
                  _RoleFilterPill(
                    label: 'Custom',
                    selected: _preset == _OnnxPreset.custom,
                    onTap: () => setState(() => _preset = _OnnxPreset.custom),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            ShadInput(
              key: const Key('import_onnx_sha_input'),
              controller: _shaController,
              placeholder: const Text('Optional expected SHA-256 checksum'),
            ),
          ],
        ),
      ),
    );
  }
}
