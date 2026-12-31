import 'dart:math' as math;

import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/services/ai/agent/agent_evidence.dart';
import 'package:folio_agent/services/ai/agent/tools/search_tools_handler.dart';
import 'package:folio_agent/services/ai/agent/tools/tool_execution_context.dart';

/// Handles per-document inspection, chunk retrieval, outline, comparison,
/// summarization, and viewer-opening tools.
class DocumentInspectionToolsHandler {
  final ToolExecutionContext context;
  final SearchToolsHandler searchHandler;

  const DocumentInspectionToolsHandler(this.context, {required this.searchHandler});

  Future<AgentToolResult> executeGetDocumentMetadata(AgentToolInvocation invocation) async {
    final resolved = await context.resolveDocumentRef(invocation);
    if (resolved.error != null) return resolved.error!;
    final doc = resolved.document!;

    final folder = await context.folderRepository.getFolderById(doc.folderId);
    final chunks = await context.documentRepository.getDocumentChunks(doc.id);
    final pages = <int>{
      for (final c in chunks)
        if (c.pageNumber != null) c.pageNumber!,
    }.toList()..sort();
    final headings = <String>[];
    final seenHeadings = <String>{};
    for (final c in chunks) {
      final h = c.heading?.trim();
      if (h != null && h.isNotEmpty && seenHeadings.add(h)) {
        headings.add(h);
        if (headings.length >= 25) break;
      }
    }

    return AgentToolResult(
      callId: invocation.callId,
      toolName: invocation.toolName,
      succeeded: true,
      summary: 'Loaded metadata for "${doc.fileName}" (${chunks.length} indexed chunks).',
      payload: {
        'document_id': doc.id,
        'file_name': doc.fileName,
        'folder_id': doc.folderId,
        'folder_name': folder?.displayName ?? 'Folder',
        'relative_path': doc.relativePath,
        'mime_type': doc.mimeType,
        'file_size': doc.fileSize,
        'last_modified': doc.lastModified.toUtc().toIso8601String(),
        'extraction_status': doc.extractionStatus.name,
        if (doc.lastIndexedAt != null) 'last_indexed_at': doc.lastIndexedAt!.toUtc().toIso8601String(),
        'chunk_count': chunks.length,
        if (pages.isNotEmpty) 'page_range': {'first_page': pages.first, 'last_page': pages.last, 'page_count': pages.length},
        if (headings.isNotEmpty) 'headings': headings,
        ToolExecutionContext.referencedSourcesPayloadKey: [doc.fileName],
      },
    );
  }

