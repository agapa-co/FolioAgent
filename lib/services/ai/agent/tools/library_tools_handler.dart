import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/services/ai/agent/tools/tool_execution_context.dart';

/// Handles library-level inventory and statistics tools
/// (`list_indexed_folders`, `list_documents`, `get_library_stats`).
class LibraryToolsHandler {
  final ToolExecutionContext context;

  const LibraryToolsHandler(this.context);

  Future<AgentToolResult> executeListIndexedFolders(AgentToolInvocation invocation) async {
    final includeDisabled = invocation.arguments['include_disabled'] == true;
    final folders = await context.folderRepository.getFolders();
    final filtered = [
      for (final f in folders)
        if (includeDisabled || f.enabled) f,
    ];

    final listJson = <Map<String, Object?>>[];
    final names = <String>[];
    for (final f in filtered) {
      final docs = await context.documentRepository.getDocumentsByFolder(f.id);
      names.add(f.displayName);
      listJson.add({
        'folder_id': f.id,
        'display_name': f.displayName,
        'enabled': f.enabled,
        'document_count': docs.length,
        if (f.lastScannedAt != null) 'last_scanned_at': f.lastScannedAt!.toUtc().toIso8601String(),
      });
    }

    return AgentToolResult(
      callId: invocation.callId,
      toolName: invocation.toolName,
      succeeded: true,
      summary: 'Listed ${listJson.length} indexed folder${listJson.length == 1 ? '' : 's'}.',
      payload: {'total_folders': listJson.length, 'folders': listJson, ToolExecutionContext.referencedSourcesPayloadKey: names},
    );
  }

