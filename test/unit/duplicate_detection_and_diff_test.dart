import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_embedding_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/data/repositories/drift_model_repository.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/i_file_system_adapter.dart';
import 'package:folio_agent/domain/search/entities/document_embedding.dart';
import 'package:folio_agent/services/duplicates/document_diff_service.dart';
import 'package:folio_agent/services/duplicates/duplicate_detection_service.dart';
import 'package:folio_agent/services/search/vector/vector_quantizer.dart';

class _TestFs implements IFileSystemAdapter {
  final Map<String, Uint8List> files;

  _TestFs(this.files);

  @override
  Future<FileAvailabilityStatus> checkFileAvailability(DocumentLocator locator) async =>
      files.containsKey(locator.rawValue) ? FileAvailabilityStatus.accessible : FileAvailabilityStatus.missing;

  @override
  Future<FolderAccessStatus> checkFolderAccess(DocumentLocator folderLocator) async => FolderAccessStatus.accessible;

  @override
  Future<FileEntryMetadata?> getFileMetadata(DocumentLocator locator) async => null;

  @override
  Stream<FileEntryMetadata> listFilesRecursively(DocumentLocator folderLocator, {List<FolderExclusion> exclusions = const []}) =>
      const Stream.empty();

  @override
  Stream<List<int>> openReadStream(DocumentLocator locator) async* {
    final data = files[locator.rawValue];
    if (data != null) yield data;
  }

  @override
  Future<void> releaseFolderPermission(DocumentLocator folderLocator) async {}
}

