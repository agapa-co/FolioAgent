import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/services/ai/agent/explicit_file_resolver.dart';

/// A library document referenced earlier in the active conversation.
class ConversationReferencedDocument {
  final String documentId;
  final String fileName;
  final String fileExtension;
  final String? folderName;
  final int lastTurnIndex;
  final String origin;

  const ConversationReferencedDocument({
    required this.documentId,
    required this.fileName,
    required this.fileExtension,
    this.folderName,
    required this.lastTurnIndex,
    required this.origin,
  });

  bool matchesFileType(String? fileTypeHint) {
    final hint = fileTypeHint?.trim().toLowerCase().replaceFirst(RegExp(r'^\.'), '') ?? '';
    if (hint.isEmpty) return true;
    final ext = fileExtension.toLowerCase();
    if (ext == hint) return true;
    if (hint == 'md' || hint == 'markdown') {
      return const {'md', 'markdown', 'mdown', 'mkd'}.contains(ext);
    }
    if (hint == 'txt' || hint == 'text') {
      return const {'txt', 'text', 'log'}.contains(ext);
    }
    if (hint == 'csv' || hint == 'spreadsheet' || hint == 'excel' || hint == 'xlsx') {
      return const {'csv', 'tsv', 'xlsx', 'xlsm'}.contains(ext);
    }
    if (hint == 'docx' || hint == 'word' || hint == 'doc') {
      return const {'docx', 'doc'}.contains(ext);
    }
    if (hint == 'pptx' || hint == 'slides' || hint == 'presentation') {
      return ext == 'pptx';
    }
    if (hint == 'image' || hint == 'photo' || hint == 'picture') {
      return const {'png', 'jpg', 'jpeg', 'webp', 'bmp', 'tif', 'tiff'}.contains(ext);
    }
    return false;
  }
}

/// Scans an entire active conversation (citations, tool activities, user/assistant
/// text mentions, and rolling memory summaries) to produce a recency-ordered
/// registry of documents discussed in the conversation.
///
/// This enables the AI assistant to resolve natural follow-up references like
/// `"make a summary of the pdf"`, `"open that file"`, or `"what does it say on
/// page 4?"` without running blind cross-library searches.
class ConversationDocumentTracker {
  static final RegExp _summaryDocIdPattern = RegExp(r'document_id\s*[:=]\s*"?([a-zA-Z0-9_-]{3,200})"?', caseSensitive: false);

  final ExplicitFileResolver explicitFileResolver;

  const ConversationDocumentTracker({this.explicitFileResolver = const ExplicitFileResolver()});