  Future<AgentToolResult> executeGetDocumentContent(AgentToolInvocation invocation) async {
    final resolved = await context.resolveDocumentRef(invocation);
    if (resolved.error != null) return resolved.error!;
    final doc = resolved.document!;

    final folder = await context.folderRepository.getFolderById(doc.folderId);
    final folderName = folder?.displayName ?? 'Folder';
    final allChunks = await context.documentRepository.getDocumentChunks(doc.id);

    final pageNumber = ToolExecutionContext.parseNullableInt(invocation.arguments['page_number']);
    final aroundChunkIndex = ToolExecutionContext.parseNullableInt(invocation.arguments['around_chunk_index']);
    final window = ToolExecutionContext.parseInt(invocation.arguments['window'], fallback: 2, min: 0, max: 5);
    final fromEnd = ToolExecutionContext.parseBool(invocation.arguments['from_end']);
    final headingQuery = (invocation.arguments['heading'] ?? invocation.arguments['section_query'])?.toString().trim() ?? '';
    final startChunk = ToolExecutionContext.parseInt(
      invocation.arguments['start_chunk'],
      fallback: 0,
      min: 0,
      max: math.max(0, allChunks.length),
    );
    final maxChunks = ToolExecutionContext.parseInt(invocation.arguments['max_chunks'], fallback: 4, min: 1, max: 12);
    final maxChars = ToolExecutionContext.parseInt(invocation.arguments['max_chars'], fallback: 4000, min: 400, max: 12000);

    var filtered = allChunks;
    if (pageNumber != null) {
      final pageMatches = [
        for (final c in allChunks)
          if (c.pageNumber == pageNumber) c,
      ];
      if (pageMatches.isNotEmpty) {
        filtered = pageMatches;
      }
    } else if (aroundChunkIndex != null && allChunks.isNotEmpty) {
      final low = (aroundChunkIndex - window).clamp(0, allChunks.length - 1);
      final high = (aroundChunkIndex + window).clamp(0, allChunks.length - 1);
      filtered = allChunks.sublist(low, high + 1);
    } else if (headingQuery.isNotEmpty) {
      final hLower = headingQuery.toLowerCase();
      final matchIdx = allChunks.indexWhere((c) => (c.heading ?? '').toLowerCase().contains(hLower));
      if (matchIdx >= 0) {
        filtered = allChunks.sublist(matchIdx);
      }
    } else if (fromEnd && allChunks.isNotEmpty) {
      final start = math.max(0, allChunks.length - maxChunks);
      filtered = allChunks.sublist(start);
    } else if (startChunk > 0 && startChunk < allChunks.length) {
      filtered = allChunks.sublist(startChunk);
    }

    final chunksJson = <Map<String, Object?>>[];
    final evidenceSeeds = <RetrievedEvidenceSeed>[];
    var usedChars = 0;
    var truncated = false;

    for (final chunk in filtered) {
      if (chunksJson.length >= maxChunks) {
        truncated = true;
        break;
      }
      final remaining = maxChars - usedChars;
      if (remaining < 100) {
        truncated = true;
        break;
      }
      final seed = RetrievedEvidence.fromDocumentChunk(chunk: chunk, document: doc, folderName: folderName);
      evidenceSeeds.add(seed);

      final text = chunk.extractedText.length <= remaining
          ? chunk.extractedText
          : '${chunk.extractedText.substring(0, remaining).trimRight()} [...]';
      if (text.length < chunk.extractedText.length) {
        truncated = true;
      }
      usedChars += text.length;

      chunksJson.add({
        'chunk_id': chunk.id,
        'chunk_index': chunk.chunkIndex,
        if (chunk.pageNumber != null) 'page_number': chunk.pageNumber,
        if (chunk.heading != null && chunk.heading!.isNotEmpty) 'heading': chunk.heading,
        'location': seed.anchor.displayLabel,
        'text': text,
      });
    }

    return AgentToolResult(
      callId: invocation.callId,
      toolName: invocation.toolName,
      succeeded: true,
      summary: 'Read ${chunksJson.length} of ${allChunks.length} chunks from "${doc.fileName}".',
      payload: {
        'document_id': doc.id,
        'file_name': doc.fileName,
        'folder_name': folderName,
        'total_chunks': allChunks.length,
        'returned_chunks': chunksJson.length,
        'truncated': truncated,
        'chunks': chunksJson,
        ToolExecutionContext.referencedSourcesPayloadKey: [doc.fileName],
        ToolExecutionContext.evidenceSeedsPayloadKey: evidenceSeeds,
      },
    );
  }

  Future<AgentToolResult> executeGetRelevantChunks(AgentToolInvocation invocation) async {
    final query = (invocation.arguments['query'] ?? '').toString().trim();
    if (query.isEmpty) {
      return AgentToolResult(
        callId: invocation.callId,
        toolName: invocation.toolName,
        succeeded: false,
        summary: 'Query was empty.',
        errorMessage: 'Provide a non-empty "query" string.',
      );
    }

    final rawDocRef = (invocation.arguments['document_id'] ?? invocation.arguments['file_name'])?.toString().trim();
    final limit = ToolExecutionContext.parseInt(invocation.arguments['limit'], fallback: 6, min: 1, max: 15);

    if (rawDocRef != null && rawDocRef.isNotEmpty) {
      final resolved = await context.resolveDocumentRef(invocation);
      if (resolved.error != null) return resolved.error!;
      final doc = resolved.document!;
      final folder = await context.folderRepository.getFolderById(doc.folderId);
      final folderName = folder?.displayName ?? 'Folder';
      final chunks = await context.documentRepository.getDocumentChunks(doc.id);
      final scored = ToolExecutionContext.rankChunksLocally(chunks, query: query, limit: limit);
      final seeds = [
        for (final entry in scored)
          RetrievedEvidence.fromDocumentChunk(chunk: entry.chunk, document: doc, folderName: folderName, relevanceScore: entry.score),
      ];
      return AgentToolResult(
        callId: invocation.callId,
        toolName: invocation.toolName,
        succeeded: true,
        summary: 'Selected ${seeds.length} relevant chunk${seeds.length == 1 ? '' : 's'} from "${doc.fileName}".',
        payload: {
          'query': query,
          'document_id': doc.id,
          'file_name': doc.fileName,
          'chunks': [
            for (final s in seeds)
              {
                'chunk_id': s.chunkId,
                'document_id': s.documentId,
                'file_name': s.fileName,
                'location': s.anchor.displayLabel,
                if (s.heading != null && s.heading!.isNotEmpty) 'heading': s.heading,
                'text': ToolExecutionContext.truncateText(s.extractedText, 1200),
              },
          ],
          ToolExecutionContext.referencedSourcesPayloadKey: [doc.fileName],
          ToolExecutionContext.evidenceSeedsPayloadKey: seeds,
        },
      );
    }

    return searchHandler.executeSearch(invocation, forcedMode: null);
  }

