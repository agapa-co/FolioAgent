import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:folio_agent/data/database/daos/chunks_dao.dart';
import 'package:folio_agent/data/database/daos/conversations_dao.dart';
import 'package:folio_agent/data/database/daos/documents_dao.dart';
import 'package:folio_agent/data/database/daos/embeddings_dao.dart';
import 'package:folio_agent/data/database/daos/folders_dao.dart';
import 'package:folio_agent/data/database/daos/indexing_jobs_dao.dart';
import 'package:folio_agent/data/database/daos/knowledge_dao.dart';
import 'package:folio_agent/data/database/daos/memories_dao.dart';
import 'package:folio_agent/data/database/daos/models_dao.dart';
import 'package:folio_agent/data/database/daos/providers_dao.dart';
import 'package:folio_agent/data/database/daos/reading_states_dao.dart';
import 'package:folio_agent/data/database/daos/revisions_sync_dao.dart';
import 'package:folio_agent/data/database/daos/saved_searches_dao.dart';
import 'package:folio_agent/data/database/daos/search_history_dao.dart';
import 'package:folio_agent/data/database/daos/workflows_study_dao.dart';
import 'package:folio_agent/data/database/tables.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform_info.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:folio_agent/services/platform/common/portable_mode_service.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

part 'folio_database.g.dart';

/// Core SQLite persistence layer for FolioAgent.
///
/// Configures WAL mode, foreign-key cascade enforcement, busy timeout,
/// covering query indexes, external-content FTS5 virtual tables (`chunks_fts`
/// and `annotations_fts`) synchronized via SQLite triggers, local model metadata,
/// active reading annotations/tags/collections/bookmarks, multi-provider AI
/// conversations with branching & study flashcards, revision snapshots, zero-cloud
/// CRDT oplogs, and automatic `.v<from>.bak` pre-migration backups.
@DriftDatabase(
  tables: [
    IndexedFolders,
    FolderExclusions,
    IndexedDocuments,
    DocumentChunks,
    SearchHistoryEntries,
    IndexingJobs,
    DocumentReadingStates,
    ModelAssets,
    ModelConfigurations,
    DocumentEmbeddings,
    ProviderConfigurations,
    AgentConversations,
    AgentMessages,
    AgentCitations,
    ModelDownloadTasks,
    AgentMemories,
    SavedSearches,
    Tags,
    DocumentTags,
    Collections,
    CollectionDocuments,
    DocumentBookmarks,
    DocumentAnnotations,
    EphemeralAttachments,
    CustomWorkflows,
    StudyFlashcards,
    DocumentRevisionSnapshots,
    SyncPeers,
    SyncCrdtOplog,
  ],
  daos: [
    FoldersDao,
    DocumentsDao,
    ChunksDao,
    SearchHistoryDao,
    SavedSearchesDao,
    IndexingJobsDao,
    ReadingStatesDao,
    ModelsDao,
    EmbeddingsDao,
    ProvidersDao,
    ConversationsDao,
    MemoriesDao,
    KnowledgeDao,
    WorkflowsStudyDao,
    RevisionsSyncDao,
  ],
)
class FolioDatabase extends _$FolioDatabase {
  FolioDatabase([QueryExecutor? executor]) : super(executor ?? _openDefaultConnection());

