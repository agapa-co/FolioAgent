import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/data/repositories/drift_indexing_job_repository.dart';
import 'package:folio_agent/data/repositories/drift_search_history_repository.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/services/indexing/folder_discovery_service.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';
import 'package:path/path.dart' as p;

void main() {
  late FolioDatabase db;
  late DriftFolderRepository folderRepo;
  late DriftDocumentRepository documentRepo;
  late DriftIndexingJobRepository jobRepo;
  late DriftSearchHistoryRepository historyRepo;

  setUp(() {
    db = FolioDatabase.inMemory();
    folderRepo = DriftFolderRepository(db);
    documentRepo = DriftDocumentRepository(db);
    jobRepo = DriftIndexingJobRepository(db);
    historyRepo = DriftSearchHistoryRepository(db);
  });

  tearDown(() async {
    await db.close();
  });

  group('FolioDatabase v1 schema & FTS5 triggers', () {
    test('enables foreign keys and creates covering indexes and chunks_fts virtual table', () async {
      final fkRow = await db.customSelect('PRAGMA foreign_keys').getSingle();
      expect(fkRow.data.values.first, 1);

      final tables = await db.customSelect("SELECT name FROM sqlite_master WHERE type IN ('table', 'index') ORDER BY name").get();
      final names = tables.map((r) => r.read<String>('name')).toSet();

      expect(
        names,
        containsAll([
          'indexed_folders',
          'folder_exclusions',
          'indexed_documents',
          'document_chunks',
          'search_history_entries',
          'indexing_jobs',
          'chunks_fts',
          'idx_indexed_documents_folder_id',
          'idx_indexed_documents_content_hash',
          'idx_indexed_documents_extraction_status',
          'idx_document_chunks_doc_chunk_index',
        ]),
      );
    });

    test(
      'Given folder, documents, and chunks, When inserting/updating/deleting chunks or removing folder, Then chunks_fts stays synchronized',
      () async {
        final folder = await folderRepo.addFolder(
          displayName: 'Engineering',
          locator: DocumentLocator.nativePath('/workspace/engineering'),
        );
        await folderRepo.addExclusion(folderId: folder.id, pattern: '*.tmp');

        final doc = IndexedDocument(
          id: 'doc-1',
          folderId: folder.id,
          locator: DocumentLocator.nativePath('/workspace/engineering/mqtt.md'),
          relativePath: 'mqtt.md',
          fileName: 'mqtt.md',
          mimeType: 'text/markdown',
          fileSize: 512,
          lastModified: DateTime.utc(2026, 1, 15),
          extractionStatus: ExtractionStatus.indexed,
        );
        await documentRepo.upsertDocuments([doc]);

        // Insert chunks and verify FTS5 trigger indexed them.
        await documentRepo.replaceDocumentChunks(doc.id, [
          const DocumentChunk(
            id: 'chunk-1',
            documentId: 'doc-1',
            chunkIndex: 0,
            extractedText: 'Configure the MQTT broker with TLS 1.3 and client certificates.',
            heading: 'Broker Security',
            pageNumber: 1,
            startOffset: 0,
            endOffset: 62,
          ),
          const DocumentChunk(
            id: 'chunk-2',
            documentId: 'doc-1',
            chunkIndex: 1,
            extractedText: 'SQL Server transaction log growth requires periodic backup scheduling.',
            heading: 'Database Operations',
            pageNumber: 2,
            startOffset: 63,
            endOffset: 133,
          ),
        ]);

        final initialMatches = await db.chunksDao.searchFts('MQTT');
        expect(initialMatches, hasLength(1));
        expect(initialMatches.first.chunkId, 'chunk-1');
        expect(initialMatches.first.documentId, 'doc-1');

        // Replace chunks (triggers delete + insert on chunks_fts).
        await documentRepo.replaceDocumentChunks(doc.id, [
          const DocumentChunk(
            id: 'chunk-3',
            documentId: 'doc-1',
            chunkIndex: 0,
            extractedText: 'CQRS command handlers separate write transactions from read models.',
            heading: 'Architecture',
            pageNumber: 1,
            startOffset: 0,
            endOffset: 67,
          ),
        ]);

        expect(await db.chunksDao.searchFts('MQTT'), isEmpty);
        final updatedMatches = await db.chunksDao.searchFts('CQRS');
        expect(updatedMatches, hasLength(1));
        expect(updatedMatches.first.chunkId, 'chunk-3');

        // Removing parent folder must cascade-delete exclusions, documents, chunks, and FTS5 entries.
        await folderRepo.removeFolder(folder.id);

        expect(await folderRepo.getFolders(), isEmpty);
        expect(await folderRepo.getExclusions(folder.id), isEmpty);
        expect(await documentRepo.getDocumentsByFolder(folder.id), isEmpty);
        expect(await documentRepo.getDocumentChunks(doc.id), isEmpty);
        expect(await db.chunksDao.searchFts('CQRS'), isEmpty);
      },
    );

    test('Given multiple folders and documents, When querying stats and filters, Then returns accurate counts and bytes', () async {
      final f1 = await folderRepo.addFolder(displayName: 'Docs', locator: DocumentLocator.nativePath('/docs'));
      final f2 = await folderRepo.addFolder(
        displayName: 'Android Notes',
        locator: DocumentLocator.androidSafTree('content://com.android.externalstorage.documents/tree/primary%3ANotes'),
      );
      await folderRepo.setFolderEnabled(f2.id, enabled: false);

      await documentRepo.upsertDocuments([
        IndexedDocument(
          id: 'd1',
          folderId: f1.id,
          locator: DocumentLocator.nativePath('/docs/spec.pdf'),
          relativePath: 'spec.pdf',
          fileName: 'spec.pdf',
          mimeType: 'application/pdf',
          fileSize: 2048,
          lastModified: DateTime.utc(2026, 2, 1),
          extractionStatus: ExtractionStatus.indexed,
        ),
        IndexedDocument(
          id: 'd2',
          folderId: f1.id,
          locator: DocumentLocator.nativePath('/docs/notes.md'),
          relativePath: 'notes.md',
          fileName: 'notes.md',
          mimeType: 'text/markdown',
          fileSize: 1024,
          lastModified: DateTime.utc(2026, 2, 2),
          extractionStatus: ExtractionStatus.pending,
        ),
      ]);

      final stats = await documentRepo.getLibraryStats();
      expect(stats.totalFolders, 2);
      expect(stats.enabledFolders, 1);
      expect(stats.totalDocuments, 2);
      expect(stats.indexedDocuments, 1);
      expect(stats.pendingDocuments, 1);
      expect(stats.totalSizeBytes, 3072);

      final folders = await folderRepo.getFolders();
      final hydratedF1 = folders.firstWhere((f) => f.id == f1.id);
      expect(hydratedF1.documentCount, 2);
      expect(hydratedF1.totalSizeBytes, 3072);

      final filteredByName = await documentRepo.watchDocuments(folderId: f1.id, nameQuery: 'spec').first;
      expect(filteredByName, hasLength(1));
      expect(filteredByName.first.fileName, 'spec.pdf');
    });

    test('Given indexing jobs and search history, When persisted and updated, Then round-trips cleanly', () async {
      final folder = await folderRepo.addFolder(displayName: 'Work', locator: DocumentLocator.nativePath('/work'));
      final job = await jobRepo.createJob(folderId: folder.id, totalFiles: 10);
      expect(job.status, IndexingJobStatus.queued);

      final completed = IndexingJob(
        id: job.id,
        folderId: folder.id,
        status: IndexingJobStatus.completed,
        totalFiles: 10,
        processedFiles: 10,
        failedFiles: 1,
        startedAt: job.startedAt,
        completedAt: DateTime.utc(2026, 2, 3),
      );
      await jobRepo.updateJob(completed);

      final fetched = await jobRepo.getLatestJobForFolder(folder.id);
      expect(fetched?.status, IndexingJobStatus.completed);
      expect(fetched?.failedFiles, 1);
      expect(fetched?.progress, 1.0);

      await historyRepo.recordQuery('sqlite fts5');
      await historyRepo.recordQuery('cqrs architecture');
      await historyRepo.recordQuery('sqlite fts5'); // deduplicates and bumps recency

      final recent = await historyRepo.watchRecentQueries().first;
      expect(recent.map((e) => e.query).toList(), equals(['sqlite fts5', 'cqrs architecture']));

      await historyRepo.clearAll();
      expect(await historyRepo.watchRecentQueries().first, isEmpty);
    });
  });

  group('FolderDiscoveryService end-to-end with in-memory Drift and real temp folder', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('folio_agent_discovery_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('discovers files, applies added exclusions on rescan, and purges deleted files', () async {
      final fileA = File(p.join(tempDir.path, 'guide.md'));
      final fileB = File(p.join(tempDir.path, 'scratch.tmp'));
      await fileA.writeAsString('# Guide');
      await fileB.writeAsString('temporary');

      final service = FolderDiscoveryService(
        folderRepository: folderRepo,
        documentRepository: documentRepo,
        fileSystem: const DesktopFileSystemAdapter(),
      );

      final initial = await service.addAndScanFolder(
        PickedFolder(locator: DocumentLocator.nativePath(tempDir.path), displayName: 'TempDocs'),
      );
      expect(initial.discoveredFiles, 2);
      expect(initial.addedFiles, 2);
      expect(initial.folder.lastScannedAt, isNotNull);

      // Adding an exclusion removes newly excluded files on rescan.
      await folderRepo.addExclusion(folderId: initial.folder.id, pattern: '*.tmp');
      final afterExclusion = await service.scanFolder(initial.folder.id);
      expect(afterExclusion.discoveredFiles, 1);
      expect(afterExclusion.removedFiles, 1);

      // Deleting the remaining file removes it from the DB on rescan.
      await fileA.delete();
      final afterDelete = await service.scanFolder(initial.folder.id);
      expect(afterDelete.discoveredFiles, 0);
      expect(afterDelete.removedFiles, 1);
    });
  });

  group('FolioDatabase.resolveDatabaseDirectory (Desktop AppData & legacy cleanup)', () {
    late Directory root;
    late Directory supportDir;
    late Directory docsDir;
    late Directory cacheDir;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('folio_db_dir_test_');
      supportDir = Directory(p.join(root.path, 'app_support'));
      docsDir = Directory(p.join(root.path, 'documents'));
      cacheDir = Directory(p.join(root.path, 'app_cache'));
    });

    tearDown(() async {
      if (await root.exists()) {
        await root.delete(recursive: true);
      }
    });

    test('uses dedicated database subfolder in AppData/support directory on desktop and survives blocked Documents access', () async {
      final resolved = await FolioDatabase.resolveDatabaseDirectory(
        isDesktopOverride: true,
        supportDirProvider: () async => supportDir,
        documentsDirProvider: () async => throw const FileSystemException('Blocked by Controlled Folder Access'),
        cacheDirProvider: () async => cacheDir,
      );

      final expectedDir = p.join(supportDir.path, FolioDatabase.databaseSubdirName);
      expect(resolved.path, expectedDir);
      expect(await Directory(expectedDir).exists(), isTrue);
      final readme = File(p.join(expectedDir, FolioDatabase.databaseReadmeFileName));
      expect(await readme.exists(), isTrue);
      expect(await readme.readAsString(), contains('FolioAgent'));
    });

    test('migrates legacy Documents database into dedicated database folder and removes old Documents files', () async {
      await docsDir.create(recursive: true);
      final legacyDb = File(p.join(docsDir.path, 'folio_agent.sqlite'));
      final legacyWal = File('${legacyDb.path}-wal');
      final legacyShm = File('${legacyDb.path}-shm');
      await legacyDb.writeAsString('legacy-db-bytes');
      await legacyWal.writeAsString('legacy-wal-bytes');
      await legacyShm.writeAsString('legacy-shm-bytes');

      final resolved = await FolioDatabase.resolveDatabaseDirectory(
        isDesktopOverride: true,
        supportDirProvider: () async => supportDir,
        documentsDirProvider: () async => docsDir,
        cacheDirProvider: () async => cacheDir,
      );

      final expectedDir = p.join(supportDir.path, FolioDatabase.databaseSubdirName);
      expect(resolved.path, expectedDir);
      final migratedDb = File(p.join(expectedDir, 'folio_agent.sqlite'));
      final migratedWal = File('${migratedDb.path}-wal');
      final migratedShm = File('${migratedDb.path}-shm');
      expect(await migratedDb.readAsString(), 'legacy-db-bytes');
      expect(await migratedWal.readAsString(), 'legacy-wal-bytes');
      expect(await migratedShm.readAsString(), 'legacy-shm-bytes');

      // Legacy clutter is removed from Documents after verified migration.
      expect(await legacyDb.exists(), isFalse);
      expect(await legacyWal.exists(), isFalse);
      expect(await legacyShm.exists(), isFalse);
    });

    test('migrates prior Windows root support-dir database into database/ subfolder and cleans up root', () async {
      await supportDir.create(recursive: true);
      final oldRootDb = File(p.join(supportDir.path, 'folio_agent.sqlite'));
      final oldRootWal = File('${oldRootDb.path}-wal');
      await oldRootDb.writeAsString('windows-root-db');
      await oldRootWal.writeAsString('windows-root-wal');

      final resolved = await FolioDatabase.resolveDatabaseDirectory(
        isWindowsOverride: true,
        supportDirProvider: () async => supportDir,
        documentsDirProvider: () async => docsDir,
        cacheDirProvider: () async => cacheDir,
      );

      final expectedDir = p.join(supportDir.path, FolioDatabase.databaseSubdirName);
      expect(resolved.path, expectedDir);
      expect(await File(p.join(expectedDir, 'folio_agent.sqlite')).readAsString(), 'windows-root-db');
      expect(await File(p.join(expectedDir, 'folio_agent.sqlite-wal')).readAsString(), 'windows-root-wal');
      expect(await oldRootDb.exists(), isFalse);
      expect(await oldRootWal.exists(), isFalse);
    });

    test('cleans up orphaned Documents WAL/SHM sidecars when target DB already exists', () async {
      final expectedDir = Directory(p.join(supportDir.path, FolioDatabase.databaseSubdirName));
      await expectedDir.create(recursive: true);
      await File(p.join(expectedDir.path, 'folio_agent.sqlite')).writeAsString('current-db');

      await docsDir.create(recursive: true);
      final orphanWal = File(p.join(docsDir.path, 'folio_agent.sqlite-wal'));
      final orphanShm = File(p.join(docsDir.path, 'folio_agent.sqlite-shm'));
      await orphanWal.writeAsString('stale-wal');
      await orphanShm.writeAsString('stale-shm');

      await FolioDatabase.resolveDatabaseDirectory(
        isDesktopOverride: true,
        supportDirProvider: () async => supportDir,
        documentsDirProvider: () async => docsDir,
        cacheDirProvider: () async => cacheDir,
      );

      expect(await orphanWal.exists(), isFalse);
      expect(await orphanShm.exists(), isFalse);
    });

    test('falls back to cache directory database subfolder on desktop when support directory is unavailable', () async {
      final resolved = await FolioDatabase.resolveDatabaseDirectory(
        isDesktopOverride: true,
        supportDirProvider: () async => throw const FileSystemException('Access denied'),
        documentsDirProvider: () async => docsDir,
        cacheDirProvider: () async => cacheDir,
      );

      final expectedDir = p.join(cacheDir.path, FolioDatabase.databaseSubdirName);
      expect(resolved.path, expectedDir);
      expect(await Directory(expectedDir).exists(), isTrue);
    });

    test('preserves private Documents directory on mobile (non-desktop) platforms', () async {
      final resolved = await FolioDatabase.resolveDatabaseDirectory(
        isDesktopOverride: false,
        supportDirProvider: () async => supportDir,
        documentsDirProvider: () async => docsDir,
        cacheDirProvider: () async => cacheDir,
      );

      expect(resolved.path, docsDir.path);
      expect(await docsDir.exists(), isTrue);
    });
  });
}
