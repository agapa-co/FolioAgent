import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_embedding_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/data/repositories/drift_model_repository.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/services/backup/index_bundle_service.dart';
import 'package:folio_agent/services/search/keyword/fts_keyword_search_engine.dart';
import 'package:folio_agent/services/search/vector/in_memory_vector_index.dart';

class _MapFs implements IFileSystemAdapter {
  final Map<String, List<FileEntryMetadata>> entriesByTree;
  final Map<String, Uint8List> bytesByLocator;

  _MapFs({required this.entriesByTree, required this.bytesByLocator});

  @override
  Future<FolderAccessStatus> checkFolderAccess(DocumentLocator folderLocator) async => FolderAccessStatus.accessible;

  @override
  Future<FileAvailabilityStatus> checkFileAvailability(DocumentLocator documentLocator) async =>
      bytesByLocator.containsKey(documentLocator.rawValue) ? FileAvailabilityStatus.accessible : FileAvailabilityStatus.missing;

  @override
  Future<void> releaseFolderPermission(DocumentLocator folderLocator) async {}

  @override
  Stream<FileEntryMetadata> listFilesRecursively(DocumentLocator folderLocator, {List<FolderExclusion> exclusions = const []}) async* {
    final matcher = ExclusionMatcher(exclusions);
    for (final entry in entriesByTree[folderLocator.rawValue] ?? const <FileEntryMetadata>[]) {
      if (!matcher.isExcluded(entry.relativePath)) {
        yield entry;
      }
    }
  }

  @override
  Future<FileEntryMetadata?> getFileMetadata(DocumentLocator documentLocator) async => null;

  @override
  Stream<List<int>> openReadStream(DocumentLocator documentLocator) async* {
    final payload = bytesByLocator[documentLocator.rawValue];
    if (payload != null) yield payload;
  }
}

