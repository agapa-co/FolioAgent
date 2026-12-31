import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/domain/common/app_backup.dart';
import 'package:folio_agent/domain/common/index_bundle.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/providers/ai/ai_providers.dart';
import 'package:folio_agent/providers/ui/animations_enabled_provider.dart';
import 'package:folio_agent/providers/system/background_sync_providers.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/ai/model_providers.dart';
import 'package:folio_agent/providers/ai/ocr_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/providers/search/search_settings_providers.dart';
import 'package:folio_agent/providers/ui/theme_mode_notifier.dart';
import 'package:folio_agent/services/backup/app_backup_service.dart';
import 'package:folio_agent/services/backup/index_bundle_service.dart';
import 'package:folio_agent/services/platform/android/android_saf_adapter.dart';
import 'package:folio_agent/services/platform/common/app_temp_directory.dart';
import 'package:path/path.dart' as p;

/// User-triggered JSON backup file saver (overridable in tests).
final backupJsonFileSaverProvider = Provider<Future<String?> Function({required String suggestedName, required String content})>((ref) {
  final saver = ref.watch(textFileExportSaverProvider);
  return ({required String suggestedName, required String content}) {
    return saver(suggestedName: suggestedName, content: content, mimeType: 'application/json', extensions: const ['json']);
  };
});

/// User-triggered JSON backup file reader (overridable in tests).
final backupJsonFilePickerProvider = Provider<Future<({String fileName, String content})?> Function()>((ref) {
  return () async {
    final picked = await ref
        .read(filePickerProvider)
        .pickFile(
          dialogTitle: 'Select FolioAgent configuration backup (.json)',
          allowedTypes: const [
            FileTypeFilter(
              label: 'JSON backup',
              extensions: ['json'],
              mimeTypes: ['application/json', 'text/plain', 'application/octet-stream'],
            ),
          ],
        );
    if (picked == null) return null;

    final fs = ref.read(fileSystemAdapterProvider);
    final bytes = <int>[];
    await for (final chunk in fs.openReadStream(picked.locator)) {
      bytes.addAll(chunk);
    }
    try {
      final content = utf8.decode(bytes);
      return (fileName: picked.displayName, content: content);
    } on FormatException {
      throw const UserFacingException('Selected file is not a valid UTF-8 JSON backup archive.');
    }
  };
});

/// Core secret-free configuration backup & restore service.
final appBackupServiceProvider = Provider<AppBackupService>((ref) {
  return AppBackupService(
    folderRepository: ref.watch(folderRepositoryProvider),
    providerRepository: ref.watch(providerRepositoryProvider),
    conversationRepository: ref.watch(conversationRepositoryProvider),
    memoryRepository: ref.watch(memoryRepositoryProvider),
    savedSearchRepository: ref.watch(savedSearchRepositoryProvider),
    knowledgeRepository: ref.watch(knowledgeRepositoryProvider),
    customWorkflowRepository: ref.watch(customWorkflowRepositoryProvider),
  );
});

/// Portable per-folder index & embeddings bundle service for moving precomputed
/// documents, FTS chunks, and vectors across devices (e.g., Windows -> Android).
final indexBundleServiceProvider = Provider<IndexBundleService>((ref) {
  return IndexBundleService(
    folderRepository: ref.watch(folderRepositoryProvider),
    documentRepository: ref.watch(documentRepositoryProvider),
    embeddingRepository: ref.watch(embeddingRepositoryProvider),
    modelRepository: ref.watch(modelRepositoryProvider),
    fileSystem: ref.watch(fileSystemAdapterProvider),
    vectorIndex: ref.watch(vectorIndexProvider),
    rustEngine: ref.watch(rustEngineServiceProvider),
  );
});

/// Handle holding an inspected local index bundle file (plus any temporary SAF staging dir).
class PickedIndexBundleHandle {
  final String fileName;
  final File localFile;
  final Directory? cleanupTempDir;
  final IndexBundleInspectResult inspect;

  const PickedIndexBundleHandle({required this.fileName, required this.localFile, required this.inspect, this.cleanupTempDir});
}

/// UI state tracking recent restore results (including providers that need API keys re-entered).
class BackupRestoreUiState {
  final bool isBusy;
  final List<String> pendingApiKeyProviders;

  const BackupRestoreUiState({this.isBusy = false, this.pendingApiKeyProviders = const []});

  BackupRestoreUiState copyWith({bool? isBusy, List<String>? pendingApiKeyProviders}) {
    return BackupRestoreUiState(
      isBusy: isBusy ?? this.isBusy,
      pendingApiKeyProviders: pendingApiKeyProviders ?? this.pendingApiKeyProviders,
    );
  }
}

/// Orchestrates exporting & restoring FolioAgent configuration archives from Settings.
class BackupController extends Notifier<BackupRestoreUiState> {
  @override
  BackupRestoreUiState build() => const BackupRestoreUiState();

