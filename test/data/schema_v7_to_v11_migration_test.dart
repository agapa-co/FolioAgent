import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_conversation_repository.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/data/repositories/drift_knowledge_repository.dart';
import 'package:folio_agent/data/repositories/drift_memory_repository.dart';
import 'package:folio_agent/data/repositories/drift_provider_repository.dart';
import 'package:folio_agent/data/repositories/drift_revisions_sync_repository.dart';
import 'package:folio_agent/data/repositories/drift_saved_search_repository.dart';
import 'package:folio_agent/data/repositories/drift_workflows_study_repository.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/app_backup.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/knowledge/knowledge.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/domain/sync/sync.dart';
import 'package:folio_agent/services/backup/app_backup_service.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite;

/// Creates the exact v1–v7 Drift SQLite baseline schema used by FolioAgent v0.4.0.
void _createV7BaselineSchema(sqlite.Database db) {
  db.execute('''
    CREATE TABLE indexed_folders (
      id TEXT NOT NULL PRIMARY KEY,
      display_name TEXT NOT NULL,
      platform_locator TEXT NOT NULL UNIQUE,
      locator_kind TEXT NOT NULL,
      enabled INTEGER NOT NULL DEFAULT 1,
      created_at INTEGER NOT NULL,
      last_scanned_at INTEGER
    );
  ''');
  db.execute('''
    CREATE TABLE folder_exclusions (
      id TEXT NOT NULL PRIMARY KEY,
      folder_id TEXT NOT NULL REFERENCES indexed_folders(id) ON DELETE CASCADE,
      pattern TEXT NOT NULL,
      is_directory INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL
    );
  ''');
  db.execute('''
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
  ''');
  db.execute('''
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
  ''');
  db.execute('''
    CREATE TABLE search_history_entries (
      id TEXT NOT NULL PRIMARY KEY,
      query TEXT NOT NULL,
      created_at INTEGER NOT NULL
    );
  ''');
  db.execute('''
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
  ''');
  db.execute('''
    CREATE TABLE document_reading_states (
      document_id TEXT NOT NULL PRIMARY KEY REFERENCES indexed_documents(id) ON DELETE CASCADE,
      page_number INTEGER,
      scroll_offset REAL,
      paragraph_id TEXT,
      zoom_scale REAL,
      updated_at INTEGER NOT NULL
    );
  ''');
  db.execute('''
    CREATE TABLE model_assets (
      id TEXT NOT NULL PRIMARY KEY,
      name TEXT NOT NULL,
      model_type TEXT NOT NULL,
      model_format TEXT NOT NULL,
      model_path TEXT NOT NULL,
      tokenizer_path TEXT,
      model_size INTEGER NOT NULL,
      model_architecture TEXT NOT NULL,
      quantization TEXT,
      license TEXT,
      checksum TEXT,
      download_source TEXT,
      embedding_dimensions INTEGER,
      max_sequence_length INTEGER,
      pooling_strategy TEXT NOT NULL DEFAULT 'mean',
      query_prefix TEXT,
      passage_prefix TEXT,
      metadata_json TEXT,
      installed_at INTEGER NOT NULL
    );
  ''');
  db.execute('''
    CREATE TABLE model_configurations (
      id TEXT NOT NULL PRIMARY KEY,
      model_asset_id TEXT NOT NULL REFERENCES model_assets(id) ON DELETE CASCADE,
      role TEXT NOT NULL,
      configuration_json TEXT NOT NULL DEFAULT '{}',
      is_default INTEGER NOT NULL DEFAULT 0
    );
  ''');
  db.execute('''
    CREATE TABLE document_embeddings (
      id TEXT NOT NULL PRIMARY KEY,
      chunk_id TEXT NOT NULL REFERENCES document_chunks(id) ON DELETE CASCADE,
      embedding_model_id TEXT NOT NULL REFERENCES model_assets(id) ON DELETE CASCADE,
      vector_data BLOB NOT NULL,
      vector_dimensions INTEGER NOT NULL,
      quantization TEXT NOT NULL DEFAULT 'int8',
      vector_scale REAL NOT NULL DEFAULT 1.0,
      created_at INTEGER NOT NULL,
      UNIQUE(chunk_id, embedding_model_id)
    );
  ''');
  db.execute('''
    CREATE TABLE provider_configurations (
      id TEXT NOT NULL PRIMARY KEY,
      provider_type TEXT NOT NULL,
      name TEXT NOT NULL,
      endpoint TEXT NOT NULL,
      encrypted_api_key_reference TEXT,
      model_identifier TEXT NOT NULL,
      configuration_json TEXT NOT NULL DEFAULT '{}',
      enabled INTEGER NOT NULL DEFAULT 0,
      is_default INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    );
  ''');
  db.execute('''
    CREATE TABLE agent_conversations (
      id TEXT NOT NULL PRIMARY KEY,
      title TEXT NOT NULL,
      provider_id TEXT REFERENCES provider_configurations(id) ON DELETE SET NULL,
      model_id TEXT,
      agent_mode TEXT NOT NULL DEFAULT 'general_assistant',
      retrieval_settings_json TEXT,
      context_cleared_at INTEGER,
      memory_summary TEXT,
      memory_summary_updated_at INTEGER,
      memory_summary_up_to_sequence INTEGER,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    );
  ''');
  db.execute('''
    CREATE TABLE agent_messages (
      id TEXT NOT NULL PRIMARY KEY,
      conversation_id TEXT NOT NULL REFERENCES agent_conversations(id) ON DELETE CASCADE,
      role TEXT NOT NULL,
      content TEXT NOT NULL,
      created_at INTEGER NOT NULL,
      sequence_number INTEGER NOT NULL DEFAULT 0,
      token_usage_metadata TEXT,
      tool_activity_json TEXT,
      is_error INTEGER NOT NULL DEFAULT 0
    );
  ''');
  db.execute('''
    CREATE TABLE agent_citations (
      id TEXT NOT NULL PRIMARY KEY,
      message_id TEXT NOT NULL REFERENCES agent_messages(id) ON DELETE CASCADE,
      document_id TEXT NOT NULL REFERENCES indexed_documents(id) ON DELETE CASCADE,
      chunk_id TEXT NOT NULL REFERENCES document_chunks(id) ON DELETE CASCADE,
      citation_order INTEGER NOT NULL
    );
  ''');
  db.execute('''
    CREATE TABLE model_download_tasks (
      id TEXT NOT NULL PRIMARY KEY,
      display_name TEXT NOT NULL,
      role TEXT NOT NULL,
      format TEXT NOT NULL,
      source_url TEXT NOT NULL,
      destination_path TEXT NOT NULL,
      expected_sha256 TEXT,
      downloaded_bytes INTEGER NOT NULL DEFAULT 0,
      total_bytes INTEGER NOT NULL DEFAULT 0,
      status TEXT NOT NULL DEFAULT 'idle',
      error_message TEXT,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    );
  ''');
  db.execute('''
    CREATE TABLE agent_memories (
      id TEXT NOT NULL PRIMARY KEY,
      category TEXT NOT NULL DEFAULT 'fact',
      title TEXT,
      content TEXT NOT NULL,
      enabled INTEGER NOT NULL DEFAULT 1,
      source_conversation_id TEXT REFERENCES agent_conversations(id) ON DELETE SET NULL,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    );
  ''');
}