  Future<AgentToolResult> executeGetDocumentOutline(AgentToolInvocation invocation) async {
    final resolved = await context.resolveDocumentRef(invocation);
    if (resolved.error != null) return resolved.error!;
    final doc = resolved.document!;
    final folder = await context.folderRepository.getFolderById(doc.folderId);
    final chunks = await context.documentRepository.getDocumentChunks(doc.id);

    final sections = <Map<String, Object?>>[];
    String? lastHeading;
    for (final c in chunks) {
      final h = c.heading?.trim();
      if (h != null && h.isNotEmpty && h != lastHeading) {
        lastHeading = h;
        sections.add({
          'heading': h,
          'start_chunk_index': c.chunkIndex,
          if (c.pageNumber != null) 'page_number': c.pageNumber,
          'preview': ToolExecutionContext.truncateText(c.extractedText, 140),
        });
        if (sections.length >= 60) break;
      }
    }

    final pages = <int>{
      for (final c in chunks)
        if (c.pageNumber != null) c.pageNumber!,
    }.toList()..sort();

    return AgentToolResult(
      callId: invocation.callId,
      toolName: invocation.toolName,
      succeeded: true,
      summary: 'Loaded outline for "${doc.fileName}" (${sections.length} headings, ${chunks.length} chunks).',
      payload: {
        'document_id': doc.id,
        'file_name': doc.fileName,
        'folder_name': folder?.displayName ?? 'Folder',
        'total_chunks': chunks.length,
        if (pages.isNotEmpty) 'page_range': {'first_page': pages.first, 'last_page': pages.last, 'page_count': pages.length},
        'sections': sections,
        ToolExecutionContext.referencedSourcesPayloadKey: [doc.fileName],
      },
    );
  }

