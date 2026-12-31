import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/widgets/overlays/app_dialog.dart';
import 'package:folio_agent/application/core/widgets/layout/settings_section.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/application/pages/settings/sections/local_mcp_section.dart';
import 'package:folio_agent/domain/common/app_backup.dart';
import 'package:folio_agent/domain/common/index_bundle.dart';
import 'package:folio_agent/domain/documents/entities/indexed_folder.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/providers/system/backup_providers.dart';
import 'package:folio_agent/providers/core/core_providers.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Builds all Ink-styled sections for `Settings -> Backup & Diagnostics`.
List<Widget> buildBackupDiagnosticsSettingsSections(BuildContext context, WidgetRef ref) {
  final colors = ShadTheme.of(context).colorScheme;
  final textTheme = Theme.of(context).textTheme;
  final backupUiState = ref.watch(backupControllerProvider);
  final rustConfig = ref.watch(rustEngineConfigProvider);
  final rustHealth = ref.watch(rustEngineHealthProvider);
  final effectiveThreads = ref.watch(effectiveRustRayonThreadsProvider);
  final diagnosticLogsEnabled = ref.watch(diagnosticLogsEnabledProvider);
  final canOpenDebugLogs = kDebugMode || diagnosticLogsEnabled;

  final rustInfo = rustHealth.info;
  final rustStatusSubtitle = rustInfo != null
      ? 'v${rustInfo.engineVersion} · ${rustInfo.targetArch} · SIMD: ${rustInfo.simdSummary} · $effectiveThreads rayon ${effectiveThreads == 1 ? 'thread' : 'threads'} (tap to copy)'
      : 'Pure-Dart fallback active (${rustHealth.statusLabel}) · $effectiveThreads worker cap';

  return [
    SettingsSection(
      header: 'Backup & restore',
      children: [
        if (backupUiState.pendingApiKeyProviders.isNotEmpty)
          Padding(
            key: const Key('settings_backup_reenter_keys_banner'),
            padding: const EdgeInsetsDirectional.all(16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.key_rounded, size: AppIconSize.standard, color: colors.warning),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Re-enter excluded API keys', style: textTheme.titleSmall),
                      const SizedBox(height: 4),
                      Text(
                        'For security, backup archives never include plaintext API keys. Edit these providers in AI & Providers to re-enter secrets: ${backupUiState.pendingApiKeyProviders.join(', ')}.',
                        style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Dismiss reminder',
                  icon: Icon(Icons.close_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                  onPressed: () => ref.read(backupControllerProvider.notifier).dismissPendingApiKeyNotice(),
                ),
              ],
            ),
          ),
        SettingsTile(
          key: const Key('settings_backup_export_tile'),
          icon: Icons.file_download_rounded,
          title: 'Export configuration backup',
          subtitle: 'Save settings, folders, exclusions & conversation history as JSON (excludes API keys)',
          onTap: backupUiState.isBusy ? null : () => unawaited(_exportBackup(ref)),
        ),
        SettingsTile(
          key: const Key('settings_backup_restore_tile'),
          icon: Icons.file_upload_rounded,
          title: 'Restore from backup',
          subtitle: 'Import a previously exported FolioAgent JSON archive and re-enter any API keys',
          onTap: backupUiState.isBusy ? null : () => unawaited(_restoreBackup(context, ref)),
        ),
        SettingsTile(
          key: const Key('settings_index_bundle_export_tile'),
          icon: Icons.drive_folder_upload_rounded,
          title: 'Export folder index & embeddings',
          subtitle: 'Export indexed passages, OCR text & vectors (.zip) to move to another device',
          onTap: backupUiState.isBusy ? null : () => unawaited(_exportIndexBundle(context, ref)),
        ),
        SettingsTile(
          key: const Key('settings_index_bundle_import_tile'),
          icon: Icons.snippet_folder_rounded,
          title: 'Import folder index & embeddings',
          subtitle: 'Attach precomputed passages & embeddings to a matching local folder on this device',
          onTap: backupUiState.isBusy ? null : () => unawaited(_importIndexBundle(context, ref)),
        ),
      ],
    ),
    const SizedBox(height: 24),
    buildLocalMcpSettingsSection(context, ref),
    const SizedBox(height: 24),
    SettingsSection(
      header: 'Native compute engine (Rust)',
      children: [
        SettingsTile(
          key: const Key('settings_rust_diagnostics_status_tile'),
          icon: Icons.memory_rounded,
          title: 'Engine health & thread governance',
          subtitle: rustStatusSubtitle,
          trailing: StatusPill(
            key: const Key('settings_rust_diagnostics_status_pill'),
            label: rustHealth.statusLabel,
            tone: rustHealth.isAvailable && rustHealth.pingOk ? StatusPillTone.success : StatusPillTone.neutral,
          ),
          showChevron: false,
          onTap: () {
            unawaited(Clipboard.setData(ClipboardData(text: rustHealth.copyableSummary)));
            showAppToast('Copied native engine diagnostics', type: ToastificationType.success);
          },
        ),
        SettingsTile(
          key: const Key('settings_rust_master_tile'),
          icon: Icons.bolt_rounded,
          title: 'Enable native Rust engine',
          subtitle: 'Turn off to force all subsystems onto pure-Dart fallbacks for troubleshooting',
          trailing: ShadSwitch(
            key: const Key('settings_rust_master_switch'),
            semanticLabel: 'Enable native Rust engine',
            value: rustConfig.enableNativeEngine,
            onChanged: (value) => unawaited(ref.read(rustEngineConfigProvider.notifier).setEnableNativeEngine(value)),
          ),
          showChevron: false,
          onTap: () => unawaited(ref.read(rustEngineConfigProvider.notifier).setEnableNativeEngine(!rustConfig.enableNativeEngine)),
        ),
        SettingsTile(
          key: const Key('settings_rust_fs_tile'),
          icon: Icons.folder_open_rounded,
          title: 'Filesystem, hashing & watcher',
          subtitle: 'Parallel directory scanner, globset exclusions, hardware SHA-256 & native watcher',
          trailing: ShadSwitch(
            key: const Key('settings_rust_fs_switch'),
            semanticLabel: 'Use Rust filesystem subsystem',
            value: rustConfig.useRustFs,
            enabled: rustConfig.enableNativeEngine,
            onChanged: (value) => unawaited(ref.read(rustEngineConfigProvider.notifier).setUseRustFs(value)),
          ),
          showChevron: false,
          onTap: rustConfig.enableNativeEngine
              ? () => unawaited(ref.read(rustEngineConfigProvider.notifier).setUseRustFs(!rustConfig.useRustFs))
              : null,
        ),
        SettingsTile(
          key: const Key('settings_rust_extract_tile'),
          icon: Icons.description_rounded,
          title: 'Document extraction & chunking',
          subtitle: 'SafeZip, streaming DOCX/XLSX/PPTX/EPUB/CSV/Markdown parsers & UTF-16 chunker',
          trailing: ShadSwitch(
            key: const Key('settings_rust_extract_switch'),
            semanticLabel: 'Use Rust document extraction subsystem',
            value: rustConfig.useRustExtract,
            enabled: rustConfig.enableNativeEngine,
            onChanged: (value) => unawaited(ref.read(rustEngineConfigProvider.notifier).setUseRustExtract(value)),
          ),
          showChevron: false,
          onTap: rustConfig.enableNativeEngine
              ? () => unawaited(ref.read(rustEngineConfigProvider.notifier).setUseRustExtract(!rustConfig.useRustExtract))
              : null,
        ),
        SettingsTile(
          key: const Key('settings_rust_search_tile'),
          icon: Icons.search_rounded,
          title: 'Tokenizer & SIMD vector search',
          subtitle: 'Native tokenizer, SIMD pooling/quantization & memory-mapped vector index',
          trailing: ShadSwitch(
            key: const Key('settings_rust_search_switch'),
            semanticLabel: 'Use Rust search subsystem',
            value: rustConfig.useRustSearch,
            enabled: rustConfig.enableNativeEngine,
            onChanged: (value) => unawaited(ref.read(rustEngineConfigProvider.notifier).setUseRustSearch(value)),
          ),
          showChevron: false,
          onTap: rustConfig.enableNativeEngine
              ? () => unawaited(ref.read(rustEngineConfigProvider.notifier).setUseRustSearch(!rustConfig.useRustSearch))
              : null,
        ),
        SettingsTile(
          key: const Key('settings_rust_vision_tile'),
          icon: Icons.document_scanner_rounded,
          title: 'Vision & OCR preprocessing',
          subtitle: 'Headless SIMD image decoding, PDF visual region detector & OCRia-nano CV',
          trailing: ShadSwitch(
            key: const Key('settings_rust_vision_switch'),
            semanticLabel: 'Use Rust vision subsystem',
            value: rustConfig.useRustVision,
            enabled: rustConfig.enableNativeEngine,
            onChanged: (value) => unawaited(ref.read(rustEngineConfigProvider.notifier).setUseRustVision(value)),
          ),
          showChevron: false,
          onTap: rustConfig.enableNativeEngine
              ? () => unawaited(ref.read(rustEngineConfigProvider.notifier).setUseRustVision(!rustConfig.useRustVision))
              : null,
        ),
        SettingsTile(
          key: const Key('settings_rust_analytics_tile'),
          icon: Icons.compare_arrows_rounded,
          title: 'Duplicates, diff & redaction',
          subtitle: '4-tier duplicate detection, uncapped document diff, index bundles & secret redactor',
          trailing: ShadSwitch(
            key: const Key('settings_rust_analytics_switch'),
            semanticLabel: 'Use Rust analytics subsystem',
            value: rustConfig.useRustAnalytics,
            enabled: rustConfig.enableNativeEngine,
            onChanged: (value) => unawaited(ref.read(rustEngineConfigProvider.notifier).setUseRustAnalytics(value)),
          ),
          showChevron: false,
          onTap: rustConfig.enableNativeEngine
              ? () => unawaited(ref.read(rustEngineConfigProvider.notifier).setUseRustAnalytics(!rustConfig.useRustAnalytics))
              : null,
        ),
      ],
    ),
    const SizedBox(height: 24),
    SettingsSection(
      header: kDebugMode ? 'Developer' : 'Diagnostics',
      children: [
        SettingsTile(
          key: const Key('settings_diagnostic_logs_toggle_tile'),
          icon: Icons.admin_panel_settings_rounded,
          title: 'Enable diagnostic logs viewer',
          subtitle: kDebugMode
              ? 'Always accessible in debug builds · Toggle controls release-mode access to /debug-logs'
              : 'Allow opening the redacted application error log viewer in release builds',
          trailing: ShadSwitch(
            key: const Key('settings_diagnostic_logs_toggle_switch'),
            semanticLabel: 'Enable diagnostic logs viewer',
            value: diagnosticLogsEnabled,
            onChanged: (value) => unawaited(ref.read(diagnosticLogsEnabledProvider.notifier).setEnabled(value)),
          ),
          showChevron: false,
          onTap: () => unawaited(ref.read(diagnosticLogsEnabledProvider.notifier).setEnabled(!diagnosticLogsEnabled)),
        ),
        if (canOpenDebugLogs)
          SettingsTile(
            key: const Key('settings_debug_logs_tile'),
            icon: Icons.bug_report_rounded,
            title: 'Debug logs',
            subtitle: 'Browse saved, redacted application error logs',
            onTap: () => context.push('/debug-logs'),
          ),
        if (kDebugMode)
          SettingsTile(
            key: const Key('settings_design_system_tile'),
            icon: Icons.palette_rounded,
            title: 'Ink Design System Showcase',
            subtitle: 'Inspect typography, tokens, controls, and surfaces',
            onTap: () => context.push('/design-system'),
          ),
      ],
    ),
  ];
}

