import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:folio_agent/domain/common/app_backup.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/common/index_bundle.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/services/platform/android/android_saf_adapter.dart';
import 'package:folio_agent/services/platform/common/app_temp_directory.dart';
import 'package:folio_agent/services/platform/runtimes/rust_engine_service.dart';
import 'package:folio_rust/folio_rust.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

/// Exports and imports portable `.folioindex.zip` bundles containing a folder's
/// indexed documents, extracted chunks (FTS5 text + anchors), and precomputed
/// embedding vectors (`DocumentEmbeddingRecord`) so heavy indexing & embedding
/// can run on Desktop (e.g., Windows) and transfer cleanly to Android.
///
/// Import strictly verifies that every indexed document from the bundle exists
/// in the target device's selected folder with matching `relativePath`, `fileSize`,
/// and `contentHash` (SHA-256) before writing anything to SQLite.
class IndexBundleService {
  static const int maxArchiveBytes = 512 * 1024 * 1024;
  static const Set<String> _allowedEntries = {'manifest.json', 'documents.jsonl', 'chunks.jsonl', 'embeddings.jsonl'};

  final IFolderRepository _folderRepository;
  final IDocumentRepository _documentRepository;
  final IEmbeddingRepository _embeddingRepository;
  final IModelRepository _modelRepository;
  final IFileSystemAdapter _fileSystem;
  final IVectorIndex? _vectorIndex;
  final RustEngineService? _rustEngine;
  final Uuid _uuid;

  const IndexBundleService({
    required IFolderRepository folderRepository,
    required IDocumentRepository documentRepository,
    required IEmbeddingRepository embeddingRepository,
    required IModelRepository modelRepository,
    required IFileSystemAdapter fileSystem,
    IVectorIndex? vectorIndex,
    RustEngineService? rustEngine,
    Uuid uuid = const Uuid(),
  }) : _folderRepository = folderRepository,
       _documentRepository = documentRepository,
       _embeddingRepository = embeddingRepository,
       _modelRepository = modelRepository,
       _fileSystem = fileSystem,
       _vectorIndex = vectorIndex,
       _rustEngine = rustEngine,
       _uuid = uuid;

