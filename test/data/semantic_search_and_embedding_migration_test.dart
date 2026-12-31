import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_embedding_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/data/repositories/drift_indexing_job_repository.dart';
import 'package:folio_agent/data/repositories/drift_model_repository.dart';
import 'package:folio_agent/data/repositories/drift_reading_state_repository.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/i_file_system_adapter.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/services/indexing/folder_discovery_service.dart';
import 'package:folio_agent/services/indexing/indexing.dart';
import 'package:folio_agent/services/parsers/parsers.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';
import 'package:folio_agent/services/search/search.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as raw_sqlite;

/// Deterministic multilingual semantic concept-space embedding provider for tests.
///
/// Maps conceptually related English paraphrases AND Persian/Arabic terms onto
/// shared dense unit vectors so conceptual & cross-lingual retrieval works
/// offline without requiring a 120 MB ONNX download during CI tests.
class _ConceptEmbeddingProvider implements IEmbeddingProvider {
  @override
  final String modelId;

  @override
  final int dimensions;

  final int axisShift;

  @override
  bool isReady = true;

  _ConceptEmbeddingProvider({required this.modelId, this.dimensions = 16, this.axisShift = 0});

  @override
  int get maxSequenceLength => 512;

  @override
  Future<Float32List> embedQuery(String query, {EmbeddingCancellationToken? cancelToken}) async {
    return _embedText(query);
  }

  @override
  Future<List<Float32List>> embedPassages(List<String> passages, {EmbeddingCancellationToken? cancelToken}) async {
    return [for (final p in passages) _embedText(p)];
  }

  Float32List _embedText(String text) {
    final lower = text.toLowerCase();
    final vec = Float32List(dimensions);

    void bump(int conceptIndex, double weight) {
      vec[(conceptIndex + axisShift) % dimensions] += weight;
    }

    // Concept 0: Network failover, outage recovery, broker redundancy, Persian "خرابی شبکه / بازیابی"
    if (_any(lower, const ['failover', 'outage', 'standby', 'broker', 'recovery', 'resilience', 'خرابی', 'بازیابی', 'شبکه', 'اضطراری'])) {
      bump(0, 3.0);
      bump(1, 0.4);
    }

    // Concept 2: Database transaction log, SQL WAL, checkpoint, Persian "پایگاه داده / تراکنش"
    if (_any(lower, const ['sqlite', 'transaction', 'wal', 'checkpoint', 'database', 'storage', 'پایگاه داده', 'تراکنش'])) {
      bump(2, 3.0);
      bump(3, 0.5);
    }

    // Concept 4: Encryption, TLS, zero-trust security, keys, Persian "رمزنگاری / امنیت"
    if (_any(lower, const ['encryption', 'tls', 'certificate', 'cipher', 'keystore', 'security', 'امنیت', 'رمزنگاری', 'کلید'])) {
      bump(4, 3.0);
      bump(5, 0.5);
    }

    // Concept 6: Finance, invoice, quarterly budget, billing
    if (_any(lower, const ['invoice', 'budget', 'quarterly', 'expense', 'revenue', 'فاکتور', 'مالی'])) {
      bump(6, 3.0);
    }

    // Small baseline background signal so every chunk produces a valid non-zero vector.
    bump(dimensions - 1, 0.05);
    return VectorQuantizer.l2NormalizeInPlace(vec);
  }

  static bool _any(String haystack, List<String> needles) {
    for (final n in needles) {
      if (haystack.contains(n)) return true;
    }
    return false;
  }

  @override
  Future<void> dispose() async {
    isReady = false;
  }
}

class _KeywordBoostReranker implements IRerankerProvider {
  @override
  final String modelId = 'reranker-local-test';

  @override
  bool isReady = true;

  final String preferredPhrase;

  _KeywordBoostReranker({required this.preferredPhrase});

  @override
  Future<List<double>> scorePairs(String query, List<String> passages, {EmbeddingCancellationToken? cancelToken}) async {
    return [for (final p in passages) p.toLowerCase().contains(preferredPhrase.toLowerCase()) ? 0.98 : 0.12];
  }

  @override
  Future<void> dispose() async {
    isReady = false;
  }
}