  /// Exports configuration, folders/exclusions, sanitized providers (no API keys),
  /// and conversation history to a user-selected JSON file.
  Future<({String savedPath, AppBackupArchive archive})?> exportBackupToFile() async {
    if (state.isBusy) return null;
    state = state.copyWith(isBusy: true);
    try {
      final settings = AppBackupSettings(
        themeMode: ref.read(themeModeProvider).name,
        animationsEnabled: ref.read(animationsEnabledProvider),
        searchConfig: ref.read(searchSettingsProvider),
        ocrConfig: ref.read(ocrSettingsProvider),
        backgroundSync: ref.read(backgroundSyncSettingsProvider),
        memorySettings: ref.read(memorySettingsProvider),
      );
      final archive = await ref.read(appBackupServiceProvider).createArchive(settings: settings);
      final timestamp = archive.exportedAt.toIso8601String().replaceAll(':', '-').split('.').first;
      final suggestedName = 'folio_agent_backup_$timestamp.json';
      final savedPath = await ref.read(backupJsonFileSaverProvider)(suggestedName: suggestedName, content: archive.toPrettyJson());
      if (savedPath == null) return null;
      return (savedPath: savedPath, archive: archive);
    } finally {
      state = state.copyWith(isBusy: false);
    }
  }

  /// Picks and parses a JSON backup archive so the UI can show a confirmation preview before restoring.
  Future<({String fileName, AppBackupArchive archive})?> pickAndPreviewBackup() async {
    final picked = await ref.read(backupJsonFilePickerProvider)();
    if (picked == null) return null;
    final archive = ref.read(appBackupServiceProvider).parseArchive(picked.content);
    return (fileName: picked.fileName, archive: archive);
  }

  /// Applies [archive] across settings, folders, sanitized providers, and conversations.
  Future<AppBackupRestoreSummary> restoreArchive(AppBackupArchive archive) async {
    state = state.copyWith(isBusy: true);
    try {
      final summary = await ref
          .read(appBackupServiceProvider)
          .restoreArchive(
            archive,
            onApplySettings: (settings) async {
              final theme = switch (settings.themeMode) {
                'light' => ThemeMode.light,
                'dark' => ThemeMode.dark,
                _ => ThemeMode.system,
              };
              await ref.read(themeModeProvider.notifier).setTheme(theme);
              await ref.read(animationsEnabledProvider.notifier).setEnabled(settings.animationsEnabled);
              await ref.read(searchSettingsProvider.notifier).setPerformanceProfile(settings.searchConfig.profile);
              await ref.read(searchSettingsProvider.notifier).setPreferredMode(settings.searchConfig.preferredMode);
              await ref.read(searchSettingsProvider.notifier).setSemanticWeight(settings.searchConfig.semanticWeight);
              await ref.read(searchSettingsProvider.notifier).setEnableReranker(settings.searchConfig.enableReranker);
              await ref.read(ocrSettingsProvider.notifier).setEnabled(settings.ocrConfig.enabled);
              await ref.read(ocrSettingsProvider.notifier).setAutoOcrScannedPdfs(settings.ocrConfig.autoOcrScannedPdfs);
              await ref.read(ocrSettingsProvider.notifier).setOcrEmbeddedImages(settings.ocrConfig.ocrEmbeddedImages);
              await ref.read(ocrSettingsProvider.notifier).setEnginePreference(settings.ocrConfig.enginePreference);
              await ref.read(ocrSettingsProvider.notifier).setLanguages(settings.ocrConfig.effectiveLanguages);
              await ref.read(backgroundSyncSettingsProvider.notifier).applyAll(settings.backgroundSync);
              await ref.read(memorySettingsProvider.notifier).applyAll(settings.memorySettings);
            },
          );
      state = state.copyWith(pendingApiKeyProviders: summary.providersNeedingApiKeys);
      return summary;
    } finally {
      state = state.copyWith(isBusy: false);
    }
  }

  void dismissPendingApiKeyNotice() {
    state = state.copyWith(pendingApiKeyProviders: const []);
  }