void _seedV7BaselineData(sqlite.Database db) {
  db.execute(
    "INSERT INTO indexed_folders (id, display_name, platform_locator, locator_kind, enabled, created_at) "
    "VALUES ('f-1', 'Research', '/vault/research', 'nativePath', 1, 1750000000);",
  );
  db.execute(
    "INSERT INTO indexed_documents (id, folder_id, document_locator, locator_kind, relative_path, file_name, mime_type, file_size, last_modified, extraction_status) "
    "VALUES ('d-1', 'f-1', '/vault/research/architecture.md', 'nativePath', 'architecture.md', 'architecture.md', 'text/markdown', 1024, 1750000000, 'indexed');",
  );
  db.execute(
    "INSERT INTO document_chunks (id, document_id, chunk_index, extracted_text, page_number, heading) "
    "VALUES ('ch-1', 'd-1', 0, 'Offline privacy-first retrieval architecture.', 1, 'Overview');",
  );
  db.execute(
    "INSERT INTO agent_conversations (id, title, agent_mode, memory_summary, memory_summary_up_to_sequence, created_at, updated_at) "
    "VALUES ('c-1', 'Legacy v7 Chat', 'hybrid', '- Discussed architecture.', 2, 1750000000, 1750000010);",
  );
  db.execute(
    "INSERT INTO agent_messages (id, conversation_id, role, content, created_at, sequence_number, is_error) "
    "VALUES ('m-1', 'c-1', 'user', 'Summarize architecture', 1750000001, 1, 0);",
  );
  db.execute(
    "INSERT INTO agent_memories (id, category, title, content, enabled, source_conversation_id, created_at, updated_at) "
    "VALUES ('mem-1', 'fact', 'Focus', 'Zero-network offline architecture.', 1, 'c-1', 1750000000, 1750000000);",
  );
}

void _addV8Schema(sqlite.Database db) {
  db.execute('''
    CREATE TABLE saved_searches (
      id TEXT NOT NULL PRIMARY KEY,
      name TEXT NOT NULL,
      raw_query TEXT NOT NULL,
      filter_json TEXT NOT NULL DEFAULT '{}',
      search_mode TEXT NOT NULL DEFAULT 'hybrid',
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    );
  ''');
  db.execute(
    "INSERT INTO saved_searches (id, name, raw_query, filter_json, search_mode, created_at, updated_at) "
    "VALUES ('ss-1', 'Arch Docs', 'type:md architecture', '{}', 'hybrid', 1750000100, 1750000100);",
  );
}

