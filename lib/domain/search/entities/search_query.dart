import 'package:folio_agent/domain/search/entities/search_mode.dart';
import 'package:folio_agent/domain/search/entities/search_query_dsl.dart';

/// Result ordering for local keyword, semantic, and hybrid document search.
enum SearchSortOrder {
  relevance,
  lastModifiedDesc,
  fileNameAsc;

  static SearchSortOrder fromStorageKey(String? raw) {
    for (final v in values) {
      if (v.name == raw) return v;
    }
    return SearchSortOrder.relevance;
  }
}

/// Scopes search results to a nested subfolder inside an indexed root folder.
class SearchSubfolderFilter {
  final String folderId;

  /// Forward-slash normalized relative subfolder path (e.g. `'docs/specs'`),
  /// with no leading or trailing slashes.
  final String relativePath;

  const SearchSubfolderFilter({required this.folderId, required this.relativePath});

  static String normalizeRelativePath(String raw) {
    final forward = raw.replaceAll(r'\', '/').trim();
    return forward.replaceAll(RegExp(r'^/+|/+$'), '');
  }

  String get normalizedPath => normalizeRelativePath(relativePath);

  /// Leaf directory name for compact badges (e.g. `'specs'` for `'docs/specs'`).
  String get displayName {
    final norm = normalizedPath;
    if (norm.isEmpty) return '/';
    final idx = norm.lastIndexOf('/');
    return idx >= 0 ? norm.substring(idx + 1) : norm;
  }

  /// Returns whether a document with [documentFolderId] and [documentRelativePath]
  /// lies within this subfolder (including deeper nested descendants).
  bool matches({required String documentFolderId, required String documentRelativePath}) {
    if (folderId != documentFolderId) return false;
    final prefix = normalizedPath;
    if (prefix.isEmpty) return true;
    final docNorm = normalizeRelativePath(documentRelativePath);
    return docNorm == prefix || docNorm.startsWith('$prefix/');
  }

  Map<String, dynamic> toJson() => {'folderId': folderId, 'relativePath': normalizedPath};

  factory SearchSubfolderFilter.fromJson(Map<String, dynamic> json) {
    return SearchSubfolderFilter(folderId: json['folderId'] as String? ?? '', relativePath: json['relativePath'] as String? ?? '');
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is SearchSubfolderFilter && other.folderId == folderId && other.normalizedPath == normalizedPath;

  @override
  int get hashCode => Object.hash(folderId, normalizedPath);
}

/// Scoped filtering and sorting criteria applied to a [SearchQuery].
class SearchFilter {
  /// Restrict results to these indexed root folder IDs. Empty set (alongside empty
  /// [subfolderFilters]) means all enabled folders.
  final Set<String> folderIds;

  /// Restrict results to specific nested subfolders inside indexed root folders.
  final Set<SearchSubfolderFilter> subfolderFilters;

  /// Restrict results by folder display name or relative subfolder path (`folder:"Specs/v2"`).
  final Set<String> folderNameQueries;

  /// Restrict results to normalized lowercase extensions or type aliases (e.g. `'pdf'`, `'cs'`, `'code'`).
  /// Empty set means all indexed formats.
  final Set<String> fileTypes;

  /// Terms/phrases explicitly excluded via `-term` / `-"phrase"`.
  final Set<String> excludedTerms;

  /// Inclusive lower bound on document `lastModified` (`after:YYYY-MM-DD`).
  final DateTime? modifiedAfter;

  /// Inclusive upper bound on document `lastModified` (`before:YYYY-MM-DD`).
  final DateTime? modifiedBefore;

  /// Inclusive lower bound on document `fileSize` in bytes (`size:>10mb`).
  final int? minFileSizeBytes;

  /// Inclusive upper bound on document `fileSize` in bytes (`size:<500kb`).
  final int? maxFileSizeBytes;

  /// Tag names/IDs (`tag:architecture`).
  final Set<String> tags;

  /// Collection names/IDs (`collection:"Q4 Audit"`).
  final Set<String> collections;

  /// Annotation presence flags (`has:notes`, `has:highlights`, `has:bookmarks`).
  final Set<String> hasFlags;

  final SearchSortOrder sortOrder;
  final int limit;

  const SearchFilter({
    this.folderIds = const {},
    this.subfolderFilters = const {},
    this.folderNameQueries = const {},
    this.fileTypes = const {},
    this.excludedTerms = const {},
    this.modifiedAfter,
    this.modifiedBefore,
    this.minFileSizeBytes,
    this.maxFileSizeBytes,
    this.tags = const {},
    this.collections = const {},
    this.hasFlags = const {},
    this.sortOrder = SearchSortOrder.relevance,
    this.limit = 50,
  });

  bool get hasFolderFilters => folderIds.isNotEmpty || subfolderFilters.isNotEmpty || folderNameQueries.isNotEmpty;

  bool get hasDateFilters => modifiedAfter != null || modifiedBefore != null;

  bool get hasSizeFilters => minFileSizeBytes != null || maxFileSizeBytes != null;

  bool get hasAnnotationFilters => hasFlags.isNotEmpty;

  bool get hasActiveFilters =>
      hasFolderFilters ||
      fileTypes.isNotEmpty ||
      excludedTerms.isNotEmpty ||
      hasDateFilters ||
      hasSizeFilters ||
      tags.isNotEmpty ||
      collections.isNotEmpty ||
      hasAnnotationFilters;

  /// Union of root [folderIds] and parent folder IDs referenced by [subfolderFilters],
  /// useful for coarse pre-filtering in vector indexes.
  Set<String> get effectiveFolderIds => {...folderIds, for (final sub in subfolderFilters) sub.folderId};

  /// Merges UI-selected filters with inline [ParsedSearchDsl] operators cleanly.
  SearchFilter mergeWithDsl(ParsedSearchDsl dsl) {
    if (!dsl.hasOperators) return this;
    final mergedAfter = switch ((modifiedAfter, dsl.modifiedAfter)) {
      (final a?, final b?) => a.isAfter(b) ? a : b,
      (final a?, null) => a,
      (null, final b?) => b,
      (null, null) => null,
    };
    final mergedBefore = switch ((modifiedBefore, dsl.modifiedBefore)) {
      (final a?, final b?) => a.isBefore(b) ? a : b,
      (final a?, null) => a,
      (null, final b?) => b,
      (null, null) => null,
    };
    final mergedMinSize = switch ((minFileSizeBytes, dsl.minFileSizeBytes)) {
      (final a?, final b?) => a > b ? a : b,
      (final a?, null) => a,
      (null, final b?) => b,
      (null, null) => null,
    };
    final mergedMaxSize = switch ((maxFileSizeBytes, dsl.maxFileSizeBytes)) {
      (final a?, final b?) => a < b ? a : b,
      (final a?, null) => a,
      (null, final b?) => b,
      (null, null) => null,
    };
    return SearchFilter(
      folderIds: folderIds,
      subfolderFilters: subfolderFilters,
      folderNameQueries: {...folderNameQueries, ...dsl.folderTerms},
      fileTypes: {...fileTypes, ...dsl.fileTypes},
      excludedTerms: {...excludedTerms, ...dsl.excludedTerms},
      modifiedAfter: mergedAfter,
      modifiedBefore: mergedBefore,
      minFileSizeBytes: mergedMinSize,
      maxFileSizeBytes: mergedMaxSize,
      tags: {...tags, ...dsl.tags},
      collections: {...collections, ...dsl.collections},
      hasFlags: {...hasFlags, ...dsl.hasFlags},
      sortOrder: sortOrder,
      limit: limit,
    );
  }

  /// Returns whether a document in [folderId] at [relativePath] satisfies the
  /// active folder / nested-subfolder filter.
  bool matchesFolderScope({required String folderId, required String relativePath, String? folderName}) {
    if (folderIds.isNotEmpty || subfolderFilters.isNotEmpty) {
      var matchedExplicit = folderIds.contains(folderId);
      if (!matchedExplicit) {
        for (final sub in subfolderFilters) {
          if (sub.matches(documentFolderId: folderId, documentRelativePath: relativePath)) {
            matchedExplicit = true;
            break;
          }
        }
      }
      if (!matchedExplicit) return false;
    }

    if (folderNameQueries.isNotEmpty) {
      final normRel = SearchSubfolderFilter.normalizeRelativePath(relativePath).toLowerCase();
      final normFolder = (folderName ?? '').trim().toLowerCase();
      final combined = normFolder.isEmpty ? normRel : '$normFolder/$normRel';
      for (final query in folderNameQueries) {
        final needle = SearchSubfolderFilter.normalizeRelativePath(query).toLowerCase();
        if (needle.isEmpty) continue;
        final matches =
            normFolder == needle ||
            normFolder.contains(needle) ||
            normRel.startsWith('$needle/') ||
            normRel.contains('/$needle/') ||
            combined.startsWith('$needle/') ||
            combined.contains('/$needle/');
        if (!matches) return false;
      }
    }

    return true;
  }

  /// Returns whether document metadata satisfies date, size, and folder scope predicates.
  bool matchesDocumentMetadata({
    required String folderId,
    required String relativePath,
    required DateTime lastModified,
    required int fileSize,
    String? folderName,
  }) {
    if (!matchesFolderScope(folderId: folderId, relativePath: relativePath, folderName: folderName)) {
      return false;
    }
    final utcMod = lastModified.toUtc();
    if (modifiedAfter != null && utcMod.isBefore(modifiedAfter!.toUtc())) return false;
    if (modifiedBefore != null && utcMod.isAfter(modifiedBefore!.toUtc())) return false;
    if (minFileSizeBytes != null && fileSize < minFileSizeBytes!) return false;
    if (maxFileSizeBytes != null && fileSize > maxFileSizeBytes!) return false;
    return true;
  }

  /// Returns `true` if [text] contains any of [excludedTerms] (case-insensitive).
  bool containsExcludedTerm(String text) {
    if (excludedTerms.isEmpty) return false;
    final lower = text.toLowerCase();
    for (final term in excludedTerms) {
      if (term.isNotEmpty && lower.contains(term.toLowerCase())) {
        return true;
      }
    }
    return false;
  }

  Map<String, dynamic> toJson() => {
    if (folderIds.isNotEmpty) 'folderIds': folderIds.toList(),
    if (subfolderFilters.isNotEmpty) 'subfolderFilters': [for (final s in subfolderFilters) s.toJson()],
    if (folderNameQueries.isNotEmpty) 'folderNameQueries': folderNameQueries.toList(),
    if (fileTypes.isNotEmpty) 'fileTypes': fileTypes.toList(),
    if (excludedTerms.isNotEmpty) 'excludedTerms': excludedTerms.toList(),
    if (modifiedAfter != null) 'modifiedAfter': modifiedAfter!.toUtc().toIso8601String(),
    if (modifiedBefore != null) 'modifiedBefore': modifiedBefore!.toUtc().toIso8601String(),
    if (minFileSizeBytes != null) 'minFileSizeBytes': minFileSizeBytes,
    if (maxFileSizeBytes != null) 'maxFileSizeBytes': maxFileSizeBytes,
    if (tags.isNotEmpty) 'tags': tags.toList(),
    if (collections.isNotEmpty) 'collections': collections.toList(),
    if (hasFlags.isNotEmpty) 'hasFlags': hasFlags.toList(),
    'sortOrder': sortOrder.name,
    'limit': limit,
  };

  factory SearchFilter.fromJson(Map<String, dynamic> json) {
    Set<String> readStrings(String key) {
      final raw = json[key];
      if (raw is! List) return const {};
      return {
        for (final item in raw)
          if (item is String && item.isNotEmpty) item,
      };
    }

    final rawSubs = json['subfolderFilters'];
    final subs = <SearchSubfolderFilter>{};
    if (rawSubs is List) {
      for (final item in rawSubs) {
        if (item is Map<String, dynamic>) {
          subs.add(SearchSubfolderFilter.fromJson(item));
        }
      }
    }

    DateTime? parseDt(String key) {
      final raw = json[key];
      return raw is String ? DateTime.tryParse(raw)?.toUtc() : null;
    }

    return SearchFilter(
      folderIds: readStrings('folderIds'),
      subfolderFilters: subs,
      folderNameQueries: readStrings('folderNameQueries'),
      fileTypes: readStrings('fileTypes'),
      excludedTerms: readStrings('excludedTerms'),
      modifiedAfter: parseDt('modifiedAfter'),
      modifiedBefore: parseDt('modifiedBefore'),
      minFileSizeBytes: (json['minFileSizeBytes'] as num?)?.toInt(),
      maxFileSizeBytes: (json['maxFileSizeBytes'] as num?)?.toInt(),
      tags: readStrings('tags'),
      collections: readStrings('collections'),
      hasFlags: readStrings('hasFlags'),
      sortOrder: SearchSortOrder.fromStorageKey(json['sortOrder'] as String?),
      limit: (json['limit'] as num?)?.toInt() ?? 50,
    );
  }

  SearchFilter copyWith({
    Set<String>? folderIds,
    Set<SearchSubfolderFilter>? subfolderFilters,
    Set<String>? folderNameQueries,
    Set<String>? fileTypes,
    Set<String>? excludedTerms,
    DateTime? modifiedAfter,
    bool clearModifiedAfter = false,
    DateTime? modifiedBefore,
    bool clearModifiedBefore = false,
    int? minFileSizeBytes,
    bool clearMinFileSizeBytes = false,
    int? maxFileSizeBytes,
    bool clearMaxFileSizeBytes = false,
    Set<String>? tags,
    Set<String>? collections,
    Set<String>? hasFlags,
    SearchSortOrder? sortOrder,
    int? limit,
  }) {
    return SearchFilter(
      folderIds: folderIds ?? this.folderIds,
      subfolderFilters: subfolderFilters ?? this.subfolderFilters,
      folderNameQueries: folderNameQueries ?? this.folderNameQueries,
      fileTypes: fileTypes ?? this.fileTypes,
      excludedTerms: excludedTerms ?? this.excludedTerms,
      modifiedAfter: clearModifiedAfter ? null : (modifiedAfter ?? this.modifiedAfter),
      modifiedBefore: clearModifiedBefore ? null : (modifiedBefore ?? this.modifiedBefore),
      minFileSizeBytes: clearMinFileSizeBytes ? null : (minFileSizeBytes ?? this.minFileSizeBytes),
      maxFileSizeBytes: clearMaxFileSizeBytes ? null : (maxFileSizeBytes ?? this.maxFileSizeBytes),
      tags: tags ?? this.tags,
      collections: collections ?? this.collections,
      hasFlags: hasFlags ?? this.hasFlags,
      sortOrder: sortOrder ?? this.sortOrder,
      limit: limit ?? this.limit,
    );
  }
}

/// Complete search request submitted to [IKeywordSearchEngine] or [IHybridSearchEngine].
class SearchQuery {
  final String rawText;
  final SearchFilter filter;
  final SearchMode mode;

  const SearchQuery({required this.rawText, this.filter = const SearchFilter(), this.mode = SearchMode.keyword});

  String get trimmed => rawText.trim();

  bool get isEmpty => trimmed.isEmpty && !filter.hasActiveFilters;

  SearchQuery copyWith({String? rawText, SearchFilter? filter, SearchMode? mode}) {
    return SearchQuery(rawText: rawText ?? this.rawText, filter: filter ?? this.filter, mode: mode ?? this.mode);
  }
}
