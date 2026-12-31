import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/services/ai/agent/tools/tool_execution_context.dart';

/// Handles cross-conversation search and persistent user memory tools
/// (`search_conversations`, `list_memories`, `save_memory`, `update_memory`, `delete_memory`).
class MemoryAndHistoryToolsHandler {
  static const Set<String> memoryToolNames = {'list_memories', 'save_memory', 'update_memory', 'delete_memory'};

  final ToolExecutionContext context;

  const MemoryAndHistoryToolsHandler(this.context);

  Future<AgentToolResult> executeSearchConversations(AgentToolInvocation invocation) async {
    final repo = context.conversationRepository;
    if (repo == null) {
      return AgentToolResult(
        callId: invocation.callId,
        toolName: invocation.toolName,
        succeeded: false,
        summary: 'Conversation search is unavailable.',
        errorMessage: 'Conversation repository is not configured.',
      );
    }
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
    final limit = ToolExecutionContext.parseInt(invocation.arguments['limit'], fallback: 10, min: 1, max: 25);
    final includeCurrent = ToolExecutionContext.parseBool(invocation.arguments['include_current_conversation']);

    final matches = await repo.searchMessagesAcrossConversations(
      query,
      excludeConversationId: includeCurrent ? null : context.activeConversationId,
      limit: limit,
    );

    return AgentToolResult(
      callId: invocation.callId,
      toolName: invocation.toolName,
      succeeded: true,
      summary: matches.isEmpty
          ? 'No past conversation messages matched "$query".'
          : 'Found ${matches.length} message${matches.length == 1 ? '' : 's'} across past conversations.',
      payload: {
        'query': query,
        'total_matches': matches.length,
        'matches': [
          for (final m in matches)
            {
              'conversation_id': m.conversationId,
              'conversation_title': m.conversationTitle,
              'role': m.role.storageKey,
              'created_at': m.createdAt.toUtc().toIso8601String(),
              'excerpt': ToolExecutionContext.truncateText(m.content, 450),
            },
        ],
      },
    );
  }

  Future<AgentToolResult> executeListMemories(AgentToolInvocation invocation) async {
    final repo = context.memoryRepository;
    if (repo == null || !context.memorySettingsReader().enabled) {
      return AgentToolResult(
        callId: invocation.callId,
        toolName: invocation.toolName,
        succeeded: false,
        summary: 'Cross-conversation memory is disabled.',
        errorMessage: 'Enable cross-conversation memory in Settings or the Memory dialog first.',
      );
    }
    final rawCat = invocation.arguments['category']?.toString().trim();
    final category = (rawCat != null && rawCat.isNotEmpty) ? AgentMemoryCategory.fromStorageKey(rawCat) : null;
    final includeDisabled = ToolExecutionContext.parseBool(invocation.arguments['include_disabled']);
    final memories = await repo.getMemories(onlyEnabled: !includeDisabled, category: category);

    return AgentToolResult(
      callId: invocation.callId,
      toolName: invocation.toolName,
      succeeded: true,
      summary: 'Listed ${memories.length} saved memor${memories.length == 1 ? 'y' : 'ies'}.',
      payload: {
        'total_memories': memories.length,
        'memories': [for (final m in memories) m.toJson()],
      },
    );
  }

  Future<AgentToolResult> executeSaveMemory(AgentToolInvocation invocation) async {
    final repo = context.memoryRepository;
    if (repo == null || !context.memorySettingsReader().enabled) {
      return AgentToolResult(
        callId: invocation.callId,
        toolName: invocation.toolName,
        succeeded: false,
        summary: 'Cross-conversation memory is disabled.',
        errorMessage: 'Memory cannot be saved while cross-conversation memory is disabled.',
      );
    }
    final content = (invocation.arguments['content'] ?? '').toString().trim();
    if (content.isEmpty) {
      return AgentToolResult(
        callId: invocation.callId,
        toolName: invocation.toolName,
        succeeded: false,
        summary: 'Memory content was empty.',
        errorMessage: 'Provide a concise non-empty "content" string to remember.',
      );
    }
    if (content.length > 1000) {
      return AgentToolResult(
        callId: invocation.callId,
        toolName: invocation.toolName,
        succeeded: false,
        summary: 'Memory content is too long (max 1000 characters).',
        errorMessage: 'Keep individual memory entries concise (under 1000 characters).',
      );
    }

    final category = AgentMemoryCategory.fromStorageKey(invocation.arguments['category']?.toString());
    final title = invocation.arguments['title']?.toString().trim();

    // Deduplicate against identical existing memory content.
    final existing = await repo.getMemories();
    for (final m in existing) {
      if (m.content.trim().toLowerCase() == content.toLowerCase()) {
        final updated = m.copyWith(
          category: category,
          title: (title != null && title.isNotEmpty) ? title : m.title,
          enabled: true,
          updatedAt: DateTime.now().toUtc(),
        );
        await repo.upsertMemory(updated);
        return AgentToolResult(
          callId: invocation.callId,
          toolName: invocation.toolName,
          succeeded: true,
          summary: 'Memory saved: "${updated.displayTitle}".',
          payload: {'memory_action': 'updated', 'memory_id': updated.id, 'memory': updated.toJson(), 'previous_memory': m.toJson()},
        );
      }
    }

    final created = await repo.createMemory(
      content: content,
      category: category,
      title: title,
      sourceConversationId: context.activeConversationId,
    );
    return AgentToolResult(
      callId: invocation.callId,
      toolName: invocation.toolName,
      succeeded: true,
      summary: 'Saved memory: "${created.displayTitle}".',
      payload: {'memory_action': 'created', 'memory_id': created.id, 'memory': created.toJson()},
    );
  }