  /// Extracts all indexed documents referenced across [history] and
  /// [memorySummary], ordered most-recent-first and deduplicated by `documentId`.
  List<ConversationReferencedDocument> extract({
    required List<AgentMessage> history,
    required List<IndexedDocument> libraryDocuments,
    Map<String, String> folderNamesById = const {},
    String? memorySummary,
    int maxDocuments = 12,
  }) {
    if (history.isEmpty && (memorySummary == null || memorySummary.trim().isEmpty)) {
      return const [];
    }

    final docById = <String, IndexedDocument>{for (final d in libraryDocuments) d.id: d};
    final docsByLowerName = <String, List<IndexedDocument>>{};
    for (final d in libraryDocuments) {
      docsByLowerName.putIfAbsent(d.fileName.toLowerCase(), () => <IndexedDocument>[]).add(d);
    }

    final ordered = <ConversationReferencedDocument>[];
    final seenIds = <String>{};

    void recordDoc({
      required String documentId,
      required String fileName,
      String? folderName,
      required int turnIndex,
      required String origin,
    }) {
      if (documentId.isEmpty || !seenIds.add(documentId)) return;
      final indexed = docById[documentId];
      if (indexed != null && indexed.extractionStatus != ExtractionStatus.indexed) {
        return;
      }
      final effectiveName = indexed?.fileName ?? fileName;
      if (effectiveName.trim().isEmpty) return;
      final effectiveFolder = folderName ?? (indexed != null ? folderNamesById[indexed.folderId] : null);
      ordered.add(
        ConversationReferencedDocument(
          documentId: documentId,
          fileName: effectiveName,
          fileExtension: indexed?.fileExtension.toLowerCase() ?? _extensionOf(effectiveName),
          folderName: effectiveFolder,
          lastTurnIndex: turnIndex,
          origin: origin,
        ),
      );
    }

    void recordByName(String rawName, {required int turnIndex, required String origin}) {
      final clean = rawName.trim();
      if (clean.isEmpty) return;
      final matches = docsByLowerName[clean.toLowerCase()];
      if (matches == null || matches.isEmpty) return;
      for (final d in matches) {
        if (d.extractionStatus == ExtractionStatus.indexed) {
          recordDoc(documentId: d.id, fileName: d.fileName, turnIndex: turnIndex, origin: origin);
        }
      }
    }

    // Walk newest-to-oldest so the most recently discussed document always ranks first.
    for (var i = history.length - 1; i >= 0; i--) {
      if (ordered.length >= maxDocuments) break;
      final msg = history[i];
      if (msg.isError) continue;

      // 1. Verified citations carry exact documentId & fileName.
      for (final c in msg.citations) {
        recordDoc(documentId: c.documentId, fileName: c.displayFileName, folderName: c.folderName, turnIndex: i, origin: 'citation');
      }

      // 2. Explicit filenames mentioned in the message text itself (e.g., assistant named
      // a specific PDF from list_documents or user mentioned a file earlier).
      if (libraryDocuments.isNotEmpty && msg.content.trim().isNotEmpty) {
        final resolved = explicitFileResolver.resolve(rawPrompt: msg.content, libraryDocuments: libraryDocuments);
        for (final doc in resolved.resolvedIndexedDocuments) {
          recordDoc(documentId: doc.id, fileName: doc.fileName, turnIndex: i, origin: 'mention');
        }
      }

      // 3. Tool activities (arguments, persisted referenced_document_ids, and referencedSources).
      for (var t = msg.toolActivities.length - 1; t >= 0; t--) {
        final rec = msg.toolActivities[t];
        if (!rec.succeeded) continue;

        final rawDocId = rec.arguments['document_id']?.toString().trim();
        if (rawDocId != null && rawDocId.isNotEmpty) {
          final byId = docById[rawDocId];
          if (byId != null) {
            recordDoc(documentId: byId.id, fileName: byId.fileName, turnIndex: i, origin: 'tool:${rec.toolName}');
          } else {
            recordByName(rawDocId, turnIndex: i, origin: 'tool:${rec.toolName}');
          }
        }
        final rawFileName = rec.arguments['file_name']?.toString().trim();
        if (rawFileName != null && rawFileName.isNotEmpty) {
          recordByName(rawFileName, turnIndex: i, origin: 'tool:${rec.toolName}');
        }
        final rawDocIds = rec.arguments['document_ids'];
        if (rawDocIds is List) {
          for (final item in rawDocIds) {
            final id = item?.toString().trim() ?? '';
            if (id.isEmpty) continue;
            final byId = docById[id];
            if (byId != null) {
              recordDoc(documentId: byId.id, fileName: byId.fileName, turnIndex: i, origin: 'tool:${rec.toolName}');
            } else {
              recordByName(id, turnIndex: i, origin: 'tool:${rec.toolName}');
            }
          }
        }

        final metaIds = rec.resultMeta['referenced_document_ids'];
        if (metaIds is List) {
          for (final item in metaIds) {
            final id = item?.toString().trim() ?? '';
            final byId = docById[id];
            if (byId != null) {
              recordDoc(documentId: byId.id, fileName: byId.fileName, turnIndex: i, origin: 'tool:${rec.toolName}');
            }
          }
        }

        for (final sourceName in rec.referencedSources) {
          recordByName(sourceName, turnIndex: i, origin: 'tool:${rec.toolName}');
        }
      }
    }

    // 4. Rolling memory summary preserves older documents even after history compaction.
    final summary = memorySummary?.trim() ?? '';
    if (summary.isNotEmpty && ordered.length < maxDocuments) {
      for (final match in _summaryDocIdPattern.allMatches(summary)) {
        final id = match.group(1)?.trim() ?? '';
        final byId = docById[id];
        if (byId != null) {
          recordDoc(documentId: byId.id, fileName: byId.fileName, turnIndex: -1, origin: 'memory_summary');
        }
      }
      if (libraryDocuments.isNotEmpty) {
        final resolved = explicitFileResolver.resolve(rawPrompt: summary, libraryDocuments: libraryDocuments);
        for (final doc in resolved.resolvedIndexedDocuments) {
          recordDoc(documentId: doc.id, fileName: doc.fileName, turnIndex: -1, origin: 'memory_summary');
        }
      }
    }

    return List.unmodifiable(ordered.take(maxDocuments));
  }

  /// Filters [conversationDocuments] by an optional [fileTypeHint] (e.g. `'pdf'`),
  /// returning matching documents most-recent-first (or falling back to all
  /// conversation documents if no hint was given).
  static List<ConversationReferencedDocument> resolveAnaphoricCandidates(
    List<ConversationReferencedDocument> conversationDocuments, {
    String? fileTypeHint,
  }) {
    if (conversationDocuments.isEmpty) return const [];
    final hint = fileTypeHint?.trim().toLowerCase();
    if (hint == null || hint.isEmpty) {
      return conversationDocuments;
    }
    return [
      for (final doc in conversationDocuments)
        if (doc.matchesFileType(hint)) doc,
    ];
  }

  static String _extensionOf(String fileName) {
    final dot = fileName.lastIndexOf('.');
    if (dot < 0 || dot + 1 >= fileName.length) return '';
    return fileName.substring(dot + 1).toLowerCase();
  }
}
