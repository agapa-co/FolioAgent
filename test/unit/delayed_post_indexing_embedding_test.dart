import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/data/repositories/drift_indexing_job_repository.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/services/indexing/folder_discovery_service.dart';
import 'package:folio_agent/services/indexing/document_extraction_worker.dart';
import 'package:folio_agent/services/indexing/indexing_pipeline.dart';
import 'package:folio_agent/services/parsers/document_parser_registry.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';
import 'package:path/path.dart' as p;

void main() {
  group('IndexingPipeline delayed post-indexing embeddings', () {
    late Directory tempRoot;
    late FolioDatabase db;
    late DriftFolderRepository folderRepo;
    late DriftDocumentRepository docRepo;
    late DriftIndexingJobRepository jobRepo;
    late DesktopFileSystemAdapter fs;
    late FolderDiscoveryService discovery;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('folio_delayed_embed_');
      db = FolioDatabase.inMemory();
      folderRepo = DriftFolderRepository(db);
      docRepo = DriftDocumentRepository(db);
      jobRepo = DriftIndexingJobRepository(db);
      fs = DesktopFileSystemAdapter();
      discovery = FolderDiscoveryService(folderRepository: folderRepo, documentRepository: docRepo, fileSystem: fs);
    });

    tearDown(() async {
      await db.close();
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test('indexFolder delays embedding hook until all files in folder finish indexing', () async {
      final folderDir = Directory(p.join(tempRoot.path, 'docs'));
      await folderDir.create(recursive: true);
      await File(p.join(folderDir.path, 'a.txt')).writeAsString('Alpha document content for delayed embedding test.');
      await File(p.join(folderDir.path, 'b.txt')).writeAsString('Beta document content for delayed embedding test.');
      await File(p.join(folderDir.path, 'c.txt')).writeAsString('Gamma document content for delayed embedding test.');

      final folder = await folderRepo.addFolder(displayName: 'Docs', locator: DocumentLocator.nativePath(folderDir.path));

      final batchCalls = <List<String>>[];
      var sawHookWhileRunning = false;

      late final IndexingPipeline pipeline;
      pipeline = IndexingPipeline(
        folderRepository: folderRepo,
        documentRepository: docRepo,
        jobRepository: jobRepo,
        fileSystem: fs,
        discoveryService: discovery,
        worker: DocumentExtractionWorker(parserRegistry: DocumentParserRegistry.plainTextDefaults(), useIsolate: false),
        maxConcurrency: 1,
        onIndexingBatchCompleted: (ids) {
          if (pipeline.currentSnapshot.isAnyRunning) {
            sawHookWhileRunning = true;
          }
          batchCalls.add(ids);
        },
      );
      addTearDown(pipeline.dispose);

      final job = await pipeline.indexFolder(folder.id);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(job?.status, IndexingJobStatus.completed);
      expect(sawHookWhileRunning, isFalse);
      expect(batchCalls, hasLength(1));
      expect(batchCalls.single.length, 3);
    });

    test('indexAllEnabledFolders triggers a single embedding batch only after ALL folders complete', () async {
      final dir1 = Directory(p.join(tempRoot.path, 'folder_a'))..createSync(recursive: true);
      final dir2 = Directory(p.join(tempRoot.path, 'folder_b'))..createSync(recursive: true);
      await File(p.join(dir1.path, 'one.txt')).writeAsString('Folder one file one.');
      await File(p.join(dir1.path, 'two.txt')).writeAsString('Folder one file two.');
      await File(p.join(dir2.path, 'three.txt')).writeAsString('Folder two file three.');

      await folderRepo.addFolder(displayName: 'F1', locator: DocumentLocator.nativePath(dir1.path));
      await folderRepo.addFolder(displayName: 'F2', locator: DocumentLocator.nativePath(dir2.path));

      final batchCalls = <List<String>>[];
      final pipeline = IndexingPipeline(
        folderRepository: folderRepo,
        documentRepository: docRepo,
        jobRepository: jobRepo,
        fileSystem: fs,
        discoveryService: discovery,
        worker: DocumentExtractionWorker(parserRegistry: DocumentParserRegistry.plainTextDefaults(), useIsolate: false),
        maxConcurrency: 1,
        onIndexingBatchCompleted: (ids) => batchCalls.add(ids),
      );
      addTearDown(pipeline.dispose);

      final jobs = await pipeline.indexAllEnabledFolders();
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(jobs, hasLength(2));
      expect(batchCalls, hasLength(1), reason: 'Embedding must fire once only after all enabled folders finish');
      expect(batchCalls.single.length, 3);
    });
  });
}