void _addV9Schema(sqlite.Database db) {
  db.execute('''
    CREATE TABLE tags (
      id TEXT NOT NULL PRIMARY KEY,
      name TEXT NOT NULL UNIQUE,
      parent_id TEXT REFERENCES tags(id) ON DELETE SET NULL,
      color_token TEXT NOT NULL DEFAULT 'neutral',
      created_at INTEGER NOT NULL
    );
  ''');
  db.execute('''
    CREATE TABLE document_tags (
      document_id TEXT NOT NULL REFERENCES indexed_documents(id) ON DELETE CASCADE,
      tag_id TEXT NOT NULL REFERENCES tags(id) ON DELETE CASCADE,
      created_at INTEGER NOT NULL,
      PRIMARY KEY (document_id, tag_id)
    );
  ''');
  db.execute('''
    CREATE TABLE collections (
      id TEXT NOT NULL PRIMARY KEY,
      name TEXT NOT NULL,
      description TEXT NOT NULL DEFAULT '',
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    );
  ''');
  db.execute('''
    CREATE TABLE collection_documents (
      collection_id TEXT NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
      document_id TEXT NOT NULL REFERENCES indexed_documents(id) ON DELETE CASCADE,
      added_at INTEGER NOT NULL,
      PRIMARY KEY (collection_id, document_id)
    );
  ''');
  db.execute('''
    CREATE TABLE document_bookmarks (
      id TEXT NOT NULL PRIMARY KEY,
      document_id TEXT NOT NULL REFERENCES indexed_documents(id) ON DELETE CASCADE,
      label TEXT NOT NULL,
      anchor_json TEXT NOT NULL DEFAULT '{}',
      created_at INTEGER NOT NULL
    );
  ''');
  db.execute('''
    CREATE TABLE document_annotations (
      id TEXT NOT NULL PRIMARY KEY,
      document_id TEXT NOT NULL REFERENCES indexed_documents(id) ON DELETE CASCADE,
      chunk_id TEXT REFERENCES document_chunks(id) ON DELETE SET NULL,
      kind TEXT NOT NULL DEFAULT 'highlight',
      quote_text TEXT NOT NULL DEFAULT '',
      note_markdown TEXT NOT NULL DEFAULT '',
      color_token TEXT NOT NULL DEFAULT 'amber',
      anchor_json TEXT NOT NULL DEFAULT '{}',
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    );
  ''');
  db.execute('''
    CREATE VIRTUAL TABLE annotations_fts USING fts5(
      quote_text,
      note_markdown,
      id UNINDEXED,
      document_id UNINDEXED,
      content='document_annotations',
      content_rowid='rowid',
      tokenize='unicode61'
    );
  ''');
  db.execute('''
    CREATE TRIGGER document_annotations_ai AFTER INSERT ON document_annotations BEGIN
      INSERT INTO annotations_fts(rowid, quote_text, note_markdown, id, document_id)
      VALUES (new.rowid, new.quote_text, new.note_markdown, new.id, new.document_id);
    END;
  ''');
  db.execute('''
    CREATE TRIGGER document_annotations_ad AFTER DELETE ON document_annotations BEGIN
      INSERT INTO annotations_fts(annotations_fts, rowid, quote_text, note_markdown, id, document_id)
      VALUES ('delete', old.rowid, old.quote_text, old.note_markdown, old.id, old.document_id);
    END;
  ''');
  db.execute('''
    CREATE TRIGGER document_annotations_au AFTER UPDATE ON document_annotations BEGIN
      INSERT INTO annotations_fts(annotations_fts, rowid, quote_text, note_markdown, id, document_id)
      VALUES ('delete', old.rowid, old.quote_text, old.note_markdown, old.id, old.document_id);
      INSERT INTO annotations_fts(rowid, quote_text, note_markdown, id, document_id)
      VALUES (new.rowid, new.quote_text, new.note_markdown, new.id, new.document_id);
    END;
  ''');

  db.execute("INSERT INTO tags (id, name, color_token, created_at) VALUES ('t-1', 'research', 'cobalt', 1750000200);");
  db.execute("INSERT INTO document_tags (document_id, tag_id, created_at) VALUES ('d-1', 't-1', 1750000200);");
  db.execute(
    "INSERT INTO collections (id, name, description, created_at, updated_at) "
    "VALUES ('col-1', 'Core Specs', 'Primary references', 1750000200, 1750000200);",
  );
  db.execute("INSERT INTO collection_documents (collection_id, document_id, added_at) VALUES ('col-1', 'd-1', 1750000200);");
  db.execute(
    "INSERT INTO document_bookmarks (id, document_id, label, anchor_json, created_at) "
    "VALUES ('bm-1', 'd-1', 'Key invariant', '{\"pageNumber\":1}', 1750000200);",
  );
  db.execute(
    "INSERT INTO document_annotations (id, document_id, chunk_id, kind, quote_text, note_markdown, color_token, anchor_json, created_at, updated_at) "
    "VALUES ('ann-1', 'd-1', 'ch-1', 'highlight', 'Offline privacy-first', 'Preserved across v9 upgrade', 'amber', '{\"pageNumber\":1}', 1750000200, 1750000200);",
  );
}

