import 'package:folio_agent/domain/ai/entities/agent_memory.dart';

/// Persistence contract for user-editable cross-conversation AI memories.
abstract interface class IMemoryRepository {
  Stream<List<AgentMemoryEntry>> watchMemories();

  Future<List<AgentMemoryEntry>> getMemories({bool onlyEnabled = false, AgentMemoryCategory? category});

  Future<AgentMemoryEntry?> getMemoryById(String id);

  Future<AgentMemoryEntry> createMemory({
    required String content,
    AgentMemoryCategory category = AgentMemoryCategory.fact,
    String? title,
    bool enabled = true,
    String? sourceConversationId,
  });

  Future<void> upsertMemory(AgentMemoryEntry entry);

  Future<void> setMemoryEnabled(String id, {required bool enabled});

  Future<void> deleteMemory(String id);

  Future<void> clearAllMemories();
}
