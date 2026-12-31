import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/domain/ai/contracts/i_embedding_provider.dart';
import 'package:folio_agent/domain/documents/entities/search_history_entry.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/ai/model_providers.dart';
import 'package:folio_agent/providers/search/search_settings_providers.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:folio_agent/services/search/search.dart';

/// Offline SQLite FTS5 keyword search engine.
final keywordSearchEngineProvider = Provider<IKeywordSearchEngine>((ref) {
  final db = ref.watch(folioDatabaseProvider);
  return FtsKeywordSearchEngine(chunksDao: db.chunksDao);
});

/// Unified offline Keyword + Semantic + Hybrid search engine.
final hybridSearchEngineProvider = Provider<IHybridSearchEngine>((ref) {
  final db = ref.watch(folioDatabaseProvider);
  return HybridSearchEngine(
    keywordEngine: ref.watch(keywordSearchEngineProvider),
    chunksDao: db.chunksDao,
    vectorIndex: ref.watch(vectorIndexProvider),
    embeddingProviderResolver: ref.watch(embeddingProviderResolverProvider),
    rerankerProviderResolver: ref.watch(rerankerProviderResolverProvider),
  );
});

/// Live stream of recent local search queries.
final searchHistoryStreamProvider = StreamProvider<List<SearchHistoryEntry>>((ref) {
  return ref.watch(searchHistoryRepositoryProvider).watchRecentQueries(limit: 20);
});

/// Live stream of user-pinned Saved Searches.
final savedSearchesStreamProvider = StreamProvider<List<SavedSearch>>((ref) {
  return ref.watch(savedSearchRepositoryProvider).watchSavedSearches();
});

/// UI state for the Search Screen.
class SearchUiState {
  final String queryText;
  final SearchFilter filter;
  final SearchMode mode;
  final bool isSearching;
  final SearchResultSet? results;
  final String? errorMessage;

  const SearchUiState({
    this.queryText = '',
    this.filter = const SearchFilter(),
    this.mode = SearchMode.keyword,
    this.isSearching = false,
    this.results,
    this.errorMessage,
  });

  bool get hasQuery => queryText.trim().isNotEmpty || filter.hasActiveFilters;

  ParsedSearchDsl get parsedDsl => SearchQueryDslParser.parse(queryText);

