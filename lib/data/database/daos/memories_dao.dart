import 'package:drift/drift.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/database/tables.dart';

part 'memories_dao.g.dart';

@DriftAccessor(tables: [AgentMemories])
class MemoriesDao extends DatabaseAccessor<FolioDatabase> with _$MemoriesDaoMixin {
  MemoriesDao(super.db);

  Stream<List<AgentMemoryRow>> watchMemories() {
    return (select(agentMemories)..orderBy([(t) => OrderingTerm.desc(t.updatedAt)])).watch();
  }

  Future<List<AgentMemoryRow>> getMemories({bool onlyEnabled = false, String? category}) {
    final query = select(agentMemories);
    if (onlyEnabled) {
      query.where((t) => t.enabled.equals(true));
    }
    if (category != null && category.trim().isNotEmpty) {
      query.where((t) => t.category.equals(category.trim()));
    }
    query.orderBy([(t) => OrderingTerm.desc(t.updatedAt)]);
    return query.get();
  }

  Future<AgentMemoryRow?> getMemoryById(String id) {
    return (select(agentMemories)..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  Future<void> upsertMemory(AgentMemoriesCompanion entry) {
    return into(agentMemories).insertOnConflictUpdate(entry);
  }

  Future<int> setMemoryEnabled(String id, {required bool enabled}) {
    return (update(
      agentMemories,
    )..where((t) => t.id.equals(id))).write(AgentMemoriesCompanion(enabled: Value(enabled), updatedAt: Value(DateTime.now().toUtc())));
  }

  Future<int> deleteMemoryById(String id) {
    return (delete(agentMemories)..where((t) => t.id.equals(id))).go();
  }

  Future<int> clearAllMemories() {
    return delete(agentMemories).go();
  }
}
