import 'package:folio_agent/domain/models/models.dart';

/// Unified pure-Dart contract for managing local ML model assets across all
/// separated roles (`Embedding`, `Chat LLM`, `Reranker`, `OCR`).
abstract interface class IModelManager {
  /// Live stream of active catalog/custom model downloads keyed by catalog/model ID.
  Stream<Map<String, ModelDownloadProgress>> get downloadStreams;

  /// Current immutable snapshot of active and recent download states.
  Map<String, ModelDownloadProgress> get currentDownloads;

  /// Estimates available device memory in bytes for compatibility guardrails.
  Future<int> estimateAvailableRamBytes();

  /// Evaluates hardware suitability (`Compatible`, `Tight RAM`, `Exceeds RAM`).
  Future<ModelHardwareSuitability> evaluateSuitability(ModelCatalogEntry entry);

  /// Switches the active model for [role] without impacting unrelated model roles.
  Future<void> setActiveModel(ModelRole role, String? modelAssetId);

  /// Pauses an active resumable download if running.
  void pauseDownload(String modelId);

  /// Cancels an active or paused download and cleans up partial artifacts.
  Future<void> cancelDownload(String modelId);

  /// Removes a model's binary files from disk and deletes its persisted metadata.
  Future<void> deleteModel(String modelId);

  /// Disposes download streams and active cancellation tokens.
  Future<void> dispose();
}