void _addV10Schema(sqlite.Database db) {
  db.execute('ALTER TABLE agent_conversations ADD COLUMN is_pinned INTEGER NOT NULL DEFAULT 0;');
  db.execute('ALTER TABLE agent_messages ADD COLUMN parent_message_id TEXT;');
  db.execute('ALTER TABLE agent_messages ADD COLUMN branch_label TEXT;');
  db.execute('''
    CREATE TABLE ephemeral_attachments (
      id TEXT NOT NULL PRIMARY KEY,
      conversation_id TEXT NOT NULL REFERENCES agent_conversations(id) ON DELETE CASCADE,
      file_name TEXT NOT NULL,
      mime_type TEXT NOT NULL,
      scratch_path TEXT NOT NULL,
      file_size_bytes INTEGER NOT NULL DEFAULT 0,
      chunk_count INTEGER NOT NULL DEFAULT 0,
      is_image INTEGER NOT NULL DEFAULT 0,
      image_width INTEGER,
      image_height INTEGER,
      created_at INTEGER NOT NULL
    );
  ''');
  db.execute('''
    CREATE TABLE custom_workflows (
      id TEXT NOT NULL PRIMARY KEY,
      title TEXT NOT NULL,
      description TEXT NOT NULL DEFAULT '',
      icon_name TEXT NOT NULL DEFAULT 'auto_awesome',
      prompt_template TEXT NOT NULL,
      agent_mode TEXT NOT NULL DEFAULT 'document_only',
      scope_json TEXT NOT NULL DEFAULT '{}',
      output_format TEXT NOT NULL DEFAULT 'markdown',
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    );
  ''');
  db.execute('''
    CREATE TABLE study_flashcards (
      id TEXT NOT NULL PRIMARY KEY,
      document_id TEXT NOT NULL REFERENCES indexed_documents(id) ON DELETE CASCADE,
      chunk_id TEXT REFERENCES document_chunks(id) ON DELETE SET NULL,
      front TEXT NOT NULL,
      back TEXT NOT NULL,
      hint TEXT,
      due_at INTEGER NOT NULL,
      ease_factor REAL NOT NULL DEFAULT 2.5,
      interval_days INTEGER NOT NULL DEFAULT 0,
      repetitions INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    );
  ''');

  db.execute("UPDATE agent_conversations SET is_pinned = 1 WHERE id = 'c-1';");
  db.execute(
    "INSERT INTO agent_messages (id, conversation_id, role, content, created_at, sequence_number, parent_message_id, branch_label, is_error) "
    "VALUES ('m-2', 'c-1', 'assistant', 'Branched answer', 1750000300, 2, 'm-1', 'Retry 1', 0);",
  );
  db.execute(
    "INSERT INTO ephemeral_attachments (id, conversation_id, file_name, mime_type, scratch_path, file_size_bytes, chunk_count, is_image, created_at) "
    "VALUES ('ep-1', 'c-1', 'quick.txt', 'text/plain', '/tmp/quick.txt', 128, 1, 0, 1750000300);",
  );
  db.execute(
    "INSERT INTO custom_workflows (id, title, prompt_template, agent_mode, output_format, created_at, updated_at) "
    "VALUES ('wf-1', 'Audit Checklist', 'Review {{file}} for risks', 'document_only', 'json', 1750000300, 1750000300);",
  );
  db.execute(
    "INSERT INTO study_flashcards (id, document_id, chunk_id, front, back, due_at, ease_factor, interval_days, repetitions, created_at, updated_at) "
    "VALUES ('fc-1', 'd-1', 'ch-1', 'Are original user files modified?', 'Original user files stay read-only.', 1750000300, 2.5, 1, 1, 1750000300, 1750000300);",
  );
}

