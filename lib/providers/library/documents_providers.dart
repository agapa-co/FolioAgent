import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';

/// Active top-level tab inside the unified Library screen.
enum LibraryTab { files, folders }

class LibraryTabNotifier extends Notifier<LibraryTab> {
  @override
  LibraryTab build() => LibraryTab.files;

  void select(LibraryTab tab) => state = tab;
}

final libraryTabProvider = NotifierProvider<LibraryTabNotifier, LibraryTab>(LibraryTabNotifier.new);

/// Filter parameters for the Library Files browser.
class DocumentFilterState {
  final String? folderId;
  final String nameQuery;
  final ExtractionStatus? statusFilter;

  const DocumentFilterState({this.folderId, this.nameQuery = '', this.statusFilter});

  bool get hasActiveFilters => folderId != null || nameQuery.isNotEmpty || statusFilter != null;

  DocumentFilterState copyWith({
    String? folderId,
    bool clearFolderId = false,
    String? nameQuery,
    ExtractionStatus? statusFilter,
    bool clearStatusFilter = false,
  }) {
    return DocumentFilterState(
      folderId: clearFolderId ? null : (folderId ?? this.folderId),
      nameQuery: nameQuery ?? this.nameQuery,
      statusFilter: clearStatusFilter ? null : (statusFilter ?? this.statusFilter),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DocumentFilterState &&
          runtimeType == other.runtimeType &&
          folderId == other.folderId &&
          nameQuery == other.nameQuery &&
          statusFilter == other.statusFilter;

  @override
  int get hashCode => Object.hash(folderId, nameQuery, statusFilter);
}

class DocumentFilterNotifier extends Notifier<DocumentFilterState> {
  @override
  DocumentFilterState build() => const DocumentFilterState();

  void selectFolder(String? folderId) {
    if (folderId == null || folderId.isEmpty) {
      state = state.copyWith(clearFolderId: true);
    } else {
      state = state.copyWith(folderId: folderId);
    }
  }

  void setNameQuery(String query) {
    state = state.copyWith(nameQuery: query);
  }

  void setStatusFilter(ExtractionStatus? status) {
    if (status == null) {
      state = state.copyWith(clearStatusFilter: true);
    } else {
      state = state.copyWith(statusFilter: status);
    }
  }

  void clear() {
    state = const DocumentFilterState();
  }
}

final documentFilterProvider = NotifierProvider<DocumentFilterNotifier, DocumentFilterState>(DocumentFilterNotifier.new);

/// Initial and incremental page size for the Library Files list.
const int kDocumentListPageSize = 100;

/// Tracks the currently loaded window size for the Library Files list.
/// Resets automatically to [kDocumentListPageSize] whenever [documentFilterProvider] changes.
class DocumentListLimitNotifier extends Notifier<int> {
  @override
  int build() {
    ref.watch(documentFilterProvider);
    return kDocumentListPageSize;
  }

  void loadMore() {
    state = state + kDocumentListPageSize;
  }
}

final documentListLimitProvider = NotifierProvider<DocumentListLimitNotifier, int>(DocumentListLimitNotifier.new);

/// Live paginated stream of documents matching the active folder, filename, and extraction status filter.
final filteredDocumentsProvider = StreamProvider<List<IndexedDocument>>((ref) {
  final filter = ref.watch(documentFilterProvider);
  final limit = ref.watch(documentListLimitProvider);
  return ref
      .watch(documentRepositoryProvider)
      .watchDocuments(folderId: filter.folderId, nameQuery: filter.nameQuery, statusFilter: filter.statusFilter, limit: limit);
});

/// Live total count of documents matching the active folder, filename, and extraction status filter.
final filteredDocumentsCountProvider = StreamProvider<int>((ref) {
  final filter = ref.watch(documentFilterProvider);
  return ref
      .watch(documentRepositoryProvider)
      .watchDocumentCount(folderId: filter.folderId, nameQuery: filter.nameQuery, statusFilter: filter.statusFilter);
});

/// Live availability probe for an individual original document.
final documentAvailabilityProvider = FutureProvider.family<FileAvailabilityStatus, DocumentLocator>((ref, locator) {
  return ref.watch(fileSystemAdapterProvider).checkFileAvailability(locator);
});