class _CountingFileSystemAdapter implements IFileSystemAdapter {
  final IFileSystemAdapter _inner;
  int openReadStreamCalls = 0;

  _CountingFileSystemAdapter(this._inner);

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
  Stream<List<int>> openReadStream(DocumentLocator documentLocator) {
    openReadStreamCalls += 1;
    return _inner.openReadStream(documentLocator);
  }
}

void main() {
  group('Drift v2 -> v3 schema migration & model/embedding persistence', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('folio_v2_v3_migration_');
    });

    tearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test(
      'upgrades a genuine v2 SQLite database to v3, creates .v2.bak backup, preserves FTS5 & reading states, and cascades embeddings',
      () async {
        final dbFile = File(p.join(tempDir.path, 'folio_v2.sqlite'));

        // 1. Seed a real v2 SQLite DB directly via sqlite3 (user_version = 2).
        final v2 = raw_sqlite.sqlite3.open(dbFile.path);
        try {
          v2.execute('PRAGMA foreign_keys = ON;');
          v2.execute('''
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
          CREATE TABLE document_reading_states (
            document_id TEXT NOT NULL PRIMARY KEY REFERENCES indexed_documents(id) ON DELETE CASCADE,
            page_number INTEGER,
            scroll_offset REAL,
            paragraph_id TEXT,
            zoom_scale REAL,
            updated_at INTEGER NOT NULL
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

          final nowEpoch = DateTime.utc(2026, 7, 1).millisecondsSinceEpoch ~/ 1000;
          v2.execute(
            "INSERT INTO indexed_folders (id, display_name, platform_locator, locator_kind, enabled, created_at) "
            "VALUES ('f1', 'Architecture', '/arch', 'nativePath', 1, $nowEpoch);",
          );
          v2.execute(
            "INSERT INTO indexed_documents (id, folder_id, document_locator, locator_kind, relative_path, file_name, mime_type, file_size, last_modified, content_hash, extraction_status) "
            "VALUES ('d1', 'f1', '/arch/wal_notes.md', 'nativePath', 'wal_notes.md', 'wal_notes.md', 'text/markdown', 512, $nowEpoch, 'hash-v2', 'indexed');",
          );
          v2.execute(
            "INSERT INTO document_chunks (id, document_id, chunk_index, extracted_text, heading) "
            "VALUES ('c1', 'd1', 0, 'SQLite WAL mode keeps keyword search responsive during indexing.', 'Persistence');",
          );
          v2.execute("INSERT INTO document_reading_states (document_id, page_number, updated_at) VALUES ('d1', 3, $nowEpoch);");
          v2.execute('PRAGMA user_version = 2;');
        } finally {
          v2.close();
        }

        // 2. Reopen with FolioDatabase (v3) -> triggers automatic .v2.bak backup & v2 -> v3 upgrade.
        final db = FolioDatabase(NativeDatabase(dbFile));
        addTearDown(db.close);

        final versionRow = await db.customSelect('PRAGMA user_version').getSingle();
        expect(versionRow.data.values.first, db.schemaVersion);

        final backupFile = File('${dbFile.path}.v2.bak');
        expect(db.lastMigrationBackupPath, backupFile.path);
        expect(await backupFile.exists(), isTrue);
        expect(await backupFile.length(), greaterThan(0));

        // Pre-existing FTS5 & DocumentReadingState data survive cleanly.
        expect((await db.chunksDao.searchFts('responsive')).single.documentId, 'd1');
        expect((await DriftReadingStateRepository(db).getReadingState('d1'))?.pageNumber, 3);

        // Verify ModelAsset, ModelConfiguration & DocumentEmbedding CRUD + FK cascade.
        final modelRepo = DriftModelRepository(db);
        final embRepo = DriftEmbeddingRepository(db);

        final model = ModelAsset(
          id: 'e5-small-v3',
          name: 'Multilingual E5 Small',
          role: ModelRole.embedding,
          format: ModelFormat.onnx,
          modelPath: '/models/e5/model.onnx',
          tokenizerPath: '/models/e5/tokenizer.json',
          modelSize: 124000000,
          modelArchitecture: 'xlm-roberta',
          quantization: 'INT8',
          license: 'MIT',
          checksum: 'a' * 64,
          embeddingDimensions: 4,
          maxSequenceLength: 512,
          queryPrefix: 'query: ',
          passagePrefix: 'passage: ',
          installedAt: DateTime.utc(2026, 7, 2),
        );
        await modelRepo.upsertModel(model);
        await modelRepo.setActiveModelForRole(ModelRole.embedding, model.id);
        expect((await modelRepo.getActiveModelForRole(ModelRole.embedding))?.id, model.id);

        final blob = VectorQuantizer.encodeInt8(VectorQuantizer.l2Normalize(const [1.0, 2.0, 3.0, 4.0]));
        await embRepo.upsertEmbeddings([
          DocumentEmbeddingRecord(
            id: 'emb-1',
            chunkId: 'c1',
            embeddingModelId: model.id,
            vectorData: blob.bytes,
            vectorDimensions: 4,
            quantization: VectorQuantization.int8,
            vectorScale: blob.scale,
            createdAt: DateTime.utc(2026, 7, 2),
          ),
        ]);

        final coverage = await embRepo.getCoverageStats(model.id);
        expect(coverage.totalChunks, 1);
        expect(coverage.embeddedChunks, 1);

        // Deleting model cascade-deletes its ModelConfiguration and DocumentEmbedding rows while leaving DocumentChunks untouched!
        await modelRepo.deleteModel(model.id);
        expect(await modelRepo.getActiveModelForRole(ModelRole.embedding), isNull);
        expect(await embRepo.loadVectorsForModel(model.id), isEmpty);
        expect(await DriftDocumentRepository(db).getChunkById('c1'), isNotNull);
      },
    );
  });

  group('End-to-end semantic/hybrid search, chunk-only re-embedding & reranking', () {
    late FolioDatabase db;
    late DriftFolderRepository folderRepo;
    late DriftDocumentRepository docRepo;
    late DriftIndexingJobRepository jobRepo;
    late DriftModelRepository modelRepo;
    late DriftEmbeddingRepository embRepo;
    late InMemoryVectorIndex vectorIndex;
    late EmbeddingQueueService embeddingQueue;
    late Directory tempDir;
    late _CountingFileSystemAdapter countingFs;
    late IndexingPipeline pipeline;
    late FtsKeywordSearchEngine keywordEngine;

    IEmbeddingProvider? activeProvider;
    IRerankerProvider? activeReranker;
    late HybridSearchEngine hybridEngine;

    setUp(() async {
      db = FolioDatabase.inMemory();
      folderRepo = DriftFolderRepository(db);
      docRepo = DriftDocumentRepository(db);
      jobRepo = DriftIndexingJobRepository(db);
      modelRepo = DriftModelRepository(db);
      embRepo = DriftEmbeddingRepository(db);
      vectorIndex = InMemoryVectorIndex(embeddingRepository: embRepo);
      embeddingQueue = EmbeddingQueueService(embeddingRepository: embRepo, vectorIndex: vectorIndex, batchSize: 4);
      tempDir = await Directory.systemTemp.createTemp('folio_semantic_e2e_');
      countingFs = _CountingFileSystemAdapter(const DesktopFileSystemAdapter());

      pipeline = IndexingPipeline(
        folderRepository: folderRepo,
        documentRepository: docRepo,
        jobRepository: jobRepo,
        fileSystem: countingFs,
        discoveryService: FolderDiscoveryService(folderRepository: folderRepo, documentRepository: docRepo, fileSystem: countingFs),
        worker: DocumentExtractionWorker(parserRegistry: DocumentParserRegistry.defaults(), useIsolate: false),
      );
      keywordEngine = FtsKeywordSearchEngine(chunksDao: db.chunksDao);
      hybridEngine = HybridSearchEngine(
        keywordEngine: keywordEngine,
        chunksDao: db.chunksDao,
        vectorIndex: vectorIndex,
        embeddingProviderResolver: () => activeProvider,
        rerankerProviderResolver: () => activeReranker,
      );
    });

    tearDown(() async {
      await embeddingQueue.dispose();
      await pipeline.dispose();
      await vectorIndex.clear();
      await db.close();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test(
      'retrieves paraphrased & Persian cross-lingual concepts offline without any LLM, applies RRF + reranking, and migrates models without re-parsing files',
      () async {
        final opsDir = Directory(p.join(tempDir.path, 'ops'))..createSync();
        final financeDir = Directory(p.join(tempDir.path, 'finance'))..createSync();

        await File(p.join(opsDir.path, 'broker_runbook.md')).writeAsString(
          '# Broker High Availability\n\n'
          'When the primary message broker goes down, automatic standby failover promotes a replica within 3 seconds and resumes queue delivery.\n\n'
          '## Error Codes\n\n'
          'Alert code ERR-503 indicates standby broker election in progress.\n',
        );
        await File(p.join(opsDir.path, 'security_policy.txt')).writeAsString(
          'Zero-Trust Transport Policy\n\n'
          'All local endpoints must enforce TLS 1.3 cipher suites and OS keystore protection for credentials.\n',
        );
        await File(p.join(opsDir.path, 'sqlite_notes.md')).writeAsString(
          '# SQLite WAL Internals\n\n'
          'Write-ahead logging allows concurrent readers while background write checkpoints flush transactions safely.\n',
        );
        await File(p.join(financeDir.path, 'q3_budget.txt')).writeAsString(
          'Quarterly Expense Report\n\n'
          'Approved invoice totals and quarterly revenue forecast for operations.\n',
        );

        final opsFolder = await folderRepo.addFolder(displayName: 'Ops', locator: DocumentLocator.nativePath(opsDir.path));
        final financeFolder = await folderRepo.addFolder(displayName: 'Finance', locator: DocumentLocator.nativePath(financeDir.path));

        await pipeline.indexAllEnabledFolders();
        final readsAfterInitialIndexing = countingFs.openReadStreamCalls;
        expect(readsAfterInitialIndexing, greaterThan(0));

        // 1. With ZERO embedding models installed, Hybrid & Semantic gracefully fall back to offline FTS5 keyword search.
        final noModelHybrid = await hybridEngine.search(const SearchQuery(rawText: 'ERR-503', mode: SearchMode.hybrid));
        expect(noModelHybrid.executedMode, SearchMode.keyword);
        expect(noModelHybrid.fallbackNotice, isNotNull);
        expect(noModelHybrid.groups.single.fileName, 'broker_runbook.md');

        // 2. Register & activate Model A (independent of any chat LLM).
        final modelA = ModelAsset(
          id: 'model-e5-small',
          name: 'Multilingual E5 Small',
          role: ModelRole.embedding,
          format: ModelFormat.onnx,
          modelPath: '/local/e5_small.onnx',
          modelSize: 120000000,
          modelArchitecture: 'xlm-roberta',
          embeddingDimensions: 16,
          installedAt: DateTime.utc(2026, 7, 1),
        );
        await modelRepo.upsertModel(modelA);
        await modelRepo.setActiveModelForRole(ModelRole.embedding, modelA.id);
        activeProvider = _ConceptEmbeddingProvider(modelId: modelA.id, dimensions: 16, axisShift: 0);

        final migrationA = await embeddingQueue.reembedLibrary(provider: activeProvider!, modelName: modelA.name);
        expect(migrationA.embeddedChunks, greaterThanOrEqualTo(4));
        expect(migrationA.pendingChunks, 0);

        // CRITICAL INVARIANT: Embedding computed strictly from persisted DocumentChunks -> ZERO file re-reads!
        expect(countingFs.openReadStreamCalls, equals(readsAfterInitialIndexing));

        // 3. Paraphrased conceptual query (ZERO lexical overlap with "broker_runbook.md"!):
        final kwOnlyMiss = await hybridEngine.search(const SearchQuery(rawText: 'service outage resilience', mode: SearchMode.keyword));
        expect(kwOnlyMiss.groups, isEmpty);

        final semanticParaphrase = await hybridEngine.search(
          const SearchQuery(rawText: 'service outage resilience', mode: SearchMode.semantic),
        );
        expect(semanticParaphrase.executedMode, SearchMode.semantic);
        expect(semanticParaphrase.fallbackNotice, isNull);
        expect(semanticParaphrase.groups, isNotEmpty);
        expect(semanticParaphrase.groups.first.fileName, 'broker_runbook.md');
        expect(semanticParaphrase.groups.first.primaryHit.matchOrigin, SearchMatchOrigin.semantic);
        expect(semanticParaphrase.groups.first.primaryHit.anchor.heading, isNotNull); // Source anchor heading preserved!

        // 4. Cross-lingual Persian query retrieving English security/failover docs offline!
        final persianQuery = await hybridEngine.search(const SearchQuery(rawText: 'امنیت رمزنگاری کلید', mode: SearchMode.semantic));
        expect(persianQuery.groups, isNotEmpty);
        expect(persianQuery.groups.first.fileName, 'security_policy.txt');

        final persianFailover = await hybridEngine.search(const SearchQuery(rawText: 'بازیابی خرابی شبکه', mode: SearchMode.hybrid));
        expect(persianFailover.executedMode, SearchMode.hybrid);
        expect(persianFailover.groups.first.fileName, 'broker_runbook.md');

        // 5. Hybrid RRF combines exact keyword hit + semantic hit and respects folder & file-type pre-filters.
        final hybridScoped = await hybridEngine.search(
          SearchQuery(
            rawText: 'quarterly invoice',
            mode: SearchMode.hybrid,
            filter: SearchFilter(folderIds: {financeFolder.id}),
          ),
        );
        expect(hybridScoped.groups, hasLength(1));
        expect(hybridScoped.groups.single.fileName, 'q3_budget.txt');
        expect(hybridScoped.groups.single.primaryHit.matchOrigin, SearchMatchOrigin.hybrid);

        final mdOnlyOps = await hybridEngine.search(
          SearchQuery(
            rawText: 'database checkpoint storage',
            mode: SearchMode.hybrid,
            filter: SearchFilter(folderIds: {opsFolder.id}, fileTypes: const {'md'}),
          ),
        );
        expect(mdOnlyOps.groups.every((g) => g.fileName.endsWith('.md')), isTrue);
        expect(mdOnlyOps.groups.first.fileName, 'sqlite_notes.md');

        // 6. Optional local cross-encoder reranker reorders candidates in High quality mode!
        activeReranker = _KeywordBoostReranker(preferredPhrase: 'cipher suites');
        final reranked = await hybridEngine.search(
          const SearchQuery(rawText: 'operations policy', mode: SearchMode.hybrid),
          rankingConfig: const SearchRankingConfig(
            preferredMode: SearchMode.hybrid,
            profile: SearchPerformanceProfile.highQuality,
            enableReranker: true,
            minSemanticSimilarity: -1.0,
          ),
        );
        expect(reranked.rerankerApplied, isTrue);
        expect(reranked.groups.first.fileName, 'security_policy.txt');
        expect(reranked.groups.first.primaryHit.reranked, isTrue);
        expect(reranked.groups.first.primaryHit.matchOrigin, SearchMatchOrigin.reranked);

        // 7. Switch active embedding model from Model A -> Model B: chunk-only re-embedding with ZERO file re-reads!
        final modelB = ModelAsset(
          id: 'model-minilm-v2',
          name: 'Multilingual MiniLM L12 v2',
          role: ModelRole.embedding,
          format: ModelFormat.onnx,
          modelPath: '/local/minilm.onnx',
          modelSize: 118000000,
          modelArchitecture: 'bert-minilm',
          embeddingDimensions: 16,
          installedAt: DateTime.utc(2026, 7, 2),
        );
        await modelRepo.upsertModel(modelB);
        await modelRepo.setActiveModelForRole(ModelRole.embedding, modelB.id);
        activeProvider = _ConceptEmbeddingProvider(modelId: modelB.id, dimensions: 16, axisShift: 5);
        activeReranker = null;

        final migrationB = await embeddingQueue.reembedLibrary(provider: activeProvider!, modelName: modelB.name);
        expect(migrationB.embeddedChunks, equals(migrationA.embeddedChunks));
        expect(migrationB.pendingChunks, 0);
        // Still ZERO additional file reads during model switch!
        expect(countingFs.openReadStreamCalls, equals(readsAfterInitialIndexing));

        // Semantic search works immediately on Model B's shifted vector space too!
        final afterSwitch = await hybridEngine.search(const SearchQuery(rawText: 'بازیابی خرابی شبکه', mode: SearchMode.semantic));
        expect(afterSwitch.groups.first.fileName, 'broker_runbook.md');
      },
    );
  });
}
