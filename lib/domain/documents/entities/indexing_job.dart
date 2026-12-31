import 'package:folio_agent/domain/common/progress_math.dart';

/// Execution state of a persisted [IndexingJob].
enum IndexingJobStatus {
  queued,
  running,
  paused,
  completed,
  cancelled,
  failed;

  bool get isActive => this == queued || this == running;

  bool get isTerminal => this == completed || this == cancelled || this == failed;

  static IndexingJobStatus fromStorageKey(String key) {
    return IndexingJobStatus.values.firstWhere((v) => v.name == key, orElse: () => IndexingJobStatus.queued);
  }
}

/// Persisted indexing job progress record enabling pause, resume, cancel, and
/// restart recovery.
class IndexingJob {
  final String id;
  final String folderId;
  final IndexingJobStatus status;
  final int totalFiles;
  final int processedFiles;
  final int failedFiles;
  final DateTime startedAt;
  final DateTime? completedAt;
  final String? errorMessage;

  const IndexingJob({
    required this.id,
    required this.folderId,
    required this.status,
    required this.totalFiles,
    required this.processedFiles,
    required this.failedFiles,
    required this.startedAt,
    this.completedAt,
    this.errorMessage,
  });

  double get progress => totalFiles <= 0 ? 0.0 : (processedFiles / totalFiles).clamp(0.0, 1.0);

  int get progressPercent => flooredProgressPercentFromCounts(processedFiles, totalFiles);

  IndexingJob copyWith({
    IndexingJobStatus? status,
    int? totalFiles,
    int? processedFiles,
    int? failedFiles,
    DateTime? completedAt,
    bool clearCompletedAt = false,
    String? errorMessage,
    bool clearErrorMessage = false,
  }) {
    return IndexingJob(
      id: id,
      folderId: folderId,
      status: status ?? this.status,
      totalFiles: totalFiles ?? this.totalFiles,
      processedFiles: processedFiles ?? this.processedFiles,
      failedFiles: failedFiles ?? this.failedFiles,
      startedAt: startedAt,
      completedAt: clearCompletedAt ? null : (completedAt ?? this.completedAt),
      errorMessage: clearErrorMessage ? null : (errorMessage ?? this.errorMessage),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is IndexingJob &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          folderId == other.folderId &&
          status == other.status &&
          totalFiles == other.totalFiles &&
          processedFiles == other.processedFiles &&
          failedFiles == other.failedFiles &&
          startedAt == other.startedAt &&
          completedAt == other.completedAt &&
          errorMessage == other.errorMessage;

  @override
  int get hashCode => Object.hash(id, folderId, status, totalFiles, processedFiles, failedFiles, startedAt, completedAt, errorMessage);
}
