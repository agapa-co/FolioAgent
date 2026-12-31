import 'dart:async';
import 'dart:math' as math;

import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/knowledge/knowledge.dart';
import 'package:folio_agent/domain/search/search.dart';

/// App-level callback invoked when the `open_document` tool navigates to an
/// indexed document in the internal viewer.
typedef DocumentOpenCallback = Future<bool> Function(DocumentNavigationTarget target);

/// Safe user-approved Markdown export callback invoked by `export_summary` after
/// explicit permission approval.
typedef MarkdownExportCallback = Future<String?> Function({required String suggestedName, required String content});

/// Shared read-only dependencies, identifier/filename validators, and argument
/// parsing helpers used by the focused tool handler classes behind
/// [ControlledToolExecutor].
class ToolExecutionContext {
  static const String evidenceSeedsPayloadKey = '_evidenceSeeds';
  static const String referencedSourcesPayloadKey = 'referenced_sources';
  static const String referencedDocumentIdsPayloadKey = '_referencedDocumentIds';

  final IHybridSearchEngine hybridSearchEngine;
  final IDocumentRepository documentRepository;
  final IFolderRepository folderRepository;
  final IConversationRepository? conversationRepository;
  final IMemoryRepository? memoryRepository;
  final IKnowledgeRepository? knowledgeRepository;
  final MemorySettings Function() memorySettingsReader;
  final SearchRankingConfig Function() rankingConfigReader;
  final DocumentOpenCallback? onOpenDocument;
  final MarkdownExportCallback? onExportMarkdown;
  final ConversationRetrievalSettings defaultScope;
  final Set<String> lockedDocumentIds;
  final String? activeConversationId;

  const ToolExecutionContext({
    required this.hybridSearchEngine,
    required this.documentRepository,
    required this.folderRepository,
    required this.conversationRepository,
    required this.memoryRepository,
    this.knowledgeRepository,
    required this.memorySettingsReader,
    required this.rankingConfigReader,
    required this.onOpenDocument,
    required this.onExportMarkdown,
    required this.defaultScope,
    required this.lockedDocumentIds,
    required this.activeConversationId,
  });

