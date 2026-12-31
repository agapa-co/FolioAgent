import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_conversation_repository.dart';
import 'package:folio_agent/data/repositories/drift_embedding_repository.dart';
import 'package:folio_agent/data/repositories/drift_model_repository.dart';
import 'package:folio_agent/data/repositories/drift_provider_repository.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/i_hardware_detector.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as raw_sqlite;

void main() {
  group('Drift v4 -> v5 migration, GGUF metadata, per-model presets, and resumable download tasks', () {
    test(
      'upgrades a genuine v4 SQLite DB to v5, saves .v4.bak backup, preserves FTS5/embeddings/providers/conversations, and persists v5 model metadata & download tasks',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('folio_v4_v5_mig_');
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });
        final dbFile = File(p.join(tempDir.path, 'folio_v4.sqlite'));

        // 1. Construct a genuine Schema v4 SQLite DB directly via sqlite3.
        final v4 = raw_sqlite.sqlite3.open(dbFile.path);
        try {
          v4.execute('PRAGMA foreign_keys = ON;');
          v4.execute('''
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
              installed_at INTEGER NOT NULL
            );
            CREATE TABLE model_configurations (
              id TEXT NOT NULL PRIMARY KEY,
              model_asset_id TEXT NOT NULL REFERENCES model_assets(id) ON DELETE CASCADE,
              role TEXT NOT NULL,
              configuration_json TEXT NOT NULL DEFAULT '{}',
              is_default INTEGER NOT NULL DEFAULT 0
            );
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
            CREATE TABLE agent_conversations (
              id TEXT NOT NULL PRIMARY KEY,
              title TEXT NOT NULL,
              provider_id TEXT REFERENCES provider_configurations(id) ON DELETE SET NULL,
              model_id TEXT,
              agent_mode TEXT NOT NULL DEFAULT 'general_assistant',
              context_cleared_at INTEGER,
              created_at INTEGER NOT NULL,
              updated_at INTEGER NOT NULL
            );
            CREATE TABLE agent_messages (
              id TEXT NOT NULL PRIMARY KEY,
              conversation_id TEXT NOT NULL REFERENCES agent_conversations(id) ON DELETE CASCADE,
              role TEXT NOT NULL,
              content TEXT NOT NULL,
              created_at INTEGER NOT NULL,
              token_usage_metadata TEXT,
              is_error INTEGER NOT NULL DEFAULT 0
            );
            CREATE TABLE agent_citations (
              id TEXT NOT NULL PRIMARY KEY,
              message_id TEXT NOT NULL REFERENCES agent_messages(id) ON DELETE CASCADE,
              document_id TEXT NOT NULL REFERENCES indexed_documents(id) ON DELETE CASCADE,
              chunk_id TEXT NOT NULL REFERENCES document_chunks(id) ON DELETE CASCADE,
              citation_order INTEGER NOT NULL
            );
            CREATE VIRTUAL TABLE chunks_fts USING fts5(
              extracted_text, heading, id UNINDEXED, document_id UNINDEXED,
              content='document_chunks', content_rowid='rowid', tokenize='unicode61'
            );
            CREATE TRIGGER document_chunks_ai AFTER INSERT ON document_chunks BEGIN
              INSERT INTO chunks_fts(rowid, extracted_text, heading, id, document_id)
              VALUES (new.rowid, new.extracted_text, new.heading, new.id, new.document_id);
            END;
          ''');

          final ts = DateTime.utc(2026, 6, 1).millisecondsSinceEpoch ~/ 1000;
          v4.execute(
            "INSERT INTO indexed_folders (id, display_name, platform_locator, locator_kind, enabled, created_at) "
            "VALUES ('f1', 'Docs', '/docs', 'nativePath', 1, $ts);",
          );
          v4.execute(
            "INSERT INTO indexed_documents (id, folder_id, document_locator, locator_kind, relative_path, file_name, mime_type, file_size, last_modified, content_hash, extraction_status) "
            "VALUES ('d1', 'f1', '/docs/guide.md', 'nativePath', 'guide.md', 'guide.md', 'text/markdown', 2048, $ts, 'hash-v4', 'indexed');",
          );
          v4.execute(
            "INSERT INTO document_chunks (id, document_id, chunk_index, extracted_text, heading) "
            "VALUES ('c1', 'd1', 0, 'Local GGUF inference runs offline without altering semantic search vectors.', 'Offline AI');",
          );
          v4.execute(
            "INSERT INTO model_assets (id, name, model_type, model_format, model_path, model_size, model_architecture, installed_at) "
            "VALUES ('emb-e5', 'Multilingual E5', 'embedding', 'onnx', '/models/e5.onnx', 124000000, 'xlm-roberta', $ts);",
          );
          v4.execute(
            "INSERT INTO document_embeddings (id, chunk_id, embedding_model_id, vector_data, vector_dimensions, quantization, vector_scale, created_at) "
            "VALUES ('vec-1', 'c1', 'emb-e5', ?, 4, 'int8', 0.02, $ts);",
            [
              Uint8List.fromList([5, 10, 15, 20]),
            ],
          );
          v4.execute(
            "INSERT INTO provider_configurations (id, provider_type, name, endpoint, model_identifier, enabled, is_default, created_at, updated_at) "
            "VALUES ('prov-ollama', 'ollama', 'Local Ollama', 'http://127.0.0.1:11434', 'llama3.2', 1, 1, $ts, $ts);",
          );
          v4.execute(
            "INSERT INTO agent_conversations (id, title, provider_id, model_id, created_at, updated_at) "
            "VALUES ('conv-1', 'Existing thread', 'prov-ollama', 'llama3.2', $ts, $ts);",
          );
          v4.execute('PRAGMA user_version = 4;');
        } finally {
          v4.close();
        }

        // 2. Reopen with FolioDatabase (v5) -> triggers automatic .v4.bak backup & v4 -> v5 upgrade!
        final db = FolioDatabase(NativeDatabase(dbFile));
        addTearDown(db.close);

        final versionRow = await db.customSelect('PRAGMA user_version').getSingle();
        expect(versionRow.data.values.first, db.schemaVersion);

        final backupFile = File('${dbFile.path}.v4.bak');
        expect(db.lastMigrationBackupPath, backupFile.path);
        expect(await backupFile.exists(), isTrue);
        expect(await backupFile.length(), greaterThan(0));

        // 3. Verify all pre-existing v4 data survived intact.
        expect((await db.chunksDao.searchFts('GGUF')).single.documentId, 'd1');
        expect((await DriftProviderRepository(db).getProviderById('prov-ollama'))?.name, 'Local Ollama');
        expect((await DriftConversationRepository(db).getConversationById('conv-1'))?.title, 'Existing thread');

        final modelRepo = DriftModelRepository(db);
        final embRepo = DriftEmbeddingRepository(db);
        expect((await modelRepo.getModelById('emb-e5'))?.name, 'Multilingual E5');
        expect((await embRepo.getCoverageStats('emb-e5')).embeddedChunks, 1);

        // 4. Persist GGUF Chat LLM with metadataJson + custom LocalModelConfig preset & verify preservation on setActiveModelForRole!
        const ggufMeta = GgufModelMetadata(
          ggufVersion: 3,
          tensorCount: 201,
          kvCount: 24,
          architecture: 'qwen2',
          modelName: 'Qwen2.5 1.5B Instruct',
          quantization: 'Q4_K_M',
          fileTypeId: 15,
          fileSizeBytes: 1100000000,
          maxContextLength: 32768,
          blockCount: 28,
          embeddingLength: 1536,
          headCount: 12,
          headCountKv: 2,
          hasChatTemplate: true,
        );
        final chatModel = ModelAsset(
          id: 'gguf-qwen-1.5b',
          name: 'Qwen 2.5 1.5B Instruct',
          role: ModelRole.chatLlm,
          format: ModelFormat.gguf,
          modelPath: '/models/chatLlm/qwen.gguf',
          modelSize: ggufMeta.fileSizeBytes,
          modelArchitecture: 'qwen2',
          quantization: 'Q4_K_M',
          license: 'Apache-2.0',
          checksum: 'a' * 64,
          maxSequenceLength: 32768,
          metadataJson: ggufMeta.toJsonString(),
          installedAt: DateTime.now().toUtc(),
        );
        await modelRepo.upsertModel(chatModel);

        final reloaded = await modelRepo.getModelById(chatModel.id);
        expect(reloaded?.ggufMetadata?.blockCount, 28);
        expect(reloaded?.ggufMetadata?.hasChatTemplate, isTrue);

        const customCfg = LocalModelConfig(
          preset: LocalModelPreset.highPerformance,
          contextSize: 8192,
          cpuThreads: 6,
          batchSize: 512,
          temperature: 0.4,
          topP: 0.85,
          maxOutputTokens: 2048,
          gpuOffloadLayers: 28,
          preferredGpuBackend: GpuBackendType.vulkan,
        );
        await modelRepo.upsertModelConfiguration(
          ModelConfiguration(
            id: 'cfg_chatLlm_${chatModel.id}',
            modelAssetId: chatModel.id,
            role: ModelRole.chatLlm,
            configurationJson: customCfg.toJsonString(),
            isDefault: false,
          ),
        );

        // Activating the model with default `'{}'` preserves saved per-model tuning!
        await modelRepo.setActiveModelForRole(ModelRole.chatLlm, chatModel.id);
        final savedCfgRow = await modelRepo.getConfigurationForModel(chatModel.id, ModelRole.chatLlm);
        expect(savedCfgRow, isNotNull);
        expect(savedCfgRow!.isDefault, isTrue);
        expect(LocalModelConfig.fromJsonString(savedCfgRow.configurationJson), equals(customCfg));

        // 5. Verify ModelDownloadTasks CRUD.
        final now = DateTime.now().toUtc();
        final task = ModelDownloadTaskRecord(
          id: 'custom-task-1',
          displayName: 'Custom GGUF',
          role: ModelRole.chatLlm,
          format: ModelFormat.gguf,
          sourceUrl: 'https://example.test/custom.gguf',
          destinationPath: '/models/chatLlm/custom-task-1/model.gguf',
          expectedSha256: 'b' * 64,
          downloadedBytes: 1048576,
          totalBytes: 4194304,
          status: ModelDownloadStatus.paused,
          createdAt: now,
          updatedAt: now,
        );
        await modelRepo.upsertDownloadTask(task);
        final loadedTask = await modelRepo.getDownloadTaskById(task.id);
        expect(loadedTask?.downloadedBytes, 1048576);
        expect(loadedTask?.status, ModelDownloadStatus.paused);
        await modelRepo.deleteDownloadTask(task.id);
        expect(await modelRepo.getDownloadTasks(), isEmpty);

        // 6. Deleting Chat LLM cascades its ModelConfiguration while leaving DocumentEmbeddings 100% untouched.
        await modelRepo.deleteModel(chatModel.id);
        expect(await modelRepo.getConfigurationForModel(chatModel.id, ModelRole.chatLlm), isNull);
        expect((await embRepo.getCoverageStats('emb-e5')).embeddedChunks, 1);
      },
    );
  });
}