Future<void> _exportBackup(WidgetRef ref) async {
  try {
    final result = await ref.read(backupControllerProvider.notifier).exportBackupToFile();
    if (result == null) return;
    showAppToast(
      'Exported backup (${result.archive.folders.length} folders, ${result.archive.conversations.length} conversations — API keys excluded)',
      type: ToastificationType.success,
    );
  } on UserFacingException catch (e) {
    showAppToast(e.message, type: ToastificationType.error);
  } catch (e) {
    showAppToast('Could not export backup: $e', type: ToastificationType.error);
  }
}

Future<void> _restoreBackup(BuildContext context, WidgetRef ref) async {
  try {
    final picked = await ref.read(backupControllerProvider.notifier).pickAndPreviewBackup();
    if (picked == null || !context.mounted) return;

    final approved = await showDialog<bool>(
      context: context,
      builder: (_) => _RestoreBackupConfirmDialog(fileName: picked.fileName, archive: picked.archive),
    );
    if (approved != true || !context.mounted) return;

    final summary = await ref.read(backupControllerProvider.notifier).restoreArchive(picked.archive);
    final keyReminder = summary.providersNeedingApiKeys.isNotEmpty
        ? ' Re-enter API keys for: ${summary.providersNeedingApiKeys.join(', ')}.'
        : '';
    showAppToast(
      'Restored ${summary.foldersRestored} folders, ${summary.conversationsRestored} conversations.$keyReminder',
      type: summary.providersNeedingApiKeys.isNotEmpty ? ToastificationType.warning : ToastificationType.success,
    );
  } on UserFacingException catch (e) {
    showAppToast(e.message, type: ToastificationType.error);
  } catch (e) {
    showAppToast('Could not restore backup: $e', type: ToastificationType.error);
  }
}