  Future<AgentToolResult> executeListDocuments(AgentToolInvocation invocation) async {
    final rawFolderRef = (invocation.arguments['folder_id'] ?? invocation.arguments['folder_name'])?.toString().trim();
    String? folderId;
    if (rawFolderRef != null && rawFolderRef.isNotEmpty) {
      final resolvedFolder = await context.resolveFolderRef(rawFolderRef, toolName: invocation.toolName);
      if (resolvedFolder == null) {
        return AgentToolResult(
          callId: invocation.callId,
          toolName: invocation.toolName,
          succeeded: false,
          summary: 'Folder "$rawFolderRef" was not found.',
          errorMessage: 'Folder not found. Call list_indexed_folders to see valid folder IDs and names.',
        );
      }
      folderId = resolvedFolder.id;
    }
    final fileType = invocation.arguments['file_type']?.toString().trim().toLowerCase().replaceFirst(RegExp(r'^\.'), '');
    final nameQuery = invocation.arguments['name_query']?.toString().trim().toLowerCase();
    final statusFilter = invocation.arguments['extraction_status']?.toString().trim().toLowerCase();
    final sortBy = invocation.arguments['sort_by']?.toString().trim().toLowerCase() ?? 'modified_desc';
    final minSize = ToolExecutionContext.parseNullableInt(invocation.arguments['min_size_bytes']);
    final maxSize = ToolExecutionContext.parseNullableInt(invocation.arguments['max_size_bytes']);
    final modifiedAfter = DateTime.tryParse(invocation.arguments['modified_after']?.toString().trim() ?? '')?.toUtc();
    final modifiedBefore = DateTime.tryParse(invocation.arguments['modified_before']?.toString().trim() ?? '')?.toUtc();
    final limit = ToolExecutionContext.parseInt(invocation.arguments['limit'], fallback: 25, min: 1, max: 100);

    final folders = await context.folderRepository.getFolders();
    final folderMap = {for (final f in folders) f.id: f};

    final targetFolderIds = <String>[
      if (folderId != null)
        folderId
      else if (context.defaultScope.folderIds.isNotEmpty)
        ...context.defaultScope.folderIds
      else
        for (final f in folders)
          if (f.enabled) f.id,
    ];

    final docs = <IndexedDocument>[];
    for (final fid in targetFolderIds) {
      final folder = folderMap[fid];
      if (folder != null && !folder.enabled && folderId == null) continue;
      docs.addAll(await context.documentRepository.getDocumentsByFolder(fid));
    }

    final filtered = <IndexedDocument>[];
    for (final d in docs) {
      if (context.lockedDocumentIds.isNotEmpty && !context.lockedDocumentIds.contains(d.id)) continue;
      if (fileType != null && fileType.isNotEmpty) {
        if (!d.fileName.toLowerCase().endsWith('.$fileType')) continue;
      } else if (context.defaultScope.fileTypes.isNotEmpty) {
        final matchesScope = context.defaultScope.fileTypes.any((ext) => d.fileName.toLowerCase().endsWith('.$ext'));
        if (!matchesScope) continue;
      }
      if (nameQuery != null && nameQuery.isNotEmpty) {
        if (!d.fileName.toLowerCase().contains(nameQuery) && !d.relativePath.toLowerCase().contains(nameQuery)) continue;
      }
      if (statusFilter != null && statusFilter.isNotEmpty && d.extractionStatus.name.toLowerCase() != statusFilter) {
        continue;
      }
      if (minSize != null && d.fileSize < minSize) continue;
      if (maxSize != null && d.fileSize > maxSize) continue;
      if (modifiedAfter != null && d.lastModified.toUtc().isBefore(modifiedAfter)) continue;
      if (modifiedBefore != null && d.lastModified.toUtc().isAfter(modifiedBefore)) continue;
      filtered.add(d);
    }

    switch (sortBy) {
      case 'modified_asc':
        filtered.sort((a, b) => a.lastModified.compareTo(b.lastModified));
      case 'size_desc':
        filtered.sort((a, b) => b.fileSize.compareTo(a.fileSize));
      case 'size_asc':
        filtered.sort((a, b) => a.fileSize.compareTo(b.fileSize));
      case 'name_asc':
        filtered.sort((a, b) => a.fileName.toLowerCase().compareTo(b.fileName.toLowerCase()));
      default:
        filtered.sort((a, b) => b.lastModified.compareTo(a.lastModified));
    }

    final limited = filtered.take(limit).toList();
    return AgentToolResult(
      callId: invocation.callId,
      toolName: invocation.toolName,
      succeeded: true,
      summary: 'Listed ${limited.length} of ${filtered.length} matching document${filtered.length == 1 ? '' : 's'}.',
      payload: {
        'total_matching': filtered.length,
        'total_returned': limited.length,
        'sort_by': sortBy,
        'documents': [
          for (final d in limited)
            {
              'document_id': d.id,
              'file_name': d.fileName,
              'folder_id': d.folderId,
              'folder_name': folderMap[d.folderId]?.displayName ?? 'Folder',
              'mime_type': d.mimeType,
              'file_size': d.fileSize,
              'extraction_status': d.extractionStatus.name,
              if (d.errorMessage != null && d.errorMessage!.isNotEmpty) 'error_message': d.errorMessage,
              'last_modified': d.lastModified.toUtc().toIso8601String(),
            },
        ],
        ToolExecutionContext.referencedSourcesPayloadKey: [for (final d in limited.take(8)) d.fileName],
      },
    );
  }

