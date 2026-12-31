import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/models/model_role.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/services/duplicates/document_diff_service.dart';
import 'package:folio_agent/services/duplicates/duplicate_detection_service.dart';
import 'package:folio_agent/services/logging/log.dart';

/// Filter category for the Duplicates screen.
enum DuplicateFilterKind {
  all('All'),
  exact('Exact'),
  near('Near-duplicates'),
  semantic('Semantic');

  final String label;

  const DuplicateFilterKind(this.label);
}

/// Multi-tier duplicate detection service (accelerated by `folio_analytics` when enabled).
final duplicateDetectionServiceProvider = Provider<DuplicateDetectionService>((ref) {
  return DuplicateDetectionService(
    documentRepository: ref.watch(documentRepositoryProvider),
    folderRepository: ref.watch(folderRepositoryProvider),
    fileSystem: ref.watch(fileSystemAdapterProvider),
    embeddingRepository: ref.watch(embeddingRepositoryProvider),
    rustEngine: ref.watch(rustEngineServiceProvider),
  );
});

/// Two-level (paragraph + word) document diff service (uncapped Myers diff in Rust when enabled).
final documentDiffServiceProvider = Provider<DocumentDiffService>((ref) {
  return DocumentDiffService(documentRepository: ref.watch(documentRepositoryProvider), rustEngine: ref.watch(rustEngineServiceProvider));
});

/// Key for computing a diff between two indexed documents.
typedef DocumentDiffRequest = ({IndexedDocument docA, IndexedDocument docB});

/// Cached async word/page-level diff between two documents.
final documentDiffProvider = FutureProvider.family<DocumentDiffResult, DocumentDiffRequest>((ref, req) {
  return ref.watch(documentDiffServiceProvider).diffDocuments(req.docA, req.docB);
});

/// Screen state for the Duplicates page (`/library/duplicates`).
class DuplicatesScreenState {
  final DuplicateSensitivity sensitivity;
  final DuplicateFilterKind filterKind;
  final String? folderIdFilter;
  final bool includeSemanticSimilarity;
  final bool isScanning;
  final DuplicateScanProgress? progress;
  final DuplicateScanResult? result;
  final String? errorMessage;
  final Set<String> busyDocumentIds;

  const DuplicatesScreenState({
    this.sensitivity = DuplicateSensitivity.balanced,
    this.filterKind = DuplicateFilterKind.all,
    this.folderIdFilter,
    this.includeSemanticSimilarity = false,
    this.isScanning = false,
    this.progress,
    this.result,
    this.errorMessage,
    this.busyDocumentIds = const {},
  });

  List<DuplicateGroup> get filteredGroups {
    final scan = result;
    if (scan == null) return const <DuplicateGroup>[];
    return switch (filterKind) {
      DuplicateFilterKind.all => scan.groups,
      DuplicateFilterKind.exact => scan.exactGroups,
      DuplicateFilterKind.near => scan.nearGroups,
      DuplicateFilterKind.semantic => scan.semanticGroups,
    };
  }

  DuplicateGroup? groupById(String id) => result?.groupById(id);

  DuplicatesScreenState copyWith({
    DuplicateSensitivity? sensitivity,
    DuplicateFilterKind? filterKind,
    String? folderIdFilter,
    bool clearFolderIdFilter = false,
    bool? includeSemanticSimilarity,
    bool? isScanning,
    DuplicateScanProgress? progress,
    bool clearProgress = false,
    DuplicateScanResult? result,
    bool clearResult = false,
    String? errorMessage,
    bool clearErrorMessage = false,
    Set<String>? busyDocumentIds,
  }) {
    return DuplicatesScreenState(
      sensitivity: sensitivity ?? this.sensitivity,
      filterKind: filterKind ?? this.filterKind,
      folderIdFilter: clearFolderIdFilter ? null : (folderIdFilter ?? this.folderIdFilter),
      includeSemanticSimilarity: includeSemanticSimilarity ?? this.includeSemanticSimilarity,
      isScanning: isScanning ?? this.isScanning,
      progress: clearProgress ? null : (progress ?? this.progress),
      result: clearResult ? null : (result ?? this.result),
      errorMessage: clearErrorMessage ? null : (errorMessage ?? this.errorMessage),
      busyDocumentIds: busyDocumentIds ?? this.busyDocumentIds,
    );
  }
}

/// Controller driving duplicate scanning, filtering, and device deletion / index exclusion.
class DuplicatesController extends Notifier<DuplicatesScreenState> {
  DuplicateScanCancellationToken? _cancelToken;

