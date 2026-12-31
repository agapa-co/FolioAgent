import 'package:drift/drift.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/database/tables.dart';

part 'models_dao.g.dart';

@DriftAccessor(tables: [ModelAssets, ModelConfigurations, ModelDownloadTasks])
class ModelsDao extends DatabaseAccessor<FolioDatabase> with _$ModelsDaoMixin {
  ModelsDao(super.db);

  Stream<List<ModelAssetRow>> watchModels({String? modelType}) {
    final query = select(modelAssets)..orderBy([(t) => OrderingTerm.desc(t.installedAt)]);
    if (modelType != null) {
      query.where((t) => t.modelType.equals(modelType));
    }
    return query.watch();
  }

  Future<List<ModelAssetRow>> getModels({String? modelType}) {
    final query = select(modelAssets)..orderBy([(t) => OrderingTerm.desc(t.installedAt)]);
    if (modelType != null) {
      query.where((t) => t.modelType.equals(modelType));
    }
    return query.get();
  }

  Future<ModelAssetRow?> getModelById(String id) {
    return (select(modelAssets)..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  Future<void> upsertModel(ModelAssetsCompanion entry) {
    return into(modelAssets).insertOnConflictUpdate(entry);
  }

  Future<int> deleteModelById(String id) {
    return (delete(modelAssets)..where((t) => t.id.equals(id))).go();
  }

  Future<int> getTotalInstalledSizeBytes({String? modelType}) async {
    final sumExpr = modelAssets.modelSize.sum();
    final query = selectOnly(modelAssets)..addColumns([sumExpr]);
    if (modelType != null) {
      query.where(modelAssets.modelType.equals(modelType));
    }
    final row = await query.getSingleOrNull();
    return row?.read(sumExpr) ?? 0;
  }

  Stream<ModelAssetRow?> watchActiveModelForRole(String role) {
    final query = select(modelConfigurations).join([innerJoin(modelAssets, modelAssets.id.equalsExp(modelConfigurations.modelAssetId))])
      ..where(modelConfigurations.role.equals(role) & modelConfigurations.isDefault.equals(true))
      ..limit(1);

    return query.watch().map((rows) => rows.isEmpty ? null : rows.first.readTable(modelAssets));
  }

  Future<ModelAssetRow?> getActiveModelForRole(String role) async {
    final query = select(modelConfigurations).join([innerJoin(modelAssets, modelAssets.id.equalsExp(modelConfigurations.modelAssetId))])
      ..where(modelConfigurations.role.equals(role) & modelConfigurations.isDefault.equals(true))
      ..limit(1);

    final rows = await query.get();
    return rows.isEmpty ? null : rows.first.readTable(modelAssets);
  }

  Future<void> setActiveModelForRole({required String role, required String? modelAssetId, String configurationJson = '{}'}) {
    return transaction(() async {
      await (update(
        modelConfigurations,
      )..where((t) => t.role.equals(role))).write(const ModelConfigurationsCompanion(isDefault: Value(false)));

      if (modelAssetId == null) return;

      final existing = await (select(
        modelConfigurations,
      )..where((t) => t.role.equals(role) & t.modelAssetId.equals(modelAssetId))).getSingleOrNull();

      if (existing != null) {
        final preserveExistingConfig = configurationJson == '{}' && existing.configurationJson != '{}';
        await (update(modelConfigurations)..where((t) => t.id.equals(existing.id))).write(
          ModelConfigurationsCompanion(
            isDefault: const Value(true),
            configurationJson: Value(preserveExistingConfig ? existing.configurationJson : configurationJson),
          ),
        );
      } else {
        await into(modelConfigurations).insert(
          ModelConfigurationsCompanion.insert(
            id: 'cfg_${role}_$modelAssetId',
            modelAssetId: modelAssetId,
            role: role,
            configurationJson: Value(configurationJson),
            isDefault: const Value(true),
          ),
        );
      }
    });
  }

  Future<List<ModelConfigurationRow>> getConfigurationsForRole(String role) {
    return (select(modelConfigurations)..where((t) => t.role.equals(role))).get();
  }

  Future<ModelConfigurationRow?> getConfigurationForModel({required String modelAssetId, required String role}) {
    return (select(modelConfigurations)..where((t) => t.modelAssetId.equals(modelAssetId) & t.role.equals(role))).getSingleOrNull();
  }

  Future<void> upsertModelConfiguration(ModelConfigurationsCompanion entry) {
    return into(modelConfigurations).insertOnConflictUpdate(entry);
  }

  Stream<List<ModelDownloadTaskRow>> watchDownloadTasks() {
    return (select(modelDownloadTasks)..orderBy([(t) => OrderingTerm.desc(t.updatedAt)])).watch();
  }

  Future<List<ModelDownloadTaskRow>> getDownloadTasks() {
    return (select(modelDownloadTasks)..orderBy([(t) => OrderingTerm.desc(t.updatedAt)])).get();
  }

  Future<ModelDownloadTaskRow?> getDownloadTaskById(String id) {
    return (select(modelDownloadTasks)..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  Future<void> upsertDownloadTask(ModelDownloadTasksCompanion entry) {
    return into(modelDownloadTasks).insertOnConflictUpdate(entry);
  }

  Future<int> deleteDownloadTaskById(String id) {
    return (delete(modelDownloadTasks)..where((t) => t.id.equals(id))).go();
  }
}