  Future<AgentToolResult> executeSearchWithinDocument(AgentToolInvocation invocation) async {
    final query = (invocation.arguments['query'] ?? '').toString().trim();
    if (query.isEmpty) {
      return AgentToolResult(
        callId: invocation.callId,
        toolName: invocation.toolName,
        succeeded: false,
        summary: 'Search query was empty.',
        errorMessage: 'Provide a non-empty "query" string.',
      );
    }
    final resolved = await context.resolveDocumentRef(invocation);
    if (resolved.error != null) return resolved.error!;
    final doc = resolved.document!;
    final folder = await context.folderRepository.getFolderById(doc.folderId);
    final folderName = folder?.displayName ?? 'Folder';
    final chunks = await context.documentRepository.getDocumentChunks(doc.id);
    final limit = ToolExecutionContext.parseInt(invocation.arguments['limit'], fallback: 6, min: 1, max: 15);
    final contextWindow = ToolExecutionContext.parseInt(invocation.arguments['context_window'], fallback: 0, min: 0, max: 2);

    final ranked = ToolExecutionContext.rankChunksLocally(chunks, query: query, limit: limit);
    final matchedIndices = <int>{};
    for (final item in ranked) {
      if (item.score <= 0.02 && ranked.length > 3) continue;
      final idx = item.chunk.chunkIndex;
      for (var d = -contextWindow; d <= contextWindow; d++) {
        final target = idx + d;
        if (target >= 0 && target < chunks.length) {
          matchedIndices.add(target);
        }
      }
    }

    final chunkByIndex = {for (final c in chunks) c.chunkIndex: c};
    final orderedChunks = <DocumentChunk>[
      if (matchedIndices.isNotEmpty)
        for (final idx in (matchedIndices.toList()..sort())) ?chunkByIndex[idx]
      else
        for (final item in ranked) item.chunk,
    ];

    final seeds = <RetrievedEvidenceSeed>[];
    final resultsJson = <Map<String, Object?>>[];
    for (final c in orderedChunks.take(limit * (1 + contextWindow))) {
      final seed = RetrievedEvidence.fromDocumentChunk(chunk: c, document: doc, folderName: folderName);
      seeds.add(seed);
      resultsJson.add({
        'chunk_id': c.id,
        'chunk_index': c.chunkIndex,
        'document_id': doc.id,
        'file_name': doc.fileName,
        'location': seed.anchor.displayLabel,
        if (c.heading != null && c.heading!.isNotEmpty) 'heading': c.heading,
        'text': ToolExecutionContext.truncateText(c.extractedText, 1200),
      });
    }

    return AgentToolResult(
      callId: invocation.callId,
      toolName: invocation.toolName,
      succeeded: true,
      summary: 'Found ${resultsJson.length} passage${resultsJson.length == 1 ? '' : 's'} in "${doc.fileName}" for "$query".',
      payload: {
        'query': query,
        'document_id': doc.id,
        'file_name': doc.fileName,
        'total_chunks_in_document': chunks.length,
        'results': resultsJson,
        ToolExecutionContext.referencedSourcesPayloadKey: [doc.fileName],
        ToolExecutionContext.evidenceSeedsPayloadKey: seeds,
      },
    );
  }

  Future<AgentToolResult> executeOpenDocument(AgentToolInvocation invocation) async {
    final resolved = await context.resolveDocumentRef(invocation);
    if (resolved.error != null) return resolved.error!;
    final doc = resolved.document!;

    final rawChunkId = invocation.arguments['chunk_id']?.toString().trim();
    SourceAnchor anchor = SourceAnchor(pageNumber: ToolExecutionContext.parseNullableInt(invocation.arguments['page_number']));
    String? heading;
    if (rawChunkId != null && rawChunkId.isNotEmpty) {
      final chunkId = ToolExecutionContext.validateSafeIdentifier(rawChunkId, fieldName: 'chunk_id', toolName: invocation.toolName);
      final chunk = await context.documentRepository.getChunkById(chunkId);
      if (chunk != null && chunk.documentId == doc.id) {
        anchor = SourceAnchor.fromChunkMetadata(
          startOffset: chunk.startOffset,
          endOffset: chunk.endOffset,
          pageNumber: chunk.pageNumber ?? anchor.pageNumber,
          heading: chunk.heading,
          locationMetadataJson: chunk.locationMetadata,
        );
        heading = anchor.heading ?? chunk.heading;
      }
    }

    final target = DocumentNavigationTarget.fromSourceAnchor(
      documentId: doc.id,
      anchor: anchor,
      heading: heading,
      highlightQuery: invocation.arguments['highlight_query']?.toString(),
    );

    final opened = context.onOpenDocument != null ? await context.onOpenDocument!(target) : false;
    return AgentToolResult(
      callId: invocation.callId,
      toolName: invocation.toolName,
      succeeded: true,
      summary: opened
          ? 'Opened "${doc.fileName}" (${anchor.displayLabel}) in the document viewer.'
          : 'Prepared viewer link for "${doc.fileName}" (${anchor.displayLabel}).',
      payload: {
        'opened': opened,
        'document_id': doc.id,
        'file_name': doc.fileName,
        'location': anchor.displayLabel,
        ToolExecutionContext.referencedSourcesPayloadKey: [doc.fileName],
      },
    );
  }

