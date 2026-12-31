/// Retrieval strategy selected by the user in the Search Screen.
enum SearchMode {
  hybrid,
  semantic,
  keyword;

  String get label => switch (this) {
    SearchMode.keyword => 'Keyword',
    SearchMode.semantic => 'Semantic',
    SearchMode.hybrid => 'Hybrid',
  };

  String get storageKey => name;

  static SearchMode fromStorageKey(String? raw) {
    for (final value in values) {
      if (value.name == raw) return value;
    }
    return SearchMode.hybrid;
  }
}

/// Hardware-aware search and embedding quality profile.
enum SearchPerformanceProfile {
  fast,
  balanced,
  highQuality;

  String get label => switch (this) {
    SearchPerformanceProfile.fast => 'Fast',
    SearchPerformanceProfile.balanced => 'Balanced',
    SearchPerformanceProfile.highQuality => 'High quality',
  };

  String get summary => switch (this) {
    SearchPerformanceProfile.fast => 'Small model (~120 MB, ~220 MB RAM) · fastest indexing',
    SearchPerformanceProfile.balanced => 'Multilingual E5 Small (~125 MB, ~260 MB RAM) · strong recall',
    SearchPerformanceProfile.highQuality => 'Larger model (~280 MB, ~520 MB RAM) + optional local reranker',
  };

  String get storageKey => name;

  /// Candidate pool size retrieved from each signal prior to fusion / reranking.
  int get candidatePoolSize => switch (this) {
    SearchPerformanceProfile.fast => 60,
    SearchPerformanceProfile.balanced => 100,
    SearchPerformanceProfile.highQuality => 160,
  };

  /// Number of top fused passages passed through the optional local cross-encoder reranker.
  int get rerankTopK => switch (this) {
    SearchPerformanceProfile.fast => 0,
    SearchPerformanceProfile.balanced => 12,
    SearchPerformanceProfile.highQuality => 24,
  };

  /// Default batch size for embedding worker passes.
  int get defaultEmbeddingBatchSize => switch (this) {
    SearchPerformanceProfile.fast => 16,
    SearchPerformanceProfile.balanced => 12,
    SearchPerformanceProfile.highQuality => 8,
  };

  static SearchPerformanceProfile fromStorageKey(String? raw) {
    for (final value in values) {
      if (value.name == raw) return value;
    }
    return SearchPerformanceProfile.balanced;
  }
}

/// Which retrieval signal(s) surfaced a [SearchHit] (shown as a clean relative tag, never "% confidence").
enum SearchMatchOrigin {
  keyword,
  semantic,
  hybrid,
  reranked;

  String get badgeLabel => switch (this) {
    SearchMatchOrigin.keyword => 'Keyword',
    SearchMatchOrigin.semantic => 'Semantic',
    SearchMatchOrigin.hybrid => 'Hybrid',
    SearchMatchOrigin.reranked => 'Reranked',
  };
}

/// Configurable ranking parameters for [IHybridSearchEngine].
class SearchRankingConfig {
  final SearchMode preferredMode;
  final SearchPerformanceProfile profile;

  /// Relative semantic weight in `[0.0, 1.0]`; keyword weight is `1.0 - semanticWeight`.
  final double semanticWeight;

  /// Reciprocal Rank Fusion dampening constant (`k = 60` standard default).
  final int rrfK;

  /// Whether to run an installed local cross-encoder reranker over top candidates.
  final bool enableReranker;

  /// Token-set Jaccard threshold above which a lower-ranked passage in the same
  /// document is suppressed as a near-duplicate.
  final double nearDuplicateThreshold;

  /// Minimum cosine similarity required for a pure semantic candidate to be kept.
  final double minSemanticSimilarity;

  const SearchRankingConfig({
    this.preferredMode = SearchMode.hybrid,
    this.profile = SearchPerformanceProfile.balanced,
    this.semanticWeight = 0.55,
    this.rrfK = 60,
    this.enableReranker = false,
    this.nearDuplicateThreshold = 0.85,
    this.minSemanticSimilarity = 0.12,
  });

  double get clampedSemanticWeight => semanticWeight.clamp(0.0, 1.0);

  double get keywordWeight => (1.0 - clampedSemanticWeight).clamp(0.0, 1.0);

  SearchRankingConfig copyWith({
    SearchMode? preferredMode,
    SearchPerformanceProfile? profile,
    double? semanticWeight,
    int? rrfK,
    bool? enableReranker,
    double? nearDuplicateThreshold,
    double? minSemanticSimilarity,
  }) {
    return SearchRankingConfig(
      preferredMode: preferredMode ?? this.preferredMode,
      profile: profile ?? this.profile,
      semanticWeight: semanticWeight ?? this.semanticWeight,
      rrfK: rrfK ?? this.rrfK,
      enableReranker: enableReranker ?? this.enableReranker,
      nearDuplicateThreshold: nearDuplicateThreshold ?? this.nearDuplicateThreshold,
      minSemanticSimilarity: minSemanticSimilarity ?? this.minSemanticSimilarity,
    );
  }
}