  /// Exports [folderId]'s indexed documents, chunks, and embeddings to [destinationZip].
  Future<IndexBundleManifest> exportFolderToZipFile({
    required String folderId,
    required File destinationZip,
    required String sourcePlatform,
  }) async {
    final folder = await _folderRepository.getFolderById(folderId);
    if (folder == null) {
      throw const UserFacingException('Selected folder no longer exists.');
    }
    final exclusions = await _folderRepository.getExclusions(folderId);
    final allDocs = await _documentRepository.getDocumentsByFolder(folderId);
    final indexedDocs = [
      for (final d in allDocs)
        if (d.extractionStatus == ExtractionStatus.indexed) d,
    ];
    if (indexedDocs.isEmpty) {
      throw UserFacingException('Folder "${folder.displayName}" has no indexed documents yet. Index it before exporting.');
    }

    final stagingDir = await createAppTempDirectory('folio_index_export_');
    try {
      final docsFile = File(p.join(stagingDir.path, 'documents.jsonl'));
      final chunksFile = File(p.join(stagingDir.path, 'chunks.jsonl'));
      final embeddingsFile = File(p.join(stagingDir.path, 'embeddings.jsonl'));
      final manifestFile = File(p.join(stagingDir.path, 'manifest.json'));

      final docsSink = docsFile.openWrite(encoding: utf8);
      final chunksSink = chunksFile.openWrite(encoding: utf8);
      final embeddingsSink = embeddingsFile.openWrite(encoding: utf8);

      var chunkCount = 0;
      var embeddingCount = 0;
      final seenModelIds = <String>{};

      try {
        for (final doc in indexedDocs) {
          docsSink.writeln(
            jsonEncode({
              'id': doc.id,
              'relativePath': ExclusionMatcher.normalizeRelativePath(doc.relativePath),
              'fileName': doc.fileName,
              'mimeType': doc.mimeType,
              'fileSize': doc.fileSize,
              'lastModifiedMs': doc.lastModified.toUtc().millisecondsSinceEpoch,
              'contentHash': doc.contentHash,
              'lastIndexedAtMs': doc.lastIndexedAt?.toUtc().millisecondsSinceEpoch,
            }),
          );

          final chunks = await _documentRepository.getDocumentChunks(doc.id);
          final chunkIds = <String>[];
          for (final chunk in chunks) {
            chunkCount += 1;
            chunkIds.add(chunk.id);
            chunksSink.writeln(
              jsonEncode({
                'id': chunk.id,
                'documentId': chunk.documentId,
                'chunkIndex': chunk.chunkIndex,
                'extractedText': chunk.extractedText,
                'pageNumber': chunk.pageNumber,
                'heading': chunk.heading,
                'startOffset': chunk.startOffset,
                'endOffset': chunk.endOffset,
                'locationMetadata': chunk.locationMetadata,
              }),
            );
          }

          if (chunkIds.isNotEmpty) {
            final vectors = await _embeddingRepository.getEmbeddingsForChunkIds(chunkIds);
            for (final vec in vectors) {
              embeddingCount += 1;
              seenModelIds.add(vec.embeddingModelId);
              embeddingsSink.writeln(
                jsonEncode({
                  'chunkId': vec.chunkId,
                  'embeddingModelId': vec.embeddingModelId,
                  'vectorBase64': base64Encode(vec.vectorData),
                  'vectorDimensions': vec.vectorDimensions,
                  'quantization': vec.quantization.storageKey,
                  'vectorScale': vec.vectorScale,
                  'createdAtMs': vec.createdAt.toUtc().millisecondsSinceEpoch,
                }),
              );
            }
          }
        }
        await docsSink.flush();
        await chunksSink.flush();
        await embeddingsSink.flush();
      } finally {
        await docsSink.close();
        await chunksSink.close();
        await embeddingsSink.close();
      }

      final modelMetas = <IndexBundleModelMeta>[];
      for (final modelId in seenModelIds) {
        final asset = await _modelRepository.getModelById(modelId);
        modelMetas.add(
          IndexBundleModelMeta(
            id: modelId,
            name: asset?.name ?? modelId,
            architecture: asset?.modelArchitecture,
            dimensions: asset?.embeddingDimensions,
            quantization: asset?.quantization,
            checksum: asset?.checksum,
          ),
        );
      }

      final manifest = IndexBundleManifest(
        exportedAt: DateTime.now().toUtc(),
        sourcePlatform: sourcePlatform,
        folder: IndexBundleFolderMeta(
          displayName: folder.displayName,
          exclusions: [for (final ex in exclusions) FolderExclusionBackup(pattern: ex.pattern, isDirectory: ex.isDirectory)],
          documentCount: indexedDocs.length,
          chunkCount: chunkCount,
          embeddingCount: embeddingCount,
        ),
        embeddingModels: modelMetas,
      );
      await manifestFile.writeAsString(manifest.toPrettyJson(), encoding: utf8);

      await destinationZip.parent.create(recursive: true);
      final rustAnalytics = _rustEngine?.analytics;
      if (rustAnalytics != null) {
        try {
          rustAnalytics.packIndexBundle(stagingDir: stagingDir.path, destZipPath: destinationZip.path);
          return manifest;
        } on RustFfiException catch (e) {
          throw UserFacingException(e.message);
        }
      }
      final encoder = ZipFileEncoder();
      encoder.create(destinationZip.path);
      await encoder.addFile(manifestFile, 'manifest.json');
      await encoder.addFile(docsFile, 'documents.jsonl');
      await encoder.addFile(chunksFile, 'chunks.jsonl');
      await encoder.addFile(embeddingsFile, 'embeddings.jsonl');
      await encoder.close();

      return manifest;
    } finally {
      if (await stagingDir.exists()) {
        await stagingDir.delete(recursive: true);
      }
    }
  }

