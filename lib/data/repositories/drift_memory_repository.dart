import 'package:drift/drift.dart';
import 'package:folio_agent/data/database/daos/memories_dao.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/domain/ai/entities/agent_memory.dart';
import 'package:folio_agent/domain/ai/contracts/i_memory_repository.dart';
import 'package:uuid/uuid.dart';

/// Drift-backed persistence for user-editable cross-conversation AI memories.
class DriftMemoryRepository implements IMemoryRepository {
  static const Uuid _uuid = Uuid();

  final FolioDatabase _db;

  DriftMemoryRepository(this._db);

  MemoriesDao get _dao => _db.memoriesDao;

  @override
  Stream<List<AgentMemoryEntry>> watchMemories() {
    return _dao.watchMemories().map((rows) => [for (final r in rows) _map(r)]);
  }

  @override
  Future<List<AgentMemoryEntry>> getMemories({bool onlyEnabled = false, AgentMemoryCategory? category}) async {
    final rows = await _dao.getMemories(onlyEnabled: onlyEnabled, category: category?.storageKey);
    return [for (final r in rows) _map(r)];
  }

  @override
  Future<AgentMemoryEntry?> getMemoryById(String id) async {
    final row = await _dao.getMemoryById(id);
    return row == null ? null : _map(row);
  }

  @override
  Future<AgentMemoryEntry> createMemory({
    required String content,
    AgentMemoryCategory category = AgentMemoryCategory.fact,
    String? title,
    bool enabled = true,
    String? sourceConversationId,
  }) async {
    final now = DateTime.now().toUtc();
    final trimmedContent = content.trim();
    final trimmedTitle = title?.trim();
    final entry = AgentMemoryEntry(
      id: _uuid.v4(),
      category: category,
      title: (trimmedTitle != null && trimmedTitle.isNotEmpty) ? trimmedTitle : null,
      content: trimmedContent,
      enabled: enabled,
      sourceConversationId: sourceConversationId,
      createdAt: now,
      updatedAt: now,
    );
    await upsertMemory(entry);
    return entry;
  }

  @override
  Future<void> upsertMemory(AgentMemoryEntry entry) {
    final trimmedTitle = entry.title?.trim();
    return _dao.upsertMemory(
      AgentMemoriesCompanion(
        id: Value(entry.id),
        category: Value(entry.category.storageKey),
        title: Value((trimmedTitle != null && trimmedTitle.isNotEmpty) ? trimmedTitle : null),
        content: Value(entry.content.trim()),
        enabled: Value(entry.enabled),
        sourceConversationId: Value(entry.sourceConversationId),
        createdAt: Value(entry.createdAt.toUtc()),
        updatedAt: Value(entry.updatedAt.toUtc()),
      ),
    );
  }

  @override
  Future<void> setMemoryEnabled(String id, {required bool enabled}) async {
    await _dao.setMemoryEnabled(id, enabled: enabled);
  }

  @override
  Future<void> deleteMemory(String id) async {
    await _dao.deleteMemoryById(id);
  }

  @override
  Future<void> clearAllMemories() async {
    await _dao.clearAllMemories();
  }

  AgentMemoryEntry _map(AgentMemoryRow row) {
    return AgentMemoryEntry(
      id: row.id,
      category: AgentMemoryCategory.fromStorageKey(row.category),
      title: row.title,
      content: row.content,
      enabled: row.enabled,
      sourceConversationId: row.sourceConversationId,
      createdAt: row.createdAt,
      updatedAt: row.updatedAt,
    );
  }
}
