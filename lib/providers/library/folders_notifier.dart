import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/i_folder_picker.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/library/indexing_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/services/indexing/folder_discovery_service.dart';
import 'package:folio_agent/services/logging/log.dart';

/// Live stream of persisted indexed folders with exclusions & aggregate stats.
final indexedFoldersStreamProvider = StreamProvider<List<IndexedFolder>>((ref) {
  return ref.watch(folderRepositoryProvider).watchFolders();
});

/// Live stream of aggregate library counters for the Home screen.
final libraryStatsProvider = StreamProvider<LibraryStats>((ref) {
  return ref.watch(documentRepositoryProvider).watchLibraryStats();
});

/// UI state tracked alongside the reactive Drift folders stream (live access
/// probes and active folder scans).
class FolderControllerState {
  final Map<String, FolderAccessStatus> accessStatuses;
  final Set<String> scanningFolderIds;
  final bool isPickingFolder;

  const FolderControllerState({this.accessStatuses = const {}, this.scanningFolderIds = const {}, this.isPickingFolder = false});

  FolderControllerState copyWith({Map<String, FolderAccessStatus>? accessStatuses, Set<String>? scanningFolderIds, bool? isPickingFolder}) {
    return FolderControllerState(
      accessStatuses: accessStatuses ?? this.accessStatuses,
      scanningFolderIds: scanningFolderIds ?? this.scanningFolderIds,
      isPickingFolder: isPickingFolder ?? this.isPickingFolder,
    );
  }
}

/// Manages folder actions (pick/add, rescan, enable/disable, exclusions, remove)
/// and probes live OS folder access status.
class FoldersController extends Notifier<FolderControllerState> {
  @override
  FolderControllerState build() => const FolderControllerState();

  /// Checks live OS access status for all registered folders.
  Future<void> refreshAccessStatuses() async {
    try {
      final statuses = await ref.read(folderDiscoveryServiceProvider).checkAllFoldersAccess();
      state = state.copyWith(accessStatuses: statuses);
    } catch (e, st) {
      Log.e('Failed to refresh folder access statuses', error: e, stackTrace: st);
    }
  }

  /// Opens the native OS folder picker, registers picked folder(s), and runs an
  /// initial discovery scan for each folder.
  Future<List<FolderScanResult>> pickAndAddFolders() async {
    if (state.isPickingFolder) return const [];
    state = state.copyWith(isPickingFolder: true);
    try {
      final picker = ref.read(folderPickerProvider);
      final pickedFolders = await picker.pickFolders(dialogTitle: 'Select folder to index');
      if (pickedFolders.isEmpty) return const [];

      final discovery = ref.read(folderDiscoveryServiceProvider);
      final results = <FolderScanResult>[];
      for (final picked in pickedFolders) {
        final result = await discovery.addAndScanFolder(picked);
        results.add(result);
        state = state.copyWith(accessStatuses: {...state.accessStatuses, result.folder.id: FolderAccessStatus.accessible});
        if (result.folder.enabled) {
          unawaited(ref.read(indexingPipelineProvider).indexFolder(result.folder.id, skipDiscovery: true));
        }
      }
      return results;
    } finally {
      state = state.copyWith(isPickingFolder: false);
    }
  }

  /// Registers and scans one or more native directory paths dropped via desktop
  /// drag-and-drop. Non-directory paths are skipped safely.
  Future<List<FolderScanResult>> addFoldersFromPaths(List<String> paths) async {
    if (paths.isEmpty) return const [];
    final fs = ref.read(fileSystemAdapterProvider);
    final discovery = ref.read(folderDiscoveryServiceProvider);
    final results = <FolderScanResult>[];

    for (final rawPath in paths) {
      final trimmed = rawPath.trim();
      if (trimmed.isEmpty) continue;
      final locator = DocumentLocator.nativePath(trimmed);
      final meta = await fs.getFileMetadata(locator);
      if (meta == null || !meta.isDirectory) continue;

      final result = await discovery.addAndScanFolder(PickedFolder(locator: locator, displayName: locator.displayLabel));
      results.add(result);
      state = state.copyWith(accessStatuses: {...state.accessStatuses, result.folder.id: FolderAccessStatus.accessible});
      if (result.folder.enabled) {
        unawaited(ref.read(indexingPipelineProvider).indexFolder(result.folder.id, skipDiscovery: true));
      }
    }
    return results;
  }