  /// Validates archive structure and reads [IndexBundleManifest] + missing-model hints.
  Future<IndexBundleInspectResult> inspectBundleFile(File bundleFile) async {
    final rustAnalytics = _rustEngine?.analytics;
    if (rustAnalytics != null) {
      try {
        final inspected = rustAnalytics.inspectIndexBundle(bundleFile.path, maxArchiveBytes: maxArchiveBytes);
        final manifest = IndexBundleManifest.parseJsonString(inspected.manifestJson);
        final modelMap = await _resolveModelMapping(manifest.embeddingModels);
        return IndexBundleInspectResult(
          manifest: manifest,
          archiveSizeBytes: inspected.archiveSizeBytes,
          missingEmbeddingModelNames: modelMap.missingModelNames,
        );
      } on RustFfiException catch (e) {
        throw UserFacingException(e.message);
      }
    }

    if (!await bundleFile.exists()) {
      throw const UserFacingException('Selected bundle file does not exist.');
    }
    final size = await bundleFile.length();
    if (size > maxArchiveBytes) {
      throw const UserFacingException('Index bundle exceeds the 512 MB safety limit.');
    }

    final inputStream = InputFileStream(bundleFile.path);
    try {
      final archive = ZipDecoder().decodeStream(inputStream);
      ArchiveFile? manifestEntry;
      final seenEntries = <String>{};
      for (final entry in archive.files) {
        if (!entry.isFile) continue;
        final normalized = _validateEntryName(entry.name);
        seenEntries.add(normalized);
        if (normalized == 'manifest.json') {
          manifestEntry = entry;
        }
      }
      if (manifestEntry == null || !seenEntries.containsAll(_allowedEntries)) {
        throw const UserFacingException('Archive is incomplete or missing required FolioAgent index bundle files.');
      }

      final manifestJson = utf8.decode(manifestEntry.readBytes() ?? const []);
      final manifest = IndexBundleManifest.parseJsonString(manifestJson);
      final modelMap = await _resolveModelMapping(manifest.embeddingModels);

      return IndexBundleInspectResult(manifest: manifest, archiveSizeBytes: size, missingEmbeddingModelNames: modelMap.missingModelNames);
    } finally {
      await inputStream.close();
    }
  }

