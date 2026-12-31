/// Serializable exclusion rule matching `folio_fs::ExclusionRule`.
class RustExclusionRule {
  final String pattern;
  final bool isDirectory;

  const RustExclusionRule({required this.pattern, this.isDirectory = false});

  Map<String, dynamic> toJson() => {'pattern': pattern, 'is_directory': isDirectory};
}

/// File entry returned by `folio_rust_fs_scan_folder_json`.
class RustScannedFileEntry {
  final String fullPath;
  final String relativePath;
  final String fileName;
  final String mimeType;
  final int fileSize;
  final int lastModifiedSecs;
  final int lastModifiedMs;

  const RustScannedFileEntry({
    required this.fullPath,
    required this.relativePath,
    required this.fileName,
    required this.mimeType,
    required this.fileSize,
    required this.lastModifiedSecs,
    required this.lastModifiedMs,
  });

  factory RustScannedFileEntry.fromJson(Map<String, dynamic> json) {
    return RustScannedFileEntry(
      fullPath: json['full_path'] as String? ?? '',
      relativePath: json['relative_path'] as String? ?? '',
      fileName: json['file_name'] as String? ?? '',
      mimeType: json['mime_type'] as String? ?? 'application/octet-stream',
      fileSize: (json['file_size'] as num?)?.toInt() ?? 0,
      lastModifiedSecs: (json['last_modified_secs'] as num?)?.toInt() ?? 0,
      lastModifiedMs: (json['last_modified_ms'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Per-file outcome returned by `folio_rust_fs_hash_files_batch_json`.
class RustBatchHashItem {
  final String path;
  final String? sha256;
  final String? error;

  const RustBatchHashItem({required this.path, this.sha256, this.error});

  factory RustBatchHashItem.fromJson(Map<String, dynamic> json) {
    return RustBatchHashItem(path: json['path'] as String? ?? '', sha256: json['sha256'] as String?, error: json['error'] as String?);
  }
}

/// Compacted filesystem watch event emitted by `folio_fs::FolderWatcher`.
class RustWatchEvent {
  final String folderId;
  final String path;
  final String? previousPath;
  final String kind;
  final int timestampMs;

  const RustWatchEvent({required this.folderId, required this.path, this.previousPath, required this.kind, required this.timestampMs});

  factory RustWatchEvent.fromJson(Map<String, dynamic> json) {
    return RustWatchEvent(
      folderId: json['folder_id'] as String? ?? '',
      path: json['path'] as String? ?? '',
      previousPath: json['previous_path'] as String?,
      kind: json['kind'] as String? ?? 'modified',
      timestampMs: (json['timestamp_ms'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Debounced batch of compacted filesystem events from Rust.
class RustWatchBatch {
  final String folderId;
  final List<RustWatchEvent> events;
  final int emittedAtMs;

  const RustWatchBatch({required this.folderId, required this.events, required this.emittedAtMs});

  factory RustWatchBatch.fromJson(Map<String, dynamic> json) {
    final raw = json['events'] as List<dynamic>? ?? const [];
    return RustWatchBatch(
      folderId: json['folder_id'] as String? ?? '',
      events: [
        for (final item in raw)
          if (item is Map<String, dynamic>) RustWatchEvent.fromJson(item),
      ],
      emittedAtMs: (json['emitted_at_ms'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Actionable OS watcher warning emitted by `folio_fs::FolderWatcher`.
class RustWatchWarning {
  final String folderId;
  final String folderName;
  final String kind;
  final String message;
  final String remediationHint;
  final int timestampMs;

  const RustWatchWarning({
    required this.folderId,
    required this.folderName,
    required this.kind,
    required this.message,
    required this.remediationHint,
    required this.timestampMs,
  });

  factory RustWatchWarning.fromJson(Map<String, dynamic> json) {
    return RustWatchWarning(
      folderId: json['folder_id'] as String? ?? '',
      folderName: json['folder_name'] as String? ?? '',
      kind: json['kind'] as String? ?? 'path_missing',
      message: json['message'] as String? ?? '',
      remediationHint: json['remediation_hint'] as String? ?? '',
      timestampMs: (json['timestamp_ms'] as num?)?.toInt() ?? 0,
    );
  }
}