  /// Validates that [rawName] is a plain basename free of path traversal (`..`),
  /// directory separators (`/`, `\`), Windows drive letters (`:`), and control bytes.
  static String validateSafeExportFilename(String rawName) {
    final trimmed = rawName.trim();
    if (trimmed.isEmpty) {
      return 'folio_summary.md';
    }
    if (trimmed.contains('..') ||
        trimmed.contains('/') ||
        trimmed.contains(r'\') ||
        trimmed.contains(':') ||
        trimmed.contains('\x00') ||
        RegExp(r'[\x00-\x1F\x7F]').hasMatch(trimmed)) {
      throw const ToolPermissionDeniedException(
        'Invalid export filename: path traversal, directory separators, and absolute paths are forbidden.',
        toolName: 'export_summary',
      );
    }
    final sanitized = trimmed.replaceAll(RegExp(r'[^a-zA-Z0-9._ -]+'), '_').trim();
    if (sanitized.isEmpty || sanitized == '.' || sanitized == '..' || sanitized.startsWith('.')) {
      throw const ToolPermissionDeniedException('Invalid export filename: provide a valid Markdown file name.', toolName: 'export_summary');
    }
    final withExt = sanitized.toLowerCase().endsWith('.md') ? sanitized : '$sanitized.md';
    if (withExt.length > 120) {
      return '${withExt.substring(0, 117)}.md';
    }
    return withExt;
  }

  /// Rejects path-traversal or shell-injection patterns passed as document/folder IDs.
  static String validateSafeIdentifier(String rawId, {required String fieldName, required String toolName}) {
    final trimmed = rawId.trim();
    if (trimmed.isEmpty) {
      throw UserFacingException('Missing required "$fieldName" argument for $toolName.');
    }
    if (trimmed.contains('..') || trimmed.contains('/') || trimmed.contains(r'\') || trimmed.contains('\x00') || trimmed.length > 200) {
      throw ToolPermissionDeniedException(
        'Rejected unsafe "$fieldName" identifier: only indexed FolioAgent IDs are permitted.',
        toolName: toolName,
      );
    }
    return trimmed;
  }

  Future<({IndexedDocument? document, AgentToolResult? error})> resolveDocumentRef(
    AgentToolInvocation invocation, {
    String idKey = 'document_id',
    String nameKey = 'file_name',
  }) async {
    final rawId = invocation.arguments[idKey]?.toString().trim() ?? '';
    final rawName = invocation.arguments[nameKey]?.toString().trim() ?? '';
    final ref = rawId.isNotEmpty ? rawId : rawName;
    if (ref.isEmpty) {
      return (
        document: null,
        error: AgentToolResult(
          callId: invocation.callId,
          toolName: invocation.toolName,
          succeeded: false,
          summary: 'Missing "$idKey" or "$nameKey" argument.',
          errorMessage: 'Provide "$idKey" or "$nameKey". Use list_documents or search_documents to find indexed files.',
        ),
      );
    }

    // Security check: still reject path traversal / absolute paths / drive letters.
    final safeRef = validateSafeIdentifier(ref, fieldName: rawId.isNotEmpty ? idKey : nameKey, toolName: invocation.toolName);

    IndexedDocument? resolved = await documentRepository.getDocumentById(safeRef);
    if (resolved == null) {
      final allDocs = await loadAllScopedDocuments(respectLockedIds: false);
      final lower = safeRef.toLowerCase();
      final exactMatches = [
        for (final d in allDocs)
          if (d.fileName.toLowerCase() == lower || d.relativePath.toLowerCase() == lower) d,
      ];
      if (exactMatches.length == 1) {
        resolved = exactMatches.first;
      } else if (exactMatches.length > 1) {
        final narrowed = lockedDocumentIds.isNotEmpty ? exactMatches.where((d) => lockedDocumentIds.contains(d.id)).toList() : exactMatches;
        if (narrowed.length == 1) {
          resolved = narrowed.first;
        } else {
          final choices = [for (final d in narrowed.take(6)) '${d.fileName} (id: ${d.id})'].join(', ');
          return (
            document: null,
            error: AgentToolResult(
              callId: invocation.callId,
              toolName: invocation.toolName,
              succeeded: false,
              summary: 'Multiple documents matched "$safeRef".',
              errorMessage: 'Ambiguous file reference "$safeRef". Specify one of these document_ids: $choices',
            ),
          );
        }
      } else {
        final partial = [
          for (final d in allDocs)
            if (d.fileName.toLowerCase().contains(lower) || d.relativePath.toLowerCase().contains(lower)) d,
        ];
        if (partial.length == 1) {
          resolved = partial.first;
        } else if (partial.length > 1) {
          final choices = [for (final d in partial.take(6)) '${d.fileName} (id: ${d.id})'].join(', ');
          return (
            document: null,
            error: AgentToolResult(
              callId: invocation.callId,
              toolName: invocation.toolName,
              succeeded: false,
              summary: 'Multiple documents partially matched "$safeRef".',
              errorMessage: 'Specify an exact document_id from: $choices',
            ),
          );
        }
      }
    }

    if (resolved == null) {
      return (
        document: null,
        error: AgentToolResult(
          callId: invocation.callId,
          toolName: invocation.toolName,
          succeeded: false,
          summary: 'Document "$safeRef" was not found in the local index.',
          errorMessage: 'Document not found. Call list_documents or search_documents to find valid filenames or document_ids.',
        ),
      );
    }

    if (lockedDocumentIds.isNotEmpty && !lockedDocumentIds.contains(resolved.id)) {
      return (
        document: null,
        error: AgentToolResult(
          callId: invocation.callId,
          toolName: invocation.toolName,
          succeeded: false,
          summary: 'Access restricted to explicitly requested file(s) for this turn.',
          errorMessage:
              'The user explicitly named specific file(s) for this prompt. Only document_ids ${lockedDocumentIds.join(', ')} may be processed.',
        ),
      );
    }

    return (document: resolved, error: null);
  }

  Future<IndexedFolder?> resolveFolderRef(String rawRef, {required String toolName}) async {
    final safeRef = validateSafeIdentifier(rawRef, fieldName: 'folder_id', toolName: toolName);
    final byId = await folderRepository.getFolderById(safeRef);
    if (byId != null) return byId;
    final folders = await folderRepository.getFolders();
    final lower = safeRef.toLowerCase();
    for (final f in folders) {
      if (f.displayName.toLowerCase() == lower) return f;
    }
    final partial = [
      for (final f in folders)
        if (f.displayName.toLowerCase().contains(lower)) f,
    ];
    return partial.length == 1 ? partial.first : null;
  }

  Future<List<IndexedDocument>> loadAllScopedDocuments({bool respectLockedIds = true}) async {
    if (respectLockedIds && lockedDocumentIds.isNotEmpty) {
      final locked = <IndexedDocument>[];
      for (final id in lockedDocumentIds) {
        final doc = await documentRepository.getDocumentById(id);
        if (doc != null) locked.add(doc);
      }
      return locked;
    }
    final folders = await folderRepository.getFolders();
    final targetFolderIds = defaultScope.folderIds.isNotEmpty
        ? defaultScope.folderIds.toList()
        : [
            for (final f in folders)
              if (f.enabled) f.id,
          ];
    final docs = <IndexedDocument>[];
    for (final fid in targetFolderIds) {
      docs.addAll(await documentRepository.getDocumentsByFolder(fid));
    }
    return docs;
  }

  Set<String> resolveScopedFolders(Object? rawFolders, {required String toolName}) {
    final requested = <String>{};
    if (rawFolders is List) {
      for (final item in rawFolders) {
        final raw = item?.toString().trim() ?? '';
        if (raw.isNotEmpty) {
          requested.add(validateSafeIdentifier(raw, fieldName: 'folder_ids', toolName: toolName));
        }
      }
    }
    if (requested.isEmpty) return defaultScope.folderIds;
    if (defaultScope.folderIds.isEmpty) return requested;
    final intersected = requested.intersection(defaultScope.folderIds);
    return intersected.isEmpty ? defaultScope.folderIds : intersected;
  }

  Set<String> resolveScopedFileTypes(Object? rawTypes) {
    final requested = <String>{};
    if (rawTypes is List) {
      for (final item in rawTypes) {
        final ext = item?.toString().trim().toLowerCase().replaceFirst(RegExp(r'^\.'), '') ?? '';
        if (ext.isNotEmpty) requested.add(ext);
      }
    }
    if (requested.isEmpty) return defaultScope.fileTypes;
    return requested;
  }

  static SearchMode? parseSearchMode(Object? raw) {
    final value = raw?.toString().trim().toLowerCase();
    if (value == null || value.isEmpty) return null;
    for (final mode in SearchMode.values) {
      if (mode.storageKey == value || mode.name.toLowerCase() == value) return mode;
    }
    return null;
  }

  static int parseInt(Object? raw, {required int fallback, required int min, required int max}) {
    final parsed = raw is num ? raw.toInt() : int.tryParse(raw?.toString() ?? '');
    if (parsed == null) return fallback.clamp(min, max);
    return parsed.clamp(min, max);
  }

  static int? parseNullableInt(Object? raw) {
    if (raw == null) return null;
    return raw is num ? raw.toInt() : int.tryParse(raw.toString());
  }

  static bool parseBool(Object? raw) {
    if (raw is bool) return raw;
    final lower = raw?.toString().trim().toLowerCase();
    return lower == 'true' || lower == '1' || lower == 'yes';
  }

  static List<String> parseStringList(Object? raw) {
    if (raw is List) {
      return [
        for (final item in raw)
          if (item != null && item.toString().trim().isNotEmpty) item.toString().trim(),
      ];
    }
    if (raw is String && raw.trim().isNotEmpty) {
      return [
        for (final part in raw.split(','))
          if (part.trim().isNotEmpty) part.trim(),
      ];
    }
    return const [];
  }

  static String truncateText(String text, int maxChars) {
    if (text.length <= maxChars) return text;
    return '${text.substring(0, math.max(0, maxChars - 6)).trimRight()} [...]';
  }

  static String slugify(String raw) {
    final slug = raw.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');
    return slug.isEmpty ? 'folio_summary' : slug;
  }

  static List<DocumentChunk> sampleSummaryChunks(List<DocumentChunk> chunks, {required int maxChunks}) {
    if (chunks.length <= maxChunks) return chunks;
    final picked = <DocumentChunk>[chunks.first];
    final step = (chunks.length - 1) / (maxChunks - 1);
    for (var i = 1; i < maxChunks; i++) {
      final idx = (i * step).round().clamp(0, chunks.length - 1);
      final candidate = chunks[idx];
      if (!picked.any((c) => c.id == candidate.id)) {
        picked.add(candidate);
      }
    }
    return picked;
  }

  static List<({DocumentChunk chunk, double score})> rankChunksLocally(
    List<DocumentChunk> chunks, {
    required String query,
    required int limit,
  }) {
    if (chunks.isEmpty) return const [];
    final terms = RegExp(
      r'[\p{L}\p{N}_-]+',
      unicode: true,
    ).allMatches(query.toLowerCase()).map((m) => m.group(0)!).where((t) => t.length >= 2).toSet();

    final scored = <({DocumentChunk chunk, double score})>[];
    for (final chunk in chunks) {
      final bodyLower = chunk.extractedText.toLowerCase();
      final headLower = (chunk.heading ?? '').toLowerCase();
      var score = 0.0;
      for (final term in terms) {
        if (headLower.contains(term)) score += 2.5;
        if (bodyLower.contains(term)) score += 1.0;
      }
      if (terms.isNotEmpty && bodyLower.contains(query.toLowerCase())) {
        score += 3.0;
      }
      // Gentle tie-breaker favoring earlier structural chunks when scores match.
      score += 0.01 / (chunk.chunkIndex + 1);
      scored.add((chunk: chunk, score: score));
    }
    scored.sort((a, b) => b.score.compareTo(a.score));
    return scored.take(limit).toList();
  }
}