Future<void> _exportIndexBundle(BuildContext context, WidgetRef ref) async {
  try {
    final folders = await ref.read(folderRepositoryProvider).getFolders();
    if (!context.mounted) return;
    if (folders.isEmpty) {
      showAppToast('Add and index a folder before exporting an index & embeddings bundle.', type: ToastificationType.warning);
      return;
    }

    IndexedFolder? chosenFolder;
    if (folders.length == 1) {
      chosenFolder = folders.first;
    } else {
      chosenFolder = await showDialog<IndexedFolder>(
        context: context,
        builder: (_) => _IndexFolderPickerDialog(folders: folders),
      );
    }
    if (chosenFolder == null) return;

    final exported = await ref.read(backupControllerProvider.notifier).exportFolderIndexBundleToFile(chosenFolder);
    if (exported == null) return;
    final meta = exported.manifest.folder;
    showAppToast(
      'Exported "${meta.displayName}" (${meta.documentCount} docs, ${meta.chunkCount} chunks, ${meta.embeddingCount} embeddings)',
      type: ToastificationType.success,
    );
  } on UserFacingException catch (e) {
    showAppToast(e.message, type: ToastificationType.error);
  } catch (e) {
    showAppToast('Could not export index bundle: $e', type: ToastificationType.error);
  }
}