  /// Imports [bundleFile] into [targetFolder] after strictly verifying that every
  /// indexed document exists locally in [targetFolder] with matching content hash.
  Future<IndexBundleImportResult> importBundleToFolder({required File bundleFile, required PickedFolder targetFolder}) async {
    final accessStatus = await _fileSystem.checkFolderAccess(targetFolder.locator);
    if (accessStatus != FolderAccessStatus.accessible) {
      throw UserFacingException('Selected folder "${targetFolder.displayName}" cannot be read ($accessStatus).');
    }

    final size = await bundleFile.length();
    if (size > maxArchiveBytes) {
      throw const UserFacingException('Index bundle exceeds the 512 MB safety limit.');
    }

    final extractDir = await createAppTempDirectory('folio_index_import_');
    final rustAnalytics = _rustEngine?.analytics;
    InputFileStream? inputStream;
    try {
      final extracted = <String, File>{};
      if (rustAnalytics != null) {
        try {
          rustAnalytics.extractIndexBundle(zipPath: bundleFile.path, destDir: extractDir.path, maxArchiveBytes: maxArchiveBytes);
          for (final name in _allowedEntries) {
            extracted[name] = File(p.join(extractDir.path, name));
          }
        } on RustFfiException catch (e) {
          throw UserFacingException(e.message);
        }
      } else {
        inputStream = InputFileStream(bundleFile.path);
        final archive = ZipDecoder().decodeStream(inputStream);
        for (final entry in archive.files) {
          if (!entry.isFile) continue;
          final normalized = _validateEntryName(entry.name);
          final outFile = File(p.join(extractDir.path, normalized));
          final outStream = OutputFileStream(outFile.path);
          try {
            entry.writeContent(outStream);
          } finally {
            await outStream.close();
          }
          extracted[normalized] = outFile;
        }
      }

      if (!extracted.keys.toSet().containsAll(_allowedEntries)) {
        throw const UserFacingException('Archive is missing required FolioAgent index bundle files.');
      }

      final manifest = IndexBundleManifest.parseJsonString(await extracted['manifest.json']!.readAsString(encoding: utf8));
      final bundleDocs = await _readBundleDocuments(extracted['documents.jsonl']!);
      if (bundleDocs.isEmpty) {
        throw const UserFacingException('This index bundle does not contain any indexed documents.');
      }

      final exclusions = [
        for (final ex in manifest.folder.exclusions)
          FolderExclusion(
            id: _uuid.v4(),
            folderId: 'verify',
            pattern: ex.pattern,
            isDirectory: ex.isDirectory,
            createdAt: DateTime.now().toUtc(),
          ),
      ];
      final localFiles = await _fileSystem.listFilesRecursively(targetFolder.locator, exclusions: exclusions).toList();
      final byExactRelPath = <String, FileEntryMetadata>{};
      final byLowerRelPath = <String, List<FileEntryMetadata>>{};
      for (final entry in localFiles) {
        final norm = ExclusionMatcher.normalizeRelativePath(entry.relativePath);
        byExactRelPath[norm] = entry;
        byLowerRelPath.putIfAbsent(norm.toLowerCase(), () => []).add(entry);
      }

      final matchedByOldDocId = <String, ({_BundleDoc doc, FileEntryMetadata local})>{};
      final missingPaths = <String>[];
      final mismatchedPaths = <String>[];
      final pendingNativeVerify = <({_BundleDoc doc, FileEntryMetadata local})>[];

      for (final doc in bundleDocs) {
        var matched = byExactRelPath[doc.relativePath];
        if (matched == null) {
          final lowerMatches = byLowerRelPath[doc.relativePath.toLowerCase()];
          if (lowerMatches != null && lowerMatches.length == 1) {
            matched = lowerMatches.first;
          }
        }
        if (matched == null) {
          missingPaths.add(doc.relativePath);
          continue;
        }
        if (doc.fileSize > 0 && matched.fileSize > 0 && matched.fileSize != doc.fileSize) {
          mismatchedPaths.add(doc.relativePath);
          continue;
        }
        if (rustAnalytics != null && matched.locator.isNativePath && File(matched.locator.rawValue).existsSync()) {
          pendingNativeVerify.add((doc: doc, local: matched));
          continue;
        }
        if (doc.contentHash != null && doc.contentHash!.isNotEmpty) {
          final localHash = await _computeFileSha256(matched.locator);
          if (localHash.toLowerCase() != doc.contentHash!.toLowerCase()) {
            mismatchedPaths.add(doc.relativePath);
            continue;
          }
        }
        matchedByOldDocId[doc.id] = (doc: doc, local: matched);
      }

      if (pendingNativeVerify.isNotEmpty && rustAnalytics != null) {
        final verifyRes = rustAnalytics.verifyBundleFiles([
          for (final item in pendingNativeVerify)
            {
              'relativePath': item.doc.relativePath,
              'nativePath': item.local.locator.rawValue,
              'expectedSize': item.doc.fileSize,
              'expectedSha256': ?item.doc.contentHash,
            },
        ]);
        final missingSet = verifyRes.missingPaths.toSet();
        final mismatchSet = verifyRes.mismatchedPaths.toSet();
        missingPaths.addAll(verifyRes.missingPaths);
        mismatchedPaths.addAll(verifyRes.mismatchedPaths);
        for (final item in pendingNativeVerify) {
          if (!missingSet.contains(item.doc.relativePath) && !mismatchSet.contains(item.doc.relativePath)) {
            matchedByOldDocId[item.doc.id] = item;
          }
        }
      }

      if (missingPaths.isNotEmpty || mismatchedPaths.isNotEmpty) {
        final samples = <String>[...missingPaths, ...mismatchedPaths].take(3).join(', ');
        throw UserFacingException(
          'Selected folder "${targetFolder.displayName}" does not have matching files for this bundle '
          '(${missingPaths.length} missing, ${mismatchedPaths.length} modified/mismatched'
          '${samples.isNotEmpty ? ', e.g. $samples' : ''}). '
          'Copy the matching documents folder onto this device first and select it.',
        );
      }

      final modelResolution = await _resolveModelMapping(manifest.embeddingModels);

      var folder = await _folderRepository.getFolderByLocator(targetFolder.locator);
      if (folder == null) {
        folder = await _folderRepository.addFolder(displayName: targetFolder.displayName, locator: targetFolder.locator);
      } else if (!folder.enabled) {
        await _folderRepository.setFolderEnabled(folder.id, enabled: true);
      }
      final existingExclusions = await _folderRepository.getExclusions(folder.id);
      final existingPatterns = {for (final ex in existingExclusions) '${ex.isDirectory}:${ex.pattern}'};
      for (final ex in manifest.folder.exclusions) {
        final key = '${ex.isDirectory}:${ex.pattern}';
        if (!existingPatterns.contains(key)) {
          await _folderRepository.addExclusion(folderId: folder.id, pattern: ex.pattern, isDirectory: ex.isDirectory);
        }
      }

      final oldDocIdToNew = <String, String>{};
      final docsToUpsert = <IndexedDocument>[];
      for (final entry in matchedByOldDocId.entries) {
        final existingDoc = await _documentRepository.getDocumentByLocator(entry.value.local.locator);
        final newDocId = existingDoc?.id ?? _uuid.v4();
        oldDocIdToNew[entry.key] = newDocId;
        final bDoc = entry.value.doc;
        final local = entry.value.local;
        docsToUpsert.add(
          IndexedDocument(
            id: newDocId,
            folderId: folder.id,
            locator: local.locator,
            relativePath: local.relativePath,
            fileName: local.fileName,
            mimeType: local.mimeType.isNotEmpty ? local.mimeType : bDoc.mimeType,
            fileSize: local.fileSize > 0 ? local.fileSize : bDoc.fileSize,
            lastModified: local.lastModified,
            contentHash: bDoc.contentHash,
            extractionStatus: ExtractionStatus.indexed,
            lastIndexedAt: bDoc.lastIndexedAt ?? DateTime.now().toUtc(),
          ),
        );
      }
      await _documentRepository.upsertDocuments(docsToUpsert);

      final chunksByNewDocId = <String, List<DocumentChunk>>{};
      final oldChunkIdToNew = <String, String>{};
      var chunksImported = 0;

      await for (final line in extracted['chunks.jsonl']!.openRead().transform(utf8.decoder).transform(const LineSplitter())) {
        if (line.trim().isEmpty) continue;
        final map = jsonDecode(line) as Map<String, dynamic>;
        final oldDocId = map['documentId'] as String?;
        final newDocId = oldDocId != null ? oldDocIdToNew[oldDocId] : null;
        final oldChunkId = map['id'] as String?;
        if (newDocId == null || oldChunkId == null) continue;
        final newChunkId = _uuid.v4();
        oldChunkIdToNew[oldChunkId] = newChunkId;
        chunksImported += 1;
        chunksByNewDocId
            .putIfAbsent(newDocId, () => [])
            .add(
              DocumentChunk(
                id: newChunkId,
                documentId: newDocId,
                chunkIndex: (map['chunkIndex'] as num).toInt(),
                extractedText: map['extractedText'] as String,
                pageNumber: (map['pageNumber'] as num?)?.toInt(),
                heading: map['heading'] as String?,
                startOffset: (map['startOffset'] as num?)?.toInt(),
                endOffset: (map['endOffset'] as num?)?.toInt(),
                locationMetadata: map['locationMetadata'] as String?,
              ),
            );
      }

      for (final entry in chunksByNewDocId.entries) {
        await _documentRepository.replaceDocumentChunks(entry.key, entry.value);
      }

      final embeddingBatch = <DocumentEmbeddingRecord>[];
      var embeddingsImported = 0;
      final affectedModelIds = <String>{};

      await for (final line in extracted['embeddings.jsonl']!.openRead().transform(utf8.decoder).transform(const LineSplitter())) {
        if (line.trim().isEmpty) continue;
        final map = jsonDecode(line) as Map<String, dynamic>;
        final oldChunkId = map['chunkId'] as String?;
        final newChunkId = oldChunkId != null ? oldChunkIdToNew[oldChunkId] : null;
        final rawModelId = map['embeddingModelId'] as String?;
        final vectorBase64 = map['vectorBase64'] as String?;
        if (newChunkId == null || rawModelId == null || vectorBase64 == null) continue;

        final targetModelId = modelResolution.modelIdMap[rawModelId] ?? rawModelId;
        affectedModelIds.add(targetModelId);
        embeddingsImported += 1;
        embeddingBatch.add(
          DocumentEmbeddingRecord(
            id: _uuid.v4(),
            chunkId: newChunkId,
            embeddingModelId: targetModelId,
            vectorData: base64Decode(vectorBase64),
            vectorDimensions: (map['vectorDimensions'] as num).toInt(),
            quantization: VectorQuantization.fromStorageKey(map['quantization'] as String?),
            vectorScale: (map['vectorScale'] as num?)?.toDouble() ?? 1.0,
            createdAt: DateTime.fromMillisecondsSinceEpoch(
              (map['createdAtMs'] as num?)?.toInt() ?? DateTime.now().toUtc().millisecondsSinceEpoch,
              isUtc: true,
            ),
          ),
        );
        if (embeddingBatch.length >= 200) {
          await _embeddingRepository.upsertEmbeddings(List<DocumentEmbeddingRecord>.of(embeddingBatch));
          embeddingBatch.clear();
        }
      }
      if (embeddingBatch.isNotEmpty) {
        await _embeddingRepository.upsertEmbeddings(embeddingBatch);
      }

      await _folderRepository.updateLastScannedAt(folder.id, DateTime.now().toUtc());
      for (final modelId in affectedModelIds) {
        await _vectorIndex?.invalidateModel(modelId);
      }

      return IndexBundleImportResult(
        folder: folder,
        documentsImported: docsToUpsert.length,
        chunksImported: chunksImported,
        embeddingsImported: embeddingsImported,
        missingEmbeddingModelNames: modelResolution.missingModelNames,
      );
    } finally {
      await inputStream?.close();
      if (await extractDir.exists()) {
        await extractDir.delete(recursive: true);
      }
    }
  }