  @override
  DuplicatesScreenState build() {
    ref.onDispose(() {
      _cancelToken?.cancel();
      _cancelToken = null;
    });
    return const DuplicatesScreenState();
  }

  void setSensitivity(DuplicateSensitivity sensitivity) {
    if (state.sensitivity == sensitivity) return;
    state = state.copyWith(sensitivity: sensitivity);
  }

  void setFilterKind(DuplicateFilterKind filter) {
    if (state.filterKind == filter) return;
    state = state.copyWith(filterKind: filter);
  }

  void setFolderFilter(String? folderId) {
    if (folderId == null || folderId.isEmpty) {
      state = state.copyWith(clearFolderIdFilter: true);
    } else {
      state = state.copyWith(folderIdFilter: folderId);
    }
  }

  void setIncludeSemanticSimilarity(bool enabled) {
    if (state.includeSemanticSimilarity == enabled) return;
    state = state.copyWith(includeSemanticSimilarity: enabled);
  }

  void cancelScan() {
    _cancelToken?.cancel();
    if (state.isScanning) {
      state = state.copyWith(isScanning: false, clearProgress: true);
    }
  }

  Future<DuplicateScanResult?> startScan() async {
    _cancelToken?.cancel();
    final token = DuplicateScanCancellationToken();
    _cancelToken = token;

    state = state.copyWith(
      isScanning: true,
      clearErrorMessage: true,
      progress: const DuplicateScanProgress(phase: DuplicateScanPhase.collecting, stageMessage: 'Starting duplicate scan...'),
    );

    try {
      final activeEmbedding = await ref.read(modelRepositoryProvider).getActiveModelForRole(ModelRole.embedding);
      final service = ref.read(duplicateDetectionServiceProvider);
      final scanResult = await service.scan(
        sensitivity: state.sensitivity,
        folderId: state.folderIdFilter,
        includeSemanticSimilarity: state.includeSemanticSimilarity && activeEmbedding != null,
        activeEmbeddingModelId: activeEmbedding?.id,
        cancelToken: token,
        onProgress: (progress) {
          if (!token.isCancelled && ref.mounted) {
            state = state.copyWith(progress: progress);
          }
        },
      );
      if (token.isCancelled || !ref.mounted) return null;
      state = state.copyWith(isScanning: false, clearProgress: true, result: scanResult);
      return scanResult;
    } catch (e, st) {
      Log.e('Duplicate scan failed', error: e, stackTrace: st);
      if (!token.isCancelled && ref.mounted) {
        state = state.copyWith(isScanning: false, clearProgress: true, errorMessage: '$e');
      }
      rethrow;
    } finally {
      if (identical(_cancelToken, token)) {
        _cancelToken = null;
      }
    }
  }

  /// Permanently deletes [document] from device storage and purges all index/FTS/embedding/vector state.
  Future<void> deleteFromDevice(IndexedDocument document) async {
    if (state.busyDocumentIds.contains(document.id)) return;
    state = state.copyWith(busyDocumentIds: {...state.busyDocumentIds, document.id});
    try {
      await ref.read(documentRemovalServiceProvider).deleteFromDevice(document);
      if (!ref.mounted) return;
      final updatedResult = state.result?.withoutDocument(document.id);
      state = state.copyWith(result: updatedResult);
    } finally {
      if (ref.mounted) {
        final nextBusy = Set<String>.of(state.busyDocumentIds)..remove(document.id);
        state = state.copyWith(busyDocumentIds: nextBusy);
      }
    }
  }

  /// Excludes [document] from FolioAgent's index (keeping the original file on device)
  /// and purges all index/FTS/embedding/vector state immediately.
  Future<void> excludeFromIndex(IndexedDocument document) async {
    if (state.busyDocumentIds.contains(document.id)) return;
    state = state.copyWith(busyDocumentIds: {...state.busyDocumentIds, document.id});
    try {
      await ref.read(documentRemovalServiceProvider).excludeFromIndex(document);
      if (!ref.mounted) return;
      final updatedResult = state.result?.withoutDocument(document.id);
      state = state.copyWith(result: updatedResult);
    } finally {
      if (ref.mounted) {
        final nextBusy = Set<String>.of(state.busyDocumentIds)..remove(document.id);
        state = state.copyWith(busyDocumentIds: nextBusy);
      }
    }
  }
}

final duplicatesControllerProvider = NotifierProvider<DuplicatesController, DuplicatesScreenState>(DuplicatesController.new);
