import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/search/search.dart';

/// Verified indexed chunk record entering the agent's context window and citation
/// pool.
///
/// Every instance corresponds to an actual persisted [DocumentChunk] row in SQLite;
/// citations can only ever be constructed from registered [RetrievedEvidence] items.
class RetrievedEvidence {
  /// Stable 1-based citation index (`[1]`, `[2]`,...) assigned for the active turn.
  final int citationIndex;
  final String chunkId;
  final String documentId;
  final String fileName;
  final String folderId;
  final String folderName;
  final String mimeType;
  final DocumentLocator? locator;
  final String? heading;
  final String extractedText;
  final String excerpt;
  final SourceAnchor anchor;
  final double relevanceScore;
  final SearchMatchOrigin matchOrigin;

  const RetrievedEvidence({
    required this.citationIndex,
    required this.chunkId,
    required this.documentId,
    required this.fileName,
    required this.folderId,
    required this.folderName,
    required this.mimeType,
    this.locator,
    this.heading,
    required this.extractedText,
    required this.excerpt,
    required this.anchor,
    this.relevanceScore = 0.0,
    this.matchOrigin = SearchMatchOrigin.keyword,
  });

  String get locationLabel {
    final anchorLabel = anchor.displayLabel;
    if (anchorLabel.isNotEmpty && anchorLabel != 'Filename match') {
      return anchorLabel;
    }
    if (heading != null && heading!.trim().isNotEmpty) {
      return heading!.trim();
    }
    return anchorLabel;
  }

  AgentCitation toAgentCitation({required String id, required String messageId, required int citationOrder}) {
    return AgentCitation(
      id: id,
      messageId: messageId,
      documentId: documentId,
      chunkId: chunkId,
      citationOrder: citationOrder,
      fileName: fileName,
      folderName: folderName,
      mimeType: mimeType,
      locator: locator,
      heading: heading ?? anchor.heading,
      excerpt: excerpt,
      anchor: anchor,
    );
  }

  Map<String, Object?> toEvidenceJson() => {
    'chunkId': chunkId,
    'documentId': documentId,
    'fileName': fileName,
    'folderId': folderId,
    'folderName': folderName,
    'mimeType': mimeType,
    if (heading != null) 'heading': heading,
    'extractedText': extractedText,
    'excerpt': excerpt,
    'startOffset': anchor.startOffset,
    'endOffset': anchor.endOffset,
    'pageNumber': anchor.pageNumber,
    'locationLabel': locationLabel,
    'relevanceScore': relevanceScore,
    'matchOrigin': matchOrigin.name,
  };

  /// Constructs an unindexed seed from a [SearchHit] + optional full chunk text.
  static RetrievedEvidenceSeed fromSearchHit(SearchHit hit, {String? fullChunkText}) {
    final text = (fullChunkText != null && fullChunkText.trim().isNotEmpty) ? fullChunkText : hit.excerpt;
    final cleanExcerpt = buildCompactExcerpt(hit.excerpt.isNotEmpty ? hit.excerpt : text);
    return RetrievedEvidenceSeed(
      chunkId: hit.chunkId ?? '',
      documentId: hit.documentId,
      fileName: hit.fileName,
      folderId: hit.folderId,
      folderName: hit.folderName,
      mimeType: hit.mimeType,
      locator: hit.locator,
      heading: hit.heading ?? hit.anchor.heading,
      extractedText: text,
      excerpt: cleanExcerpt,
      anchor: hit.anchor,
      relevanceScore: hit.score,
      matchOrigin: hit.matchOrigin,
    );
  }

  /// Constructs an unindexed seed directly from a persisted [DocumentChunk] and
  /// its parent [IndexedDocument].
  static RetrievedEvidenceSeed fromDocumentChunk({
    required DocumentChunk chunk,
    required IndexedDocument document,
    required String folderName,
    double relevanceScore = 0.5,
    SearchMatchOrigin matchOrigin = SearchMatchOrigin.keyword,
  }) {
    final anchor = SourceAnchor.fromChunkMetadata(
      startOffset: chunk.startOffset,
      endOffset: chunk.endOffset,
      pageNumber: chunk.pageNumber,
      heading: chunk.heading,
      locationMetadataJson: chunk.locationMetadata,
    );
    return RetrievedEvidenceSeed(
      chunkId: chunk.id,
      documentId: document.id,
      fileName: document.fileName,
      folderId: document.folderId,
      folderName: folderName,
      mimeType: document.mimeType,
      locator: document.locator,
      heading: anchor.heading ?? chunk.heading,
      extractedText: chunk.extractedText,
      excerpt: buildCompactExcerpt(chunk.extractedText),
      anchor: anchor,
      relevanceScore: relevanceScore,
      matchOrigin: matchOrigin,
    );
  }