  /// Re-opens the OS folder picker targeting [folderId]'s stored location so the
  /// user can re-grant revoked Android SAF persistable read permissions or select
  /// a relocated folder.
  Future<FolderScanResult?> regrantFolderAccess(String folderId) async {
    if (state.isPickingFolder) return null;
    final folder = await ref.read(folderRepositoryProvider).getFolderById(folderId);
    if (folder == null) return null;

    state = state.copyWith(isPickingFolder: true);
    try {
      final picker = ref.read(folderPickerProvider);
      final picked = await picker.pickFolder(dialogTitle: 'Re-grant access to ${folder.displayName}', initialLocator: folder.locator);
      if (picked == null) return null;

      final discovery = ref.read(folderDiscoveryServiceProvider);
      final FolderScanResult result;
      if (picked.locator.rawValue == folder.locator.rawValue) {
        result = await discovery.scanFolder(folder.id);
      } else {
        result = await discovery.addAndScanFolder(picked);
      }
      state = state.copyWith(accessStatuses: {...state.accessStatuses, result.folder.id: FolderAccessStatus.accessible});
      if (result.folder.enabled) {
        unawaited(ref.read(indexingPipelineProvider).indexFolder(result.folder.id, skipDiscovery: true));
      }
      return result;
    } finally {
      state = state.copyWith(isPickingFolder: false);
    }
  }

  /// Re-scans a registered folder to detect added, modified, or deleted files.
  Future<FolderScanResult> rescanFolder(String folderId) async {
    state = state.copyWith(scanningFolderIds: {...state.scanningFolderIds, folderId});
    try {
      final result = await ref.read(folderDiscoveryServiceProvider).scanFolder(folderId);
      state = state.copyWith(accessStatuses: {...state.accessStatuses, folderId: FolderAccessStatus.accessible});
      if (result.folder.enabled) {
        unawaited(ref.read(indexingPipelineProvider).indexFolder(folderId, skipDiscovery: true));
      }
      return result;
    } on StorageAccessException {
      final folder = await ref.read(folderRepositoryProvider).getFolderById(folderId);
      if (folder != null) {
        final status = await ref.read(fileSystemAdapterProvider).checkFolderAccess(folder.locator);
        state = state.copyWith(accessStatuses: {...state.accessStatuses, folderId: status});
      }
      rethrow;
    } finally {
      final nextScanning = Set<String>.of(state.scanningFolderIds)..remove(folderId);
      state = state.copyWith(scanningFolderIds: nextScanning);
    }
  }

  Future<void> setFolderEnabled(String folderId, {required bool enabled}) async {
    await ref.read(folderRepositoryProvider).setFolderEnabled(folderId, enabled: enabled);
  }

  Future<FolderExclusion> addExclusion({required String folderId, required String pattern, bool isDirectory = false}) async {
    final exclusion = await ref.read(folderRepositoryProvider).addExclusion(folderId: folderId, pattern: pattern, isDirectory: isDirectory);
    // Re-scan if folder is accessible so newly excluded files leave the library immediately.
    try {
      await rescanFolder(folderId);
    } on StorageAccessException {
      // Exclusion is already persisted; next successful scan will apply it.
    }
    return exclusion;
  }

  Future<void> removeExclusion({required String folderId, required String exclusionId}) async {
    await ref.read(folderRepositoryProvider).removeExclusion(exclusionId);
    try {
      await rescanFolder(folderId);
    } on StorageAccessException {
      // Exclusion removal is persisted; next successful scan will discover previously excluded files.
    }
  }

  Future<void> removeFolder(IndexedFolder folder) async {
    await ref.read(indexingPipelineProvider).cancelFolder(folder.id);
    await ref.read(folderDiscoveryServiceProvider).removeFolder(folder);
    final nextStatuses = Map<String, FolderAccessStatus>.of(state.accessStatuses)..remove(folder.id);
    state = state.copyWith(accessStatuses: nextStatuses);
  }
}

final foldersControllerProvider = NotifierProvider<FoldersController, FolderControllerState>(FoldersController.new);

/// Combines persisted folders from Drift with live OS access status probes.
final enrichedFoldersProvider = Provider<AsyncValue<List<IndexedFolder>>>((ref) {
  final foldersAsync = ref.watch(indexedFoldersStreamProvider);
  final controllerState = ref.watch(foldersControllerProvider);
  return foldersAsync.whenData((folders) {
    return [for (final folder in folders) folder.copyWith(accessStatus: controllerState.accessStatuses[folder.id] ?? folder.accessStatus)];
  });
});
