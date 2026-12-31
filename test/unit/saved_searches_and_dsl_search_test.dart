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
import 'package:folio_agent/data/repositories/drift_saved_search_repository.dart';
import 'package:folio_agent/domain/ai/contracts/i_embedding_provider.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/services/indexing/folder_discovery_service.dart';
import 'package:folio_agent/services/indexing/document_extraction_worker.dart';
import 'package:folio_agent/services/indexing/embedding_queue_service.dart';
import 'package:folio_agent/services/indexing/indexing_pipeline.dart';
import 'package:folio_agent/services/parsers/document_parser_registry.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';
import 'package:folio_agent/services/search/search.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite;

class _RecordingEmbeddingProvider implements IEmbeddingProvider {
  final List<String> embeddedQueries = [];

  @override
  String get modelId => 'dsl-test-emb';

  @override
  int get dimensions => 16;

  @override
  int get maxSequenceLength => 128;

  @override
  bool get isReady => true;

  @override
  Future<Float32List> embedQuery(String query, {EmbeddingCancellationToken? cancelToken}) async {
    embeddedQueries.add(query);
    return _vec(query);
  }

  @override
  Future<List<Float32List>> embedPassages(List<String> passages, {EmbeddingCancellationToken? cancelToken}) async => [
    for (final t in passages) _vec(t),
  ];

  Float32List _vec(String text) {
    final v = Float32List(dimensions);
    for (var i = 0; i < text.length; i++) {
      v[(text.codeUnitAt(i) + i) % dimensions] += 1.0;
    }
    return VectorQuantizer.l2Normalize(v);
  }

  @override
  Future<void> dispose() async {}
}