  /// Exports [folder]'s indexed documents, chunks, and embeddings to a user-selected `.zip` bundle.
  Future<({String savedPath, IndexBundleManifest manifest})?> exportFolderIndexBundleToFile(IndexedFolder folder) async {
    if (state.isBusy) return null;
    state = state.copyWith(isBusy: true);
    Directory? tmpDir;
    const bundleTaskId = 'folio_index_bundle';
    final runner = ref.read(backgroundJobRunnerProvider);
    unawaited(
      runner.startForegroundTask(
        BackgroundTaskDescriptor(
          taskId: bundleTaskId,
          kind: BackgroundTaskKind.indexing,
          title: 'Exporting index bundle',
          detail: 'Packaging ${folder.displayName}...',
          indeterminate: true,
          cancellable: false,
        ),
      ),
    );
    try {
      tmpDir = await createAppTempDirectory('folio_index_zip_');
      final safeName = folder.displayName.trim().replaceAll(RegExp(r'[^\w.\-]+'), '_').replaceAll(RegExp(r'_+'), '_');
      final slug = safeName.isEmpty ? 'folder' : safeName;
      final zipFile = File(p.join(tmpDir.path, '${slug}_folioindex.zip'));

      final manifest = await ref
          .read(indexBundleServiceProvider)
          .exportFolderToZipFile(folderId: folder.id, destinationZip: zipFile, sourcePlatform: Platform.operatingSystem);

      final timestamp = manifest.exportedAt.toIso8601String().replaceAll(':', '-').split('.').first;
      final suggestedName = '${slug}_index_$timestamp.zip';
      final savedPath = await ref.read(localFileExportSaverProvider)(
        sourceFile: zipFile,
        suggestedName: suggestedName,
        mimeType: 'application/zip',
        extensions: const ['zip'],
      );
      if (savedPath == null) return null;
      return (savedPath: savedPath, manifest: manifest);
    } finally {
      unawaited(runner.finishForegroundTask(bundleTaskId));
      state = state.copyWith(isBusy: false);
      if (tmpDir != null && await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    }
  }

  /// Prompts user to pick an exported index bundle `.zip`, stages SAF files if needed, and inspects its manifest.
  Future<PickedIndexBundleHandle?> pickAndInspectIndexBundle() async {
    final picked = await ref
        .read(filePickerProvider)
        .pickFile(
          dialogTitle: 'Select FolioAgent index & embeddings bundle (.zip)',
          allowedTypes: const [
            FileTypeFilter(
              label: 'Index & Embeddings Bundle',
              extensions: ['zip'],
              mimeTypes: ['application/zip', 'application/octet-stream'],
            ),
          ],
        );
    if (picked == null) return null;

    File localFile;
    Directory? cleanupTempDir;
    if (picked.locator.isNativePath) {
      localFile = File(picked.locator.rawValue);
    } else if (picked.locator.isAndroidSaf) {
      cleanupTempDir = await createAppTempDirectory('folio_bundle_pick_');
      localFile = File(p.join(cleanupTempDir.path, 'bundle.zip'));
      final fs = ref.read(fileSystemAdapterProvider);
      if (fs is AndroidSafFileSystemAdapter) {
        final copied = await fs.copyToFileWithSha256(picked.locator, localFile);
        if (copied == null) {
          await _streamLocatorToFile(fs, picked.locator, localFile);
        }
      } else {
        await _streamLocatorToFile(fs, picked.locator, localFile);
      }
    } else {
      throw UserFacingException('Unsupported bundle file location: ${picked.locator.rawValue}');
    }

    try {
      final inspect = await ref.read(indexBundleServiceProvider).inspectBundleFile(localFile);
      return PickedIndexBundleHandle(fileName: picked.displayName, localFile: localFile, cleanupTempDir: cleanupTempDir, inspect: inspect);
    } catch (_) {
      if (cleanupTempDir != null && await cleanupTempDir.exists()) {
        await cleanupTempDir.delete(recursive: true);
      }
      rethrow;
    }
  }

  /// Releases any temporary SAF staging files held by [handle] when import is cancelled.
  Future<void> releasePickedIndexBundle(PickedIndexBundleHandle handle) async {
    final dir = handle.cleanupTempDir;
    if (dir != null && await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  /// Imports [handle] into [targetFolder] after strictly verifying every local file matches.
  Future<IndexBundleImportResult> importPickedIndexBundle({
    required PickedIndexBundleHandle handle,
    required PickedFolder targetFolder,
  }) async {
    state = state.copyWith(isBusy: true);
    const bundleTaskId = 'folio_index_bundle';
    final runner = ref.read(backgroundJobRunnerProvider);
    unawaited(
      runner.startForegroundTask(
        BackgroundTaskDescriptor(
          taskId: bundleTaskId,
          kind: BackgroundTaskKind.indexing,
          title: 'Importing index bundle',
          detail: 'Verifying files for ${targetFolder.displayName}...',
          indeterminate: true,
          cancellable: false,
        ),
      ),
    );
    try {
      return await ref.read(indexBundleServiceProvider).importBundleToFolder(bundleFile: handle.localFile, targetFolder: targetFolder);
    } finally {
      unawaited(runner.finishForegroundTask(bundleTaskId));
      state = state.copyWith(isBusy: false);
      await releasePickedIndexBundle(handle);
    }
  }

  static Future<void> _streamLocatorToFile(IFileSystemAdapter fs, dynamic locator, File destination) async {
    final sink = destination.openWrite();
    try {
      await for (final chunk in fs.openReadStream(locator)) {
        sink.add(chunk);
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
  }
}

final backupControllerProvider = NotifierProvider<BackupController, BackupRestoreUiState>(BackupController.new);