void main() {
  group('Schema Evolution (v7 -> v8 -> v9 -> v10 -> v11), Backups & Integrity', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('folio_schema_v7_v11_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('upgrades genuine v7 SQLite database to v11 with .v7.bak backup and preserves all legacy rows', () async {
      final dbFile = File(p.join(tempDir.path, 'legacy_v7.sqlite'));
      final raw = sqlite.sqlite3.open(dbFile.path);
      try {
        _createV7BaselineSchema(raw);
        _seedV7BaselineData(raw);
        raw.execute('PRAGMA user_version = 7;');
      } finally {
        raw.close();
      }

      final db = FolioDatabase(NativeDatabase(dbFile));
      addTearDown(db.close);

      final userVersion = (await db.customSelect('PRAGMA user_version').getSingle()).data.values.first;
      expect(userVersion, 11);
      expect(db.lastMigrationBackupPath, '${dbFile.path}.v7.bak');
      expect(File('${dbFile.path}.v7.bak').existsSync(), isTrue);

      // Verify legacy v7 rows survived cleanly.
      final convRepo = DriftConversationRepository(db);
      final conv = await convRepo.getConversationById('c-1');
      expect(conv, isNotNull);
      expect(conv!.title, 'Legacy v7 Chat');
      expect(conv.isPinned, isFalse);
      expect(conv.memorySummary, '- Discussed architecture.');

      final memRepo = DriftMemoryRepository(db);
      expect((await memRepo.getMemories()).single.id, 'mem-1');

      // Verify all v8, v9, v10, and v11 tables & FTS triggers are immediately usable.
      final savedRepo = DriftSavedSearchRepository(db);
      await savedRepo.saveSearch(name: 'My Filter', rawQuery: 'type:md', filter: const SearchFilter(), mode: SearchMode.hybrid);
      expect(await savedRepo.getSavedSearches(), hasLength(1));

      final knowledgeRepo = DriftKnowledgeRepository(db);
      final ann = await knowledgeRepo.createAnnotation(
        documentId: 'd-1',
        chunkId: 'ch-1',
        quoteText: 'Offline privacy-first',
        noteMarkdown: 'Verified after v7->v11 migration.',
      );
      final ftsHits = await knowledgeRepo.searchAnnotations('Verified');
      expect(ftsHits.map((h) => h.annotation.id), [ann.id]);

      final wfRepo = DriftCustomWorkflowRepository(db);
      final now = DateTime.now().toUtc();
      await wfRepo.upsertWorkflow(
        CustomAgentWorkflow(id: 'wf-new', title: 'Summary', promptTemplate: 'Summarize {{file}}', createdAt: now, updatedAt: now),
      );
      expect(await wfRepo.getWorkflows(), hasLength(1));

      final syncRepo = DriftSyncRepository(db);
      await syncRepo.upsertPeer(SyncPeer(peerId: 'p1', displayName: 'Desktop', publicKeyHex: 'aa' * 32, createdAt: now));
      expect(await syncRepo.getPeers(), hasLength(1));
    });

    test('upgrades genuine v8 SQLite database to v11 with .v8.bak backup and preserves saved_searches', () async {
      final dbFile = File(p.join(tempDir.path, 'legacy_v8.sqlite'));
      final raw = sqlite.sqlite3.open(dbFile.path);
      try {
        _createV7BaselineSchema(raw);
        _seedV7BaselineData(raw);
        _addV8Schema(raw);
        raw.execute('PRAGMA user_version = 8;');
      } finally {
        raw.close();
      }

      final db = FolioDatabase(NativeDatabase(dbFile));
      addTearDown(db.close);

      expect((await db.customSelect('PRAGMA user_version').getSingle()).data.values.first, 11);
      expect(File('${dbFile.path}.v8.bak').existsSync(), isTrue);

      final saved = await DriftSavedSearchRepository(db).getSavedSearches();
      expect(saved.single.id, 'ss-1');
      expect(saved.single.name, 'Arch Docs');
    });

    test('upgrades genuine v9 SQLite database to v11 with .v9.bak backup and preserves annotations_fts & knowledge', () async {
      final dbFile = File(p.join(tempDir.path, 'legacy_v9.sqlite'));
      final raw = sqlite.sqlite3.open(dbFile.path);
      try {
        _createV7BaselineSchema(raw);
        _seedV7BaselineData(raw);
        _addV8Schema(raw);
        _addV9Schema(raw);
        raw.execute('PRAGMA user_version = 9;');
      } finally {
        raw.close();
      }

      final db = FolioDatabase(NativeDatabase(dbFile));
      addTearDown(db.close);

      expect((await db.customSelect('PRAGMA user_version').getSingle()).data.values.first, 11);
      expect(File('${dbFile.path}.v9.bak').existsSync(), isTrue);

      final knowledgeRepo = DriftKnowledgeRepository(db);
      expect((await knowledgeRepo.getTags()).single.name, 'research');
      expect((await knowledgeRepo.getCollections()).single.name, 'Core Specs');
      expect((await knowledgeRepo.getBookmarksForDocument('d-1')).single.id, 'bm-1');
      final annHits = await knowledgeRepo.searchAnnotations('Preserved');
      expect(annHits.single.annotation.id, 'ann-1');

      // v10 columns added cleanly on existing conversation/message rows.
      final conv = await DriftConversationRepository(db).getConversationById('c-1');
      expect(conv!.isPinned, isFalse);
    });

    test('upgrades genuine v10 SQLite database to v11 with .v10.bak backup and preserves branching, workflows & flashcards', () async {
      final dbFile = File(p.join(tempDir.path, 'legacy_v10.sqlite'));
      final raw = sqlite.sqlite3.open(dbFile.path);
      try {
        _createV7BaselineSchema(raw);
        _seedV7BaselineData(raw);
        _addV8Schema(raw);
        _addV9Schema(raw);
        _addV10Schema(raw);
        raw.execute('PRAGMA user_version = 10;');
      } finally {
        raw.close();
      }

      final db = FolioDatabase(NativeDatabase(dbFile));
      addTearDown(db.close);

      expect((await db.customSelect('PRAGMA user_version').getSingle()).data.values.first, 11);
      expect(File('${dbFile.path}.v10.bak').existsSync(), isTrue);

      final convRepo = DriftConversationRepository(db);
      final conv = await convRepo.getConversationById('c-1');
      expect(conv!.isPinned, isTrue);
      final msgs = await convRepo.getMessages('c-1');
      expect(msgs.firstWhere((m) => m.id == 'm-2').parentMessageId, 'm-1');
      expect(msgs.firstWhere((m) => m.id == 'm-2').branchLabel, 'Retry 1');

      final attachRepo = DriftEphemeralAttachmentRepository(db);
      expect((await attachRepo.getForConversation('c-1')).single.id, 'ep-1');

      final wfRepo = DriftCustomWorkflowRepository(db);
      expect((await wfRepo.getWorkflows()).single.id, 'wf-1');

      final cardRepo = DriftStudyFlashcardRepository(db);
      expect((await cardRepo.getAllFlashcards()).single.id, 'fc-1');

      // v11 tables ready immediately.
      final revRepo = DriftRevisionSnapshotRepository(db);
      await revRepo.saveSnapshot(
        DocumentRevisionSnapshot(
          id: 'rev-1',
          documentId: 'd-1',
          contentHash: 'abc123',
          compressedText: Uint8List.fromList(zlib.encode(utf8.encode('prior text'))),
          capturedAt: DateTime.now().toUtc(),
        ),
      );
      expect(await revRepo.getSnapshotsForDocument('d-1'), hasLength(1));
    });

    test('enforces annotations_fts triggers (INSERT/UPDATE/DELETE) and v8-v11 FK CASCADE / SET NULL invariants', () async {
      final db = FolioDatabase.inMemory();
      addTearDown(db.close);

      final folderRepo = DriftFolderRepository(db);
      final docRepo = DriftDocumentRepository(db);
      final knowledgeRepo = DriftKnowledgeRepository(db);
      final convRepo = DriftConversationRepository(db);
      final attachRepo = DriftEphemeralAttachmentRepository(db);
      final cardRepo = DriftStudyFlashcardRepository(db);
      final revRepo = DriftRevisionSnapshotRepository(db);
      final syncRepo = DriftSyncRepository(db);

      final folder = await folderRepo.addFolder(displayName: 'Vault', locator: DocumentLocator.nativePath('/vault'));
      final now = DateTime.now().toUtc();
      await docRepo.upsertDocuments([
        IndexedDocument(
          id: 'doc-fk',
          folderId: folder.id,
          locator: DocumentLocator.nativePath('/vault/spec.md'),
          relativePath: 'spec.md',
          fileName: 'spec.md',
          mimeType: 'text/markdown',
          fileSize: 512,
          lastModified: now,
          extractionStatus: ExtractionStatus.indexed,
        ),
      ]);
      await docRepo.replaceDocumentChunks('doc-fk', [
        const DocumentChunk(id: 'chunk-fk', documentId: 'doc-fk', chunkIndex: 0, extractedText: 'Original chunk text'),
      ]);

      // 1. Hierarchical tag parent delete -> child parentId SET NULL, document_tags CASCADE.
      final childTag = await knowledgeRepo.createOrGetTag(name: 'science/physics');
      expect(childTag.parentId, isNotNull);
      await knowledgeRepo.addTagToDocuments(childTag.id, ['doc-fk']);
      await knowledgeRepo.deleteTag(childTag.parentId!);
      final survivingChild = (await knowledgeRepo.getTags()).singleWhere((t) => t.id == childTag.id);
      expect(survivingChild.parentId, isNull);

      // 2. annotations_fts INSERT -> UPDATE -> DELETE trigger fidelity.
      final ann = await knowledgeRepo.createAnnotation(
        documentId: 'doc-fk',
        chunkId: 'chunk-fk',
        quoteText: 'Quantum entanglement',
        noteMarkdown: 'InitialDraftToken',
      );
      expect((await knowledgeRepo.searchAnnotations('InitialDraftToken')).single.annotation.id, ann.id);

      await knowledgeRepo.updateAnnotation(ann.copyWith(noteMarkdown: 'UpdatedRevisionToken'));
      expect(await knowledgeRepo.searchAnnotations('InitialDraftToken'), isEmpty);
      expect((await knowledgeRepo.searchAnnotations('UpdatedRevisionToken')).single.annotation.id, ann.id);

      // 3. Re-chunking (deleting old chunk) sets chunk_id = NULL on annotations & flashcards without deleting user data!
      await cardRepo.upsertFlashcards([
        StudyFlashcard(
          id: 'card-fk',
          documentId: 'doc-fk',
          chunkId: 'chunk-fk',
          front: 'Q',
          back: 'A',
          dueAt: now,
          createdAt: now,
          updatedAt: now,
        ),
      ]);
      await docRepo.replaceDocumentChunks('doc-fk', [
        const DocumentChunk(id: 'chunk-fk-2', documentId: 'doc-fk', chunkIndex: 0, extractedText: 'Re-indexed chunk text'),
      ]);
      final annAfterRechunk = (await knowledgeRepo.getAnnotationsForDocument('doc-fk')).single;
      expect(annAfterRechunk.chunkId, isNull);
      final cardAfterRechunk = (await cardRepo.getAllFlashcards()).single;
      expect(cardAfterRechunk.chunkId, isNull);

      // 4. Document deletion cascades bookmarks, annotations (+ annotations_fts!), flashcards, and revision snapshots.
      await knowledgeRepo.createBookmark(documentId: 'doc-fk', label: 'P1', anchor: const AnnotationAnchor(pageNumber: 1));
      await revRepo.saveSnapshot(
        DocumentRevisionSnapshot(
          id: 'snap-fk',
          documentId: 'doc-fk',
          contentHash: 'h1',
          compressedText: Uint8List.fromList(zlib.encode(utf8.encode('old'))),
          capturedAt: now,
        ),
      );
      await docRepo.deleteDocumentsByIds(['doc-fk']);
      expect(await knowledgeRepo.getBookmarksForDocument('doc-fk'), isEmpty);
      expect(await knowledgeRepo.getAnnotationsForDocument('doc-fk'), isEmpty);
      expect(await knowledgeRepo.searchAnnotations('UpdatedRevisionToken'), isEmpty);
      expect(await cardRepo.getAllFlashcards(), isEmpty);
      expect(await revRepo.getSnapshotsForDocument('doc-fk'), isEmpty);

      // 5. Conversation delete cascades ephemeral_attachments.
      final conv = await convRepo.createConversation(title: 'Temp');
      await attachRepo.upsertAttachment(
        EphemeralAttachment(
          id: 'att-fk',
          conversationId: conv.id,
          fileName: 'tmp.txt',
          mimeType: 'text/plain',
          scratchPath: '/tmp/tmp.txt',
          createdAt: now,
        ),
      );
      await convRepo.deleteConversation(conv.id);
      expect(await attachRepo.getForConversation(conv.id), isEmpty);

      // 6. Sync peer delete cascades sync_crdt_oplog.
      await syncRepo.upsertPeer(SyncPeer(peerId: 'peer-del', displayName: 'Old Phone', publicKeyHex: 'bb' * 32, createdAt: now));
      await syncRepo.recordOp(
        SyncCrdtOp(
          opId: 'op-del',
          peerId: 'peer-del',
          hlcTimestamp: 100,
          entityType: SyncEntityType.tag,
          entityId: 't-x',
          payloadJson: '{"op":"upsert"}',
          signatureHex: 'sig',
          appliedAt: now,
        ),
      );
      await syncRepo.deletePeer('peer-del');
      expect(await syncRepo.hasOp('op-del'), isFalse);
    });

    test('AppBackupService v2 round-trips Schema v8-v11 metadata without secrets and accepts legacy v1 JSON', () async {
      final srcDb = FolioDatabase.inMemory();
      final dstDb = FolioDatabase.inMemory();
      addTearDown(() async {
        await srcDb.close();
        await dstDb.close();
      });

      final now = DateTime.utc(2026, 12, 31, 12, 0);
      final srcConvs = DriftConversationRepository(srcDb);
      final srcSaved = DriftSavedSearchRepository(srcDb);
      final srcKnowledge = DriftKnowledgeRepository(srcDb);
      final srcWorkflows = DriftCustomWorkflowRepository(srcDb);
      final srcMemories = DriftMemoryRepository(srcDb);

      final conv = await srcConvs.createConversation(title: 'Pinned Branch Chat', agentMode: AgentMode.documentOnly);
      await srcConvs.updateConversation(
        conv.copyWith(isPinned: true, memorySummary: '- Summary preserved.', memorySummaryUpdatedAt: now, memorySummaryUpToSequence: 2),
      );
      await srcConvs.upsertMessage(
        AgentMessage(id: 'u1', conversationId: conv.id, role: ChatMessageRole.user, content: 'Hello', sequenceNumber: 1, createdAt: now),
      );
      await srcConvs.upsertMessage(
        AgentMessage(
          id: 'a1-b2',
          conversationId: conv.id,
          role: ChatMessageRole.assistant,
          content: 'Branch 2 reply',
          sequenceNumber: 2,
          parentMessageId: 'u1',
          branchLabel: 'Retry 2',
          createdAt: now.add(const Duration(seconds: 1)),
        ),
      );
      await srcSaved.saveSearch(
        id: 'saved-1',
        name: 'PDF Audits',
        rawQuery: 'type:pdf audit',
        filter: const SearchFilter(fileTypes: {'pdf'}, tags: {'audit'}),
        mode: SearchMode.hybrid,
      );
      await srcKnowledge.createOrGetTag(name: 'research/rag', colorToken: TagColorToken.cobalt);
      await srcKnowledge.createCollection(name: 'Paper Trail', description: 'Key references');
      await srcWorkflows.upsertWorkflow(
        CustomAgentWorkflow(
          id: 'wf-export',
          title: 'CSV Matrix',
          promptTemplate: 'Compare {{file}}',
          outputFormat: WorkflowOutputFormat.csv,
          createdAt: now,
          updatedAt: now,
        ),
      );
      await srcMemories.createMemory(category: AgentMemoryCategory.instruction, title: 'Style', content: 'Be precise.');

      final srcBackup = AppBackupService(
        folderRepository: DriftFolderRepository(srcDb),
        providerRepository: DriftProviderRepository(srcDb),
        conversationRepository: srcConvs,
        memoryRepository: srcMemories,
        savedSearchRepository: srcSaved,
        knowledgeRepository: srcKnowledge,
        customWorkflowRepository: srcWorkflows,
      );

      final archive = await srcBackup.createArchive(settings: const AppBackupSettings(themeMode: 'dark'));
      expect(archive.schemaVersion, AppBackupArchive.currentSchemaVersion);
      expect(archive.secretsExcluded, isTrue);

      final rawJson = archive.toPrettyJson();
      final reparsed = AppBackupArchive.parseJsonString(rawJson);

      final dstConvs = DriftConversationRepository(dstDb);
      final dstSaved = DriftSavedSearchRepository(dstDb);
      final dstKnowledge = DriftKnowledgeRepository(dstDb);
      final dstWorkflows = DriftCustomWorkflowRepository(dstDb);
      final dstMemories = DriftMemoryRepository(dstDb);

      final dstBackup = AppBackupService(
        folderRepository: DriftFolderRepository(dstDb),
        providerRepository: DriftProviderRepository(dstDb),
        conversationRepository: dstConvs,
        memoryRepository: dstMemories,
        savedSearchRepository: dstSaved,
        knowledgeRepository: dstKnowledge,
        customWorkflowRepository: dstWorkflows,
      );

      final summary = await dstBackup.restoreArchive(reparsed, onApplySettings: (_) async {});
      expect(summary.conversationsRestored, 1);
      expect(summary.messagesRestored, 2);
      expect(summary.memoriesRestored, 1);
      expect(summary.savedSearchesRestored, 1);
      expect(summary.tagsRestored, 2); // `research` + `research/rag`
      expect(summary.collectionsRestored, 1);
      expect(summary.customWorkflowsRestored, 1);

      final restoredConv = await dstConvs.getConversationById(conv.id);
      expect(restoredConv!.isPinned, isTrue);
      expect(restoredConv.memorySummary, '- Summary preserved.');
      final restoredMsgs = await dstConvs.getMessages(conv.id);
      final branchMsg = restoredMsgs.firstWhere((m) => m.id == 'a1-b2');
      expect(branchMsg.parentMessageId, 'u1');
      expect(branchMsg.branchLabel, 'Retry 2');

      final restoredSaved = (await dstSaved.getSavedSearches()).single;
      expect(restoredSaved.name, 'PDF Audits');
      expect(restoredSaved.filter.tags, contains('audit'));

      final restoredTags = await dstKnowledge.getTags();
      expect(restoredTags.map((t) => t.name), containsAll(['research', 'research/rag']));
      expect((await dstKnowledge.getCollections()).single.name, 'Paper Trail');
      expect((await dstWorkflows.getWorkflows()).single.outputFormat, WorkflowOutputFormat.csv);
    });
  });
}
