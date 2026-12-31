import 'package:folio_agent/domain/models/model_asset.dart';
import 'package:folio_agent/domain/models/model_configuration.dart';
import 'package:folio_agent/domain/models/model_download_task.dart';
import 'package:folio_agent/domain/models/model_role.dart';

/// Persistence contract for installed local models, per-model configurations,
/// and resumable download tasks.
abstract interface class IModelRepository {
  Stream<List<ModelAsset>> watchModels({ModelRole? role});

  Future<List<ModelAsset>> getModels({ModelRole? role});

  Future<ModelAsset?> getModelById(String id);

  Future<void> upsertModel(ModelAsset model);

  Future<void> deleteModel(String id);

  Future<int> getTotalInstalledSizeBytes({ModelRole? role});

  /// Watches the currently selected active/default model for [role], or `null` when none is set.
  Stream<ModelAsset?> watchActiveModelForRole(ModelRole role);

  Future<ModelAsset?> getActiveModelForRole(ModelRole role);

  /// Atomically sets [modelAssetId] as the default model for [role] (clearing previous defaults for [role]).
  Future<void> setActiveModelForRole(ModelRole role, String? modelAssetId, {String configurationJson = '{}'});

  Future<List<ModelConfiguration>> getConfigurationsForRole(ModelRole role);

  /// Returns the saved configuration for a specific [modelAssetId] and [role], if any.
  Future<ModelConfiguration?> getConfigurationForModel(String modelAssetId, ModelRole role);

  /// Saves or updates per-model runtime tuning settings without changing which model is default.
  Future<void> upsertModelConfiguration(ModelConfiguration configuration);

  /// Watches persisted resumable model download tasks.
  Stream<List<ModelDownloadTaskRecord>> watchDownloadTasks();

  Future<List<ModelDownloadTaskRecord>> getDownloadTasks();

  Future<ModelDownloadTaskRecord?> getDownloadTaskById(String id);

  Future<void> upsertDownloadTask(ModelDownloadTaskRecord task);

  Future<void> deleteDownloadTask(String id);
}