  SearchUiState copyWith({
    String? queryText,
    SearchFilter? filter,
    SearchMode? mode,
    bool? isSearching,
    SearchResultSet? results,
    bool clearResults = false,
    String? errorMessage,
    bool clearError = false,
  }) {
    return SearchUiState(
      queryText: queryText ?? this.queryText,
      filter: filter ?? this.filter,
      mode: mode ?? this.mode,
      isSearching: isSearching ?? this.isSearching,
      results: clearResults ? null : (results ?? this.results),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

/// Manages local keyword, semantic, and hybrid search execution, filters, sorting, and search history.
class SearchController extends Notifier<SearchUiState> {
  Timer? _debounce;
  int _requestSequence = 0;
  EmbeddingCancellationToken? _activeCancelToken;
  bool _userSelectedModeInSession = false;

  @override
  SearchUiState build() {
    _userSelectedModeInSession = false;
    ref.onDispose(() {
      _debounce?.cancel();
      _cancelInFlightSearch();
    });

    ref.listen<SearchRankingConfig>(searchSettingsProvider, (_, next) {
      if (_userSelectedModeInSession) return;
      if (ref.read(searchSettingsProvider.notifier).hasExplicitPreferredMode) {
        if (state.mode != next.preferredMode) {
          state = state.copyWith(mode: next.preferredMode, clearError: true);
        }
      } else {
        _applyDefaultModeForCoverage(ref.read(embeddingCoverageProvider).asData?.value);
      }
    });

    ref.listen<AsyncValue<EmbeddingCoverageStats>>(embeddingCoverageProvider, (_, next) {
      _applyDefaultModeForCoverage(next.asData?.value);
    });

    final settings = ref.read(searchSettingsProvider);
    final hasExplicitMode = ref.read(searchSettingsProvider.notifier).hasExplicitPreferredMode;
    final coverage = ref.read(embeddingCoverageProvider).asData?.value;
    final initialMode = hasExplicitMode ? settings.preferredMode : (_isEmbeddingDone(coverage) ? SearchMode.hybrid : SearchMode.keyword);
    return SearchUiState(mode: initialMode);
  }

  bool _isEmbeddingDone(EmbeddingCoverageStats? coverage) {
    return coverage != null && coverage.modelId != null && coverage.isComplete;
  }

  void _applyDefaultModeForCoverage(EmbeddingCoverageStats? coverage) {
    if (coverage == null) return;
    if (_userSelectedModeInSession || ref.read(searchSettingsProvider.notifier).hasExplicitPreferredMode) {
      return;
    }
    if (_isEmbeddingDone(coverage)) {
      if (state.mode != SearchMode.hybrid) {
        state = state.copyWith(mode: SearchMode.hybrid, clearError: true);
      }
    } else if (coverage.modelId == null || coverage.embeddedChunks == 0) {
      if (state.mode != SearchMode.keyword) {
        state = state.copyWith(mode: SearchMode.keyword, clearError: true);
      }
    }
  }

  void _cancelInFlightSearch() {
    _activeCancelToken?.cancel();
    _activeCancelToken = null;
  }

  /// Switches search mode (`Keyword` / `Semantic` / `Hybrid`), persists preference,
  /// and re-runs the active query immediately when non-empty.
  Future<void> setSearchMode(SearchMode mode) async {
    _userSelectedModeInSession = true;
    if (state.mode == mode) {
      if (!ref.read(searchSettingsProvider.notifier).hasExplicitPreferredMode) {
        unawaited(ref.read(searchSettingsProvider.notifier).setPreferredMode(mode));
      }
      return;
    }
    state = state.copyWith(mode: mode, clearError: true);
    unawaited(ref.read(searchSettingsProvider.notifier).setPreferredMode(mode));
    if (state.hasQuery) {
      await _executeSearch(state.queryText, recordHistory: false);
    }
  }

  /// Updates the live query string and executes debounced search without
  /// recording intermediate keystrokes to search history.
  void onQueryChanged(String value) {
    // Ignore duplicate no-op callbacks (such as Android/desktop IME composing
    // commits fired immediately after onSubmitted) so an active submitted search
    // is never cancelled or superseded.
    if (value == state.queryText) return;

    _debounce?.cancel();
    _cancelInFlightSearch();

    if (value.trim().isEmpty && !state.filter.hasActiveFilters) {
      _requestSequence += 1;
      state = state.copyWith(queryText: value, isSearching: false, clearResults: true, clearError: true);
      return;
    }

    state = state.copyWith(queryText: value, isSearching: true, clearError: true);
    final debounceDelay = state.mode == SearchMode.keyword ? const Duration(milliseconds: 160) : const Duration(milliseconds: 300);
    _debounce = Timer(debounceDelay, () {
      unawaited(_executeSearch(value, recordHistory: false));
    });
  }

  /// Immediately executes the search and persists [query] to local search history.
  Future<void> submitSearch([String? overrideQuery]) async {
    _debounce?.cancel();
    _cancelInFlightSearch();
    final rawQuery = overrideQuery ?? state.queryText;
    final query = rawQuery.trim();
    if (query.isEmpty && !state.filter.hasActiveFilters) {
      _requestSequence += 1;
      state = state.copyWith(queryText: rawQuery, isSearching: false, clearResults: true, clearError: true);
      return;
    }
    final queryChanged = state.results != null && state.results!.query.trimmed != query;
    state = state.copyWith(queryText: rawQuery, isSearching: true, clearResults: queryChanged, clearError: true);
    await _executeSearch(query, recordHistory: query.isNotEmpty);
  }

  Future<void> toggleFolderFilter(String folderId) async {
    final next = Set<String>.of(state.filter.folderIds);
    if (!next.add(folderId)) {
      next.remove(folderId);
    }
    final nextSubfolders = {
      for (final sub in state.filter.subfolderFilters)
        if (!next.contains(sub.folderId)) sub,
    };
    state = state.copyWith(
      filter: state.filter.copyWith(folderIds: next, subfolderFilters: nextSubfolders),
    );
    if (state.hasQuery) {
      await _executeSearch(state.queryText, recordHistory: false);
    }
  }

  Future<void> setFolderScope({required Set<String> folderIds, Set<SearchSubfolderFilter> subfolderFilters = const {}}) async {
    final cleanedSubfolders = {
      for (final sub in subfolderFilters)
        if (!folderIds.contains(sub.folderId)) sub,
    };
    state = state.copyWith(
      filter: state.filter.copyWith(folderIds: Set.unmodifiable(folderIds), subfolderFilters: Set.unmodifiable(cleanedSubfolders)),
    );
    if (state.hasQuery) {
      await _executeSearch(state.queryText, recordHistory: false);
    }
  }

  Future<void> clearFolderFilters() async {
    if (!state.filter.hasFolderFilters) return;
    state = state.copyWith(
      filter: state.filter.copyWith(folderIds: const {}, subfolderFilters: const {}),
    );
    if (state.hasQuery) {
      await _executeSearch(state.queryText, recordHistory: false);
    }
  }

  Future<void> toggleFileTypeFilter(String ext) async {
    final normalized = ext.trim().toLowerCase();
    final next = Set<String>.of(state.filter.fileTypes);
    if (!next.add(normalized)) {
      next.remove(normalized);
    }
    state = state.copyWith(filter: state.filter.copyWith(fileTypes: next));
    if (state.hasQuery) {
      await _executeSearch(state.queryText, recordHistory: false);
    }
  }

  Future<void> clearFileTypeFilters() async {
    if (state.filter.fileTypes.isEmpty) return;
    state = state.copyWith(filter: state.filter.copyWith(fileTypes: const {}));
    if (state.hasQuery) {
      await _executeSearch(state.queryText, recordHistory: false);
    }
  }

  Future<void> setSortOrder(SearchSortOrder sortOrder) async {
    if (state.filter.sortOrder == sortOrder) return;
    state = state.copyWith(filter: state.filter.copyWith(sortOrder: sortOrder));
    if (state.hasQuery) {
      await _executeSearch(state.queryText, recordHistory: false);
    }
  }

  Future<void> clearAllFilters() async {
    state = state.copyWith(filter: SearchFilter(sortOrder: state.filter.sortOrder));
    if (state.hasQuery) {
      await _executeSearch(state.queryText, recordHistory: false);
    } else {
      state = state.copyWith(isSearching: false, clearResults: true, clearError: true);
    }
  }

  /// Replaces the entire [SearchFilter] atomically (e.g. from the Filters dialog).
  Future<void> applyFilter(SearchFilter nextFilter) async {
    state = state.copyWith(filter: nextFilter);
    if (state.hasQuery) {
      await _executeSearch(state.queryText, recordHistory: false);
    } else {
      state = state.copyWith(isSearching: false, clearResults: true, clearError: true);
    }
  }

  Future<void> clearDateFilters() async {
    if (!state.filter.hasDateFilters) return;
    await applyFilter(state.filter.copyWith(clearModifiedAfter: true, clearModifiedBefore: true));
  }

  Future<void> clearSizeFilters() async {
    if (!state.filter.hasSizeFilters) return;
    await applyFilter(state.filter.copyWith(clearMinFileSizeBytes: true, clearMaxFileSizeBytes: true));
  }

  /// Persists the current query, filter state, and search mode as a [SavedSearch].
  Future<SavedSearch> saveCurrentSearch(String name) {
    return ref
        .read(savedSearchRepositoryProvider)
        .saveSearch(name: name, rawQuery: state.queryText.trim(), filter: state.filter, mode: state.mode);
  }

  /// Restores and executes a user-pinned [SavedSearch] immediately.
  Future<void> applySavedSearch(SavedSearch saved) async {
    _debounce?.cancel();
    _cancelInFlightSearch();
    _userSelectedModeInSession = true;
    state = state.copyWith(queryText: saved.rawQuery, filter: saved.filter, mode: saved.mode, isSearching: true, clearError: true);
    await _executeSearch(saved.rawQuery, recordHistory: saved.rawQuery.trim().isNotEmpty);
  }

  Future<void> deleteSavedSearch(String id) => ref.read(savedSearchRepositoryProvider).deleteSavedSearch(id);

  void clearQuery() {
    _debounce?.cancel();
    _cancelInFlightSearch();
    _requestSequence += 1;
    state = state.copyWith(queryText: '', isSearching: false, clearResults: true, clearError: true);
  }

  Future<void> deleteHistoryEntry(String id) => ref.read(searchHistoryRepositoryProvider).deleteEntry(id);

  Future<void> clearHistory() => ref.read(searchHistoryRepositoryProvider).clearAll();

  Future<void> _executeSearch(String rawQuery, {required bool recordHistory}) async {
    _cancelInFlightSearch();
    final cancelToken = EmbeddingCancellationToken();
    _activeCancelToken = cancelToken;
    final seq = ++_requestSequence;
    state = state.copyWith(isSearching: true, clearError: true);

    try {
      final engine = ref.read(hybridSearchEngineProvider);
      final rankingConfig = ref.read(searchSettingsProvider).copyWith(preferredMode: state.mode);
      final resultSet = await engine.search(
        SearchQuery(rawText: rawQuery, filter: state.filter, mode: state.mode),
        rankingConfig: rankingConfig,
        cancelToken: cancelToken,
      );
      if (seq != _requestSequence || cancelToken.isCancelled) return;

      state = state.copyWith(isSearching: false, results: resultSet, clearError: true);
      if (recordHistory) {
        await ref.read(searchHistoryRepositoryProvider).recordQuery(rawQuery.trim());
      }
    } on EmbeddingCancelledException {
      if (seq == _requestSequence) {
        state = state.copyWith(isSearching: false);
      }
    } catch (e, st) {
      if (seq != _requestSequence || cancelToken.isCancelled) return;
      Log.e('Search execution failed', error: e, stackTrace: st);
      state = state.copyWith(isSearching: false, errorMessage: 'Search could not be completed. Try simplifying your query.');
    } finally {
      if (identical(_activeCancelToken, cancelToken)) {
        _activeCancelToken = null;
      }
    }
  }
}

final searchControllerProvider = NotifierProvider<SearchController, SearchUiState>(SearchController.new);
