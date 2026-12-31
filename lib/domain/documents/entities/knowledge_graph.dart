/// Deterministic relationship layer in the local Knowledge Graph.
enum GraphEdgeKind {
  explicitReference,
  sharedEntity,
  sharedTag,
  semanticSimilarity;

  String get storageKey => switch (this) {
    GraphEdgeKind.explicitReference => 'explicit_reference',
    GraphEdgeKind.sharedEntity => 'shared_entity',
    GraphEdgeKind.sharedTag => 'shared_tag',
    GraphEdgeKind.semanticSimilarity => 'semantic_similarity',
  };

  String get label => switch (this) {
    GraphEdgeKind.explicitReference => 'Reference',
    GraphEdgeKind.sharedEntity => 'Shared Entity',
    GraphEdgeKind.sharedTag => 'Shared Tag',
    GraphEdgeKind.semanticSimilarity => 'Semantic',
  };

  static GraphEdgeKind fromStorageKey(String raw) {
    for (final v in values) {
      if (v.storageKey == raw || v.name == raw) return v;
    }
    return GraphEdgeKind.sharedEntity;
  }
}

/// Node in the deterministic local Knowledge Graph.
class KnowledgeGraphNode {
  final String documentId;
  final String fileName;
  final String folderId;
  final String folderName;
  final List<String> tags;
  final List<String> collections;
  final int degree;
  final String clusterId;

  const KnowledgeGraphNode({
    required this.documentId,
    required this.fileName,
    required this.folderId,
    required this.folderName,
    this.tags = const [],
    this.collections = const [],
    this.degree = 0,
    this.clusterId = '',
  });
}

/// Weighted edge between two documents in the Knowledge Graph.
class KnowledgeGraphEdge {
  final String sourceDocumentId;
  final String targetDocumentId;
  final GraphEdgeKind kind;
  final double weight;
  final String evidence;

  const KnowledgeGraphEdge({
    required this.sourceDocumentId,
    required this.targetDocumentId,
    required this.kind,
    required this.weight,
    this.evidence = '',
  });
}

/// Complete deterministic Knowledge Graph built locally without any LLM.
class KnowledgeGraphData {
  final List<KnowledgeGraphNode> nodes;
  final List<KnowledgeGraphEdge> edges;
  final int buildDurationMs;

  const KnowledgeGraphData({this.nodes = const [], this.edges = const [], this.buildDurationMs = 0});

  /// Extracts a 1..[maxHops] ego-graph centered on [centerDocumentId].
  KnowledgeGraphData egoGraph(String centerDocumentId, {int maxHops = 1}) {
    final clampedHops = maxHops.clamp(1, 3);
    final adjacency = <String, Set<String>>{};
    for (final e in edges) {
      (adjacency[e.sourceDocumentId] ??= <String>{}).add(e.targetDocumentId);
      (adjacency[e.targetDocumentId] ??= <String>{}).add(e.sourceDocumentId);
    }

    final visited = <String>{centerDocumentId};
    var frontier = <String>{centerDocumentId};
    for (var hop = 0; hop < clampedHops; hop++) {
      final next = <String>{};
      for (final id in frontier) {
        for (final neighbor in adjacency[id] ?? const <String>{}) {
          if (visited.add(neighbor)) next.add(neighbor);
        }
      }
      frontier = next;
      if (frontier.isEmpty) break;
    }

    final filteredNodes = [
      for (final n in nodes)
        if (visited.contains(n.documentId)) n,
    ];
    final filteredEdges = [
      for (final e in edges)
        if (visited.contains(e.sourceDocumentId) && visited.contains(e.targetDocumentId)) e,
    ];
    return KnowledgeGraphData(nodes: filteredNodes, edges: filteredEdges, buildDurationMs: buildDurationMs);
  }
}

/// Cross-document suggestion displayed in the `"Related Across Library"` viewer panel.
class RelatedDocumentMatch {
  final String documentId;
  final String fileName;
  final String folderName;
  final double score;
  final List<String> reasons;
  final String? topChunkId;
  final String? topExcerpt;

  const RelatedDocumentMatch({
    required this.documentId,
    required this.fileName,
    required this.folderName,
    required this.score,
    this.reasons = const [],
    this.topChunkId,
    this.topExcerpt,
  });
}
