import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/data/repositories/drift_indexing_job_repository.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/services/indexing/folder_discovery_service.dart';
import 'package:folio_agent/services/indexing/indexing.dart';
import 'package:folio_agent/services/parsers/parsers.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';
import 'package:folio_agent/services/search/search.dart';
import 'package:path/path.dart' as p;

/// Controllable filesystem wrapper for deterministic pause/resume/cancel testing.
class _DelayedFileSystemAdapter implements IFileSystemAdapter {
  _DelayedFileSystemAdapter(this._inner, {this.onBeforeRead});

  final IFileSystemAdapter _inner;
  final Future<void> Function(DocumentLocator locator)? onBeforeRead;

  @override
  Future<FolderAccessStatus> checkFolderAccess(DocumentLocator folderLocator) => _inner.checkFolderAccess(folderLocator);

  @override
  Future<FileAvailabilityStatus> checkFileAvailability(DocumentLocator documentLocator) => _inner.checkFileAvailability(documentLocator);

  @override
  Future<void> releaseFolderPermission(DocumentLocator folderLocator) => _inner.releaseFolderPermission(folderLocator);

  @override
  Stream<FileEntryMetadata> listFilesRecursively(DocumentLocator folderLocator, {List<FolderExclusion> exclusions = const []}) =>
      _inner.listFilesRecursively(folderLocator, exclusions: exclusions);

  @override
  Future<FileEntryMetadata?> getFileMetadata(DocumentLocator documentLocator) => _inner.getFileMetadata(documentLocator);

  @override
  Stream<List<int>> openReadStream(DocumentLocator documentLocator) async* {
    if (onBeforeRead != null) {
      await onBeforeRead!(documentLocator);
    }
    yield* _inner.openReadStream(documentLocator);
  }
}