Future<void> _importIndexBundle(BuildContext context, WidgetRef ref) async {
  PickedIndexBundleHandle? handle;
  var handedOff = false;
  try {
    handle = await ref.read(backupControllerProvider.notifier).pickAndInspectIndexBundle();
    if (handle == null || !context.mounted) return;

    final approved = await showDialog<bool>(
      context: context,
      builder: (_) => _ImportIndexBundleConfirmDialog(fileName: handle!.fileName, inspect: handle.inspect),
    );
    if (approved != true || !context.mounted) return;

    final targetFolder = await ref
        .read(folderPickerProvider)
        .pickFolder(dialogTitle: 'Select matching folder for "${handle.inspect.manifest.folder.displayName}"');
    if (targetFolder == null || !context.mounted) return;

    handedOff = true;
    final result = await ref.read(backupControllerProvider.notifier).importPickedIndexBundle(handle: handle, targetFolder: targetFolder);

    if (result.missingEmbeddingModelNames.isNotEmpty) {
      showAppToast(
        'Imported ${result.documentsImported} docs, ${result.chunksImported} chunks, ${result.embeddingsImported} embeddings into "${result.folder.displayName}". '
        'Download ${result.missingEmbeddingModelNames.join(', ')} in Settings -> Local Models to enable semantic vector search.',
        type: ToastificationType.warning,
      );
    } else {
      showAppToast(
        'Imported ${result.documentsImported} docs, ${result.chunksImported} chunks, and ${result.embeddingsImported} embeddings into "${result.folder.displayName}".',
        type: ToastificationType.success,
      );
    }
  } on UserFacingException catch (e) {
    showAppToast(e.message, type: ToastificationType.error);
  } catch (e) {
    showAppToast('Could not import index bundle: $e', type: ToastificationType.error);
  } finally {
    if (!handedOff && handle != null) {
      await ref.read(backupControllerProvider.notifier).releasePickedIndexBundle(handle);
    }
  }
}

class _RestoreBackupConfirmDialog extends StatelessWidget {
  const _RestoreBackupConfirmDialog({required this.fileName, required this.archive});

  final String fileName;
  final AppBackupArchive archive;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final needsKeys = archive.providerNamesRequiringApiKeys;