  Future<AgentToolResult> executeGetLibraryStats(AgentToolInvocation invocation) async {
    final folders = await context.folderRepository.getFolders();
    final folderMap = {for (final f in folders) f.id: f};
    final docs = await context.loadAllScopedDocuments(respectLockedIds: true);

    var totalBytes = 0;
    final byStatus = <String, int>{};
    final byExtension = <String, int>{};
    for (final d in docs) {
      totalBytes += d.fileSize > 0 ? d.fileSize : 0;
      byStatus[d.extractionStatus.name] = (byStatus[d.extractionStatus.name] ?? 0) + 1;
      final ext = d.fileExtension.isEmpty ? 'other' : d.fileExtension.toLowerCase();
      byExtension[ext] = (byExtension[ext] ?? 0) + 1;
    }

    final largest = List<IndexedDocument>.of(docs)..sort((a, b) => b.fileSize.compareTo(a.fileSize));
    final newest = List<IndexedDocument>.of(docs)..sort((a, b) => b.lastModified.compareTo(a.lastModified));
    final failedDocs = [
      for (final d in docs)
        if (d.extractionStatus == ExtractionStatus.failed || d.extractionStatus == ExtractionStatus.skipped) d,
    ];

    return AgentToolResult(
      callId: invocation.callId,
      toolName: invocation.toolName,
      succeeded: true,
      summary: 'Library stats: ${docs.length} documents across ${folders.where((f) => f.enabled).length} enabled folders.',
      payload: {
        'total_folders': folders.length,
        'enabled_folders': folders.where((f) => f.enabled).length,
        'total_documents': docs.length,
        'total_size_bytes': totalBytes,
        'counts_by_status': byStatus,
        'counts_by_extension': byExtension,
        'largest_documents': [
          for (final d in largest.take(5))
            {
              'document_id': d.id,
              'file_name': d.fileName,
              'folder_name': folderMap[d.folderId]?.displayName ?? 'Folder',
              'file_size': d.fileSize,
            },
        ],
        'newest_documents': [
          for (final d in newest.take(5))
            {
              'document_id': d.id,
              'file_name': d.fileName,
              'folder_name': folderMap[d.folderId]?.displayName ?? 'Folder',
              'last_modified': d.lastModified.toUtc().toIso8601String(),
            },
        ],
        if (failedDocs.isNotEmpty)
          'failed_or_skipped_sample': [
            for (final d in failedDocs.take(5))
              {
                'document_id': d.id,
                'file_name': d.fileName,
                'status': d.extractionStatus.name,
                if (d.errorMessage != null) 'error': d.errorMessage,
              },
          ],
      },
    );
  }

  static const List<AgentToolDefinition> toolDefinitions = [
    AgentToolDefinition(
      name: 'list_indexed_folders',
      description: 'List local folders indexed by FolioAgent along with document counts and status.',
      permissionLevel: ToolPermissionLevel.readOnly,
      inputSchema: {
        'type': 'object',
        'properties': {
          'include_disabled': {'type': 'boolean'},
        },
      },
      outputSchema: {
        'type': 'object',
        'properties': {
          'total_folders': {'type': 'integer'},
          'folders': {'type': 'array'},
        },
      },
    ),
    AgentToolDefinition(
      name: 'list_documents',
      description:
          'List indexed documents filtered by folder, file_type, name_query, extraction_status, date range, or size, and sorted by date, size, or name.',
      permissionLevel: ToolPermissionLevel.readOnly,
      inputSchema: {
        'type': 'object',
        'properties': {
          'folder_id': {'type': 'string', 'description': 'Folder ID or display name.'},
          'folder_name': {'type': 'string'},
          'file_type': {'type': 'string'},
          'name_query': {'type': 'string'},
          'extraction_status': {
            'type': 'string',
            'enum': ['indexed', 'pending', 'indexing', 'failed', 'skipped', 'missing'],
          },
          'sort_by': {
            'type': 'string',
            'enum': ['modified_desc', 'modified_asc', 'size_desc', 'size_asc', 'name_asc'],
          },
          'min_size_bytes': {'type': 'integer'},
          'max_size_bytes': {'type': 'integer'},
          'modified_after': {'type': 'string', 'description': 'ISO-8601 date/timestamp lower bound.'},
          'modified_before': {'type': 'string', 'description': 'ISO-8601 date/timestamp upper bound.'},
          'limit': {'type': 'integer', 'minimum': 1, 'maximum': 100},
        },
      },
      outputSchema: {
        'type': 'object',
        'properties': {
          'total_matching': {'type': 'integer'},
          'documents': {'type': 'array'},
        },
      },
    ),
    AgentToolDefinition(
      name: 'get_library_stats',
      description:
          'Return library-wide counts by file type and status, total storage size, largest and newest files, and failed/skipped samples.',
      permissionLevel: ToolPermissionLevel.readOnly,
      inputSchema: {'type': 'object', 'properties': <String, Object?>{}},
      outputSchema: {
        'type': 'object',
        'properties': {
          'total_documents': {'type': 'integer'},
          'total_size_bytes': {'type': 'integer'},
          'counts_by_extension': {'type': 'object'},
        },
      },
    ),
  ];
}
