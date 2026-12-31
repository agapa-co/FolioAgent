import 'package:folio_agent/domain/models/model_role.dart';

/// Persisted resumable model download task state (`ModelDownloadTasks` table, Drift Schema v5).
class ModelDownloadTaskRecord {
  final String id;
  final String displayName;
  final ModelRole role;
  final ModelFormat format;
  final String sourceUrl;
  final String destinationPath;
  final String? expectedSha256;
  final int downloadedBytes;
  final int totalBytes;
  final ModelDownloadStatus status;
  final String? errorMessage;
  final DateTime createdAt;
  final DateTime updatedAt;

  const ModelDownloadTaskRecord({
    required this.id,
    required this.displayName,
    required this.role,
    required this.format,
    required this.sourceUrl,
    required this.destinationPath,
    this.expectedSha256,
    this.downloadedBytes = 0,
    this.totalBytes = 0,
    this.status = ModelDownloadStatus.idle,
    this.errorMessage,
    required this.createdAt,
    required this.updatedAt,
  });

  String get partFilePath => '$destinationPath.part';

  ModelDownloadTaskRecord copyWith({
    String? displayName,
    String? expectedSha256,
    int? downloadedBytes,
    int? totalBytes,
    ModelDownloadStatus? status,
    String? errorMessage,
    bool clearError = false,
    DateTime? updatedAt,
  }) {
    return ModelDownloadTaskRecord(
      id: id,
      displayName: displayName ?? this.displayName,
      role: role,
      format: format,
      sourceUrl: sourceUrl,
      destinationPath: destinationPath,
      expectedSha256: expectedSha256 ?? this.expectedSha256,
      downloadedBytes: downloadedBytes ?? this.downloadedBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      status: status ?? this.status,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}
