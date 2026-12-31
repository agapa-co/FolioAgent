import 'package:drift/drift.dart';
import 'package:folio_agent/data/database/daos/models_dao.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/domain/models/models.dart';

class DriftModelRepository implements IModelRepository {
  final FolioDatabase _db;

  DriftModelRepository(this._db);

  ModelsDao get _dao => _db.modelsDao;

  @override
  Stream<List<ModelAsset>> watchModels({ModelRole? role}) {
    return _dao.watchModels(modelType: role?.storageKey).map((rows) => [for (final row in rows) _mapAsset(row)]);
  }

  @override
  Future<List<ModelAsset>> getModels({ModelRole? role}) async {
    final rows = await _dao.getModels(modelType: role?.storageKey);
    return [for (final row in rows) _mapAsset(row)];
  }

  @override
  Future<ModelAsset?> getModelById(String id) async {
    final row = await _dao.getModelById(id);
    return row == null ? null : _mapAsset(row);
  }

  @override
  Future<void> upsertModel(ModelAsset model) {
    return _dao.upsertModel(
      ModelAssetsCompanion(
        id: Value(model.id),
        name: Value(model.name),
        modelType: Value(model.role.storageKey),
        modelFormat: Value(model.format.storageKey),
        modelPath: Value(model.modelPath),
        tokenizerPath: Value(model.tokenizerPath),
        modelSize: Value(model.modelSize),
        modelArchitecture: Value(model.modelArchitecture),
        quantization: Value(model.quantization),
        license: Value(model.license),
        checksum: Value(model.checksum),
        downloadSource: Value(model.downloadSource),
        embeddingDimensions: Value(model.embeddingDimensions),
        maxSequenceLength: Value(model.maxSequenceLength),
        poolingStrategy: Value(model.poolingStrategy.storageKey),
        queryPrefix: Value(model.queryPrefix),
        passagePrefix: Value(model.passagePrefix),
        metadataJson: Value(model.metadataJson),
        installedAt: Value(model.installedAt.toUtc()),
      ),
    );
  }

  @override
  Future<void> deleteModel(String id) async {
    await _dao.deleteModelById(id);
  }

  @override
  Future<int> getTotalInstalledSizeBytes({ModelRole? role}) {
    return _dao.getTotalInstalledSizeBytes(modelType: role?.storageKey);
  }

  @override
  Stream<ModelAsset?> watchActiveModelForRole(ModelRole role) {
    return _dao.watchActiveModelForRole(role.storageKey).map((row) => row == null ? null : _mapAsset(row));
  }

  @override
  Future<ModelAsset?> getActiveModelForRole(ModelRole role) async {
    final row = await _dao.getActiveModelForRole(role.storageKey);
    return row == null ? null : _mapAsset(row);
  }

  @override
  Future<void> setActiveModelForRole(ModelRole role, String? modelAssetId, {String configurationJson = '{}'}) {
    return _dao.setActiveModelForRole(role: role.storageKey, modelAssetId: modelAssetId, configurationJson: configurationJson);
  }

  @override
  Future<List<ModelConfiguration>> getConfigurationsForRole(ModelRole role) async {
    final rows = await _dao.getConfigurationsForRole(role.storageKey);
    return [for (final row in rows) _mapConfig(row)];
  }

  @override
  Future<ModelConfiguration?> getConfigurationForModel(String modelAssetId, ModelRole role) async {
    final row = await _dao.getConfigurationForModel(modelAssetId: modelAssetId, role: role.storageKey);
    return row == null ? null : _mapConfig(row);
  }

  @override
  Future<void> upsertModelConfiguration(ModelConfiguration configuration) {
    return _dao.upsertModelConfiguration(
      ModelConfigurationsCompanion(
        id: Value(configuration.id),
        modelAssetId: Value(configuration.modelAssetId),
        role: Value(configuration.role.storageKey),
        configurationJson: Value(configuration.configurationJson),
        isDefault: Value(configuration.isDefault),
      ),
    );
  }

  @override
  Stream<List<ModelDownloadTaskRecord>> watchDownloadTasks() {
    return _dao.watchDownloadTasks().map((rows) => [for (final row in rows) _mapDownloadTask(row)]);
  }

  @override
  Future<List<ModelDownloadTaskRecord>> getDownloadTasks() async {
    final rows = await _dao.getDownloadTasks();
    return [for (final row in rows) _mapDownloadTask(row)];
  }

  @override
  Future<ModelDownloadTaskRecord?> getDownloadTaskById(String id) async {
    final row = await _dao.getDownloadTaskById(id);
    return row == null ? null : _mapDownloadTask(row);
  }

  @override
  Future<void> upsertDownloadTask(ModelDownloadTaskRecord task) {
    return _dao.upsertDownloadTask(
      ModelDownloadTasksCompanion(
        id: Value(task.id),
        displayName: Value(task.displayName),
        role: Value(task.role.storageKey),
        format: Value(task.format.storageKey),
        sourceUrl: Value(task.sourceUrl),
        destinationPath: Value(task.destinationPath),
        expectedSha256: Value(task.expectedSha256),
        downloadedBytes: Value(task.downloadedBytes),
        totalBytes: Value(task.totalBytes),
        status: Value(task.status.name),
        errorMessage: Value(task.errorMessage),
        createdAt: Value(task.createdAt.toUtc()),
        updatedAt: Value(task.updatedAt.toUtc()),
      ),
    );
  }

  @override
  Future<void> deleteDownloadTask(String id) async {
    await _dao.deleteDownloadTaskById(id);
  }

  ModelConfiguration _mapConfig(ModelConfigurationRow row) {
    return ModelConfiguration(
      id: row.id,
      modelAssetId: row.modelAssetId,
      role: ModelRole.fromStorageKey(row.role),
      configurationJson: row.configurationJson,
      isDefault: row.isDefault,
    );
  }

  ModelDownloadTaskRecord _mapDownloadTask(ModelDownloadTaskRow row) {
    ModelDownloadStatus status = ModelDownloadStatus.idle;
    for (final candidate in ModelDownloadStatus.values) {
      if (candidate.name == row.status) {
        status = candidate;
        break;
      }
    }
    return ModelDownloadTaskRecord(
      id: row.id,
      displayName: row.displayName,
      role: ModelRole.fromStorageKey(row.role),
      format: ModelFormat.fromStorageKey(row.format),
      sourceUrl: row.sourceUrl,
      destinationPath: row.destinationPath,
      expectedSha256: row.expectedSha256,
      downloadedBytes: row.downloadedBytes,
      totalBytes: row.totalBytes,
      status: status,
      errorMessage: row.errorMessage,
      createdAt: row.createdAt,
      updatedAt: row.updatedAt,
    );
  }

  ModelAsset _mapAsset(ModelAssetRow row) {
    return ModelAsset(
      id: row.id,
      name: row.name,
      role: ModelRole.fromStorageKey(row.modelType),
      format: ModelFormat.fromStorageKey(row.modelFormat),
      modelPath: row.modelPath,
      tokenizerPath: row.tokenizerPath,
      modelSize: row.modelSize,
      modelArchitecture: row.modelArchitecture,
      quantization: row.quantization,
      license: row.license,
      checksum: row.checksum,
      downloadSource: row.downloadSource,
      embeddingDimensions: row.embeddingDimensions,
      maxSequenceLength: row.maxSequenceLength,
      poolingStrategy: EmbeddingPoolingStrategy.fromStorageKey(row.poolingStrategy),
      queryPrefix: row.queryPrefix,
      passagePrefix: row.passagePrefix,
      metadataJson: row.metadataJson,
      installedAt: row.installedAt,
    );
  }
}