  Future<AgentToolResult> executeUpdateMemory(AgentToolInvocation invocation) async {
    final repo = context.memoryRepository;
    if (repo == null || !context.memorySettingsReader().enabled) {
      return AgentToolResult(
        callId: invocation.callId,
        toolName: invocation.toolName,
        succeeded: false,
        summary: 'Cross-conversation memory is disabled.',
        errorMessage: 'Memory cannot be updated while cross-conversation memory is disabled.',
      );
    }
    final id = (invocation.arguments['memory_id'] ?? invocation.arguments['id'] ?? '').toString().trim();
    if (id.isEmpty) {
      return AgentToolResult(
        callId: invocation.callId,
        toolName: invocation.toolName,
        succeeded: false,
        summary: 'Missing "memory_id".',
        errorMessage: 'Provide "memory_id". Call list_memories first to find valid memory IDs.',
      );
    }
    final existing = await repo.getMemoryById(id);
    if (existing == null) {
      return AgentToolResult(
        callId: invocation.callId,
        toolName: invocation.toolName,
        succeeded: false,
        summary: 'Memory "$id" not found.',
        errorMessage: 'Memory not found. Call list_memories to inspect existing memory IDs.',
      );
    }
    final newContent = invocation.arguments['content']?.toString().trim();
    final newTitle = invocation.arguments['title']?.toString().trim();
    final rawCat = invocation.arguments['category']?.toString().trim();
    final enabledArg = invocation.arguments.containsKey('enabled')
        ? ToolExecutionContext.parseBool(invocation.arguments['enabled'])
        : existing.enabled;

    final updated = existing.copyWith(
      content: (newContent != null && newContent.isNotEmpty) ? newContent : existing.content,
      title: (newTitle != null && newTitle.isNotEmpty) ? newTitle : existing.title,
      category: (rawCat != null && rawCat.isNotEmpty) ? AgentMemoryCategory.fromStorageKey(rawCat) : existing.category,
      enabled: enabledArg,
      updatedAt: DateTime.now().toUtc(),
    );
    await repo.upsertMemory(updated);
    return AgentToolResult(
      callId: invocation.callId,
      toolName: invocation.toolName,
      succeeded: true,
      summary: 'Updated memory: "${updated.displayTitle}".',
      payload: {'memory_action': 'updated', 'memory_id': updated.id, 'memory': updated.toJson(), 'previous_memory': existing.toJson()},
    );
  }

  Future<AgentToolResult> executeDeleteMemory(AgentToolInvocation invocation) async {
    final repo = context.memoryRepository;
    if (repo == null || !context.memorySettingsReader().enabled) {
      return AgentToolResult(
        callId: invocation.callId,
        toolName: invocation.toolName,
        succeeded: false,
        summary: 'Cross-conversation memory is disabled.',
        errorMessage: 'Memory cannot be deleted while cross-conversation memory is disabled.',
      );
    }
    final id = (invocation.arguments['memory_id'] ?? invocation.arguments['id'] ?? '').toString().trim();
    final matchText = invocation.arguments['match_text']?.toString().trim().toLowerCase() ?? '';

    AgentMemoryEntry? target;
    if (id.isNotEmpty) {
      target = await repo.getMemoryById(id);
    } else if (matchText.isNotEmpty) {
      final all = await repo.getMemories();
      for (final m in all) {
        if (m.content.toLowerCase().contains(matchText) || (m.title?.toLowerCase().contains(matchText) ?? false)) {
          target = m;
          break;
        }
      }
    }

    if (target == null) {
      return AgentToolResult(
        callId: invocation.callId,
        toolName: invocation.toolName,
        succeeded: false,
        summary: 'No matching memory found to delete.',
        errorMessage: 'Provide a valid "memory_id" (from list_memories) or "match_text".',
      );
    }

    await repo.deleteMemory(target.id);
    return AgentToolResult(
      callId: invocation.callId,
      toolName: invocation.toolName,
      succeeded: true,
      summary: 'Deleted memory: "${target.displayTitle}".',
      payload: {'memory_action': 'deleted', 'memory_id': target.id, 'previous_memory': target.toJson()},
    );
  }