  Future<AgentToolResult> executeGetDocumentSummary(AgentToolInvocation invocation) async {
    final rawDocRef = (invocation.arguments['document_id'] ?? invocation.arguments['file_name'])?.toString().trim();
    final rawFolderRef = (invocation.arguments['folder_id'] ?? invocation.arguments['folder_name'])?.toString().trim();
    final maxChunks = ToolExecutionContext.parseInt(invocation.arguments['max_chunks'], fallback: 6, min: 1, max: 12);
    final maxChars = ToolExecutionContext.parseInt(invocation.arguments['max_chars'], fallback: 4500, min: 500, max: 12000);

    if (rawDocRef != null && rawDocRef.isNotEmpty) {
      final resolved = await context.resolveDocumentRef(invocation);
      if (resolved.error != null) return resolved.error!;
      final doc = resolved.document!;
      final folder = await context.folderRepository.getFolderById(doc.folderId);
      final folderName = folder?.displayName ?? 'Folder';
      final chunks = await context.documentRepository.getDocumentChunks(doc.id);
      final sampled = ToolExecutionContext.sampleSummaryChunks(chunks, maxChunks: maxChunks);

      final seeds = <RetrievedEvidenceSeed>[];
      final sections = <Map<String, Object?>>[];
      var used = 0;
      for (final c in sampled) {
        final remaining = maxChars - used;
        if (remaining < 120) break;
        final seed = RetrievedEvidence.fromDocumentChunk(chunk: c, document: doc, folderName: folderName);
        seeds.add(seed);
        final text = ToolExecutionContext.truncateText(c.extractedText, math.min(remaining, 1200));
        used += text.length;
        sections.add({
          'chunk_id': c.id,
          'document_id': doc.id,
          'file_name': doc.fileName,
          'location': seed.anchor.displayLabel,
          if (c.heading != null && c.heading!.isNotEmpty) 'heading': c.heading,
          'text': text,
        });
      }

      final headings = {
        for (final c in chunks)
          if (c.heading != null && c.heading!.trim().isNotEmpty) c.heading!.trim(),
      }.take(15).toList();

      return AgentToolResult(
        callId: invocation.callId,
        toolName: invocation.toolName,
        succeeded: true,
        summary: 'Prepared summary material for "${doc.fileName}" (${sections.length} key sections).',
        payload: {
          'scope': 'document',
          'document_id': doc.id,
          'file_name': doc.fileName,
          'folder_name': folderName,
          'total_chunks': chunks.length,
          'headings': headings,
          'sections': sections,
          ToolExecutionContext.referencedSourcesPayloadKey: [doc.fileName],
          ToolExecutionContext.evidenceSeedsPayloadKey: seeds,
        },
      );
    }

    if (rawFolderRef != null && rawFolderRef.isNotEmpty) {
      if (context.lockedDocumentIds.isNotEmpty) {
        return AgentToolResult(
          callId: invocation.callId,
          toolName: invocation.toolName,
          succeeded: false,
          summary: 'Folder-wide summary blocked while locked to explicitly requested file(s).',
          errorMessage: 'Summarize the explicitly requested document(s) using document_id instead.',
        );
      }
      final folder = await context.resolveFolderRef(rawFolderRef, toolName: invocation.toolName);
      if (folder == null) {
        return AgentToolResult(
          callId: invocation.callId,
          toolName: invocation.toolName,
          succeeded: false,
          summary: 'Folder "$rawFolderRef" not found.',
          errorMessage: 'Folder not found. Call list_indexed_folders to see valid folder IDs and names.',
        );
      }

      final docs = await context.documentRepository.getDocumentsByFolder(folder.id);
      final indexedDocs = [
        for (final d in docs)
          if (d.extractionStatus == ExtractionStatus.indexed) d,
      ];
      final seeds = <RetrievedEvidenceSeed>[];
      final docSummaries = <Map<String, Object?>>[];
      final sources = <String>[];
      var used = 0;
      final perDocBudget = math.max(300, maxChars ~/ math.max(1, math.min(indexedDocs.length, maxChunks)));

      for (final d in indexedDocs.take(maxChunks)) {
        final chunks = await context.documentRepository.getDocumentChunks(d.id);
        if (chunks.isEmpty) continue;
        final lead = chunks.first;
        final remaining = maxChars - used;
        if (remaining < 120) break;
        final seed = RetrievedEvidence.fromDocumentChunk(chunk: lead, document: d, folderName: folder.displayName);
        seeds.add(seed);
        sources.add(d.fileName);
        final text = ToolExecutionContext.truncateText(lead.extractedText, math.min(remaining, perDocBudget));
        used += text.length;
        docSummaries.add({
          'document_id': d.id,
          'file_name': d.fileName,
          'chunk_id': lead.id,
          'location': seed.anchor.displayLabel,
          'total_chunks': chunks.length,
          'excerpt': text,
        });
      }

      return AgentToolResult(
        callId: invocation.callId,
        toolName: invocation.toolName,
        succeeded: true,
        summary:
            'Prepared summary across ${docSummaries.length} document${docSummaries.length == 1 ? '' : 's'} in "${folder.displayName}".',
        payload: {
          'scope': 'folder',
          'folder_id': folder.id,
          'folder_name': folder.displayName,
          'total_documents': indexedDocs.length,
          'documents': docSummaries,
          ToolExecutionContext.referencedSourcesPayloadKey: sources,
          ToolExecutionContext.evidenceSeedsPayloadKey: seeds,
        },
      );
    }

    return AgentToolResult(
      callId: invocation.callId,
      toolName: invocation.toolName,
      succeeded: false,
      summary: 'Specify either "document_id"/"file_name" or "folder_id"/"folder_name" for get_document_summary.',
      errorMessage: 'Missing document_id/file_name or folder_id/folder_name.',
    );
  }

