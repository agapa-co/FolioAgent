import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/data/repositories/drift_indexing_job_repository.dart';
import 'package:folio_agent/data/repositories/drift_reading_state_repository.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/services/indexing/folder_discovery_service.dart';
import 'package:folio_agent/services/indexing/indexing.dart';
import 'package:folio_agent/services/parsers/parsers.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';
import 'package:folio_agent/services/search/search.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as raw_sqlite;

import '../helpers/pdf_docx_fixture_builders.dart';

void main() {
  group('Drift v1 -> v2 schema migration & DocumentReadingState', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('folio_v1_v2_migration_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
      'upgrades a genuine v1 SQLite database to v2, creates pre-migration backup, preserves FTS5 data, and cascades reading states',
      () async {
        final dbFile = File(p.join(tempDir.path, 'folio_v1.sqlite'));

        // 1. Seed a real v1 SQLite database directly via sqlite3 (user_version = 1).
        final v1 = raw_sqlite.sqlite3.open(dbFile.path);
        try {
          v1.execute('PRAGMA foreign_keys = ON;');
          v1.execute('''
          CREATE TABLE indexed_folders (
            id TEXT NOT NULL PRIMARY KEY,
            display_name TEXT NOT NULL,
            platform_locator TEXT NOT NULL UNIQUE,
            locator_kind TEXT NOT NULL,
            enabled INTEGER NOT NULL DEFAULT 1,
            created_at INTEGER NOT NULL,
            last_scanned_at INTEGER
          );
          CREATE TABLE folder_exclusions (
            id TEXT NOT NULL PRIMARY KEY,
            folder_id TEXT NOT NULL REFERENCES indexed_folders(id) ON DELETE CASCADE,
            pattern TEXT NOT NULL,
            is_directory INTEGER NOT NULL DEFAULT 0,
            created_at INTEGER NOT NULL
          );
          CREATE TABLE indexed_documents (
            id TEXT NOT NULL PRIMARY KEY,
            folder_id TEXT NOT NULL REFERENCES indexed_folders(id) ON DELETE CASCADE,
            document_locator TEXT NOT NULL UNIQUE,
            locator_kind TEXT NOT NULL,
            root_tree_uri TEXT,
            relative_path TEXT NOT NULL,
            file_name TEXT NOT NULL,
            mime_type TEXT NOT NULL,
            file_size INTEGER NOT NULL,
            last_modified INTEGER NOT NULL,
            content_hash TEXT,
            extraction_status TEXT NOT NULL DEFAULT 'pending',
            last_indexed_at INTEGER,
            error_message TEXT
          );
          CREATE TABLE document_chunks (
            id TEXT NOT NULL PRIMARY KEY,
            document_id TEXT NOT NULL REFERENCES indexed_documents(id) ON DELETE CASCADE,
            chunk_index INTEGER NOT NULL,
            extracted_text TEXT NOT NULL,
            page_number INTEGER,
            heading TEXT,
            start_offset INTEGER,
            end_offset INTEGER,
            location_metadata TEXT
          );
          CREATE TABLE search_history_entries (
            id TEXT NOT NULL PRIMARY KEY,
            query TEXT NOT NULL,
            created_at INTEGER NOT NULL
          );
          CREATE TABLE indexing_jobs (
            id TEXT NOT NULL PRIMARY KEY,
            folder_id TEXT NOT NULL REFERENCES indexed_folders(id) ON DELETE CASCADE,
            status TEXT NOT NULL,
            total_files INTEGER NOT NULL DEFAULT 0,
            processed_files INTEGER NOT NULL DEFAULT 0,
            failed_files INTEGER NOT NULL DEFAULT 0,
            started_at INTEGER NOT NULL,
            completed_at INTEGER,
            error_message TEXT
          );
          CREATE VIRTUAL TABLE chunks_fts USING fts5(
            extracted_text,
            heading,
            id UNINDEXED,
            document_id UNINDEXED,
            content='document_chunks',
            content_rowid='rowid',
            tokenize='unicode61'
          );
          CREATE TRIGGER document_chunks_ai AFTER INSERT ON document_chunks BEGIN
            INSERT INTO chunks_fts(rowid, extracted_text, heading, id, document_id)
            VALUES (new.rowid, new.extracted_text, new.heading, new.id, new.document_id);
          END;
          CREATE TRIGGER document_chunks_ad AFTER DELETE ON document_chunks BEGIN
            INSERT INTO chunks_fts(chunks_fts, rowid, extracted_text, heading, id, document_id)
            VALUES ('delete', old.rowid, old.extracted_text, old.heading, old.id, old.document_id);
          END;
          CREATE TRIGGER document_chunks_au AFTER UPDATE ON document_chunks BEGIN
            INSERT INTO chunks_fts(chunks_fts, rowid, extracted_text, heading, id, document_id)
            VALUES ('delete', old.rowid, old.extracted_text, old.heading, old.id, old.document_id);
            INSERT INTO chunks_fts(rowid, extracted_text, heading, id, document_id)
            VALUES (new.rowid, new.extracted_text, new.heading, new.id, new.document_id);
          END;
        ''');

          final nowEpoch = DateTime.utc(2026, 5, 1).millisecondsSinceEpoch ~/ 1000;
          v1.execute(
            "INSERT INTO indexed_folders (id, display_name, platform_locator, locator_kind, enabled, created_at) "
            "VALUES ('f1', 'Reports', '/reports', 'nativePath', 1, $nowEpoch);",
          );
          v1.execute(
            "INSERT INTO indexed_documents (id, folder_id, document_locator, locator_kind, relative_path, file_name, mime_type, file_size, last_modified, content_hash, extraction_status) "
            "VALUES ('d1', 'f1', '/reports/legacy.pdf', 'nativePath', 'legacy.pdf', 'legacy.pdf', 'application/pdf', 1024, $nowEpoch, 'hash-legacy', 'indexed');",
          );
          v1.execute(
            "INSERT INTO document_chunks (id, document_id, chunk_index, extracted_text, page_number, heading) "
            "VALUES ('c1', 'd1', 0, 'Legacy migrated quarterly audit findings.', 2, 'Audit');",
          );
          v1.execute("INSERT INTO search_history_entries (id, query, created_at) VALUES ('h1', 'audit', $nowEpoch);");
          v1.execute('PRAGMA user_version = 1;');
        } finally {
          v1.close();
        }

        // 2. Reopen with FolioDatabase (v2) -> triggers automatic pre-migration backup & v1 -> v2 upgrade.
        final db = FolioDatabase(NativeDatabase(dbFile));
        addTearDown(db.close);

        final versionRow = await db.customSelect('PRAGMA user_version').getSingle();
        expect(versionRow.data.values.first, db.schemaVersion);

        // Verify automatic pre-migration backup file exists.
        final backupFile = File('${dbFile.path}.v1.bak');
        expect(db.lastMigrationBackupPath, backupFile.path);
        expect(await backupFile.exists(), isTrue);
        expect(await backupFile.length(), greaterThan(0));

        // Verify pre-existing data & FTS5 search survived migration cleanly.
        final docRepo = DriftDocumentRepository(db);
        final readingRepo = DriftReadingStateRepository(db);
        expect((await docRepo.getDocumentById('d1'))?.fileName, 'legacy.pdf');
        final ftsMatches = await db.chunksDao.searchFts('migrated');
        expect(ftsMatches, hasLength(1));
        expect(ftsMatches.first.documentId, 'd1');

        // Verify DocumentReadingState round-trip & update on upgraded DB.
        final savedState = DocumentReadingState(
          documentId: 'd1',
          pageNumber: 4,
          scrollOffset: 240.5,
          paragraphId: 'p-7',
          zoomScale: 1.35,
          updatedAt: DateTime.utc(2026, 6, 1, 12, 0),
        );
        await readingRepo.saveReadingState(savedState);
        final loaded = await readingRepo.getReadingState('d1');
        expect(loaded?.pageNumber, 4);
        expect(loaded?.scrollOffset, closeTo(240.5, 0.01));
        expect(loaded?.paragraphId, 'p-7');
        expect(loaded?.zoomScale, closeTo(1.35, 0.01));

        // Deleting parent document cascade-deletes document_reading_states via FK.
        await docRepo.deleteDocumentsByIds(['d1']);
        expect(await readingRepo.getReadingState('d1'), isNull);
      },
    );
  });

  group('End-to-end PDF/DOCX indexing, multi-passage grouping & moved-file detection', () {
    late FolioDatabase db;
    late DriftFolderRepository folderRepo;
    late DriftDocumentRepository documentRepo;
    late DriftIndexingJobRepository jobRepo;
    late DriftReadingStateRepository readingRepo;
    late Directory tempDir;
    late DesktopFileSystemAdapter desktopFs;
    late FolderDiscoveryService discovery;
    late IndexingPipeline pipeline;
    late FtsKeywordSearchEngine searchEngine;

    setUp(() async {
      db = FolioDatabase.inMemory();
      folderRepo = DriftFolderRepository(db);
      documentRepo = DriftDocumentRepository(db);
      jobRepo = DriftIndexingJobRepository(db);
      readingRepo = DriftReadingStateRepository(db);
      tempDir = await Directory.systemTemp.createTemp('folio_pdf_docx_e2e_');
      desktopFs = const DesktopFileSystemAdapter();
      discovery = FolderDiscoveryService(folderRepository: folderRepo, documentRepository: documentRepo, fileSystem: desktopFs);
      pipeline = IndexingPipeline(
        folderRepository: folderRepo,
        documentRepository: documentRepo,
        jobRepository: jobRepo,
        fileSystem: desktopFs,
        discoveryService: discovery,
        worker: DocumentExtractionWorker(parserRegistry: DocumentParserRegistry.standardDefaults(), useIsolate: true),
        maxConcurrency: 2,
      );
      searchEngine = FtsKeywordSearchEngine(chunksDao: db.chunksDao);
    });

    tearDown(() async {
      await pipeline.dispose();
      await db.close();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test(
      'indexes multi-page PDF & DOCX, groups multiple passages per document, refines DOCX paragraphs, and detects moved files',
      () async {
        final pdfFile = File(p.join(tempDir.path, 'telemetry_manual.pdf'));
        final scannedPdfFile = File(p.join(tempDir.path, 'scanned_invoice.pdf'));
        final docxFile = File(p.join(tempDir.path, 'runbook.docx'));

        await pdfFile.writeAsBytes(
          Phase3FixtureBuilders.buildPdf(
            title: 'Telemetry Manual',
            bookmarks: const [
              (title: 'Chapter 1: Telemetry Intro', pageNumber: 1),
              (title: 'Chapter 2: Failover', pageNumber: 2),
              (title: 'Chapter 3: Recovery', pageNumber: 3),
            ],
            pageTexts: const [
              'Page one introduces telemetry quorum routing for offline edge devices.',
              'Page two details telemetry failover and standby broker election.',
              'Page three covers telemetry checksum verification after restart.',
            ],
          ),
        );
        await scannedPdfFile.writeAsBytes(Phase3FixtureBuilders.buildPdf(pageTexts: const ['', '']));
        await docxFile.writeAsBytes(
          Phase3FixtureBuilders.buildDocx(
            title: 'Operations Runbook',
            author: 'Infra Team',
            documentBodyXml: '''
            <w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>Cluster Operations</w:t></w:r></w:p>
            <w:p><w:r><w:t>Standard startup sequence validates local disk permissions first.</w:t></w:r></w:p>
            <w:p><w:r><w:t>When telemetry latency spikes, inspect local queue depth immediately.</w:t></w:r></w:p>
            <w:tbl>
              <w:tr>
                <w:tc><w:p><w:r><w:t>Component</w:t></w:r></w:p></w:tc>
                <w:tc><w:p><w:r><w:t>Alert Code</w:t></w:r></w:p></w:tc>
              </w:tr>
              <w:tr>
                <w:tc><w:p><w:r><w:t>Telemetry Ingest</w:t></w:r></w:p></w:tc>
                <w:tc><w:p><w:r><w:t>TLM-505</w:t></w:r></w:p></w:tc>
              </w:tr>
            </w:tbl>
          ''',
          ),
        );

        final folder = await folderRepo.addFolder(displayName: 'Ops', locator: DocumentLocator.nativePath(tempDir.path));
        final job = await pipeline.indexFolder(folder.id);

        expect(job?.status, IndexingJobStatus.completed);
        expect(job?.failedFiles, 0);

        final docs = await documentRepo.getDocumentsByFolder(folder.id);
        final byName = {for (final d in docs) d.fileName: d};
        expect(byName['telemetry_manual.pdf']?.extractionStatus, ExtractionStatus.indexed);
        expect(byName['runbook.docx']?.extractionStatus, ExtractionStatus.indexed);
        expect(byName['scanned_invoice.pdf']?.extractionStatus, ExtractionStatus.skipped);
        expect(byName['scanned_invoice.pdf']?.errorMessage, contains('Scanned PDF'));

        // Multi-passage grouping: "telemetry" appears on all 3 PDF pages AND in DOCX prose + table!
        final result = await searchEngine.search(const SearchQuery(rawText: 'telemetry'));
        expect(result.groups, hasLength(2));

        final pdfGroup = result.groups.firstWhere((g) => g.fileName == 'telemetry_manual.pdf');
        expect(pdfGroup.hasMultiplePassages, isTrue);
        expect(pdfGroup.passages.map((p) => p.anchor.pageNumber).toSet(), equals({1, 2, 3}));

        final docxGroup = result.groups.firstWhere((g) => g.fileName == 'runbook.docx');
        expect(docxGroup.passages, isNotEmpty);

        // Exact DOCX paragraph refinement inside multi-paragraph chunk: "queue depth" is in p-2!
        final paraRes = await searchEngine.search(
          const SearchQuery(
            rawText: '"queue depth"',
            filter: SearchFilter(fileTypes: {'docx'}),
          ),
        );
        expect(paraRes.groups, hasLength(1));
        expect(paraRes.hits.first.anchor.paragraphId, 'p-2');
        expect(paraRes.hits.first.anchor.paragraphIndex, 2);
        expect(paraRes.hits.first.anchor.displayLabel, '¶ 3');

        // Exact DOCX table row anchor: "TLM-505" is in t-0-r-1!
        final tableRes = await searchEngine.search(const SearchQuery(rawText: 'TLM-505'));
        expect(tableRes.hits, hasLength(1));
        expect(tableRes.hits.first.anchor.paragraphId, 't-0-r-1');
        expect(tableRes.hits.first.anchor.tableIndex, 0);
        expect(tableRes.hits.first.anchor.rowStart, 1);
        expect(tableRes.hits.first.anchor.displayLabel, 'Table 1 · Row 2');

        // PDF file-type filter excludes DOCX cleanly.
        final pdfOnly = await searchEngine.search(
          const SearchQuery(
            rawText: 'telemetry',
            filter: SearchFilter(fileTypes: {'pdf'}),
          ),
        );
        expect(pdfOnly.groups.map((g) => g.fileName).toList(), equals(['telemetry_manual.pdf']));

        // Persist reading position on the PDF, then move & rename it inside the folder.
        final originalPdfDoc = byName['telemetry_manual.pdf']!;
        await readingRepo.saveReadingState(
          DocumentReadingState(documentId: originalPdfDoc.id, pageNumber: 3, zoomScale: 1.5, updatedAt: DateTime.utc(2026, 6, 2)),
        );

        final archiveDir = Directory(p.join(tempDir.path, 'archive'));
        await archiveDir.create();
        final movedPdfPath = p.join(archiveDir.path, 'renamed_telemetry.pdf');
        await pdfFile.rename(movedPdfPath);

        // Before rescan, findMovedFileHint detects the moved file by SHA-256 content hash!
        final hint = await discovery.findMovedFileHint(originalPdfDoc);
        expect(hint, isNotNull);
        expect(hint!.fileName, 'renamed_telemetry.pdf');
        expect(hint.relativePath, 'archive/renamed_telemetry.pdf');

        // Running scanFolder reconciles the move in-place, preserving doc ID, chunks, FTS5, and reading state!
        final rescan = await discovery.scanFolder(folder.id);
        expect(rescan.movedFiles, 1);
        expect(rescan.addedFiles, 0);
        expect(rescan.removedFiles, 0);

        final relocatedDoc = await documentRepo.getDocumentById(originalPdfDoc.id);
        expect(relocatedDoc, isNotNull);
        expect(relocatedDoc!.fileName, 'renamed_telemetry.pdf');
        expect(relocatedDoc.locator.rawValue, movedPdfPath);
        expect(relocatedDoc.extractionStatus, ExtractionStatus.indexed);

        final preservedReadingState = await readingRepo.getReadingState(originalPdfDoc.id);
        expect(preservedReadingState?.pageNumber, 3);
        expect(preservedReadingState?.zoomScale, closeTo(1.5, 0.01));

        final afterMoveSearch = await searchEngine.search(const SearchQuery(rawText: 'failover'));
        expect(afterMoveSearch.groups, hasLength(1));
        expect(afterMoveSearch.groups.first.fileName, 'renamed_telemetry.pdf');
        expect(afterMoveSearch.groups.first.primaryHit.anchor.pageNumber, 2);
      },
    );
  });
}