void main() {
  group('ExclusionMatcher exact-file anchoring', () {
    test('root-anchored exact file pattern matches only that exact relative path and never nested same-named files', () {
      final matcher = ExclusionMatcher([
        FolderExclusion(
          id: 'e1',
          folderId: 'f1',
          pattern: ExclusionMatcher.exactFilePattern('report.pdf'),
          isDirectory: false,
          createdAt: DateTime.utc(2026),
        ),
        FolderExclusion(
          id: 'e2',
          folderId: 'f1',
          pattern: ExclusionMatcher.exactFilePattern('notes/draft?.pdf'),
          isDirectory: false,
          createdAt: DateTime.utc(2026),
        ),
      ]);

      expect(matcher.isExcluded('report.pdf'), isTrue);
      expect(matcher.isExcluded('archive/report.pdf'), isFalse);
      expect(matcher.isExcluded('notes/draft?.pdf'), isTrue);
      expect(matcher.isExcluded('notes/draft1.pdf'), isFalse);
    });
  });

  group('DuplicateDetectionService & DocumentDiffService', () {
    late FolioDatabase db;
    late DriftFolderRepository folderRepo;
    late DriftDocumentRepository docRepo;
    late DriftEmbeddingRepository embRepo;
    late DriftModelRepository modelRepo;
    late IndexedFolder folder;

    setUp(() async {
      db = FolioDatabase.inMemory();
      folderRepo = DriftFolderRepository(db);
      docRepo = DriftDocumentRepository(db);
      embRepo = DriftEmbeddingRepository(db);
      modelRepo = DriftModelRepository(db);
      folder = await folderRepo.addFolder(displayName: 'Docs', locator: DocumentLocator.nativePath('/docs'));
    });

    tearDown(() async {
      await db.close();
    });

    IndexedDocument makeDoc({
      required String id,
      required String name,
      required String relativePath,
      required int size,
      String? hash,
      DateTime? modified,
      ExtractionStatus status = ExtractionStatus.indexed,
    }) {
      return IndexedDocument(
        id: id,
        folderId: folder.id,
        locator: DocumentLocator.nativePath('/docs/$relativePath'),
        relativePath: relativePath,
        fileName: name,
        mimeType: name.endsWith('.pdf') ? 'application/pdf' : 'text/plain',
        fileSize: size,
        lastModified: modified ?? DateTime.utc(2026, 6, 1),
        contentHash: hash,
        extractionStatus: status,
        lastIndexedAt: status == ExtractionStatus.indexed ? DateTime.utc(2026, 6, 1) : null,
      );
    }

    test('detects exact binary, exact text, minor-word-edit near-duplicates (English & Persian), and opt-in semantic matches', () async {
      // 1. Exact binary pair (same size + hash)
      final binA = makeDoc(id: 'bin_a', name: 'invoice.pdf', relativePath: 'invoice.pdf', size: 4096, hash: 'aaa111');
      final binB = makeDoc(
        id: 'bin_b',
        name: 'invoice (1).pdf',
        relativePath: 'backup/invoice (1).pdf',
        size: 4096,
        hash: 'aaa111',
        modified: DateTime.utc(2026, 5, 1),
      );

      // 2. Exact text pair (different binary hash & size, identical extracted text)
      final txtA = makeDoc(id: 'txt_a', name: 'policy.docx', relativePath: 'policy.docx', size: 2200, hash: 'bbb111');
      final txtB = makeDoc(id: 'txt_b', name: 'policy.pdf', relativePath: 'policy.pdf', size: 5800, hash: 'bbb222');

      // 3. Near-duplicate PDFs where only 3 words changed on Page 3
      const page1 =
          'Quarterly financial review for the regional engineering division covering infrastructure budgets, '
          'headcount forecasts, operational efficiency initiatives, and security compliance milestones across all teams.';
      const page2 =
          'During the second quarter the platform team migrated legacy storage pipelines to local encrypted '
          'SQLite indexes with zero downtime and verified deterministic recovery across Windows, Linux, and Android.';
      const page3Old =
          'Final approval requires written signoff from the chief operating officer before August fifteen '
          'with an allocated reserve budget of twelve thousand dollars for hardware testing.';
      const page3New =
          'Final approval requires written signoff from the chief technology officer before September twenty '
          'with an allocated reserve budget of fifteen thousand dollars for hardware testing.';

      final nearA = makeDoc(
        id: 'near_a',
        name: 'Q2-Review-v1.pdf',
        relativePath: 'Q2-Review-v1.pdf',
        size: 12000,
        hash: 'ccc111',
        modified: DateTime.utc(2026, 6, 1),
      );
      final nearB = makeDoc(
        id: 'near_b',
        name: 'Q2-Review-v2.pdf',
        relativePath: 'Q2-Review-v2.pdf',
        size: 12150,
        hash: 'ccc222',
        modified: DateTime.utc(2026, 6, 10),
      );

      // 4. Persian near-duplicate pair with 2 words changed
      final faA = makeDoc(id: 'fa_a', name: 'gozaresh_v1.pdf', relativePath: 'gozaresh_v1.pdf', size: 9000, hash: 'ddd111');
      final faB = makeDoc(id: 'fa_b', name: 'gozaresh_v2.pdf', relativePath: 'gozaresh_v2.pdf', size: 9050, hash: 'ddd222');

      // 5. Distinct semantic pair (different wording, identical vector embeddings)
      final semA = makeDoc(id: 'sem_a', name: 'architecture_notes.md', relativePath: 'architecture_notes.md', size: 1500, hash: 'eee111');
      final semB = makeDoc(
        id: 'sem_b',
        name: 'system_design_summary.md',
        relativePath: 'system_design_summary.md',
        size: 1600,
        hash: 'eee222',
      );

      // 6. Unrelated document
      final other = makeDoc(id: 'other', name: 'recipe.txt', relativePath: 'recipe.txt', size: 800, hash: 'fff111');

      await docRepo.upsertDocuments([binA, binB, txtA, txtB, nearA, nearB, faA, faB, semA, semB, other]);

      await docRepo.replaceDocumentChunks(txtA.id, [
        const DocumentChunk(
          id: 'c_txt_a',
          documentId: 'txt_a',
          chunkIndex: 0,
          extractedText: 'Company privacy policy applies to all offline files.',
        ),
      ]);
      await docRepo.replaceDocumentChunks(txtB.id, [
        const DocumentChunk(
          id: 'c_txt_b',
          documentId: 'txt_b',
          chunkIndex: 0,
          extractedText: 'Company privacy policy   applies to all offline files.',
        ),
      ]);

      await docRepo.replaceDocumentChunks(nearA.id, [
        const DocumentChunk(id: 'c_na_1', documentId: 'near_a', chunkIndex: 0, pageNumber: 1, extractedText: page1),
        const DocumentChunk(id: 'c_na_2', documentId: 'near_a', chunkIndex: 1, pageNumber: 2, extractedText: page2),
        const DocumentChunk(id: 'c_na_3', documentId: 'near_a', chunkIndex: 2, pageNumber: 3, extractedText: page3Old),
      ]);
      await docRepo.replaceDocumentChunks(nearB.id, [
        const DocumentChunk(id: 'c_nb_1', documentId: 'near_b', chunkIndex: 0, pageNumber: 1, extractedText: page1),
        const DocumentChunk(id: 'c_nb_2', documentId: 'near_b', chunkIndex: 1, pageNumber: 2, extractedText: page2),
        const DocumentChunk(id: 'c_nb_3', documentId: 'near_b', chunkIndex: 2, pageNumber: 3, extractedText: page3New),
      ]);

      await docRepo.replaceDocumentChunks(faA.id, [
        const DocumentChunk(
          id: 'c_fa_a',
          documentId: 'fa_a',
          chunkIndex: 0,
          pageNumber: 1,
          extractedText:
              'گزارش نهایی پروژه هوش مصنوعی آفلاین شامل بررسی معماری پایگاه داده محلی، سرعت جستجو در اسناد فارسی و انگلیسی و بهینه سازی حافظه دستگاه برای اجرا در ماه خرداد آماده شده است.',
        ),
      ]);
      await docRepo.replaceDocumentChunks(faB.id, [
        const DocumentChunk(
          id: 'c_fa_b',
          documentId: 'fa_b',
          chunkIndex: 0,
          pageNumber: 1,
          extractedText:
              'گزارش نهایی پروژه هوش مصنوعی آفلاین شامل بررسی معماری پایگاه داده محلی، سرعت جستجو در اسناد فارسی و انگلیسی و بهینه سازی حافظه دستگاه برای اجرا در ماه تیر آماده شده است.',
        ),
      ]);

      await docRepo.replaceDocumentChunks(semA.id, [
        const DocumentChunk(
          id: 'c_sem_a',
          documentId: 'sem_a',
          chunkIndex: 0,
          extractedText: 'Local storage keeps documents encrypted on disk without cloud servers or telemetry.',
        ),
      ]);
      await docRepo.replaceDocumentChunks(semB.id, [
        const DocumentChunk(
          id: 'c_sem_b',
          documentId: 'sem_b',
          chunkIndex: 0,
          extractedText: 'Zero remote endpoints are contacted because personal archives remain entirely private on device.',
        ),
      ]);
      await docRepo.replaceDocumentChunks(other.id, [
        const DocumentChunk(
          id: 'c_other',
          documentId: 'other',
          chunkIndex: 0,
          extractedText: 'Mix flour, warm water, olive oil, yeast, and sea salt to bake crispy sourdough bread.',
        ),
      ]);

      // Add stored embeddings for semA & semB (cosine ~0.99) and orthogonal vector for other
      final embModel = ModelAsset(
        id: 'emb_test',
        name: 'Test E5',
        role: ModelRole.embedding,
        format: ModelFormat.onnx,
        modelPath: '/models/e5.onnx',
        modelSize: 1000,
        modelArchitecture: 'e5',
        embeddingDimensions: 4,
        installedAt: DateTime.utc(2026),
      );
      await modelRepo.upsertModel(embModel);

      final vSemA = VectorQuantizer.encodeInt8(VectorQuantizer.l2Normalize(Float32List.fromList([0.9, 0.4, 0.1, 0.0])));
      final vSemB = VectorQuantizer.encodeInt8(VectorQuantizer.l2Normalize(Float32List.fromList([0.91, 0.39, 0.11, 0.0])));
      final vOther = VectorQuantizer.encodeInt8(VectorQuantizer.l2Normalize(Float32List.fromList([0.0, 0.0, 0.1, 0.99])));

      await embRepo.upsertEmbeddings([
        DocumentEmbeddingRecord(
          id: 'e_sem_a',
          chunkId: 'c_sem_a',
          embeddingModelId: embModel.id,
          vectorData: vSemA.bytes,
          vectorDimensions: 4,
          vectorScale: vSemA.scale,
          createdAt: DateTime.utc(2026),
        ),
        DocumentEmbeddingRecord(
          id: 'e_sem_b',
          chunkId: 'c_sem_b',
          embeddingModelId: embModel.id,
          vectorData: vSemB.bytes,
          vectorDimensions: 4,
          vectorScale: vSemB.scale,
          createdAt: DateTime.utc(2026),
        ),
        DocumentEmbeddingRecord(
          id: 'e_other',
          chunkId: 'c_other',
          embeddingModelId: embModel.id,
          vectorData: vOther.bytes,
          vectorDimensions: 4,
          vectorScale: vOther.scale,
          createdAt: DateTime.utc(2026),
        ),
      ]);

      final detector = DuplicateDetectionService(
        documentRepository: docRepo,
        folderRepository: folderRepo,
        fileSystem: _TestFs(const {}),
        embeddingRepository: embRepo,
        useIsolate: false,
      );

      // Lexical-only scan (semantic OFF)
      final lexicalScan = await detector.scan(sensitivity: DuplicateSensitivity.balanced, includeSemanticSimilarity: false);
      expect(lexicalScan.exactBinaryGroupCount, 1);
      expect(lexicalScan.exactTextGroupCount, 1);
      expect(lexicalScan.nearDuplicateGroupCount, 2); // English PDF pair + Persian PDF pair!
      expect(lexicalScan.semanticGroupCount, 0);
      expect(lexicalScan.usedSemanticAnalysis, isFalse);

      // Verify recommended-keep hint favors invoice.pdf over backup/invoice (1).pdf
      final exactGroup = lexicalScan.groups.firstWhere((g) => g.matchKind == DuplicateMatchKind.exactBinary);
      expect(exactGroup.members.firstWhere((m) => m.isRecommendedKeep).document.id, 'bin_a');

      // Opt-in semantic scan (semantic ON)
      final semanticScan = await detector.scan(
        sensitivity: DuplicateSensitivity.balanced,
        includeSemanticSimilarity: true,
        activeEmbeddingModelId: embModel.id,
      );
      expect(semanticScan.usedSemanticAnalysis, isTrue);
      expect(semanticScan.semanticGroupCount, 1);
      final semGroup = semanticScan.groups.firstWhere((g) => g.matchKind == DuplicateMatchKind.semanticSimilar);
      expect(semGroup.members.map((m) => m.document.id), containsAll(['sem_a', 'sem_b']));
      expect(semGroup.members.map((m) => m.document.id), isNot(contains('other')));

      // Verify word-level & page-level diff collapses Pages 1-2 and pinpoints Page 3 changes!
      final diffService = DocumentDiffService(documentRepository: docRepo, useIsolate: false);
      final diff = await diffService.diffDocuments(nearA, nearB);

      expect(diff.hasTextDifferences, isTrue);
      expect(diff.totalUnchangedParagraphs, 2);
      expect(diff.hunks, hasLength(1));
      expect(diff.hunks.single.pageA, 3);
      expect(diff.hunks.single.pageB, 3);
      expect(diff.changedPagesA, [3]);
      expect(diff.changedPagesB, [3]);

      final deletedText = diff.hunks.single.spans.where((s) => s.op == DiffOp.delete).map((s) => s.text).join(' ');
      final insertedText = diff.hunks.single.spans.where((s) => s.op == DiffOp.insert).map((s) => s.text).join(' ');
      expect(deletedText, contains('operating'));
      expect(deletedText, contains('August'));
      expect(deletedText, contains('twelve'));
      expect(insertedText, contains('technology'));
      expect(insertedText, contains('September'));
      expect(insertedText, contains('fifteen'));

      final collapsed = diff.segments.whereType<CollapsedUnchangedBlock>().single;
      expect(collapsed.paragraphCount, 2);
      expect(collapsed.pageRangeLabel, 'Pages 1–2');

      // Regression: real Isolate.run (useIsolate: true) must NEVER fail when onProgress
      // captures unsendable objects (such as a Riverpod Notifier holding a Future/ReceivePort).
      final unsendableFuture = Completer<void>().future;
      final unsendablePort = ReceivePort();
      addTearDown(unsendablePort.close);
      final progressEvents = <DuplicateScanProgress>[];

      final isolateDetector = DuplicateDetectionService(
        documentRepository: docRepo,
        folderRepository: folderRepo,
        fileSystem: _TestFs(const {}),
        embeddingRepository: embRepo,
        useIsolate: true,
      );
      final isolateScan = await isolateDetector.scan(
        sensitivity: DuplicateSensitivity.balanced,
        includeSemanticSimilarity: true,
        activeEmbeddingModelId: embModel.id,
        onProgress: (p) {
          // Reference unsendable objects inside the callback closure just like Riverpod does.
          expect(unsendableFuture, isNotNull);
          expect(unsendablePort.sendPort, isNotNull);
          progressEvents.add(p);
        },
      );
      expect(isolateScan.exactBinaryGroupCount, 1);
      expect(isolateScan.exactTextGroupCount, 1);
      expect(isolateScan.nearDuplicateGroupCount, 2);
      expect(isolateScan.semanticGroupCount, 1);
      expect(progressEvents, isNotEmpty);

      final isolateDiffService = DocumentDiffService(documentRepository: docRepo, useIsolate: true);
      final isolateDiff = await isolateDiffService.diffDocuments(nearA, nearB);
      expect(isolateDiff.hasTextDifferences, isTrue);
      expect(isolateDiff.hunks, hasLength(1));
      expect(isolateDiff.changedPagesA, [3]);
    });
  });
}