  Future<AgentToolResult> executeCompareDocuments(AgentToolInvocation invocation) async {
    final rawIds = ToolExecutionContext.parseStringList(invocation.arguments['document_ids'] ?? invocation.arguments['file_names']);
    if (rawIds.length < 2) {
      return AgentToolResult(
        callId: invocation.callId,
        toolName: invocation.toolName,
        succeeded: false,
        summary: 'compare_documents requires at least 2 document IDs or file names.',
        errorMessage: 'Provide "document_ids" with 2 to 6 indexed document IDs or file names.',
      );
    }

    final resolvedDocs = <IndexedDocument>[];
    final seenIds = <String>{};
    for (final raw in rawIds.take(6)) {
      final res = await context.resolveDocumentRef(
        AgentToolInvocation(callId: invocation.callId, toolName: invocation.toolName, arguments: {'document_id': raw}),
      );
      if (res.document != null && seenIds.add(res.document!.id)) {
        resolvedDocs.add(res.document!);
      }
    }
    if (resolvedDocs.length < 2) {
      return AgentToolResult(
        callId: invocation.callId,
        toolName: invocation.toolName,
        succeeded: false,
        summary: 'Provide at least 2 distinct indexed documents to compare.',
        errorMessage: 'Could not resolve 2 distinct indexed documents from the provided IDs/names.',
      );
    }

    final topic = invocation.arguments['topic']?.toString().trim() ?? '';
    final maxPerDoc = ToolExecutionContext.parseInt(invocation.arguments['max_chunks_per_document'], fallback: 3, min: 1, max: 6);
    final maxCharsPerDoc = ToolExecutionContext.parseInt(
      invocation.arguments['max_chars_per_document'],
      fallback: 2000,
      min: 400,
      max: 4000,
    );

    final docsOut = <Map<String, Object?>>[];
    final seeds = <RetrievedEvidenceSeed>[];
    final sourceNames = <String>[];

    for (final doc in resolvedDocs) {
      final folder = await context.folderRepository.getFolderById(doc.folderId);
      final folderName = folder?.displayName ?? 'Folder';
      final chunks = await context.documentRepository.getDocumentChunks(doc.id);
      sourceNames.add(doc.fileName);

      final chosen = topic.isNotEmpty
          ? [for (final scored in ToolExecutionContext.rankChunksLocally(chunks, query: topic, limit: maxPerDoc)) scored.chunk]
          : ToolExecutionContext.sampleSummaryChunks(chunks, maxChunks: maxPerDoc);

      var usedChars = 0;
      final excerpts = <Map<String, Object?>>[];
      for (final c in chosen) {
        final remaining = maxCharsPerDoc - usedChars;
        if (remaining < 100) break;
        final seed = RetrievedEvidence.fromDocumentChunk(chunk: c, document: doc, folderName: folderName);
        seeds.add(seed);
        final text = ToolExecutionContext.truncateText(c.extractedText, remaining);
        usedChars += text.length;
        excerpts.add({
          'chunk_id': c.id,
          'location': seed.anchor.displayLabel,
          if (c.heading != null && c.heading!.isNotEmpty) 'heading': c.heading,
          'text': text,
        });
      }

      docsOut.add({
        'document_id': doc.id,
        'found': true,
        'file_name': doc.fileName,
        'folder_name': folderName,
        'last_modified': doc.lastModified.toUtc().toIso8601String(),
        'excerpts': excerpts,
      });
    }

    return AgentToolResult(
      callId: invocation.callId,
      toolName: invocation.toolName,
      succeeded: true,
      summary: 'Loaded comparison excerpts from ${sourceNames.length} document${sourceNames.length == 1 ? '' : 's'}.',
      payload: {
        if (topic.isNotEmpty) 'topic': topic,
        'documents': docsOut,
        ToolExecutionContext.referencedSourcesPayloadKey: sourceNames,
        ToolExecutionContext.evidenceSeedsPayloadKey: seeds,
      },
    );
  }

