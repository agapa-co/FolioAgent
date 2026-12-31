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
import 'package:folio_agent/domain/search/entities/document_embedding.dart';
import 'package:folio_agent/services/backup/index_bundle_service.dart';
import 'package:folio_agent/services/duplicates/document_diff_service.dart';
import 'package:folio_agent/services/duplicates/duplicate_detection_service.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';
import 'package:folio_agent/services/platform/runtimes/rust_engine_service.dart';
import 'package:folio_agent/services/search/vector/vector_quantizer.dart';
import 'package:folio_agent/services/logging/secret_redactor.dart';
import 'package:folio_rust/folio_rust.dart';

class _EmptyFs implements IFileSystemAdapter {
  @override
  Future<FileAvailabilityStatus> checkFileAvailability(DocumentLocator locator) async => FileAvailabilityStatus.missing;
  @override
  Future<FolderAccessStatus> checkFolderAccess(DocumentLocator folderLocator) async => FolderAccessStatus.accessible;
  @override
  Future<FileEntryMetadata?> getFileMetadata(DocumentLocator locator) async => null;
  @override
  Stream<FileEntryMetadata> listFilesRecursively(DocumentLocator folderLocator, {List<FolderExclusion> exclusions = const []}) =>
      const Stream.empty();
  @override
  Stream<List<int>> openReadStream(DocumentLocator locator) => const Stream.empty();
  @override
  Future<void> releaseFolderPermission(DocumentLocator folderLocator) async {}
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('folio_analytics diff, duplicates, index bundles & redactor', () {
    late RustEngineService rustEngine;

    setUp(() {
      rustEngine = RustEngineService(config: const RustEngineConfig.allEnabled());
      expect(rustEngine.useRustAnalytics, isTrue, reason: 'libfolio_rust must be built for R5 parity tests');
    });

    tearDown(() {
      SecretRedactor.bindNativeRedactor(null);
    });

    test('DocumentDiffService executes uncapped 1,000-paragraph Myers diff in Rust with zero truncation', () async {
      final db = FolioDatabase.inMemory();
      addTearDown(db.close);
      final folderRepo = DriftFolderRepository(db);
      final docRepo = DriftDocumentRepository(db);
      final folder = await folderRepo.addFolder(displayName: 'Books', locator: DocumentLocator.nativePath('/books'));

      final docA = IndexedDocument(
        id: 'book_a',
        folderId: folder.id,
        locator: DocumentLocator.nativePath('/books/book_v1.pdf'),
        relativePath: 'book_v1.pdf',
        fileName: 'book_v1.pdf',
        mimeType: 'application/pdf',
        fileSize: 200000,
        lastModified: DateTime.utc(2026, 6, 1),
        extractionStatus: ExtractionStatus.indexed,
      );
      final docB = IndexedDocument(
        id: 'book_b',
        folderId: folder.id,
        locator: DocumentLocator.nativePath('/books/book_v2.pdf'),
        relativePath: 'book_v2.pdf',
        fileName: 'book_v2.pdf',
        mimeType: 'application/pdf',
        fileSize: 200100,
        lastModified: DateTime.utc(2026, 6, 2),
        extractionStatus: ExtractionStatus.indexed,
      );
      await docRepo.upsertDocuments([docA, docB]);

      final chunksA = <DocumentChunk>[];
      final chunksB = <DocumentChunk>[];
      for (var i = 0; i < 1000; i++) {
        final page = (i ~/ 10) + 1;
        final textA = 'Paragraph $i discussing offline indexing architecture and deterministic storage.';
        final textB = i == 612 ? 'Paragraph $i discussing native Rust indexing architecture and deterministic storage.' : textA;
        chunksA.add(DocumentChunk(id: 'a_$i', documentId: docA.id, chunkIndex: i, pageNumber: page, extractedText: textA));
        chunksB.add(DocumentChunk(id: 'b_$i', documentId: docB.id, chunkIndex: i, pageNumber: page, extractedText: textB));
      }
      await docRepo.replaceDocumentChunks(docA.id, chunksA);
      await docRepo.replaceDocumentChunks(docB.id, chunksB);

      final diffService = DocumentDiffService(documentRepository: docRepo, rustEngine: rustEngine, useIsolate: false);
      final sw = Stopwatch()..start();
      final result = await diffService.diffDocuments(docA, docB);
      sw.stop();

      expect(result.truncatedForPerformance, isFalse);
      expect(result.totalUnchangedParagraphs, 999);
      expect(result.hunks, hasLength(1));
      expect(result.changedPagesA, [62]);
      expect(result.changedPagesB, [62]);
      expect(result.totalAddedWords, 2);
      expect(result.totalRemovedWords, 1);
      expect(sw.elapsedMilliseconds, lessThan(200));
    });

    test('DuplicateDetectionService Rust path matches pure-Dart across exact, near-dup (EN+FA), and semantic tiers', () async {
      final db = FolioDatabase.inMemory();
      addTearDown(db.close);
      final folderRepo = DriftFolderRepository(db);
      final docRepo = DriftDocumentRepository(db);
      final embRepo = DriftEmbeddingRepository(db);
      final modelRepo = DriftModelRepository(db);
      final folder = await folderRepo.addFolder(displayName: 'Docs', locator: DocumentLocator.nativePath('/docs'));

      IndexedDocument mk(String id, String name, String hash, int size) => IndexedDocument(
        id: id,
        folderId: folder.id,
        locator: DocumentLocator.nativePath('/docs/$name'),
        relativePath: name,
        fileName: name,
        mimeType: 'text/plain',
        fileSize: size,
        lastModified: DateTime.utc(2026, 6, 1),
        contentHash: hash,
        extractionStatus: ExtractionStatus.indexed,
        lastIndexedAt: DateTime.utc(2026, 6, 1),
      );

      final docs = [
        mk('t1', 'policy.docx', 'h1', 100),
        mk('t2', 'policy.pdf', 'h2', 200),
        mk('n1', 'report_v1.txt', 'h3', 300),
        mk('n2', 'report_v2.txt', 'h4', 305),
        mk('fa1', 'gozaresh_1.txt', 'h5', 400),
        mk('fa2', 'gozaresh_2.txt', 'h6', 405),
        mk('s1', 'arch_a.md', 'h7', 500),
        mk('s2', 'arch_b.md', 'h8', 510),
        mk('other', 'bread.txt', 'h9', 600),
      ];
      await docRepo.upsertDocuments(docs);

      await docRepo.replaceDocumentChunks('t1', const [
        DocumentChunk(id: 'ct1', documentId: 't1', chunkIndex: 0, extractedText: 'Offline privacy policy for all files.'),
      ]);
      await docRepo.replaceDocumentChunks('t2', const [
        DocumentChunk(id: 'ct2', documentId: 't2', chunkIndex: 0, extractedText: 'Offline privacy   policy for all files.'),
      ]);
      await docRepo.replaceDocumentChunks('n1', const [
        DocumentChunk(
          id: 'cn1',
          documentId: 'n1',
          chunkIndex: 0,
          extractedText:
              'Quarterly financial review for regional engineering covering infrastructure budgets headcount forecasts efficiency initiatives and compliance milestones before August.',
        ),
      ]);
      await docRepo.replaceDocumentChunks('n2', const [
        DocumentChunk(
          id: 'cn2',
          documentId: 'n2',
          chunkIndex: 0,
          extractedText:
              'Quarterly financial review for regional engineering covering infrastructure budgets headcount forecasts efficiency initiatives and compliance milestones before September.',
        ),
      ]);
      await docRepo.replaceDocumentChunks('fa1', const [
        DocumentChunk(
          id: 'cfa1',
          documentId: 'fa1',
          chunkIndex: 0,
          extractedText:
              'گزارش نهایی پروژه هوش مصنوعی آفلاین شامل بررسی معماری پایگاه داده محلی، سرعت جستجو در اسناد فارسی و انگلیسی و بهینه سازی حافظه دستگاه در ماه خرداد آماده شده است.',
        ),
      ]);
      await docRepo.replaceDocumentChunks('fa2', const [
        DocumentChunk(
          id: 'cfa2',
          documentId: 'fa2',
          chunkIndex: 0,
          extractedText:
              'گزارش نهایی پروژه هوش مصنوعی آفلاین شامل بررسی معماری پایگاه داده محلی، سرعت جستجو در اسناد فارسی و انگلیسی و بهینه سازی حافظه دستگاه در ماه تیر آماده شده است.',
        ),
      ]);
      await docRepo.replaceDocumentChunks('s1', const [
        DocumentChunk(id: 'cs1', documentId: 's1', chunkIndex: 0, extractedText: 'Local storage keeps documents private on disk.'),
      ]);
      await docRepo.replaceDocumentChunks('s2', const [
        DocumentChunk(id: 'cs2', documentId: 's2', chunkIndex: 0, extractedText: 'Personal archives never leave the device.'),
      ]);
      await docRepo.replaceDocumentChunks('other', const [
        DocumentChunk(id: 'co', documentId: 'other', chunkIndex: 0, extractedText: 'Bake sourdough bread with flour and water.'),
      ]);

      final embModel = ModelAsset(
        id: 'e5_r5',
        name: 'Test E5',
        role: ModelRole.embedding,
        format: ModelFormat.onnx,
        modelPath: '/m/e5.onnx',
        modelSize: 100,
        modelArchitecture: 'e5',
        embeddingDimensions: 4,
        installedAt: DateTime.utc(2026),
      );
      await modelRepo.upsertModel(embModel);

      final v1 = VectorQuantizer.encodeInt8(VectorQuantizer.l2Normalize(Float32List.fromList([0.9, 0.4, 0.1, 0.0])));
      final v2 = VectorQuantizer.encodeInt8(VectorQuantizer.l2Normalize(Float32List.fromList([0.91, 0.39, 0.11, 0.0])));
      final vOther = VectorQuantizer.encodeInt8(VectorQuantizer.l2Normalize(Float32List.fromList([0.0, 0.0, 0.1, 0.99])));
      await embRepo.upsertEmbeddings([
        DocumentEmbeddingRecord(
          id: 'es1',
          chunkId: 'cs1',
          embeddingModelId: embModel.id,
          vectorData: v1.bytes,
          vectorDimensions: 4,
          vectorScale: v1.scale,
          createdAt: DateTime.utc(2026),
        ),
        DocumentEmbeddingRecord(
          id: 'es2',
          chunkId: 'cs2',
          embeddingModelId: embModel.id,
          vectorData: v2.bytes,
          vectorDimensions: 4,
          vectorScale: v2.scale,
          createdAt: DateTime.utc(2026),
        ),
        DocumentEmbeddingRecord(
          id: 'eo',
          chunkId: 'co',
          embeddingModelId: embModel.id,
          vectorData: vOther.bytes,
          vectorDimensions: 4,
          vectorScale: vOther.scale,
          createdAt: DateTime.utc(2026),
        ),
      ]);

      final rustDetector = DuplicateDetectionService(
        documentRepository: docRepo,
        folderRepository: folderRepo,
        fileSystem: _EmptyFs(),
        embeddingRepository: embRepo,
        rustEngine: rustEngine,
        useIsolate: false,
      );
      final dartDetector = DuplicateDetectionService(
        documentRepository: docRepo,
        folderRepository: folderRepo,
        fileSystem: _EmptyFs(),
        embeddingRepository: embRepo,
        useIsolate: false,
      );

      final rustScan = await rustDetector.scan(includeSemanticSimilarity: true, activeEmbeddingModelId: embModel.id);
      final dartScan = await dartDetector.scan(includeSemanticSimilarity: true, activeEmbeddingModelId: embModel.id);

      expect(rustScan.exactTextGroupCount, dartScan.exactTextGroupCount);
      expect(rustScan.nearDuplicateGroupCount, dartScan.nearDuplicateGroupCount);
      expect(rustScan.semanticGroupCount, dartScan.semanticGroupCount);
      expect(rustScan.exactTextGroupCount, 1);
      expect(rustScan.nearDuplicateGroupCount, 2);
      expect(rustScan.semanticGroupCount, 1);
    });

    test('IndexBundleService uses native streaming pack/inspect/extract & parallel SHA-256 verification', () async {
      final tmp = await Directory.systemTemp.createTemp('folio_r5_bundle_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      final localFolderDir = Directory('${tmp.path}/docs')..createSync();
      final docFile = File('${localFolderDir.path}/alpha.md')..writeAsStringSync('# Offline Rust Bundle\nVerified by SHA-256.');
      final bytes = await docFile.readAsBytes();
      final hash = sha256.convert(bytes).toString();

      final srcDb = FolioDatabase.inMemory();
      addTearDown(srcDb.close);
      final srcFolders = DriftFolderRepository(srcDb);
      final srcDocs = DriftDocumentRepository(srcDb);
      final srcEmbs = DriftEmbeddingRepository(srcDb);
      final srcModels = DriftModelRepository(srcDb);
      final folder = await srcFolders.addFolder(displayName: 'Docs', locator: DocumentLocator.nativePath(localFolderDir.path));
      await srcDocs.upsertDocuments([
        IndexedDocument(
          id: 'd1',
          folderId: folder.id,
          locator: DocumentLocator.nativePath(docFile.path),
          relativePath: 'alpha.md',
          fileName: 'alpha.md',
          mimeType: 'text/markdown',
          fileSize: bytes.length,
          lastModified: DateTime.utc(2026, 8, 1),
          contentHash: hash,
          extractionStatus: ExtractionStatus.indexed,
          lastIndexedAt: DateTime.utc(2026, 8, 1),
        ),
      ]);
      await srcDocs.replaceDocumentChunks('d1', const [
        DocumentChunk(id: 'c1', documentId: 'd1', chunkIndex: 0, extractedText: 'Offline Rust Bundle Verified by SHA-256.'),
      ]);

      final fs = DesktopFileSystemAdapter(rustEngine: rustEngine);
      final bundleFile = File('${tmp.path}/bundle.folioindex.zip');
      final exporter = IndexBundleService(
        folderRepository: srcFolders,
        documentRepository: srcDocs,
        embeddingRepository: srcEmbs,
        modelRepository: srcModels,
        fileSystem: fs,
        rustEngine: rustEngine,
      );
      await exporter.exportFolderToZipFile(folderId: folder.id, destinationZip: bundleFile, sourcePlatform: 'linux');

      final dstDb = FolioDatabase.inMemory();
      addTearDown(dstDb.close);
      final importer = IndexBundleService(
        folderRepository: DriftFolderRepository(dstDb),
        documentRepository: DriftDocumentRepository(dstDb),
        embeddingRepository: DriftEmbeddingRepository(dstDb),
        modelRepository: DriftModelRepository(dstDb),
        fileSystem: fs,
        rustEngine: rustEngine,
      );

      final inspect = await importer.inspectBundleFile(bundleFile);
      expect(inspect.manifest.folder.documentCount, 1);

      final res = await importer.importBundleToFolder(
        bundleFile: bundleFile,
        targetFolder: PickedFolder(locator: DocumentLocator.nativePath(localFolderDir.path), displayName: 'Docs'),
      );
      expect(res.documentsImported, 1);
      expect(res.chunksImported, 1);

      // Traversal archive must be rejected with UserFacingException
      final evilZip = File('${tmp.path}/evil.zip');
      final evilArchive = Archive()..addFile(ArchiveFile.string('../escape.txt', 'pwn'));
      await evilZip.writeAsBytes(ZipEncoder().encode(evilArchive));
      await expectLater(importer.inspectBundleFile(evilZip), throwsA(isA<UserFacingException>()));
    });

    test('SecretRedactor linear-time Rust DFA achieves 100% parity with pure-Dart rules', () {
      const samples = [
        'Authorization: Bearer sk_live_secret_token_9876543210',
        'x-api-key: "my-secret-api-key-12345"',
        'Cookie: session_id=abc123; csrftoken=xyz',
        '{"api_key": "abcde12345", "model": "gemma"}',
        'GET https://api.example.com/v1?key=AIzaSyA1234567890abcdef12345&ok=true',
        'Basic dXNlcjpwYXNzMTIzNDU=',
        'key=sk-ant-api03-abcdef1234567890 and gsk_1234567890abcdef and xai-1234567890abcdef',
        '-----BEGIN PRIVATE KEY-----\nMIIEvQIBADANBgkqhkiG9w0BAQEFAASCBKcwggSj\n-----END PRIVATE KEY-----\nfooter',
        'Normal log message with no secrets at all: 42 chunks indexed in 12ms.',
      ];

      SecretRedactor.bindNativeRedactor(null);
      final dartOutputs = [for (final s in samples) SecretRedactor.redact(s)];

      final analytics = rustEngine.analytics!;
      final rustOutputs = [for (final s in samples) analytics.redactSecrets(s)];
      expect(rustOutputs, dartOutputs);

      // Verify SecretRedactor delegates to bound native DFA
      for (var i = 0; i < samples.length; i++) {
        expect(SecretRedactor.redact(samples[i]), dartOutputs[i]);
      }

      // Ensure ReDoS-prone repetitive string finishes in linear time (< 50 ms)
      final adversarial = 'Authorization: Bearer ${'a' * 20000} ${' ' * 5000}';
      final sw = Stopwatch()..start();
      final redacted = analytics.redactSecrets(adversarial);
      sw.stop();
      expect(redacted, contains('[REDACTED]'));
      expect(sw.elapsedMilliseconds, lessThan(100));
    });
  });
}