  static String _validateEntryName(String rawName) {
    final normalized = rawName.replaceAll('\\', '/');
    if (normalized.startsWith('/') || normalized.contains('..') || !_allowedEntries.contains(normalized)) {
      throw UserFacingException('Index bundle contains unexpected or unsafe entry: "$rawName".');
    }
    return normalized;
  }

  Future<List<_BundleDoc>> _readBundleDocuments(File docsFile) async {
    final docs = <_BundleDoc>[];
    await for (final line in docsFile.openRead().transform(utf8.decoder).transform(const LineSplitter())) {
      if (line.trim().isEmpty) continue;
      final map = jsonDecode(line) as Map<String, dynamic>;
      final id = map['id'] as String?;
      final rel = map['relativePath'] as String?;
      if (id == null || rel == null) continue;
      final lastIndexedMs = (map['lastIndexedAtMs'] as num?)?.toInt();
      docs.add(
        _BundleDoc(
          id: id,
          relativePath: ExclusionMatcher.normalizeRelativePath(rel),
          mimeType: (map['mimeType'] as String?) ?? 'application/octet-stream',
          fileSize: (map['fileSize'] as num?)?.toInt() ?? 0,
          contentHash: map['contentHash'] as String?,
          lastIndexedAt: lastIndexedMs != null ? DateTime.fromMillisecondsSinceEpoch(lastIndexedMs, isUtc: true) : null,
        ),
      );
    }
    return docs;
  }