    return AppDialog(
      key: const Key('restore_backup_confirm_dialog'),
      title: 'Restore FolioAgent backup?',
      maxWidth: 460,
      actions: [
        ShadButton.ghost(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
        ShadButton(
          key: const Key('restore_backup_confirm_button'),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Restore'),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Directionality(
            textDirection: TextDirection.ltr,
            child: Text(
              'Archive: $fileName (schema v${archive.schemaVersion})',
              style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground, fontFamily: 'monospace'),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              StatusPill(label: '${archive.folders.length} folders'),
              StatusPill(label: '${archive.totalExclusions} exclusions'),
              StatusPill(label: '${archive.providers.length} providers'),
              StatusPill(label: '${archive.conversations.length} conversations'),
              StatusPill(label: '${archive.totalMessages} messages'),
            ],
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsetsDirectional.all(12),
            decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.md)),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.shield_rounded, size: AppIconSize.control, color: colors.warning),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    needsKeys.isEmpty
                        ? 'API keys are never stored inside backup files. Your local OS keyring secrets remain private.'
                        : 'API keys were excluded from this backup for safety. After restoring, re-enter API keys for: ${needsKeys.join(', ')}.',
                    style: textTheme.bodySmall!.copyWith(color: colors.foreground),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _IndexFolderPickerDialog extends StatelessWidget {
  const _IndexFolderPickerDialog({required this.folders});

  final List<IndexedFolder> folders;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return AppDialog(
      key: const Key('index_bundle_folder_picker_dialog'),
      title: 'Select folder to export',
      maxWidth: 440,
      actions: [ShadButton.ghost(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel'))],
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 340),
        child: ListView.separated(
          shrinkWrap: true,
          itemCount: folders.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (context, index) {
            final folder = folders[index];
            return InkWell(
              key: Key('index_bundle_pick_folder_${folder.id}'),
              borderRadius: BorderRadius.circular(AppRadii.md),
              onTap: () => Navigator.of(context).pop(folder),
              child: Container(
                padding: const EdgeInsetsDirectional.all(12),
                decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.md)),
                child: Row(
                  children: [
                    Icon(Icons.folder_rounded, size: AppIconSize.standard, color: colors.foreground),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(folder.displayName, style: textTheme.titleSmall),
                          Text(
                            folder.locator.displayLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, color: colors.mutedForeground),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ImportIndexBundleConfirmDialog extends StatelessWidget {
  const _ImportIndexBundleConfirmDialog({required this.fileName, required this.inspect});

  final String fileName;
  final IndexBundleInspectResult inspect;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final meta = inspect.manifest.folder;

    return AppDialog(
      key: const Key('import_index_bundle_confirm_dialog'),
      title: 'Import index & embeddings?',
      maxWidth: 460,
      actions: [
        ShadButton.ghost(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
        ShadButton(
          key: const Key('import_index_bundle_confirm_button'),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Choose matching folder'),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Directionality(
            textDirection: TextDirection.ltr,
            child: Text(
              'Bundle: $fileName (from ${inspect.manifest.sourcePlatform})',
              style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground, fontFamily: 'monospace'),
            ),
          ),
          const SizedBox(height: 8),
          Text('Source folder: ${meta.displayName}', style: textTheme.titleSmall),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              StatusPill(label: '${meta.documentCount} documents'),
              StatusPill(label: '${meta.chunkCount} chunks'),
              StatusPill(label: '${meta.embeddingCount} embeddings'),
            ],
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsetsDirectional.all(12),
            decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.md)),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.verified_rounded, size: AppIconSize.control, color: colors.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Next, pick the matching folder already copied onto this device. '
                    'Every document path and file hash is verified against that folder; if any file is missing or modified, the import is aborted.',
                    style: textTheme.bodySmall!.copyWith(color: colors.foreground),
                  ),
                ),
              ],
            ),
          ),
          if (inspect.missingEmbeddingModelNames.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsetsDirectional.all(12),
              decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.md)),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.warning_amber_rounded, size: AppIconSize.control, color: colors.warning),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Embedding model not yet installed here: ${inspect.missingEmbeddingModelNames.join(', ')}. '
                      'Download it in Settings -> Local Models to run vector search with these imported embeddings.',
                      style: textTheme.bodySmall!.copyWith(color: colors.foreground),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
