import 'dart:convert';

/// Semantic Ink-safe accent color tokens for tags and highlights.
///
/// Mapped to high-contrast light/dark palette colors in the UI layer so
/// `lib/domain/` stays 100% pure Dart and UI passes `token_ratchet_test.dart`.
enum TagColorToken {
  neutral,
  amber,
  emerald,
  cobalt,
  rose,
  violet,
  teal;

  String get storageKey => name;

  String get displayName => switch (this) {
    TagColorToken.neutral => 'Ink',
    TagColorToken.amber => 'Amber',
    TagColorToken.emerald => 'Emerald',
    TagColorToken.cobalt => 'Cobalt',
    TagColorToken.rose => 'Rose',
    TagColorToken.violet => 'Violet',
    TagColorToken.teal => 'Teal',
  };

  static TagColorToken fromStorageKey(String? raw) {
    if (raw == null || raw.isEmpty) return TagColorToken.neutral;
    for (final v in values) {
      if (v.name == raw.toLowerCase()) return v;
    }
    return TagColorToken.neutral;
  }
}

/// Hierarchical tag supporting nested paths such as `research/llm/rag`.
class KnowledgeTag {
  final String id;
  final String name;
  final String? parentId;
  final TagColorToken colorToken;
  final int documentCount;
  final DateTime createdAt;

  const KnowledgeTag({
    required this.id,
    required this.name,
    this.parentId,
    this.colorToken = TagColorToken.neutral,
    this.documentCount = 0,
    required this.createdAt,
  });

