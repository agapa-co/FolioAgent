import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_embedding_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/data/repositories/drift_model_repository.dart';
import 'package:folio_agent/data/repositories/drift_reading_state_repository.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/i_file_system_adapter.dart';
import 'package:folio_agent/domain/search/entities/document_embedding.dart';
import 'package:folio_agent/services/indexing/folder_discovery_service.dart';
import 'package:folio_agent/services/indexing/document_removal_service.dart';
import 'package:folio_agent/services/indexing/embedding_queue_service.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';
import 'package:folio_agent/services/search/vector/in_memory_vector_index.dart';
import 'package:folio_agent/services/search/vector/vector_quantizer.dart';
import 'package:path/path.dart' as p;

class _FailingDeleter implements IFileDeleter {
  @override
  Future<void> deleteFile(DocumentLocator documentLocator) async {
    throw StorageAccessException('Write permission required', locator: documentLocator.rawValue, writePermissionRequired: true);
  }
}

void main() {
  late FolioDatabase db;
  late DriftFolderRepository folderRepo;
  late DriftDocumentRepository docRepo;
  late DriftEmbeddingRepository embRepo;
  late DriftModelRepository modelRepo;
  late DriftReadingStateRepository readingRepo;
  late InMemoryVectorIndex vectorIndex;
  late EmbeddingQueueService embeddingQueue;
  late Directory tempDir;

  setUp(() async {
    db = FolioDatabase.inMemory();
    folderRepo = DriftFolderRepository(db);
    docRepo = DriftDocumentRepository(db);
    embRepo = DriftEmbeddingRepository(db);
    modelRepo = DriftModelRepository(db);
    readingRepo = DriftReadingStateRepository(db);
    vectorIndex = InMemoryVectorIndex(embeddingRepository: embRepo);
    embeddingQueue = EmbeddingQueueService(embeddingRepository: embRepo, vectorIndex: vectorIndex);
    tempDir = await Directory.systemTemp.createTemp('folio_dup_cleanup_');
  });

  tearDown(() async {
    await embeddingQueue.dispose();
    await vectorIndex.clear();
    await db.close();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Future<({IndexedFolder folder, IndexedDocument rootDoc, IndexedDocument nestedDoc, String modelId})> seedFixture() async {
    final rootFile = File(p.join(tempDir.path, 'report.txt'));
    await rootFile.writeAsString('Confidential quarterly revenue analysis alpha beta gamma.');
    final nestedDir = Directory(p.join(tempDir.path, 'archive'));
    await nestedDir.create(recursive: true);
    final nestedFile = File(p.join(nestedDir.path, 'report.txt'));
    await nestedFile.writeAsString('Confidential quarterly revenue analysis alpha beta gamma.');

    final folder = await folderRepo.addFolder(displayName: 'Workspace', locator: DocumentLocator.nativePath(tempDir.path));
    final rootDoc = IndexedDocument(
      id: 'doc_root',
      folderId: folder.id,
      locator: DocumentLocator.nativePath(rootFile.path),
      relativePath: 'report.txt',
      fileName: 'report.txt',
      mimeType: 'text/plain',
      fileSize: await rootFile.length(),
      lastModified: DateTime.utc(2026, 6, 1),
      contentHash: 'hash_same',
      extractionStatus: ExtractionStatus.indexed,
      lastIndexedAt: DateTime.utc(2026, 6, 1),
    );
    final nestedDoc = IndexedDocument(
      id: 'doc_nested',
      folderId: folder.id,
      locator: DocumentLocator.nativePath(nestedFile.path),
      relativePath: 'archive/report.txt',
      fileName: 'report.txt',
      mimeType: 'text/plain',
      fileSize: await nestedFile.length(),
      lastModified: DateTime.utc(2026, 6, 2),
      contentHash: 'hash_same',
      extractionStatus: ExtractionStatus.indexed,
      lastIndexedAt: DateTime.utc(2026, 6, 2),
    );
    await docRepo.upsertDocuments([rootDoc, nestedDoc]);

    await docRepo.replaceDocumentChunks(rootDoc.id, [
      const DocumentChunk(
        id: 'chunk_root_0',
        documentId: 'doc_root',
        chunkIndex: 0,
        extractedText: 'Confidential quarterly revenue analysis alpha beta gamma.',
      ),
    ]);
    await docRepo.replaceDocumentChunks(nestedDoc.id, [
      const DocumentChunk(
        id: 'chunk_nested_0',
        documentId: 'doc_nested',
        chunkIndex: 0,
        extractedText: 'Confidential quarterly revenue analysis alpha beta gamma.',
      ),
    ]);

    await readingRepo.saveReadingState(DocumentReadingState(documentId: rootDoc.id, pageNumber: 2, updatedAt: DateTime.utc(2026, 6, 1)));

    final embModel = ModelAsset(
      id: 'emb_1',
      name: 'E5',
      role: ModelRole.embedding,
      format: ModelFormat.onnx,
      modelPath: '/models/e5.onnx',
      modelSize: 100,
      modelArchitecture: 'e5',
      embeddingDimensions: 4,
      installedAt: DateTime.utc(2026),
    );
    await modelRepo.upsertModel(embModel);

    final qVec = VectorQuantizer.encodeInt8(VectorQuantizer.l2Normalize(Float32List.fromList([1.0, 0.0, 0.0, 0.0])));
    await embRepo.upsertEmbeddings([
      DocumentEmbeddingRecord(
        id: 'emb_root',
        chunkId: 'chunk_root_0',
        embeddingModelId: embModel.id,
        vectorData: qVec.bytes,
        vectorDimensions: 4,
        vectorScale: qVec.scale,
        createdAt: DateTime.utc(2026),
      ),
      DocumentEmbeddingRecord(
        id: 'emb_nested',
        chunkId: 'chunk_nested_0',
        embeddingModelId: embModel.id,
        vectorData: qVec.bytes,
        vectorDimensions: 4,
        vectorScale: qVec.scale,
        createdAt: DateTime.utc(2026),
      ),
    ]);

    // Warm the live RAM vector index so we prove stale vectors are evicted immediately!
    await vectorIndex.warmModel(embModel.id);
    expect(vectorIndex.cachedCountForModel(embModel.id), 2);

    return (folder: folder, rootDoc: rootDoc, nestedDoc: nestedDoc, modelId: embModel.id);
  }

  test('deleteFromDevice deletes physical file and purges SQLite, FTS5, embeddings, reading states, and live VectorIndex', () async {
    final fx = await seedFixture();
    const fs = DesktopFileSystemAdapter();
    final removalService = DocumentRemovalService(
      documentRepository: docRepo,
      folderRepository: folderRepo,
      fileDeleter: fs,
      vectorIndex: vectorIndex,
      embeddingQueue: embeddingQueue,
    );

    await removalService.deleteFromDevice(fx.rootDoc);

    // 1. Physical file removed from disk; sibling copy untouched.
    expect(await File(fx.rootDoc.locator.rawValue).exists(), isFalse);
    expect(await File(fx.nestedDoc.locator.rawValue).exists(), isTrue);

    // 2. DB row, chunks, reading state, and embeddings removed.
    expect(await docRepo.getDocumentById(fx.rootDoc.id), isNull);
    expect(await docRepo.getDocumentChunks(fx.rootDoc.id), isEmpty);
    expect(await readingRepo.getReadingState(fx.rootDoc.id), isNull);

    // 3. FTS5 virtual table no longer returns the deleted document.
    final ftsHits = await db.chunksDao.searchFtsJoined('quarterly', limit: 10);
    expect(ftsHits.map((h) => h.documentId), [fx.nestedDoc.id]);

    // 4. SQLite embeddings + live InMemoryVectorIndex evicted cleanly!
    expect(vectorIndex.cachedCountForModel(fx.modelId), 1);
    final vecHits = await vectorIndex.search(
      queryVector: Float32List.fromList([1.0, 0.0, 0.0, 0.0]),
      embeddingModelId: fx.modelId,
      topK: 10,
    );
    expect(vecHits.map((h) => h.documentId), [fx.nestedDoc.id]);
  });

  test('deleteFromDevice leaves DB and vector index untouched when physical deletion fails', () async {
    final fx = await seedFixture();
    final removalService = DocumentRemovalService(
      documentRepository: docRepo,
      folderRepository: folderRepo,
      fileDeleter: _FailingDeleter(),
      vectorIndex: vectorIndex,
      embeddingQueue: embeddingQueue,
    );

    await expectLater(
      removalService.deleteFromDevice(fx.rootDoc),
      throwsA(isA<StorageAccessException>().having((e) => e.writePermissionRequired, 'writePermissionRequired', isTrue)),
    );

    expect(await File(fx.rootDoc.locator.rawValue).exists(), isTrue);
    expect(await docRepo.getDocumentById(fx.rootDoc.id), isNotNull);
    expect(vectorIndex.cachedCountForModel(fx.modelId), 2);
  });

  test('excludeFromIndex keeps file on disk, purges index/FTS5/vectors, and rescans skip ONLY the exact excluded file', () async {
    final fx = await seedFixture();
    const fs = DesktopFileSystemAdapter();
    final removalService = DocumentRemovalService(
      documentRepository: docRepo,
      folderRepository: folderRepo,
      fileDeleter: fs,
      vectorIndex: vectorIndex,
      embeddingQueue: embeddingQueue,
    );

    await removalService.excludeFromIndex(fx.rootDoc);

    // 1. Original file stays completely intact on disk!
    expect(await File(fx.rootDoc.locator.rawValue).exists(), isTrue);

    // 2. Removed from DB, FTS5, and live VectorIndex immediately.
    expect(await docRepo.getDocumentById(fx.rootDoc.id), isNull);
    expect(vectorIndex.cachedCountForModel(fx.modelId), 1);
    final ftsHits = await db.chunksDao.searchFtsJoined('quarterly', limit: 10);
    expect(ftsHits.map((h) => h.documentId), [fx.nestedDoc.id]);

    // 3. Exact root-anchored exclusion rule persisted -> rescan skips root report.txt while KEEPING archive/report.txt!
    final refreshedFolder = await folderRepo.getFolderById(fx.folder.id);
    expect(refreshedFolder!.exclusions.map((e) => e.pattern), contains('/report.txt'));

    final discovery = FolderDiscoveryService(folderRepository: folderRepo, documentRepository: docRepo, fileSystem: fs);
    await discovery.scanFolder(fx.folder.id);

    final docsAfterScan = await docRepo.getDocumentsByFolder(fx.folder.id);
    expect(docsAfterScan.map((d) => d.relativePath), ['archive/report.txt']);
  });
}