void main() {
  late FolioDatabase db;
  late DriftFolderRepository folderRepo;
  late DriftDocumentRepository documentRepo;
  late DriftIndexingJobRepository jobRepo;
  late Directory tempDir;
  late Directory secondDir;
  late DesktopFileSystemAdapter desktopFs;
  late FolderDiscoveryService discovery;
  late IndexingPipeline pipeline;
  late FtsKeywordSearchEngine searchEngine;

  setUp(() async {
    db = FolioDatabase.inMemory();
    folderRepo = DriftFolderRepository(db);
    documentRepo = DriftDocumentRepository(db);
    jobRepo = DriftIndexingJobRepository(db);
    tempDir = await Directory.systemTemp.createTemp('folio_index_a_');
    secondDir = await Directory.systemTemp.createTemp('folio_index_b_');
    desktopFs = const DesktopFileSystemAdapter();
    discovery = FolderDiscoveryService(folderRepository: folderRepo, documentRepository: documentRepo, fileSystem: desktopFs);
    pipeline = IndexingPipeline(
      folderRepository: folderRepo,
      documentRepository: documentRepo,
      jobRepository: jobRepo,
      fileSystem: desktopFs,
      discoveryService: discovery,
      worker: DocumentExtractionWorker(parserRegistry: DocumentParserRegistry.plainTextDefaults(), useIsolate: true),
      maxConcurrency: 2,
    );
    searchEngine = FtsKeywordSearchEngine(chunksDao: db.chunksDao);
  });

  tearDown(() async {
    await pipeline.dispose();
    await db.close();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
    if (await secondDir.exists()) await secondDir.delete(recursive: true);
  });

  group('Incremental IndexingPipeline (real files + worker isolate)', () {
    test(
      'indexes TXT/MD/CSV, captures failed/skipped without aborting, diffs edits, skips unchanged hashes, and purges deletions',
      () async {
        final mdFile = File(p.join(tempDir.path, 'broker_setup.md'));
        final txtFile = File(p.join(tempDir.path, 'incidents.txt'));
        final csvFile = File(p.join(tempDir.path, 'inventory.csv'));
        final corruptTxt = File(p.join(tempDir.path, 'corrupt.txt'));
        final unsupportedPdf = File(p.join(tempDir.path, 'manual.pdf'));

        await mdFile.writeAsString(
          '# MQTT Architecture\n\n## Broker Security\n\nEnable TLS 1.3 and mutual certificates for broker nodes.\n',
        );
        await txtFile.writeAsString(
          'Incident 2026-12-06\n\nSQL Server transaction log filled due to missing backup.\nCode: ERR-404 on gateway v2.1.0.\n',
        );
        await csvFile.writeAsString(
          'SKU,Name,Notes,Warehouse\n'
          'A-100,Sensor Alpha,,Berlin\n'
          'B-200,Gateway Beta,Requires firmware v2.1.0,Munich\n',
        );
        await corruptTxt.writeAsBytes([0x48, 0x65, 0x00, 0x00, 0xFF, 0x00]); // binary NUL bytes
        await unsupportedPdf.writeAsString('%PDF-1.7 placeholder');

        final folder = await folderRepo.addFolder(displayName: 'Engineering', locator: DocumentLocator.nativePath(tempDir.path));
        final job = await pipeline.indexFolder(folder.id);

        expect(job, isNotNull);
        expect(job!.status, IndexingJobStatus.completed);
        expect(job.totalFiles, 5);
        expect(job.processedFiles, 5);
        expect(job.failedFiles, 1);

        final docs = await documentRepo.getDocumentsByFolder(folder.id);
        final byName = {for (final d in docs) d.fileName: d};
        expect(byName['broker_setup.md']?.extractionStatus, ExtractionStatus.indexed);
        expect(byName['incidents.txt']?.extractionStatus, ExtractionStatus.indexed);
        expect(byName['inventory.csv']?.extractionStatus, ExtractionStatus.indexed);
        expect(byName['corrupt.txt']?.extractionStatus, ExtractionStatus.failed);
        expect(byName['corrupt.txt']?.errorMessage, contains('binary'));
        expect(byName['manual.pdf']?.extractionStatus, ExtractionStatus.skipped);

        final initialHash = byName['incidents.txt']!.contentHash;
        final initialIndexedAt = byName['incidents.txt']!.lastIndexedAt;
        expect(initialHash, isNotNull);

        // Re-index with NO changes -> skipped fast-path.
        final secondJob = await pipeline.indexFolder(folder.id);
        expect(secondJob!.status, IndexingJobStatus.completed);
        expect(pipeline.currentSnapshot.folderStates[folder.id]?.unchangedFiles, 3);

        // Touch mtime without changing bytes -> SHA-256 matches, chunks NOT rebuilt.
        await txtFile.setLastModified(DateTime.now().add(const Duration(seconds: 5)));
        await pipeline.indexFolder(folder.id);
        final afterTouch = (await documentRepo.getDocumentById(byName['incidents.txt']!.id))!;
        expect(afterTouch.contentHash, initialHash);
        expect(afterTouch.extractionStatus, ExtractionStatus.indexed);
        expect(afterTouch.lastIndexedAt!.millisecondsSinceEpoch, greaterThanOrEqualTo(initialIndexedAt!.millisecondsSinceEpoch));
        expect(pipeline.currentSnapshot.folderStates[folder.id]?.unchangedFiles, 3);

        // Modify content -> hash changes, old phrase vanishes, new phrase becomes searchable.
        await txtFile.writeAsString('Updated postmortem: Kafka partition rebalance resolved cleanly.\n');
        await pipeline.indexFolder(folder.id);
        final afterEdit = (await documentRepo.getDocumentById(byName['incidents.txt']!.id))!;
        expect(afterEdit.contentHash, isNot(equals(initialHash)));

        final oldQuery = await searchEngine.search(const SearchQuery(rawText: '"transaction log"'));
        expect(oldQuery.hits, isEmpty);
        final newQuery = await searchEngine.search(const SearchQuery(rawText: 'Kafka rebalance'));
        expect(newQuery.hits, hasLength(1));
        expect(newQuery.hits.first.fileName, 'incidents.txt');

        // Delete file -> removed from DB & FTS5 index on next incremental pass.
        await txtFile.delete();
        await pipeline.indexFolder(folder.id);
        expect(await documentRepo.getDocumentById(byName['incidents.txt']!.id), isNull);
        final afterDelete = await searchEngine.search(const SearchQuery(rawText: 'Kafka'));
        expect(afterDelete.hits, isEmpty);
      },
    );

    test('supports Pause, Resume, Cancel, and restart crash-recovery of persisted IndexingJobs', () async {
      for (var i = 0; i < 6; i++) {
        await File(p.join(tempDir.path, 'doc_$i.txt')).writeAsString('Document number $i discussing resilient pipelines.');
      }

      final folder = await folderRepo.addFolder(displayName: 'PauseTest', locator: DocumentLocator.nativePath(tempDir.path));
      final firstFileStarted = Completer<void>();
      final releaseFirstFile = Completer<void>();
      var readCount = 0;

      final delayedFs = _DelayedFileSystemAdapter(
        desktopFs,
        onBeforeRead: (_) async {
          readCount += 1;
          if (readCount == 1 && !firstFileStarted.isCompleted) {
            firstFileStarted.complete();
            await releaseFirstFile.future;
          }
        },
      );

      final pausedPipeline = IndexingPipeline(
        folderRepository: folderRepo,
        documentRepository: documentRepo,
        jobRepository: jobRepo,
        fileSystem: delayedFs,
        discoveryService: FolderDiscoveryService(folderRepository: folderRepo, documentRepository: documentRepo, fileSystem: delayedFs),
        worker: DocumentExtractionWorker(parserRegistry: DocumentParserRegistry.plainTextDefaults(), useIsolate: false),
        maxConcurrency: 1,
      );
      addTearDown(pausedPipeline.dispose);

      final runFuture = pausedPipeline.indexFolder(folder.id);
      await firstFileStarted.future;
      await pausedPipeline.pauseFolder(folder.id);
      releaseFirstFile.complete();

      final pausedJob = await runFuture;
      expect(pausedJob, isNotNull);
      expect(pausedJob!.status, IndexingJobStatus.paused);
      expect(pausedJob.processedFiles, lessThan(6));

      // Resume from persisted job -> finishes all remaining files.
      final resumedJob = await pausedPipeline.resumeFolder(folder.id);
      expect(resumedJob, isNotNull);
      expect(resumedJob!.id, pausedJob.id);
      expect(resumedJob.status, IndexingJobStatus.completed);
      expect(resumedJob.processedFiles, 6);

      // Simulate crash recovery: a persisted running job + a document stuck in `indexing`.
      final docs = await documentRepo.getDocumentsByFolder(folder.id);
      await documentRepo.updateExtractionStatus(docs.first.id, status: ExtractionStatus.indexing);
      final crashedJob = await jobRepo.createJob(folderId: folder.id, totalFiles: 6);
      await jobRepo.updateJob(crashedJob.copyWith(status: IndexingJobStatus.running, processedFiles: 3));

      await pausedPipeline.recoverInterruptedJobs();
      final recoveredDoc = await documentRepo.getDocumentById(docs.first.id);
      expect(recoveredDoc?.extractionStatus, ExtractionStatus.pending);
      final recoveredJob = await jobRepo.getJobById(crashedJob.id);
      expect(recoveredJob?.status, IndexingJobStatus.paused);

      // Cancel paused job cleans it up cleanly.
      await pausedPipeline.cancelFolder(folder.id);
      final cancelledJob = await jobRepo.getJobById(crashedJob.id);
      expect(cancelledJob?.status, IndexingJobStatus.cancelled);
    });
  });

  group('FtsKeywordSearchEngine ranking, filters, identifiers & anchor accuracy', () {
    test('handles phrases, identifiers, adversarial punctuation, filename boost, CSV row/col anchors, and filters', () async {
      await File(p.join(tempDir.path, 'mqtt_broker.md')).writeAsString(
        '# Broker Security\n\nConfigure TLS 1.3 and client certificates.\n\n## Diagnostics\n\nError code ERR-404 on v2.1.0.\n',
      );
      await File(
        p.join(tempDir.path, 'notes.txt'),
      ).writeAsString('General discussion mentioning broker security briefly in body text.\nSQL Server transaction log backup schedule.\n');
      await File(p.join(secondDir.path, 'devices.csv')).writeAsString(
        'ID,Device,Notes,Location\n'
        '1,Alpha,,Rack-1\n'
        '2,Beta,,Rack-9\n'
        '3,Gamma,ERR-404 timeout,Rack-12\n',
      );

      final folderA = await folderRepo.addFolder(displayName: 'Docs', locator: DocumentLocator.nativePath(tempDir.path));
      final folderB = await folderRepo.addFolder(displayName: 'Tables', locator: DocumentLocator.nativePath(secondDir.path));
      await pipeline.indexAllEnabledFolders();

      // 1. Exact quoted phrase matches only the exact phrase.
      final phraseRes = await searchEngine.search(const SearchQuery(rawText: '"transaction log"'));
      expect(phraseRes.hits, hasLength(1));
      expect(phraseRes.hits.first.fileName, 'notes.txt');
      expect(phraseRes.hits.first.highlightSpans, isNotEmpty);

      final reversedPhrase = await searchEngine.search(const SearchQuery(rawText: '"log transaction"'));
      expect(reversedPhrase.hits, isEmpty);

      // 2. Technical identifiers (`ERR-404`, `v2.1.0`) work without FTS5 syntax errors.
      final idRes = await searchEngine.search(const SearchQuery(rawText: 'ERR-404'));
      expect(idRes.hits.map((h) => h.fileName).toSet(), equals({'mqtt_broker.md', 'devices.csv'}));

      // 3. CSV anchor pinpoints exact data row & column even when earlier rows had empty cells!
      final csvHit = idRes.hits.firstWhere((h) => h.fileName == 'devices.csv');
      expect(csvHit.anchor.rowStart, 2); // 0-based row 2 == "3,Gamma,ERR-404 timeout,Rack-12"
      expect(csvHit.anchor.columnIndex, 2); // column 2 == "Notes"

      // Also test row with empty earlier cell: "Rack-9" is in column 3 (`Location`) even though `Notes` (col 2) is empty!
      final rackHit = (await searchEngine.search(const SearchQuery(rawText: 'Rack-9'))).hits.single;
      expect(rackHit.anchor.rowStart, 1);
      expect(rackHit.anchor.columnIndex, 3);

      // 4. Filename boost + heading boost places `mqtt_broker.md` ahead of `notes.txt` for `broker`.
      final brokerRes = await searchEngine.search(const SearchQuery(rawText: 'broker'));
      expect(brokerRes.hits.first.fileName, 'mqtt_broker.md');
      expect(brokerRes.hits.first.matchedFilename, isTrue);

      // 5. Pure filename search matches even when query is only in filename.
      final filenameOnly = await searchEngine.search(const SearchQuery(rawText: 'devices.csv'));
      expect(filenameOnly.hits, hasLength(1));
      expect(filenameOnly.hits.first.fileName, 'devices.csv');
      expect(filenameOnly.hits.first.matchedFilename, isTrue);

      // 6. Folder and file-type filters + sorting.
      final csvOnly = await searchEngine.search(
        const SearchQuery(
          rawText: 'ERR-404',
          filter: SearchFilter(fileTypes: {'csv'}),
        ),
      );
      expect(csvOnly.hits.map((h) => h.fileName).toList(), equals(['devices.csv']));

      final folderBOnly = await searchEngine.search(
        SearchQuery(
          rawText: 'ERR-404',
          filter: SearchFilter(folderIds: {folderB.id}),
        ),
      );
      expect(folderBOnly.hits.map((h) => h.fileName).toList(), equals(['devices.csv']));

      final sortedByName = await searchEngine.search(
        const SearchQuery(
          rawText: 'ERR-404',
          filter: SearchFilter(sortOrder: SearchSortOrder.fileNameAsc),
        ),
      );
      expect(sortedByName.hits.first.fileName, 'devices.csv');

      // 7. Disabled folder is automatically excluded from search.
      await folderRepo.setFolderEnabled(folderB.id, enabled: false);
      final afterDisable = await searchEngine.search(const SearchQuery(rawText: 'ERR-404'));
      expect(afterDisable.hits.every((h) => h.folderId == folderA.id), isTrue);

      // 8. Adversarial punctuation / reserved FTS5 operators never throw.
      for (final tricky in const ['AND OR NOT NEAR', '"unclosed phrase', '*** ((( :::', 'C++ (v2.1.0)']) {
        final res = await searchEngine.search(SearchQuery(rawText: tricky));
        expect(res.hits, isA<List<SearchHit>>());
      }
    });

    test('remains responsive to concurrent FTS5 queries while background isolate indexing runs on WAL SQLite', () async {
      // Close the setUp in-memory DB first to avoid Drift's multi-instance debug warning.
      await pipeline.dispose();
      await db.close();

      final walDbFile = File(p.join(tempDir.path, 'wal_concurrency.sqlite'));
      final walDb = FolioDatabase(NativeDatabase(walDbFile));
      final walFolderRepo = DriftFolderRepository(walDb);
      final walDocRepo = DriftDocumentRepository(walDb);
      final walJobRepo = DriftIndexingJobRepository(walDb);
      final corpusDir = await Directory.systemTemp.createTemp('folio_wal_corpus_');

      addTearDown(() async {
        await walDb.close();
        if (await corpusDir.exists()) await corpusDir.delete(recursive: true);
      });

      // Seed 120 plain-text documents for concurrent indexing + live search verification.
      for (var i = 0; i < 120; i++) {
        await File(
          p.join(corpusDir.path, 'note_${i.toString().padLeft(4, '0')}.txt'),
        ).writeAsString('Record $i\n\nTelemetry node NODE-$i uses MQTT broker TLS 1.3 with offline SQLite WAL persistence.\n');
      }

      final walPipeline = IndexingPipeline(
        folderRepository: walFolderRepo,
        documentRepository: walDocRepo,
        jobRepository: walJobRepo,
        fileSystem: desktopFs,
        discoveryService: FolderDiscoveryService(folderRepository: walFolderRepo, documentRepository: walDocRepo, fileSystem: desktopFs),
        worker: DocumentExtractionWorker(parserRegistry: DocumentParserRegistry.plainTextDefaults(), useIsolate: true),
        maxConcurrency: 4,
      );
      addTearDown(walPipeline.dispose);

      final walSearch = FtsKeywordSearchEngine(chunksDao: walDb.chunksDao);
      final folder = await walFolderRepo.addFolder(displayName: 'Corpus', locator: DocumentLocator.nativePath(corpusDir.path));

      final indexingFuture = walPipeline.indexFolder(folder.id);

      // Execute concurrent searches while the worker isolates are actively writing to WAL SQLite.
      var concurrentQueriesCompleted = 0;
      while (walPipeline.currentSnapshot.isAnyRunning || concurrentQueriesCompleted < 5) {
        final result = await walSearch.search(const SearchQuery(rawText: 'MQTT broker'));
        expect(result.elapsed.inMilliseconds, lessThan(2000));
        concurrentQueriesCompleted += 1;
        if (!walPipeline.currentSnapshot.isAnyRunning && concurrentQueriesCompleted >= 5) break;
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }

      final job = await indexingFuture;
      expect(job?.status, IndexingJobStatus.completed);
      expect(job?.processedFiles, 120);

      final finalResult = await walSearch.search(const SearchQuery(rawText: 'NODE-99'));
      expect(finalResult.hits, hasLength(1));
      expect(finalResult.hits.first.fileName, 'note_0099.txt');
    });
  });
}