  static const List<AgentToolDefinition> toolDefinitions = [
    AgentToolDefinition(
      name: 'get_document_metadata',
      description: 'Return metadata, folder, size, modified date, page range, and headings for an indexed document ID or filename.',
      permissionLevel: ToolPermissionLevel.readOnly,
      inputSchema: {
        'type': 'object',
        'properties': {
          'document_id': {'type': 'string', 'description': 'Indexed document ID or exact filename.'},
          'file_name': {'type': 'string', 'description': 'Alternative to document_id: filename of an indexed document.'},
        },
      },
      outputSchema: {
        'type': 'object',
        'properties': {
          'document_id': {'type': 'string'},
          'file_name': {'type': 'string'},
          'chunk_count': {'type': 'integer'},
          'headings': {'type': 'array'},
        },
      },
    ),
    AgentToolDefinition(
      name: 'get_document_content',
      description: 'Read bounded pages, headings, start/end ranges, or neighbor chunks around a chunk index from an indexed document.',
      permissionLevel: ToolPermissionLevel.readOnly,
      inputSchema: {
        'type': 'object',
        'properties': {
          'document_id': {'type': 'string', 'description': 'Indexed document ID or filename.'},
          'file_name': {'type': 'string', 'description': 'Alternative to document_id: filename.'},
          'page_number': {'type': 'integer', 'minimum': 1},
          'heading': {'type': 'string', 'description': 'Optional heading/section name to jump to.'},
          'start_chunk': {'type': 'integer', 'minimum': 0},
          'around_chunk_index': {
            'type': 'integer',
            'minimum': 0,
            'description': 'Read neighboring chunks centered around this chunk index.',
          },
          'window': {'type': 'integer', 'minimum': 0, 'maximum': 5, 'description': 'Neighbor radius for around_chunk_index.'},
          'from_end': {'type': 'boolean', 'description': 'When true, read the last chunks / conclusion of the document.'},
          'max_chunks': {'type': 'integer', 'minimum': 1, 'maximum': 12},
          'max_chars': {'type': 'integer', 'minimum': 400, 'maximum': 12000},
        },
      },
      outputSchema: {
        'type': 'object',
        'properties': {
          'document_id': {'type': 'string'},
          'total_chunks': {'type': 'integer'},
          'truncated': {'type': 'boolean'},
          'chunks': {'type': 'array'},
        },
      },
    ),
    AgentToolDefinition(
      name: 'get_document_outline',
      description: 'Return the full table of contents / headings, page range, and chunk structure for navigating a document.',
      permissionLevel: ToolPermissionLevel.readOnly,
      inputSchema: {
        'type': 'object',
        'properties': {
          'document_id': {'type': 'string', 'description': 'Indexed document ID or filename.'},
          'file_name': {'type': 'string', 'description': 'Alternative to document_id: filename.'},
        },
      },
      outputSchema: {
        'type': 'object',
        'properties': {
          'document_id': {'type': 'string'},
          'total_chunks': {'type': 'integer'},
          'sections': {'type': 'array'},
        },
      },
    ),
    AgentToolDefinition(
      name: 'search_within_document',
      description: 'Search strictly inside one specific indexed document with optional surrounding context chunks.',
      permissionLevel: ToolPermissionLevel.readOnly,
      inputSchema: {
        'type': 'object',
        'properties': {
          'document_id': {'type': 'string', 'description': 'Indexed document ID or filename.'},
          'file_name': {'type': 'string', 'description': 'Alternative to document_id: filename.'},
          'query': {'type': 'string', 'description': 'Keywords, phrase, or question to locate inside the file.'},
          'limit': {'type': 'integer', 'minimum': 1, 'maximum': 15},
          'context_window': {
            'type': 'integer',
            'minimum': 0,
            'maximum': 2,
            'description': 'Number of neighboring chunks before/after each hit.',
          },
        },
        'required': ['query'],
      },
      outputSchema: {
        'type': 'object',
        'properties': {
          'document_id': {'type': 'string'},
          'results': {'type': 'array'},
        },
      },
    ),
    AgentToolDefinition(
      name: 'get_relevant_chunks',
      description: 'Retrieve the most relevant chunks for a query, optionally restricted to a specific document ID or filename.',
      permissionLevel: ToolPermissionLevel.readOnly,
      inputSchema: {
        'type': 'object',
        'properties': {
          'query': {'type': 'string'},
          'document_id': {'type': 'string'},
          'file_name': {'type': 'string'},
          'folder_ids': {
            'type': 'array',
            'items': {'type': 'string'},
          },
          'limit': {'type': 'integer', 'minimum': 1, 'maximum': 15},
        },
        'required': ['query'],
      },
      outputSchema: {
        'type': 'object',
        'properties': {
          'query': {'type': 'string'},
          'chunks': {'type': 'array'},
        },
      },
    ),
    AgentToolDefinition(
      name: 'open_document',
      description: 'Open an indexed original document in the internal viewer at an exact page or chunk location.',
      permissionLevel: ToolPermissionLevel.readOnly,
      inputSchema: {
        'type': 'object',
        'properties': {
          'document_id': {'type': 'string', 'description': 'Indexed document ID or filename.'},
          'file_name': {'type': 'string'},
          'chunk_id': {'type': 'string'},
          'page_number': {'type': 'integer', 'minimum': 1},
          'highlight_query': {'type': 'string'},
        },
      },
      outputSchema: {
        'type': 'object',
        'properties': {
          'opened': {'type': 'boolean'},
          'document_id': {'type': 'string'},
          'location': {'type': 'string'},
        },
      },
    ),
    AgentToolDefinition(
      name: 'get_document_summary',
      description: 'Gather key headings and representative bounded chunks to summarize a document or folder.',
      permissionLevel: ToolPermissionLevel.readOnly,
      inputSchema: {
        'type': 'object',
        'properties': {
          'document_id': {'type': 'string', 'description': 'Indexed document ID or filename.'},
          'file_name': {'type': 'string'},
          'folder_id': {'type': 'string', 'description': 'Indexed folder ID or folder display name.'},
          'folder_name': {'type': 'string'},
          'max_chunks': {'type': 'integer', 'minimum': 1, 'maximum': 12},
          'max_chars': {'type': 'integer', 'minimum': 500, 'maximum': 12000},
        },
      },
      outputSchema: {
        'type': 'object',
        'properties': {
          'scope': {'type': 'string'},
          'headings': {'type': 'array'},
          'sections': {'type': 'array'},
        },
      },
    ),
    AgentToolDefinition(
      name: 'compare_documents',
      description: 'Retrieve aligned bounded excerpts from 2 to 6 indexed documents (by ID or filename) to compare details and conflicts.',
      permissionLevel: ToolPermissionLevel.readOnly,
      inputSchema: {
        'type': 'object',
        'properties': {
          'document_ids': {
            'type': 'array',
            'items': {'type': 'string'},
            'minItems': 2,
            'maxItems': 6,
            'description': 'List of 2 to 6 indexed document IDs or filenames.',
          },
          'topic': {'type': 'string', 'description': 'Optional comparison aspect or requirement.'},
          'max_chunks_per_document': {'type': 'integer', 'minimum': 1, 'maximum': 6},
          'max_chars_per_document': {'type': 'integer', 'minimum': 400, 'maximum': 4000},
        },
        'required': ['document_ids'],
      },
      outputSchema: {
        'type': 'object',
        'properties': {
          'documents': {'type': 'array'},
        },
      },
    ),
  ];
}