  /// Normalizes a user-typed hierarchical tag path (e.g. ` Research / LLM / RAG ` -> `research/llm/rag`).
  static String normalizeName(String raw) {
    final parts = raw
        .trim()
        .replaceAll(r'\', '/')
        .split('/')
        .map((s) => s.trim().replaceAll(RegExp(r'\s+'), '-'))
        .where((s) => s.isNotEmpty)
        .toList();
    return parts.join('/');
  }

  List<String> get segments => name.split('/').where((s) => s.isNotEmpty).toList(growable: false);

  int get depth => segments.isEmpty ? 0 : segments.length - 1;

  String get leafName => segments.isEmpty ? name : segments.last;

  String? get parentPath {
    final segs = segments;
    if (segs.length <= 1) return null;
    return segs.sublist(0, segs.length - 1).join('/');
  }

  bool matchesOrIsDescendantOf(String prefix) {
    final normPrefix = normalizeName(prefix).toLowerCase();
    final normName = name.toLowerCase();
    if (normPrefix.isEmpty) return false;
    return normName == normPrefix || normName.startsWith('$normPrefix/');
  }

  KnowledgeTag copyWith({
    String? id,
    String? name,
    String? parentId,
    bool clearParentId = false,
    TagColorToken? colorToken,
    int? documentCount,
    DateTime? createdAt,
  }) {
    return KnowledgeTag(
      id: id ?? this.id,
      name: name ?? this.name,
      parentId: clearParentId ? null : (parentId ?? this.parentId),
      colorToken: colorToken ?? this.colorToken,
      documentCount: documentCount ?? this.documentCount,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}

/// Cross-folder curated document collection.
class DocumentCollection {
  final String id;
  final String name;
  final String description;
  final int documentCount;
  final DateTime createdAt;
  final DateTime updatedAt;

  const DocumentCollection({
    required this.id,
    required this.name,
    this.description = '',
    this.documentCount = 0,
    required this.createdAt,
    required this.updatedAt,
  });

  DocumentCollection copyWith({
    String? id,
    String? name,
    String? description,
    int? documentCount,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return DocumentCollection(
      id: id ?? this.id,
      name: name ?? this.name,
      description: description ?? this.description,
      documentCount: documentCount ?? this.documentCount,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

/// Exact format-agnostic anchor for bookmarks, highlights, and notes.
///
/// Stored exclusively in SQLite — original documents are never modified in place.
class AnnotationAnchor {
  final int? pageNumber;
  final int? startOffset;
  final int? endOffset;
  final String? paragraphId;
  final int? lineNumber;
  final int? rowIndex;
  final int? columnIndex;
  final int? sheetIndex;
  final String? sheetName;
  final int? slideNumber;
  final int? chapterIndex;
  final String? normalizedRectsJson;
  final int? audioStartMs;
  final int? audioEndMs;

  const AnnotationAnchor({
    this.pageNumber,
    this.startOffset,
    this.endOffset,
    this.paragraphId,
    this.lineNumber,
    this.rowIndex,
    this.columnIndex,
    this.sheetIndex,
    this.sheetName,
    this.slideNumber,
    this.chapterIndex,
    this.normalizedRectsJson,
    this.audioStartMs,
    this.audioEndMs,
  });

  Map<String, Object?> toJson() => {
    if (pageNumber != null) 'pageNumber': pageNumber,
    if (startOffset != null) 'startOffset': startOffset,
    if (endOffset != null) 'endOffset': endOffset,
    if (paragraphId != null) 'paragraphId': paragraphId,
    if (lineNumber != null) 'lineNumber': lineNumber,
    if (rowIndex != null) 'rowIndex': rowIndex,
    if (columnIndex != null) 'columnIndex': columnIndex,
    if (sheetIndex != null) 'sheetIndex': sheetIndex,
    if (sheetName != null) 'sheetName': sheetName,
    if (slideNumber != null) 'slideNumber': slideNumber,
    if (chapterIndex != null) 'chapterIndex': chapterIndex,
    if (normalizedRectsJson != null) 'normalizedRectsJson': normalizedRectsJson,
    if (audioStartMs != null) 'audioStartMs': audioStartMs,
    if (audioEndMs != null) 'audioEndMs': audioEndMs,
  };

  String toJsonString() => jsonEncode(toJson());

  static AnnotationAnchor fromJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const AnnotationAnchor();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const AnnotationAnchor();
      return AnnotationAnchor(
        pageNumber: (decoded['pageNumber'] as num?)?.toInt(),
        startOffset: (decoded['startOffset'] as num?)?.toInt(),
        endOffset: (decoded['endOffset'] as num?)?.toInt(),
        paragraphId: decoded['paragraphId'] as String?,
        lineNumber: (decoded['lineNumber'] as num?)?.toInt(),
        rowIndex: (decoded['rowIndex'] as num?)?.toInt(),
        columnIndex: (decoded['columnIndex'] as num?)?.toInt(),
        sheetIndex: (decoded['sheetIndex'] as num?)?.toInt(),
        sheetName: decoded['sheetName'] as String?,
        slideNumber: (decoded['slideNumber'] as num?)?.toInt(),
        chapterIndex: (decoded['chapterIndex'] as num?)?.toInt(),
        normalizedRectsJson: decoded['normalizedRectsJson'] as String?,
        audioStartMs: (decoded['audioStartMs'] as num?)?.toInt(),
        audioEndMs: (decoded['audioEndMs'] as num?)?.toInt(),
      );
    } catch (_) {
      return const AnnotationAnchor();
    }
  }

  /// Builds a clickable `folio://viewer/<documentId>?...` deep link preserving exact anchor coordinates.
  String toDeepLink(String documentId) {
    final params = <String, String>{};
    if (pageNumber != null) params['page'] = '$pageNumber';
    if (startOffset != null) params['offset'] = '$startOffset';
    if (endOffset != null) params['endOffset'] = '$endOffset';
    if (paragraphId != null && paragraphId!.isNotEmpty) params['paragraph'] = paragraphId!;
    if (lineNumber != null) params['line'] = '$lineNumber';
    if (rowIndex != null) params['row'] = '$rowIndex';
    if (columnIndex != null) params['col'] = '$columnIndex';
    if (sheetIndex != null) params['sheet'] = '$sheetIndex';
    if (sheetName != null && sheetName!.isNotEmpty) params['sheetName'] = sheetName!;
    if (slideNumber != null) params['slide'] = '$slideNumber';
    if (chapterIndex != null) params['chapter'] = '$chapterIndex';
    if (audioStartMs != null) params['t'] = '$audioStartMs';
    final encodedId = Uri.encodeComponent(documentId);
    if (params.isEmpty) return 'folio://viewer/$encodedId';
    final query = Uri(queryParameters: params).query;
    return 'folio://viewer/$encodedId?$query';
  }

  String get displayLabel {
    if (audioStartMs != null) {
      final totalSec = (audioStartMs! / 1000).floor();
      final mins = (totalSec ~/ 60).toString().padLeft(2, '0');
      final secs = (totalSec % 60).toString().padLeft(2, '0');
      return '[$mins:$secs]';
    }
    if (slideNumber != null) return 'Slide $slideNumber';
    if (chapterIndex != null) return 'Chapter ${chapterIndex! + 1}';
    if (sheetName != null && rowIndex != null) return '$sheetName · Row ${rowIndex! + 1}';
    if (pageNumber != null) return 'Page $pageNumber';
    if (lineNumber != null) return 'Line $lineNumber';
    if (rowIndex != null) return 'Row ${rowIndex! + 1}';
    if (startOffset != null) return 'Offset $startOffset';
    return 'Document';
  }
}

/// User bookmark pinned to a specific location inside an indexed document.
class DocumentBookmark {
  final String id;
  final String documentId;
  final String label;
  final AnnotationAnchor anchor;
  final DateTime createdAt;

  const DocumentBookmark({required this.id, required this.documentId, required this.label, required this.anchor, required this.createdAt});
}

/// Kind of user annotation attached to a document (`highlight` or standalone `note`).
enum AnnotationKind {
  highlight,
  note;

  String get storageKey => name;

  static AnnotationKind fromStorageKey(String? raw) {
    if (raw == 'note') return AnnotationKind.note;
    return AnnotationKind.highlight;
  }
}

/// Highlight and/or Markdown note anchored to an original document.
class DocumentAnnotation {
  final String id;
  final String documentId;
  final String? chunkId;
  final AnnotationKind kind;
  final String quoteText;
  final String noteMarkdown;
  final TagColorToken colorToken;
  final AnnotationAnchor anchor;
  final DateTime createdAt;
  final DateTime updatedAt;

  const DocumentAnnotation({
    required this.id,
    required this.documentId,
    this.chunkId,
    this.kind = AnnotationKind.highlight,
    this.quoteText = '',
    this.noteMarkdown = '',
    this.colorToken = TagColorToken.amber,
    this.anchor = const AnnotationAnchor(),
    required this.createdAt,
    required this.updatedAt,
  });

  bool get hasNote => noteMarkdown.trim().isNotEmpty;

  DocumentAnnotation copyWith({
    String? id,
    String? documentId,
    String? chunkId,
    AnnotationKind? kind,
    String? quoteText,
    String? noteMarkdown,
    TagColorToken? colorToken,
    AnnotationAnchor? anchor,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return DocumentAnnotation(
      id: id ?? this.id,
      documentId: documentId ?? this.documentId,
      chunkId: chunkId ?? this.chunkId,
      kind: kind ?? this.kind,
      quoteText: quoteText ?? this.quoteText,
      noteMarkdown: noteMarkdown ?? this.noteMarkdown,
      colorToken: colorToken ?? this.colorToken,
      anchor: anchor ?? this.anchor,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

/// Search match returned by `annotations_fts` full-text search.
class AnnotationSearchHit {
  final DocumentAnnotation annotation;
  final String documentFileName;
  final String folderName;
  final double rank;

  const AnnotationSearchHit({required this.annotation, required this.documentFileName, required this.folderName, this.rank = 0.0});
}