  /// Creates an isolated in-memory SQLite database for automated tests.
  ///
  /// Uses [DatabaseConnection] with `closeStreamsSynchronously: true` so
  /// Flutter widget tests running under `FakeAsync` never stall on Drift's
  /// deferred stream cleanup timer.
  factory FolioDatabase.inMemory() => FolioDatabase(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));

  /// Opens a SQLite database at an explicit file location (e.g. Windows Portable Mode).
  factory FolioDatabase.fromFile(File file) => FolioDatabase(NativeDatabase.createInBackground(file));

  /// Path to the most recent automatic pre-migration SQLite backup file, if any.
  String? lastMigrationBackupPath;

  @override
  int get schemaVersion => 11;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await _createIndexesAndFts();
    },
    onUpgrade: (m, from, to) async {
      final backupPath = await _createPreMigrationBackup(from);
      lastMigrationBackupPath = backupPath;

      try {
        if (from < 2) {
          await m.createTable(documentReadingStates);
          await customStatement(
            'CREATE INDEX IF NOT EXISTS idx_document_reading_states_updated_at ON document_reading_states (updated_at DESC)',
          );
        }
        if (from < 3) {
          await m.createTable(modelAssets);
          await m.createTable(modelConfigurations);
          await m.createTable(documentEmbeddings);
          await _createPhase5Indexes();
        }
        if (from < 4) {
          await m.createTable(providerConfigurations);
          await m.createTable(agentConversations);
          await m.createTable(agentMessages);
          await m.createTable(agentCitations);
          await _createPhase6Indexes();
        }
        if (from < 5) {
          // m.createTable(modelAssets) already includes metadata_json when upgrading from v1/v2.
          if (from >= 3) {
            await m.addColumn(modelAssets, modelAssets.metadataJson);
          }
          await m.createTable(modelDownloadTasks);
          await _createPhase7Indexes();
        }
        if (from < 6) {
          // m.createTable(agentConversations/agentMessages) already includes v6 columns when upgrading from v1–v3.
          if (from >= 4) {
            await m.addColumn(agentConversations, agentConversations.retrievalSettingsJson);
            await m.addColumn(agentMessages, agentMessages.toolActivityJson);
          }
        }
        if (from < 7) {
          if (from >= 4) {
            await m.addColumn(agentConversations, agentConversations.memorySummary);
            await m.addColumn(agentConversations, agentConversations.memorySummaryUpdatedAt);
            await m.addColumn(agentConversations, agentConversations.memorySummaryUpToSequence);
            await m.addColumn(agentMessages, agentMessages.sequenceNumber);
            await customStatement('UPDATE agent_messages SET sequence_number = rowid WHERE sequence_number = 0');
          }
          await m.createTable(agentMemories);
          await _createPhase11Indexes();
        }
        if (from < 8) {
          await m.createTable(savedSearches);
          await _createSchemaV8Indexes();
        }
        if (from < 9) {
          await m.createTable(tags);
          await m.createTable(documentTags);
          await m.createTable(collections);
          await m.createTable(collectionDocuments);
          await m.createTable(documentBookmarks);
          await m.createTable(documentAnnotations);
          await _createSchemaV9IndexesAndFts();
        }
        if (from < 10) {
          if (from >= 4) {
            await _addColumnIfMissing(
              tableName: 'agent_conversations',
              columnName: 'is_pinned',
              add: () => m.addColumn(agentConversations, agentConversations.isPinned),
            );
            await _addColumnIfMissing(
              tableName: 'agent_messages',
              columnName: 'parent_message_id',
              add: () => m.addColumn(agentMessages, agentMessages.parentMessageId),
            );
            await _addColumnIfMissing(
              tableName: 'agent_messages',
              columnName: 'branch_label',
              add: () => m.addColumn(agentMessages, agentMessages.branchLabel),
            );
          }
          await m.createTable(ephemeralAttachments);
          await m.createTable(customWorkflows);
          await m.createTable(studyFlashcards);
          await _createSchemaV10Indexes();
        }
        if (from < 11) {
          await m.createTable(documentRevisionSnapshots);
          await m.createTable(syncPeers);
          await m.createTable(syncCrdtOplog);
          await _createSchemaV11Indexes();
        }
      } catch (e, st) {
        Log.e('Database migration v$from -> v$to failed', error: e, stackTrace: st);
        final recoveryHint = backupPath != null
            ? ' A pre-migration backup was saved to $backupPath.'
            : ' Restart the app or rebuild your local index if the issue persists.';
        throw StorageAccessException('Failed to upgrade the local index database from v$from to v$to.$recoveryHint', cause: e);
      }
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
      await customStatement('PRAGMA busy_timeout = 5000');
      await customStatement(
        'CREATE INDEX IF NOT EXISTS idx_indexed_documents_modified_name ON indexed_documents (last_modified DESC, file_name ASC)',
      );
      // PRAGMA journal_mode returns a result row; customSelect consumes it cleanly.
      // Some removable/network filesystems (e.g. FAT32 USB drives in Portable Mode)
      // reject WAL shared-memory (-shm) files with SQLITE_CANTOPEN (14); fall back
      // gracefully to SQLite's default rollback journal in that case.
      try {
        await customSelect('PRAGMA journal_mode = WAL').get();
      } catch (e) {
        Log.w('Could not enable SQLite WAL journal mode (falling back to default journal): $e');
      }
    },
  );

  Future<void> _addColumnIfMissing({required String tableName, required String columnName, required Future<void> Function() add}) async {
    final rows = await customSelect('PRAGMA table_info($tableName)').get();
    final exists = rows.any((r) => r.read<String>('name') == columnName);
    if (!exists) {
      await add();
    }
  }

  /// Saves a local copy of the file-backed SQLite database prior to running
  /// schema upgrade DDL. Returns `null` for in-memory DBs.
  Future<String?> _createPreMigrationBackup(int fromVersion) async {
    try {
      final rows = await customSelect('PRAGMA database_list').get();
      String? mainPath;
      for (final row in rows) {
        final name = row.data['name']?.toString();
        final file = row.data['file']?.toString();
        if (name == 'main' && file != null && file.isNotEmpty) {
          mainPath = file;
          break;
        }
      }
      if (mainPath == null) return null;

      final source = File(mainPath);
      if (!await source.exists()) return null;

      final backupPath = '$mainPath.v$fromVersion.bak';
      await source.copy(backupPath);

      final walFile = File('$mainPath-wal');
      if (await walFile.exists()) {
        await walFile.copy('$backupPath-wal');
      }
      return backupPath;
    } catch (e) {
      Log.w('Could not create pre-migration database backup for v$fromVersion: $e');
      return null;
    }
  }

  Future<void> _createIndexesAndFts() async {
    await customStatement('CREATE INDEX IF NOT EXISTS idx_folder_exclusions_folder_id ON folder_exclusions (folder_id)');
    await customStatement('CREATE INDEX IF NOT EXISTS idx_indexed_documents_folder_id ON indexed_documents (folder_id)');
    await customStatement('CREATE INDEX IF NOT EXISTS idx_indexed_documents_content_hash ON indexed_documents (content_hash)');
    await customStatement('CREATE INDEX IF NOT EXISTS idx_indexed_documents_extraction_status ON indexed_documents (extraction_status)');
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_indexed_documents_modified_name ON indexed_documents (last_modified DESC, file_name ASC)',
    );
    await customStatement(
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_document_chunks_doc_chunk_index ON document_chunks (document_id, chunk_index)',
    );
    await customStatement('CREATE INDEX IF NOT EXISTS idx_indexing_jobs_folder_id ON indexing_jobs (folder_id)');
    await customStatement('CREATE INDEX IF NOT EXISTS idx_search_history_created_at ON search_history_entries (created_at DESC)');
    await customStatement('CREATE INDEX IF NOT EXISTS idx_document_reading_states_updated_at ON document_reading_states (updated_at DESC)');
    await _createPhase5Indexes();
    await _createPhase6Indexes();
    await _createPhase7Indexes();
    await _createPhase11Indexes();
    await _createSchemaV8Indexes();
    await _createSchemaV9IndexesAndFts();
    await _createSchemaV10Indexes();
    await _createSchemaV11Indexes();

    // External-content FTS5 virtual table synchronized with document_chunks.
    // Column names match document_chunks exactly so FTS5 content-table reads resolve cleanly.
    await customStatement('''
      CREATE VIRTUAL TABLE IF NOT EXISTS chunks_fts USING fts5(
        extracted_text,
        heading,
        id UNINDEXED,
        document_id UNINDEXED,
        content='document_chunks',
        content_rowid='rowid',
        tokenize='unicode61'
      )
    ''');

    await customStatement('''
      CREATE TRIGGER IF NOT EXISTS document_chunks_ai AFTER INSERT ON document_chunks BEGIN
        INSERT INTO chunks_fts(rowid, extracted_text, heading, id, document_id)
        VALUES (new.rowid, new.extracted_text, new.heading, new.id, new.document_id);
      END
    ''');

    await customStatement('''
      CREATE TRIGGER IF NOT EXISTS document_chunks_ad AFTER DELETE ON document_chunks BEGIN
        INSERT INTO chunks_fts(chunks_fts, rowid, extracted_text, heading, id, document_id)
        VALUES ('delete', old.rowid, old.extracted_text, old.heading, old.id, old.document_id);
      END
    ''');

    await customStatement('''
      CREATE TRIGGER IF NOT EXISTS document_chunks_au AFTER UPDATE ON document_chunks BEGIN
        INSERT INTO chunks_fts(chunks_fts, rowid, extracted_text, heading, id, document_id)
        VALUES ('delete', old.rowid, old.extracted_text, old.heading, old.id, old.document_id);
        INSERT INTO chunks_fts(rowid, extracted_text, heading, id, document_id)
        VALUES (new.rowid, new.extracted_text, new.heading, new.id, new.document_id);
      END
    ''');
  }

  Future<void> _createPhase5Indexes() async {
    await customStatement('CREATE INDEX IF NOT EXISTS idx_model_assets_type ON model_assets (model_type)');
    await customStatement('CREATE INDEX IF NOT EXISTS idx_model_configurations_role_default ON model_configurations (role, is_default)');
    await customStatement(
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_document_embeddings_chunk_model ON document_embeddings (chunk_id, embedding_model_id)',
    );
    await customStatement('CREATE INDEX IF NOT EXISTS idx_document_embeddings_model_id ON document_embeddings (embedding_model_id)');
  }

  Future<void> _createPhase6Indexes() async {
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_provider_configurations_type_enabled ON provider_configurations (provider_type, enabled)',
    );
    await customStatement('CREATE INDEX IF NOT EXISTS idx_agent_conversations_updated_at ON agent_conversations (updated_at DESC)');
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_agent_messages_conversation_created ON agent_messages (conversation_id, created_at ASC)',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_agent_citations_message_order ON agent_citations (message_id, citation_order ASC)',
    );
  }

  Future<void> _createPhase7Indexes() async {
    await customStatement('CREATE INDEX IF NOT EXISTS idx_model_download_tasks_updated_at ON model_download_tasks (updated_at DESC)');
    await customStatement('CREATE INDEX IF NOT EXISTS idx_model_download_tasks_status ON model_download_tasks (status)');
  }

  Future<void> _createPhase11Indexes() async {
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_agent_messages_conversation_seq ON agent_messages (conversation_id, created_at ASC, sequence_number ASC)',
    );
    await customStatement('CREATE INDEX IF NOT EXISTS idx_agent_memories_updated_at ON agent_memories (updated_at DESC)');
    await customStatement('CREATE INDEX IF NOT EXISTS idx_agent_memories_enabled_cat ON agent_memories (enabled, category)');
  }

  Future<void> _createSchemaV8Indexes() async {
    await customStatement('CREATE INDEX IF NOT EXISTS idx_saved_searches_updated_at ON saved_searches (updated_at DESC)');
  }

  Future<void> _createSchemaV9IndexesAndFts() async {
    await customStatement('CREATE INDEX IF NOT EXISTS idx_tags_parent_id ON tags (parent_id)');
    await customStatement('CREATE INDEX IF NOT EXISTS idx_document_tags_tag_id ON document_tags (tag_id)');
    await customStatement('CREATE INDEX IF NOT EXISTS idx_collection_documents_doc_id ON collection_documents (document_id)');
    await customStatement('CREATE INDEX IF NOT EXISTS idx_document_bookmarks_doc_id ON document_bookmarks (document_id, created_at DESC)');
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_document_annotations_doc_id ON document_annotations (document_id, updated_at DESC)',
    );

    await customStatement('''
      CREATE VIRTUAL TABLE IF NOT EXISTS annotations_fts USING fts5(
        quote_text,
        note_markdown,
        id UNINDEXED,
        document_id UNINDEXED,
        content='document_annotations',
        content_rowid='rowid',
        tokenize='unicode61'
      )
    ''');

    await customStatement('''
      CREATE TRIGGER IF NOT EXISTS document_annotations_ai AFTER INSERT ON document_annotations BEGIN
        INSERT INTO annotations_fts(rowid, quote_text, note_markdown, id, document_id)
        VALUES (new.rowid, new.quote_text, new.note_markdown, new.id, new.document_id);
      END
    ''');

    await customStatement('''
      CREATE TRIGGER IF NOT EXISTS document_annotations_ad AFTER DELETE ON document_annotations BEGIN
        INSERT INTO annotations_fts(annotations_fts, rowid, quote_text, note_markdown, id, document_id)
        VALUES ('delete', old.rowid, old.quote_text, old.note_markdown, old.id, old.document_id);
      END
    ''');

    await customStatement('''
      CREATE TRIGGER IF NOT EXISTS document_annotations_au AFTER UPDATE ON document_annotations BEGIN
        INSERT INTO annotations_fts(annotations_fts, rowid, quote_text, note_markdown, id, document_id)
        VALUES ('delete', old.rowid, old.quote_text, old.note_markdown, old.id, old.document_id);
        INSERT INTO annotations_fts(rowid, quote_text, note_markdown, id, document_id)
        VALUES (new.rowid, new.quote_text, new.note_markdown, new.id, new.document_id);
      END
    ''');
  }

  Future<void> _createSchemaV10Indexes() async {
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_agent_conversations_pinned_updated ON agent_conversations (is_pinned DESC, updated_at DESC)',
    );
    await customStatement('CREATE INDEX IF NOT EXISTS idx_agent_messages_parent_id ON agent_messages (conversation_id, parent_message_id)');
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_ephemeral_attachments_conv_id ON ephemeral_attachments (conversation_id, created_at ASC)',
    );
    await customStatement('CREATE INDEX IF NOT EXISTS idx_custom_workflows_updated ON custom_workflows (updated_at DESC)');
    await customStatement('CREATE INDEX IF NOT EXISTS idx_study_flashcards_due ON study_flashcards (due_at ASC)');
    await customStatement('CREATE INDEX IF NOT EXISTS idx_study_flashcards_doc ON study_flashcards (document_id)');
  }

  Future<void> _createSchemaV11Indexes() async {
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_revision_snapshots_doc_captured ON document_revision_snapshots (document_id, captured_at DESC)',
    );
    await customStatement('CREATE INDEX IF NOT EXISTS idx_sync_crdt_oplog_hlc ON sync_crdt_oplog (hlc_timestamp ASC)');
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_sync_crdt_oplog_entity ON sync_crdt_oplog (entity_type, entity_id, hlc_timestamp DESC)',
    );
  }

  static const String defaultDatabaseName = 'folio_agent';
  static const String databaseSubdirName = 'database';
  static const String databaseReadmeFileName = 'README.txt';
  static const List<String> _sqliteSidecarSuffixes = ['-wal', '-shm', '-journal'];

  static const String _databaseReadmeContent =
      'FolioAgent Local Database\n'
      '=========================\n\n'
      'This folder stores FolioAgent\'s local SQLite database ($defaultDatabaseName.sqlite)\n'
      'and its Write-Ahead Log sidecar files (-wal, -shm).\n\n'
      'These files hold your indexed folders, offline search index, semantic\n'
      'embeddings, model registry, and AI chat history.\n\n'
      'Do not delete or edit these files unless you intend to reset FolioAgent\'s\n'
      'local index and app data.\n';

  /// Resolves the directory where `folio_agent.sqlite` is stored.
  ///
  /// On desktop platforms (Linux, Windows, macOS), `drift_flutter`'s default
  /// (`getApplicationDocumentsDirectory()`, i.e. `~/Documents` or Windows
  /// `Documents` / `OneDrive\Documents`) places raw `.sqlite`, `-wal`, and `-shm`
  /// files directly inside the user's personal Documents folder — causing clutter,
  /// accidental deletion risk, and Windows Defender / OneDrive lock errors
  /// (`SqliteException(14)`).
  ///
  /// Desktop platforms therefore keep all database files inside a dedicated
  /// `database/` folder under `getApplicationSupportDirectory()` (for example
  /// `~/.local/share/dev.agapa.folioagent/database` on Linux and
  /// `%APPDATA%\FolioAgent\FolioAgent\database` on Windows), falling back to
  /// `getApplicationCacheDirectory()` if support storage is not writable. Any
  /// legacy database from `Documents` (or the old root AppData folder) is
  /// safely migrated, verified, and cleaned up on first launch.
  ///
  /// On mobile platforms (Android/iOS), `getApplicationDocumentsDirectory()` is
  /// already private app-internal storage and is preserved as-is.
  @visibleForTesting
  static Future<Directory> resolveDatabaseDirectory({
    bool? isDesktopOverride,
    bool? isWindowsOverride,
    Future<Directory> Function()? supportDirProvider,
    Future<Directory> Function()? documentsDirProvider,
    Future<Directory> Function()? cacheDirProvider,
  }) async {
    final desktop = isDesktopOverride ?? isWindowsOverride ?? isDesktop;
    final getSupport = supportDirProvider ?? getApplicationSupportDirectory;
    final getDocs = documentsDirProvider ?? getApplicationDocumentsDirectory;
    final getCache = cacheDirProvider ?? getApplicationCacheDirectory;

    if (!desktop) {
      final docsDir = await getDocs();
      if (!await docsDir.exists()) {
        await docsDir.create(recursive: true);
      }
      return docsDir;
    }

    Directory? baseDir;
    Directory? targetDir;
    for (final provider in [getSupport, getCache]) {
      try {
        final candidateBase = await provider();
        final candidateDbDir = Directory(p.join(candidateBase.path, databaseSubdirName));
        if (!await candidateDbDir.exists()) {
          await candidateDbDir.create(recursive: true);
        }
        if (await _isDirectoryWritable(candidateDbDir)) {
          baseDir = candidateBase;
          targetDir = candidateDbDir;
          break;
        }
      } catch (e) {
        Log.w('Database directory candidate unavailable: $e');
      }
    }

    baseDir ??= await getSupport();
    targetDir ??= Directory(p.join(baseDir.path, databaseSubdirName));
    if (!await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }

    // Drop a short README beside the SQLite files so users inspecting app data
    // immediately understand what the folder is for.
    try {
      final readmeFile = File(p.join(targetDir.path, databaseReadmeFileName));
      if (!await readmeFile.exists()) {
        await readmeFile.writeAsString(_databaseReadmeContent, flush: true);
      }
    } catch (_) {
      // Non-fatal metadata helper.
    }

    // Best-effort one-time migration + cleanup from legacy locations:
    // 1. Old root support dir (e.g. Windows %APPDATA%\FolioAgent\FolioAgent\folio_agent.sqlite)
    // 2. Legacy Documents dir (e.g. ~/Documents/folio_agent.sqlite on Linux/Windows/macOS)
    final targetDb = File(p.join(targetDir.path, '$defaultDatabaseName.sqlite'));
    Directory? legacyDocsDir;
    try {
      legacyDocsDir = await getDocs();
    } catch (e) {
      Log.w('Skipped legacy Documents directory probe: $e');
    }

    if (!await targetDb.exists()) {
      final legacyCandidates = <Directory>[baseDir, ?legacyDocsDir];
      for (final legacyDir in legacyCandidates) {
        try {
          if (p.normalize(legacyDir.path) == p.normalize(targetDir.path)) continue;
          final legacyDb = File(p.join(legacyDir.path, '$defaultDatabaseName.sqlite'));
          if (!await legacyDb.exists()) continue;

          final migrated = await _migrateAndCleanLegacyDatabase(legacyDb: legacyDb, targetDb: targetDb);
          if (migrated) {
            Log.d('Migrated legacy database from ${legacyDb.path} to ${targetDb.path}');
            break;
          }
        } catch (e) {
          Log.w('Skipped legacy database migration from ${legacyDir.path}: $e');
        }
      }
    } else if (legacyDocsDir != null && p.normalize(legacyDocsDir.path) != p.normalize(targetDir.path)) {
      // Clean up any orphaned -wal/-shm/-journal sidecars left behind in Documents
      // when the primary legacy DB is already gone.
      try {
        final legacyDb = File(p.join(legacyDocsDir.path, '$defaultDatabaseName.sqlite'));
        if (!await legacyDb.exists()) {
          for (final suffix in _sqliteSidecarSuffixes) {
            final orphan = File('${legacyDb.path}$suffix');
            if (await orphan.exists()) {
              await orphan.delete();
            }
          }
        }
      } catch (_) {}
    }

    return targetDir;
  }

  /// Copies [legacyDb] and any SQLite WAL/SHM/journal sidecars to [targetDb],
  /// verifies every copied file's byte length, and deletes the legacy source
  /// files only after verification succeeds.
  static Future<bool> _migrateAndCleanLegacyDatabase({required File legacyDb, required File targetDb}) async {
    final pairs = <(File source, File destination)>[
      (legacyDb, targetDb),
      for (final suffix in _sqliteSidecarSuffixes)
        if (await File('${legacyDb.path}$suffix').exists()) (File('${legacyDb.path}$suffix'), File('${targetDb.path}$suffix')),
    ];

    for (final (source, destination) in pairs) {
      await source.copy(destination.path);
    }

    for (final (source, destination) in pairs) {
      if (!await destination.exists()) return false;
      final sourceLen = await source.length();
      final destLen = await destination.length();
      if (sourceLen != destLen) return false;
    }

    // Verified complete copy — clean up legacy files so they no longer clutter Documents.
    for (final (source, _) in pairs) {
      try {
        if (await source.exists()) {
          await source.delete();
        }
      } catch (e) {
        Log.w('Could not remove migrated legacy database file ${source.path}: $e');
      }
    }
    return true;
  }

  static Future<bool> _isDirectoryWritable(Directory dir) async {
    final probe = File(p.join(dir.path, '.folio_db_write_probe_${DateTime.now().microsecondsSinceEpoch}'));
    try {
      await probe.writeAsString('', flush: true);
      await probe.delete();
      return true;
    } catch (_) {
      try {
        if (await probe.exists()) await probe.delete();
      } catch (_) {}
      return false;
    }
  }

  static Future<Directory> _defaultDatabaseDirectory() => resolveDatabaseDirectory();

  static QueryExecutor _openDefaultConnection() {
    final portable = PortableModeService.current;
    if (portable.isPortable && portable.databaseFile != null) {
      return NativeDatabase.createInBackground(portable.databaseFile!);
    }
    return driftDatabase(
      name: defaultDatabaseName,
      native: const DriftNativeOptions(databaseDirectory: _defaultDatabaseDirectory, shareAcrossIsolates: true),
    );
  }
}
