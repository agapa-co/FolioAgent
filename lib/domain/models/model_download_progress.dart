import 'package:folio_agent/domain/common/progress_math.dart';
import 'package:folio_agent/domain/models/model_role.dart';

/// Live progress snapshot for an explicit user-initiated model download.
class ModelDownloadProgress {
  final String catalogId;
  final String modelName;
  final ModelDownloadStatus status;
  final int downloadedBytes;
  final int totalBytes;
  final String? stageMessage;
  final String? errorMessage;

  const ModelDownloadProgress({
    required this.catalogId,
    required this.modelName,
    required this.status,
    this.downloadedBytes = 0,
    this.totalBytes = 0,
    this.stageMessage,
    this.errorMessage,
  });

  double get fraction => totalBytes <= 0 ? 0.0 : (downloadedBytes / totalBytes).clamp(0.0, 1.0);

  int get percent => flooredProgressPercentFromCounts(downloadedBytes, totalBytes);

  bool get isActive => status == ModelDownloadStatus.downloading || status == ModelDownloadStatus.verifying;

  bool get isPaused => status == ModelDownloadStatus.paused;

  ModelDownloadProgress copyWith({
    ModelDownloadStatus? status,
    int? downloadedBytes,
    int? totalBytes,
    String? stageMessage,
    String? errorMessage,
    bool clearError = false,
  }) {
    return ModelDownloadProgress(
      catalogId: catalogId,
      modelName: modelName,
      status: status ?? this.status,
      downloadedBytes: downloadedBytes ?? this.downloadedBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      stageMessage: stageMessage ?? this.stageMessage,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}