  static const List<AgentToolDefinition> toolDefinitions = [
    AgentToolDefinition(
      name: 'search_conversations',
      description: 'Search messages and titles across past local AI Assistant conversations to recall earlier discussions.',
      permissionLevel: ToolPermissionLevel.readOnly,
      inputSchema: {
        'type': 'object',
        'properties': {
          'query': {'type': 'string', 'description': 'Keywords or topic from a previous conversation.'},
          'include_current_conversation': {'type': 'boolean'},
          'limit': {'type': 'integer', 'minimum': 1, 'maximum': 25},
        },
        'required': ['query'],
      },
      outputSchema: {
        'type': 'object',
        'properties': {
          'total_matches': {'type': 'integer'},
          'matches': {'type': 'array'},
        },
      },
    ),
    AgentToolDefinition(
      name: 'list_memories',
      description: 'List saved cross-conversation user memories (preferences, facts, projects, instructions).',
      permissionLevel: ToolPermissionLevel.readOnly,
      inputSchema: {
        'type': 'object',
        'properties': {
          'category': {
            'type': 'string',
            'enum': ['preference', 'fact', 'project', 'instruction'],
          },
          'include_disabled': {'type': 'boolean'},
        },
      },
      outputSchema: {
        'type': 'object',
        'properties': {
          'total_memories': {'type': 'integer'},
          'memories': {'type': 'array'},
        },
      },
    ),
    AgentToolDefinition(
      name: 'save_memory',
      description:
          'Save a lasting user preference, personal fact, ongoing project note, or response instruction across future conversations.',
      permissionLevel: ToolPermissionLevel.readOnly,
      inputSchema: {
        'type': 'object',
        'properties': {
          'content': {'type': 'string', 'description': 'Concise statement to remember across conversations.'},
          'category': {
            'type': 'string',
            'enum': ['preference', 'fact', 'project', 'instruction'],
            'description': 'Memory category.',
          },
          'title': {'type': 'string', 'description': 'Optional short label for this memory.'},
        },
        'required': ['content'],
      },
      outputSchema: {
        'type': 'object',
        'properties': {
          'memory_action': {'type': 'string'},
          'memory_id': {'type': 'string'},
        },
      },
    ),
    AgentToolDefinition(
      name: 'update_memory',
      description: 'Update an existing saved cross-conversation memory by memory_id.',
      permissionLevel: ToolPermissionLevel.readOnly,
      inputSchema: {
        'type': 'object',
        'properties': {
          'memory_id': {'type': 'string', 'description': 'ID of the memory entry to update.'},
          'content': {'type': 'string'},
          'category': {
            'type': 'string',
            'enum': ['preference', 'fact', 'project', 'instruction'],
          },
          'title': {'type': 'string'},
          'enabled': {'type': 'boolean'},
        },
        'required': ['memory_id'],
      },
      outputSchema: {
        'type': 'object',
        'properties': {
          'memory_action': {'type': 'string'},
          'memory_id': {'type': 'string'},
        },
      },
    ),
    AgentToolDefinition(
      name: 'delete_memory',
      description: 'Delete a saved cross-conversation memory by memory_id or matching text when the user asks to forget something.',
      permissionLevel: ToolPermissionLevel.readOnly,
      inputSchema: {
        'type': 'object',
        'properties': {
          'memory_id': {'type': 'string', 'description': 'ID of the memory to delete.'},
          'match_text': {'type': 'string', 'description': 'Text substring matching the memory to forget.'},
        },
      },
      outputSchema: {
        'type': 'object',
        'properties': {
          'memory_action': {'type': 'string'},
          'memory_id': {'type': 'string'},
        },
      },
    ),
  ];
}