  static String buildCompactExcerpt(String raw, {int maxChars = 220}) {
    final collapsed = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (collapsed.length <= maxChars) return collapsed;
    return '${collapsed.substring(0, maxChars - 3).trimRight()}...';
  }
}

/// Unnumbered evidence candidate prior to registration in an [EvidenceRegistry].
class RetrievedEvidenceSeed {
  final String chunkId;
  final String documentId;
  final String fileName;
  final String folderId;
  final String folderName;
  final String mimeType;
  final DocumentLocator? locator;
  final String? heading;
  final String extractedText;
  final String excerpt;
  final SourceAnchor anchor;
  final double relevanceScore;
  final SearchMatchOrigin matchOrigin;

  const RetrievedEvidenceSeed({
    required this.chunkId,
    required this.documentId,
    required this.fileName,
    required this.folderId,
    required this.folderName,
    required this.mimeType,
    this.locator,
    this.heading,
    required this.extractedText,
    required this.excerpt,
    required this.anchor,
    this.relevanceScore = 0.0,
    this.matchOrigin = SearchMatchOrigin.keyword,
  });

  bool get isValid => chunkId.trim().isNotEmpty && documentId.trim().isNotEmpty;
}

/// Turn-scoped registry assigning stable 1-based citation indices (`[1]..[N]`)
/// to verified chunks retrieved from SQLite via RAG or controlled tools.
class EvidenceRegistry {
  final List<RetrievedEvidence> _ordered = [];
  final Map<String, RetrievedEvidence> _byChunkId = {};
  final Map<int, RetrievedEvidence> _byCitationIndex = {};

  List<RetrievedEvidence> get items => List.unmodifiable(_ordered);

  bool get isEmpty => _ordered.isEmpty;

  bool get isNotEmpty => _ordered.isNotEmpty;

  int get length => _ordered.length;

  Set<String> get distinctDocumentIds => {for (final item in _ordered) item.documentId};

  List<String> get distinctFileNames {
    final seen = <String>{};
    final names = <String>[];
    for (final item in _ordered) {
      if (seen.add(item.fileName)) {
        names.add(item.fileName);
      }
    }
    return names;
  }

  RetrievedEvidence? byIndex(int citationIndex) => _byCitationIndex[citationIndex];

  RetrievedEvidence? byChunkId(String chunkId) => _byChunkId[chunkId];

  /// Registers [seed] if valid and not already tracked, returning its assigned
  /// [RetrievedEvidence] record (or the existing record if already registered).
  RetrievedEvidence? register(RetrievedEvidenceSeed seed) {
    if (!seed.isValid) return null;
    final existing = _byChunkId[seed.chunkId];
    if (existing != null) return existing;

    final index = _ordered.length + 1;
    final evidence = RetrievedEvidence(
      citationIndex: index,
      chunkId: seed.chunkId,
      documentId: seed.documentId,
      fileName: seed.fileName,
      folderId: seed.folderId,
      folderName: seed.folderName,
      mimeType: seed.mimeType,
      locator: seed.locator,
      heading: seed.heading,
      extractedText: seed.extractedText,
      excerpt: seed.excerpt,
      anchor: seed.anchor,
      relevanceScore: seed.relevanceScore,
      matchOrigin: seed.matchOrigin,
    );
    _ordered.add(evidence);
    _byChunkId[seed.chunkId] = evidence;
    _byCitationIndex[index] = evidence;
    return evidence;
  }

  List<RetrievedEvidence> registerAll(Iterable<RetrievedEvidenceSeed> seeds) {
    final added = <RetrievedEvidence>[];
    for (final seed in seeds) {
      final item = register(seed);
      if (item != null) added.add(item);
    }
    return added;
  }
}