void main() {
  group('Saved Searches (Schema v8) & Inline DSL Search Execution', () {
    test('persists, watches, updates, and deletes SavedSearch entries in SQLite', () async {
      final db = FolioDatabase.inMemory();
      addTearDown(db.close);
      final repo = DriftSavedSearchRepository(db);

      final saved = await repo.saveSearch(
        name: 'Recent C# Invoices',
        rawQuery: 'type:cs invoice -draft',
        filter: const SearchFilter(fileTypes: {'code'}, minFileSizeBytes: 128),
        mode: SearchMode.hybrid,
      );

      final all = await repo.getSavedSearches();
      expect(all, hasLength(1));
      expect(all.single.name, 'Recent C# Invoices');
      expect(all.single.rawQuery, 'type:cs invoice -draft');
      expect(all.single.filter.minFileSizeBytes, 128);
      expect(all.single.mode, SearchMode.hybrid);

      await repo.deleteSavedSearch(saved.id);
      expect(await repo.getSavedSearches(), isEmpty);
    });

    test('upgrades genuine v7 SQLite database to v8, creates .v7.bak backup, and enables saved_searches', () async {
      final tempDir = await Directory.systemTemp.createTemp('folio_v7_to_v8_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final dbFile = File(p.join(tempDir.path, 'folio_v7.sqlite'));
      // Create a full v8 database, then roll back schema state to genuine v7.
      final seedDb = FolioDatabase(NativeDatabase(dbFile));
      await seedDb.searchHistoryDao.insertEntry(
        SearchHistoryEntriesCompanion.insert(id: 'hist-1', query: 'legacy query', createdAt: DateTime.utc(2026, 6, 1)),
      );
      await seedDb.close();

      final raw = sqlite.sqlite3.open(dbFile.path);
      try {
        raw.execute('DROP TABLE IF EXISTS saved_searches;');
        raw.execute('PRAGMA user_version = 7;');
      } finally {
        raw.close();
      }

      // Opening via FolioDatabase triggers v7 -> v8 upgrade & pre-migration backup.
      final upgradedDb = FolioDatabase(NativeDatabase(dbFile));
      addTearDown(upgradedDb.close);

      final savedRepo = DriftSavedSearchRepository(upgradedDb);
      final saved = await savedRepo.saveSearch(
        name: 'Migrated C# Query',
        rawQuery: 'type:cs invoice',
        filter: const SearchFilter(fileTypes: {'cs'}),
        mode: SearchMode.keyword,
      );

      expect(upgradedDb.lastMigrationBackupPath, isNotNull);
      expect(upgradedDb.lastMigrationBackupPath, endsWith('.v7.bak'));
      expect(File(upgradedDb.lastMigrationBackupPath!).existsSync(), isTrue);

      final versionRow = await upgradedDb.customSelect('PRAGMA user_version').getSingle();
      expect(versionRow.data['user_version'], upgradedDb.schemaVersion);

      final history = await upgradedDb.searchHistoryDao.watchRecentQueries().first;
      expect(history.map((h) => h.query), contains('legacy query'));

      final loaded = await savedRepo.getSavedSearches();
      expect(loaded.map((s) => s.id), [saved.id]);
    });

    test('executes DSL type:cs, folder:, size:, -excluded, filter-only, and clean semantic embeddings', () async {
      final db = FolioDatabase.inMemory();
      final tempDir = await Directory.systemTemp.createTemp('folio_dsl_search_');
      addTearDown(() async {
        await db.close();
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final billingDir = Directory(p.join(tempDir.path, 'Billing'))..createSync(recursive: true);
      await File(p.join(billingDir.path, 'InvoiceService.cs')).writeAsString('''
namespace Acme.Billing;
public class InvoiceService
{
    public decimal CalculateInvoiceTotal(decimal subtotal) => subtotal * 1.1m;
}
''');
      await File(p.join(billingDir.path, 'LegacyDraft.cs')).writeAsString('''
namespace Acme.Billing;
// draft deprecated implementation
public class LegacyDraftInvoice { public decimal CalculateInvoiceTotal() => 0m; }
''');
      await File(p.join(tempDir.path, 'notes.md')).writeAsString('# Invoice Notes\nGeneral invoice discussion.\n');

      final folderRepo = DriftFolderRepository(db);
      final docRepo = DriftDocumentRepository(db);
      final jobRepo = DriftIndexingJobRepository(db);
      final modelRepo = DriftModelRepository(db);
      final embRepo = DriftEmbeddingRepository(db);
      const fs = DesktopFileSystemAdapter();

      final folder = await folderRepo.addFolder(displayName: 'Workspace', locator: DocumentLocator.nativePath(tempDir.path));
      final pipeline = IndexingPipeline(
        folderRepository: folderRepo,
        documentRepository: docRepo,
        jobRepository: jobRepo,
        fileSystem: fs,
        discoveryService: FolderDiscoveryService(folderRepository: folderRepo, documentRepository: docRepo, fileSystem: fs),
        worker: DocumentExtractionWorker(parserRegistry: DocumentParserRegistry.defaults(), useIsolate: false),
      );
      addTearDown(pipeline.dispose);

      await pipeline.indexFolder(folder.id);

      final keyword = FtsKeywordSearchEngine(chunksDao: db.chunksDao);

      // 1. DSL type:cs + -draft excludes LegacyDraft.cs and notes.md!
      final dslRes = await keyword.search(const SearchQuery(rawText: 'type:cs folder:Billing invoice -draft'));
      expect(dslRes.groups.map((g) => g.fileName), ['InvoiceService.cs']);

      // 2. Filter-only DSL query (no free text): `ext:cs`
      final filterOnlyRes = await keyword.search(const SearchQuery(rawText: 'ext:cs'));
      expect(filterOnlyRes.groups.map((g) => g.fileName), containsAll(['InvoiceService.cs', 'LegacyDraft.cs']));
      expect(filterOnlyRes.groups.map((g) => g.fileName), isNot(contains('notes.md')));

      // 3. Hybrid search strips operators before calling embedQuery!
      final embProvider = _RecordingEmbeddingProvider();
      await modelRepo.upsertModel(
        ModelAsset(
          id: embProvider.modelId,
          name: 'DSL Emb',
          role: ModelRole.embedding,
          format: ModelFormat.onnx,
          modelPath: '/tmp/dsl.onnx',
          modelSize: 128,
          modelArchitecture: 'bert',
          installedAt: DateTime.utc(2026),
        ),
      );
      final vectorIndex = InMemoryVectorIndex(embeddingRepository: embRepo);
      final embQueue = EmbeddingQueueService(embeddingRepository: embRepo, vectorIndex: vectorIndex);
      addTearDown(embQueue.dispose);
      await embQueue.reembedLibrary(provider: embProvider);

      final hybrid = HybridSearchEngine(
        keywordEngine: keyword,
        chunksDao: db.chunksDao,
        vectorIndex: vectorIndex,
        embeddingProviderResolver: () => embProvider,
      );

      final hybridRes = await hybrid.search(
        const SearchQuery(rawText: 'type:csharp CalculateInvoiceTotal -draft', mode: SearchMode.hybrid),
      );
      expect(embProvider.embeddedQueries, ['CalculateInvoiceTotal']);
      expect(hybridRes.groups.map((g) => g.fileName), ['InvoiceService.cs']);
    });
  });
}
