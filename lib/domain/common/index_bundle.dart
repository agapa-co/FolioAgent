import 'dart:convert';

import 'package:folio_agent/domain/common/app_backup.dart';
import 'package:folio_agent/domain/documents/entities/indexed_folder.dart';
import 'package:folio_agent/domain/errors.dart';

/// Folder metadata stored inside a portable `.folioindex.zip` bundle.
class IndexBundleFolderMeta {
  final String displayName;
  final List<FolderExclusionBackup> exclusions;
  final int documentCount;
  final int chunkCount;
  final int embeddingCount;

  const IndexBundleFolderMeta({
    required this.displayName,
    this.exclusions = const [],
    required this.documentCount,
    required this.chunkCount,
    required this.embeddingCount,
  });

  Map<String, dynamic> toJson() => {
    'displayName': displayName,
    'exclusions': [for (final e in exclusions) e.toJson()],
    'documentCount': documentCount,
    'chunkCount': chunkCount,
    'embeddingCount': embeddingCount,
  };

  factory IndexBundleFolderMeta.fromJson(Map<String, dynamic> json) {
    final rawExclusions = json['exclusions'] as List<dynamic>? ?? const [];
    return IndexBundleFolderMeta(
      displayName: (json['displayName'] as String?)?.trim().isNotEmpty == true ? (json['displayName'] as String).trim() : 'Imported folder',
      exclusions: [
        for (final e in rawExclusions)
          if (e is Map<String, dynamic> && (e['pattern']?.toString().trim().isNotEmpty ?? false)) FolderExclusionBackup.fromJson(e),
      ],
      documentCount: (json['documentCount'] as num?)?.toInt() ?? 0,
      chunkCount: (json['chunkCount'] as num?)?.toInt() ?? 0,
      embeddingCount: (json['embeddingCount'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Embedding model identity metadata recorded in an index bundle so the target
/// device can verify or match embedding vectors by model ID or SHA-256 checksum.
class IndexBundleModelMeta {
  final String id;
  final String name;
  final String? architecture;
  final int? dimensions;
  final String? quantization;
  final String? checksum;

  const IndexBundleModelMeta({required this.id, required this.name, this.architecture, this.dimensions, this.quantization, this.checksum});

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    if (architecture != null) 'architecture': architecture,
    if (dimensions != null) 'dimensions': dimensions,
    if (quantization != null) 'quantization': quantization,
    if (checksum != null) 'checksum': checksum,
  };

  factory IndexBundleModelMeta.fromJson(Map<String, dynamic> json) {
    return IndexBundleModelMeta(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? ((json['id'] as String?) ?? 'Unknown model'),
      architecture: json['architecture'] as String?,
      dimensions: (json['dimensions'] as num?)?.toInt(),
      quantization: json['quantization'] as String?,
      checksum: json['checksum'] as String?,
    );
  }
}

/// Pure-Dart manifest (`manifest.json`) for portable FolioAgent folder index & embedding bundles.
class IndexBundleManifest {
  static const int currentFormatVersion = 1;
  static const String appIdentifier = 'folio_agent_index_bundle';

  final int formatVersion;
  final DateTime exportedAt;
  final String sourcePlatform;
  final IndexBundleFolderMeta folder;
  final List<IndexBundleModelMeta> embeddingModels;

  const IndexBundleManifest({
    this.formatVersion = currentFormatVersion,
    required this.exportedAt,
    required this.sourcePlatform,
    required this.folder,
    this.embeddingModels = const [],
  });

  Map<String, dynamic> toJson() => {
    'app': appIdentifier,
    'formatVersion': formatVersion,
    'exportedAt': exportedAt.toUtc().toIso8601String(),
    'sourcePlatform': sourcePlatform,
    'folder': folder.toJson(),
    'embeddingModels': [for (final m in embeddingModels) m.toJson()],
  };

  String toPrettyJson() => const JsonEncoder.withIndent('  ').convert(toJson());

  factory IndexBundleManifest.parseJsonString(String rawJson) {
    final Object? decoded;
    try {
      decoded = jsonDecode(rawJson);
    } on FormatException catch (e) {
      throw UserFacingException('Invalid index bundle manifest JSON: ${e.message}');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const UserFacingException('Index bundle manifest must be a JSON object.');
    }
    if (decoded['app'] != appIdentifier) {
      throw const UserFacingException('Selected archive is not a valid FolioAgent index & embeddings bundle.');
    }
    final version = (decoded['formatVersion'] as num?)?.toInt() ?? 0;
    if (version != currentFormatVersion) {
      throw UserFacingException('Unsupported index bundle version ($version). Update FolioAgent to import this bundle.');
    }
    final folderMap = decoded['folder'];
    if (folderMap is! Map<String, dynamic>) {
      throw const UserFacingException('Index bundle manifest is missing folder metadata.');
    }
    final rawModels = decoded['embeddingModels'] as List<dynamic>? ?? const [];
    return IndexBundleManifest(
      formatVersion: version,
      exportedAt: DateTime.tryParse(decoded['exportedAt']?.toString() ?? '')?.toUtc() ?? DateTime.now().toUtc(),
      sourcePlatform: decoded['sourcePlatform']?.toString() ?? 'unknown',
      folder: IndexBundleFolderMeta.fromJson(folderMap),
      embeddingModels: [
        for (final m in rawModels)
          if (m is Map<String, dynamic> && (m['id']?.toString().isNotEmpty ?? false)) IndexBundleModelMeta.fromJson(m),
      ],
    );
  }
}

/// Preview metadata returned after inspecting an index bundle archive before importing.
class IndexBundleInspectResult {
  final IndexBundleManifest manifest;
  final int archiveSizeBytes;
  final List<String> missingEmbeddingModelNames;

  const IndexBundleInspectResult({required this.manifest, required this.archiveSizeBytes, this.missingEmbeddingModelNames = const []});
}

/// Summary returned after validating local files and importing chunks & embeddings.
class IndexBundleImportResult {
  final IndexedFolder folder;
  final int documentsImported;
  final int chunksImported;
  final int embeddingsImported;
  final List<String> missingEmbeddingModelNames;

  const IndexBundleImportResult({
    required this.folder,
    required this.documentsImported,
    required this.chunksImported,
    required this.embeddingsImported,
    this.missingEmbeddingModelNames = const [],
  });
}