  Future<String> _computeFileSha256(DocumentLocator locator) async {
    final fs = _fileSystem;
    if (locator.isAndroidSaf && fs is AndroidSafFileSystemAdapter) {
      final nativeHash = await fs.computeSha256(locator);
      if (nativeHash != null && nativeHash.isNotEmpty) {
        return nativeHash;
      }
    }
    final sink = _DigestCaptureSink();
    final hasher = sha256.startChunkedConversion(sink);
    await for (final chunk in fs.openReadStream(locator)) {
      hasher.add(chunk);
    }
    hasher.close();
    return sink.digest.toString().toLowerCase();
  }

  Future<({Map<String, String> modelIdMap, List<String> missingModelNames})> _resolveModelMapping(
    List<IndexBundleModelMeta> bundleModels,
  ) async {
    final installed = await _modelRepository.getModels(role: ModelRole.embedding);
    final byId = {for (final a in installed) a.id: a};
    final byChecksum = {
      for (final a in installed)
        if (a.checksum != null && a.checksum!.trim().isNotEmpty) a.checksum!.trim().toLowerCase(): a,
    };

    final idMap = <String, String>{};
    final missing = <String>[];
    for (final m in bundleModels) {
      if (byId.containsKey(m.id)) {
        idMap[m.id] = m.id;
        continue;
      }
      final cs = m.checksum?.trim().toLowerCase();
      if (cs != null && cs.isNotEmpty && byChecksum.containsKey(cs)) {
        idMap[m.id] = byChecksum[cs]!.id;
        continue;
      }
      idMap[m.id] = m.id;
      missing.add(m.name);
    }
    return (modelIdMap: idMap, missingModelNames: missing);
  }
}

class _BundleDoc {
  final String id;
  final String relativePath;
  final String mimeType;
  final int fileSize;
  final String? contentHash;
  final DateTime? lastIndexedAt;

  const _BundleDoc({
    required this.id,
    required this.relativePath,
    required this.mimeType,
    required this.fileSize,
    this.contentHash,
    this.lastIndexedAt,
  });
}

class _DigestCaptureSink implements Sink<Digest> {
  late Digest digest;

  @override
  void add(Digest data) => digest = data;

  @override
  void close() {}
}