Uint8List _encodeFloat32(List<double> values) {
  final data = Float32List.fromList(values);
  return Uint8List.sublistView(data);
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('folio_index_bundle_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('exports folder index & embeddings on Windows and imports onto Android SAF folder with search ready', () async {
    final sourceDb = FolioDatabase.inMemory();
    addTearDown(sourceDb.close);
    final srcFolders = DriftFolderRepository(sourceDb);
    final srcDocs = DriftDocumentRepository(sourceDb);
    final srcEmbeddings = DriftEmbeddingRepository(sourceDb);
    final srcModels = DriftModelRepository(sourceDb);

    final notesBytes = Uint8List.fromList(utf8.encode('TLS 1.3 handshake specification for offline agents.'));
    final notesHash = sha256.convert(notesBytes).toString();
    final readmeBytes = Uint8List.fromList(utf8.encode('Architecture guide for embedded vector search.'));
    final readmeHash = sha256.convert(readmeBytes).toString();

    final srcModel = ModelAsset(
      id: 'local_embedding_win123',
      name: 'Multilingual E5 Small',
      role: ModelRole.embedding,
      format: ModelFormat.onnx,
      modelPath: '/win/models/e5.onnx',
      modelSize: 1024,
      modelArchitecture: 'xlm-roberta',
      quantization: 'INT8',
      checksum: 'deadbeef00112233445566778899aabbccddeeff00112233445566778899aabb',
      embeddingDimensions: 4,
      installedAt: DateTime.utc(2026, 8, 1),
    );
    await srcModels.upsertModel(srcModel);

    final winFolder = await srcFolders.addFolder(
      displayName: 'Project Docs',
      locator: DocumentLocator.nativePath(r'C:\Users\Alice\ProjectDocs'),
    );
    await srcFolders.addExclusion(folderId: winFolder.id, pattern: '*.tmp');

    await srcDocs.upsertDocuments([
      IndexedDocument(
        id: 'win-doc-1',
        folderId: winFolder.id,
        locator: DocumentLocator.nativePath(r'C:\Users\Alice\ProjectDocs\sub\notes.md'),
        relativePath: 'sub/notes.md',
        fileName: 'notes.md',
        mimeType: 'text/markdown',
        fileSize: notesBytes.length,
        lastModified: DateTime.utc(2026, 8, 1),
        contentHash: notesHash,
        extractionStatus: ExtractionStatus.indexed,
        lastIndexedAt: DateTime.utc(2026, 8, 1),
      ),
      IndexedDocument(
        id: 'win-doc-2',
        folderId: winFolder.id,
        locator: DocumentLocator.nativePath(r'C:\Users\Alice\ProjectDocs\README.md'),
        relativePath: 'README.md',
        fileName: 'README.md',
        mimeType: 'text/markdown',
        fileSize: readmeBytes.length,
        lastModified: DateTime.utc(2026, 8, 1),
        contentHash: readmeHash,
        extractionStatus: ExtractionStatus.indexed,
        lastIndexedAt: DateTime.utc(2026, 8, 1),
      ),
    ]);

    await srcDocs.replaceDocumentChunks('win-doc-1', const [
      DocumentChunk(
        id: 'win-c1',
        documentId: 'win-doc-1',
        chunkIndex: 0,
        extractedText: 'TLS 1.3 handshake specification for offline agents.',
        heading: 'Security',
      ),
    ]);
    await srcDocs.replaceDocumentChunks('win-doc-2', const [
      DocumentChunk(
        id: 'win-c2',
        documentId: 'win-doc-2',
        chunkIndex: 0,
        extractedText: 'Architecture guide for embedded vector search.',
        heading: 'Overview',
      ),
    ]);

    await srcEmbeddings.upsertEmbeddings([
      DocumentEmbeddingRecord(
        id: 'win-e1',
        chunkId: 'win-c1',
        embeddingModelId: srcModel.id,
        vectorData: _encodeFloat32([1.0, 0.0, 0.0, 0.0]),
        vectorDimensions: 4,
        quantization: VectorQuantization.float32,
        vectorScale: 1.0,
        createdAt: DateTime.utc(2026, 8, 1),
      ),
      DocumentEmbeddingRecord(
        id: 'win-e2',
        chunkId: 'win-c2',
        embeddingModelId: srcModel.id,
        vectorData: _encodeFloat32([0.0, 1.0, 0.0, 0.0]),
        vectorDimensions: 4,
        quantization: VectorQuantization.float32,
        vectorScale: 1.0,
        createdAt: DateTime.utc(2026, 8, 1),
      ),
    ]);

    final exportBundleFile = File('${tempDir.path}/project_docs.zip');
    final sourceService = IndexBundleService(
      folderRepository: srcFolders,
      documentRepository: srcDocs,
      embeddingRepository: srcEmbeddings,
      modelRepository: srcModels,
      fileSystem: _MapFs(entriesByTree: const {}, bytesByLocator: const {}),
    );

    final manifest = await sourceService.exportFolderToZipFile(
      folderId: winFolder.id,
      destinationZip: exportBundleFile,
      sourcePlatform: 'windows',
    );
    expect(manifest.folder.documentCount, 2);
    expect(manifest.folder.chunkCount, 2);
    expect(manifest.folder.embeddingCount, 2);

    // Import onto Android target DB with matching SAF folder files & checksum-matched local model.
    final targetDb = FolioDatabase.inMemory();
    addTearDown(targetDb.close);
    final dstFolders = DriftFolderRepository(targetDb);
    final dstDocs = DriftDocumentRepository(targetDb);
    final dstEmbeddings = DriftEmbeddingRepository(targetDb);
    final dstModels = DriftModelRepository(targetDb);
    final dstVectorIndex = InMemoryVectorIndex(embeddingRepository: dstEmbeddings);

    const androidTreeUri = 'content://com.android.externalstorage.documents/tree/primary%3AProjectDocs';
    const androidNotesUri = '$androidTreeUri/document/primary%3AProjectDocs%2Fsub%2Fnotes.md';
    const androidReadmeUri = '$androidTreeUri/document/primary%3AProjectDocs%2FREADME.md';

    final androidFs = _MapFs(
      entriesByTree: {
        androidTreeUri: [
          FileEntryMetadata(
            locator: DocumentLocator.androidSafDocument(androidNotesUri, rootTreeUri: androidTreeUri),
            relativePath: 'sub/notes.md',
            fileName: 'notes.md',
            mimeType: 'text/markdown',
            fileSize: notesBytes.length,
            lastModified: DateTime.utc(2026, 8, 2),
          ),
          FileEntryMetadata(
            locator: DocumentLocator.androidSafDocument(androidReadmeUri, rootTreeUri: androidTreeUri),
            relativePath: 'README.md',
            fileName: 'README.md',
            mimeType: 'text/markdown',
            fileSize: readmeBytes.length,
            lastModified: DateTime.utc(2026, 8, 2),
          ),
        ],
      },
      bytesByLocator: {androidNotesUri: notesBytes, androidReadmeUri: readmeBytes},
    );

    final targetService = IndexBundleService(
      folderRepository: dstFolders,
      documentRepository: dstDocs,
      embeddingRepository: dstEmbeddings,
      modelRepository: dstModels,
      fileSystem: androidFs,
      vectorIndex: dstVectorIndex,
    );

    // Before installing matching model, inspect warns about missing model.
    final preInspect = await targetService.inspectBundleFile(exportBundleFile);
    expect(preInspect.missingEmbeddingModelNames, ['Multilingual E5 Small']);

    // Install model with matching SHA-256 checksum on Android (different local model ID!).
    final androidModel = ModelAsset(
      id: 'local_embedding_android999',
      name: 'Multilingual E5 Small',
      role: ModelRole.embedding,
      format: ModelFormat.onnx,
      modelPath: '/data/user/0/dev.agapa.folioagent/files/models/e5.onnx',
      modelSize: 1024,
      modelArchitecture: 'xlm-roberta',
      quantization: 'INT8',
      checksum: srcModel.checksum,
      embeddingDimensions: 4,
      installedAt: DateTime.utc(2026, 8, 2),
    );
    await dstModels.upsertModel(androidModel);

    final importResult = await targetService.importBundleToFolder(
      bundleFile: exportBundleFile,
      targetFolder: PickedFolder(locator: DocumentLocator.androidSafTree(androidTreeUri), displayName: 'ProjectDocs'),
    );

    expect(importResult.documentsImported, 2);
    expect(importResult.chunksImported, 2);
    expect(importResult.embeddingsImported, 2);
    expect(importResult.missingEmbeddingModelNames, isEmpty);

    // Documents on Android now point to Android SAF URIs!
    final importedDocs = await dstDocs.getDocumentsByFolder(importResult.folder.id);
    expect(importedDocs, hasLength(2));
    expect(importedDocs.every((d) => d.locator.isAndroidSaf), isTrue);

    // FTS5 search works immediately without re-parsing!
    final fts = FtsKeywordSearchEngine(chunksDao: targetDb.chunksDao);
    final ftsResult = await fts.search(const SearchQuery(rawText: 'handshake'));
    expect(ftsResult.hits.single.fileName, 'notes.md');

    // Vector search works immediately under Android's checksum-matched model ID without re-embedding!
    await dstVectorIndex.warmModel(androidModel.id);
    final vectorHits = await dstVectorIndex.search(
      queryVector: Float32List.fromList([0.99, 0.01, 0.0, 0.0]),
      embeddingModelId: androidModel.id,
    );
    expect(vectorHits, isNotEmpty);
    expect(vectorHits.first.similarity, greaterThan(0.9));
  });

  test('rejects import with clear error when target folder is missing files or hashes mismatch (commits zero rows)', () async {
    final sourceDb = FolioDatabase.inMemory();
    addTearDown(sourceDb.close);
    final srcFolders = DriftFolderRepository(sourceDb);
    final srcDocs = DriftDocumentRepository(sourceDb);
    final srcEmbeddings = DriftEmbeddingRepository(sourceDb);
    final srcModels = DriftModelRepository(sourceDb);

    final bytesA = Uint8List.fromList(utf8.encode('Original file content A'));
    final folder = await srcFolders.addFolder(displayName: 'Docs', locator: DocumentLocator.nativePath('/src/docs'));
    await srcDocs.upsertDocuments([
      IndexedDocument(
        id: 'd1',
        folderId: folder.id,
        locator: DocumentLocator.nativePath('/src/docs/a.txt'),
        relativePath: 'a.txt',
        fileName: 'a.txt',
        mimeType: 'text/plain',
        fileSize: bytesA.length,
        lastModified: DateTime.utc(2026, 8, 1),
        contentHash: sha256.convert(bytesA).toString(),
        extractionStatus: ExtractionStatus.indexed,
      ),
    ]);
    await srcDocs.replaceDocumentChunks('d1', const [
      DocumentChunk(id: 'c1', documentId: 'd1', chunkIndex: 0, extractedText: 'Original file content A'),
    ]);

    final bundleFile = File('${tempDir.path}/strict_check.zip');
    await IndexBundleService(
      folderRepository: srcFolders,
      documentRepository: srcDocs,
      embeddingRepository: srcEmbeddings,
      modelRepository: srcModels,
      fileSystem: _MapFs(entriesByTree: const {}, bytesByLocator: const {}),
    ).exportFolderToZipFile(folderId: folder.id, destinationZip: bundleFile, sourcePlatform: 'windows');

    // Case 1: Empty Android folder (file missing) -> throws UserFacingException, DB stays empty!
    final emptyTargetDb = FolioDatabase.inMemory();
    addTearDown(emptyTargetDb.close);
    const emptyTree = 'content://tree/empty';
    final emptyService = IndexBundleService(
      folderRepository: DriftFolderRepository(emptyTargetDb),
      documentRepository: DriftDocumentRepository(emptyTargetDb),
      embeddingRepository: DriftEmbeddingRepository(emptyTargetDb),
      modelRepository: DriftModelRepository(emptyTargetDb),
      fileSystem: _MapFs(entriesByTree: const {emptyTree: []}, bytesByLocator: const {}),
    );
    await expectLater(
      emptyService.importBundleToFolder(
        bundleFile: bundleFile,
        targetFolder: PickedFolder(locator: DocumentLocator.androidSafTree(emptyTree), displayName: 'Empty'),
      ),
      throwsA(isA<UserFacingException>().having((e) => e.message, 'message', contains('1 missing'))),
    );
    expect(await DriftFolderRepository(emptyTargetDb).getFolders(), isEmpty);

    // Case 2: File exists at a.txt but content was modified (different SHA-256) -> throws UserFacingException!
    final wrongBytes = Uint8List.fromList(utf8.encode('Tampered file content B'));
    const mismatchTree = 'content://tree/mismatch';
    const mismatchFile = '$mismatchTree/a.txt';
    final mismatchService = IndexBundleService(
      folderRepository: DriftFolderRepository(emptyTargetDb),
      documentRepository: DriftDocumentRepository(emptyTargetDb),
      embeddingRepository: DriftEmbeddingRepository(emptyTargetDb),
      modelRepository: DriftModelRepository(emptyTargetDb),
      fileSystem: _MapFs(
        entriesByTree: {
          mismatchTree: [
            FileEntryMetadata(
              locator: DocumentLocator.androidSafDocument(mismatchFile, rootTreeUri: mismatchTree),
              relativePath: 'a.txt',
              fileName: 'a.txt',
              mimeType: 'text/plain',
              fileSize: wrongBytes.length,
              lastModified: DateTime.utc(2026, 8, 2),
            ),
          ],
        },
        bytesByLocator: {mismatchFile: wrongBytes},
      ),
    );
    await expectLater(
      mismatchService.importBundleToFolder(
        bundleFile: bundleFile,
        targetFolder: PickedFolder(locator: DocumentLocator.androidSafTree(mismatchTree), displayName: 'Mismatch'),
      ),
      throwsA(isA<UserFacingException>().having((e) => e.message, 'message', contains('modified/mismatched'))),
    );
    expect(await DriftFolderRepository(emptyTargetDb).getFolders(), isEmpty);
  });

  test('rejects unsafe path traversal entries inside index bundle ZIP', () async {
    final evilZip = File('${tempDir.path}/evil.zip');
    final archive = Archive()..addFile(ArchiveFile.string('../evil.txt', 'bad'));
    await evilZip.writeAsBytes(ZipEncoder().encode(archive));

    final db = FolioDatabase.inMemory();
    addTearDown(db.close);
    final service = IndexBundleService(
      folderRepository: DriftFolderRepository(db),
      documentRepository: DriftDocumentRepository(db),
      embeddingRepository: DriftEmbeddingRepository(db),
      modelRepository: DriftModelRepository(db),
      fileSystem: _MapFs(entriesByTree: const {}, bytesByLocator: const {}),
    );

    await expectLater(
      service.inspectBundleFile(evilZip),
      throwsA(isA<UserFacingException>().having((e) => e.message, 'message', contains('unsafe entry'))),
    );
  });
}
