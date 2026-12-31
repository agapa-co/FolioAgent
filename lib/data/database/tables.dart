import 'package:drift/drift.dart';

/// User-selected local folders tracked for indexing.
@DataClassName('IndexedFolderRow')
class IndexedFolders extends Table {
  TextColumn get id => text()();

  TextColumn get displayName => text()();

  TextColumn get platformLocator => text().unique()();

  TextColumn get locatorKind => text()();

  BoolColumn get enabled => boolean().withDefault(const Constant(true))();

  DateTimeColumn get createdAt => dateTime()();

  DateTimeColumn get lastScannedAt => dateTime().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Subpath and glob exclusions attached to an [IndexedFolders] row.
@DataClassName('FolderExclusionRow')
class FolderExclusions extends Table {
  TextColumn get id => text()();

  TextColumn get folderId => text().references(IndexedFolders, #id, onDelete: KeyAction.cascade)();

  TextColumn get pattern => text()();

  BoolColumn get isDirectory => boolean().withDefault(const Constant(false))();

  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Discovered documents tied permanently to their original platform locators.
@DataClassName('IndexedDocumentRow')
class IndexedDocuments extends Table {
  TextColumn get id => text()();

  TextColumn get folderId => text().references(IndexedFolders, #id, onDelete: KeyAction.cascade)();

  TextColumn get documentLocator => text().unique()();

  TextColumn get locatorKind => text()();

  TextColumn get rootTreeUri => text().nullable()();

  TextColumn get relativePath => text()();

  TextColumn get fileName => text()();

  TextColumn get mimeType => text()();

  IntColumn get fileSize => integer()();

  DateTimeColumn get lastModified => dateTime()();

  TextColumn get contentHash => text().nullable()();

  TextColumn get extractionStatus => text().withDefault(const Constant('pending'))();

  DateTimeColumn get lastIndexedAt => dateTime().nullable()();

  TextColumn get errorMessage => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Extracted text chunks retaining exact source-location anchors.
@DataClassName('DocumentChunkRow')
class DocumentChunks extends Table {
  TextColumn get id => text()();

  TextColumn get documentId => text().references(IndexedDocuments, #id, onDelete: KeyAction.cascade)();

  IntColumn get chunkIndex => integer()();

  TextColumn get extractedText => text()();

  IntColumn get pageNumber => integer().nullable()();

  TextColumn get heading => text().nullable()();

  IntColumn get startOffset => integer().nullable()();

  IntColumn get endOffset => integer().nullable()();

  TextColumn get locationMetadata => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Persisted local search history entries.
@DataClassName('SearchHistoryRow')
class SearchHistoryEntries extends Table {
  TextColumn get id => text()();

  TextColumn get query => text()();

  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Persisted indexing job progress enabling pause/resume/cancel/recovery.
@DataClassName('IndexingJobRow')
class IndexingJobs extends Table {
  TextColumn get id => text()();

  TextColumn get folderId => text().references(IndexedFolders, #id, onDelete: KeyAction.cascade)();

  TextColumn get status => text()();

  IntColumn get totalFiles => integer().withDefault(const Constant(0))();

  IntColumn get processedFiles => integer().withDefault(const Constant(0))();

  IntColumn get failedFiles => integer().withDefault(const Constant(0))();

  DateTimeColumn get startedAt => dateTime()();

  DateTimeColumn get completedAt => dateTime().nullable()();

  TextColumn get errorMessage => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Per-document reading position (page, scroll offset, paragraph anchor, zoom)
/// introduced in Schema v2.
@DataClassName('DocumentReadingStateRow')
class DocumentReadingStates extends Table {
  TextColumn get documentId => text().references(IndexedDocuments, #id, onDelete: KeyAction.cascade)();

  IntColumn get pageNumber => integer().nullable()();

  RealColumn get scrollOffset => real().nullable()();

  TextColumn get paragraphId => text().nullable()();

  RealColumn get zoomScale => real().nullable()();

  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {documentId};
}

/// Persisted metadata for installed local ML models introduced in Schema v3.
///
/// Model weight binaries are always stored on disk under app-managed storage, never as DB blobs.
@DataClassName('ModelAssetRow')
class ModelAssets extends Table {
  TextColumn get id => text()();

  TextColumn get name => text()();

  TextColumn get modelType => text()();

  TextColumn get modelFormat => text()();

  TextColumn get modelPath => text()();

  TextColumn get tokenizerPath => text().nullable()();

  IntColumn get modelSize => integer()();

  TextColumn get modelArchitecture => text()();

  TextColumn get quantization => text().nullable()();

  TextColumn get license => text().nullable()();

  TextColumn get checksum => text().nullable()();

  TextColumn get downloadSource => text().nullable()();

  IntColumn get embeddingDimensions => integer().nullable()();

  IntColumn get maxSequenceLength => integer().nullable()();

  TextColumn get poolingStrategy => text().withDefault(const Constant('mean'))();

  TextColumn get queryPrefix => text().nullable()();

  TextColumn get passagePrefix => text().nullable()();

  /// Optional JSON metadata extracted from binary model headers (e.g. GGUF KV metadata).
  TextColumn get metadataJson => text().nullable()();

  DateTimeColumn get installedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Per-role model configuration & active default selection introduced in Schema v3.
@DataClassName('ModelConfigurationRow')
class ModelConfigurations extends Table {
  TextColumn get id => text()();

  TextColumn get modelAssetId => text().references(ModelAssets, #id, onDelete: KeyAction.cascade)();

  TextColumn get role => text()();

  TextColumn get configurationJson => text().withDefault(const Constant('{}'))();

  BoolColumn get isDefault => boolean().withDefault(const Constant(false))();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Dense or quantized embedding vectors linked to a persisted [DocumentChunks] row
/// and a specific [ModelAssets] embedding model.
@DataClassName('DocumentEmbeddingRow')
class DocumentEmbeddings extends Table {
  TextColumn get id => text()();

  TextColumn get chunkId => text().references(DocumentChunks, #id, onDelete: KeyAction.cascade)();

  TextColumn get embeddingModelId => text().references(ModelAssets, #id, onDelete: KeyAction.cascade)();

  BlobColumn get vectorData => blob()();

  IntColumn get vectorDimensions => integer()();

  TextColumn get quantization => text().withDefault(const Constant('int8'))();

  RealColumn get vectorScale => real().withDefault(const Constant(1.0))();

  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {chunkId, embeddingModelId},
  ];
}

/// Persisted AI provider configurations introduced in Schema v4.
///
/// Stores ONLY an opaque [encryptedApiKeyReference] lookup key pointing to OS
/// [ISecureStorage], NEVER plaintext API keys.
@DataClassName('ProviderConfigurationRow')
class ProviderConfigurations extends Table {
  TextColumn get id => text()();

  TextColumn get providerType => text()();

  TextColumn get name => text()();

  TextColumn get endpoint => text()();

  TextColumn get encryptedApiKeyReference => text().nullable()();

  TextColumn get modelIdentifier => text()();

  TextColumn get configurationJson => text().withDefault(const Constant('{}'))();

  BoolColumn get enabled => boolean().withDefault(const Constant(false))();

  BoolColumn get isDefault => boolean().withDefault(const Constant(false))();

  DateTimeColumn get createdAt => dateTime()();

  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Persisted AI Assistant conversations introduced in Schema v4.
@DataClassName('AgentConversationRow')
class AgentConversations extends Table {
  TextColumn get id => text()();

  TextColumn get title => text()();

  TextColumn get providerId => text().nullable().references(ProviderConfigurations, #id, onDelete: KeyAction.setNull)();

  TextColumn get modelId => text().nullable()();

  TextColumn get agentMode => text().withDefault(const Constant('general_assistant'))();

  /// Per-conversation scoped RAG retrieval settings JSON introduced in Schema v6.
  TextColumn get retrievalSettingsJson => text().nullable()();

  DateTimeColumn get contextClearedAt => dateTime().nullable()();

  /// Persisted rolling summary of older turns aged out of the active window.
  TextColumn get memorySummary => text().nullable()();

  DateTimeColumn get memorySummaryUpdatedAt => dateTime().nullable()();

  IntColumn get memorySummaryUpToSequence => integer().nullable()();

  /// Whether this conversation is pinned to the top of the sidebar.
  BoolColumn get isPinned => boolean().withDefault(const Constant(false))();

  DateTimeColumn get createdAt => dateTime()();

  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Persisted messages within an [AgentConversations] thread introduced in Schema v4.
@DataClassName('AgentMessageRow')
class AgentMessages extends Table {
  TextColumn get id => text()();

  TextColumn get conversationId => text().references(AgentConversations, #id, onDelete: KeyAction.cascade)();

  TextColumn get role => text()();

  TextColumn get content => text()();

  DateTimeColumn get createdAt => dateTime()();

  /// Monotonic per-conversation ordering tie-breaker introduced in Schema v7.
  IntColumn get sequenceNumber => integer().withDefault(const Constant(0))();

  /// Nullable parent message ID enabling conversation branching on edit/regenerate.
  TextColumn get parentMessageId => text().nullable()();

  /// Optional human-readable branch label.
  TextColumn get branchLabel => text().nullable()();

  TextColumn get tokenUsageMetadata => text().nullable()();

  /// Persisted JSON array of [AgentToolActivityRecord] steps introduced in Schema v6.
  TextColumn get toolActivityJson => text().nullable()();

  BoolColumn get isError => boolean().withDefault(const Constant(false))();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Persisted source citations anchoring an [AgentMessages] reply to exact
/// [IndexedDocuments] and [DocumentChunks].
@DataClassName('AgentCitationRow')
class AgentCitations extends Table {
  TextColumn get id => text()();

  TextColumn get messageId => text().references(AgentMessages, #id, onDelete: KeyAction.cascade)();

  TextColumn get documentId => text().references(IndexedDocuments, #id, onDelete: KeyAction.cascade)();

  TextColumn get chunkId => text().references(DocumentChunks, #id, onDelete: KeyAction.cascade)();

  IntColumn get citationOrder => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Persisted state for resumable catalog and custom-URL model downloads introduced
/// in Schema v5.
@DataClassName('ModelDownloadTaskRow')
class ModelDownloadTasks extends Table {
  TextColumn get id => text()();

  TextColumn get displayName => text()();

  TextColumn get role => text()();

  TextColumn get format => text()();

  TextColumn get sourceUrl => text()();

  TextColumn get destinationPath => text()();

  TextColumn get expectedSha256 => text().nullable()();

  IntColumn get downloadedBytes => integer().withDefault(const Constant(0))();

  IntColumn get totalBytes => integer().withDefault(const Constant(0))();

  TextColumn get status => text().withDefault(const Constant('idle'))();

  TextColumn get errorMessage => text().nullable()();

  DateTimeColumn get createdAt => dateTime()();

  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// User-editable cross-conversation AI memories introduced in Schema v7.
@DataClassName('AgentMemoryRow')
class AgentMemories extends Table {
  TextColumn get id => text()();

  TextColumn get category => text().withDefault(const Constant('fact'))();

  TextColumn get title => text().nullable()();

  TextColumn get content => text()();

  BoolColumn get enabled => boolean().withDefault(const Constant(true))();

  TextColumn get sourceConversationId => text().nullable().references(AgentConversations, #id, onDelete: KeyAction.setNull)();

  DateTimeColumn get createdAt => dateTime()();

  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// User-pinned Saved Searches introduced in Schema v8.
@DataClassName('SavedSearchRow')
class SavedSearches extends Table {
  TextColumn get id => text()();

  TextColumn get name => text()();

  TextColumn get rawQuery => text()();

  TextColumn get filterJson => text().withDefault(const Constant('{}'))();

  TextColumn get searchMode => text().withDefault(const Constant('hybrid'))();

  DateTimeColumn get createdAt => dateTime()();

  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

// ---------------------------------------------------------------------------
// Schema v9: Active Reading & Personal Knowledge Organization
// ---------------------------------------------------------------------------

/// Hierarchical user tags supporting nested paths such as `research/llm/rag`.
@DataClassName('TagRow')
class Tags extends Table {
  TextColumn get id => text()();

  TextColumn get name => text().unique()();

  TextColumn get parentId => text().nullable().references(Tags, #id, onDelete: KeyAction.setNull)();

  TextColumn get colorToken => text().withDefault(const Constant('neutral'))();

  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Many-to-many association between [IndexedDocuments] and [Tags].
@DataClassName('DocumentTagRow')
class DocumentTags extends Table {
  TextColumn get documentId => text().references(IndexedDocuments, #id, onDelete: KeyAction.cascade)();

  TextColumn get tagId => text().references(Tags, #id, onDelete: KeyAction.cascade)();

  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {documentId, tagId};
}

/// Cross-folder curated document collections.
@DataClassName('CollectionRow')
class Collections extends Table {
  TextColumn get id => text()();

  TextColumn get name => text()();

  TextColumn get description => text().withDefault(const Constant(''))();

  DateTimeColumn get createdAt => dateTime()();

  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Many-to-many association between [Collections] and [IndexedDocuments].
@DataClassName('CollectionDocumentRow')
class CollectionDocuments extends Table {
  TextColumn get collectionId => text().references(Collections, #id, onDelete: KeyAction.cascade)();

  TextColumn get documentId => text().references(IndexedDocuments, #id, onDelete: KeyAction.cascade)();

  DateTimeColumn get addedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {collectionId, documentId};
}

/// Pinned page/slide/cell/line/audio bookmarks per document.
@DataClassName('DocumentBookmarkRow')
class DocumentBookmarks extends Table {
  TextColumn get id => text()();

  TextColumn get documentId => text().references(IndexedDocuments, #id, onDelete: KeyAction.cascade)();

  TextColumn get label => text()();

  TextColumn get anchorJson => text().withDefault(const Constant('{}'))();

  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Anchored highlights and Markdown notes persisted exclusively in SQLite.
@DataClassName('DocumentAnnotationRow')
class DocumentAnnotations extends Table {
  TextColumn get id => text()();

  TextColumn get documentId => text().references(IndexedDocuments, #id, onDelete: KeyAction.cascade)();

  TextColumn get chunkId => text().nullable().references(DocumentChunks, #id, onDelete: KeyAction.setNull)();

  TextColumn get kind => text().withDefault(const Constant('highlight'))();

  TextColumn get quoteText => text().withDefault(const Constant(''))();

  TextColumn get noteMarkdown => text().withDefault(const Constant(''))();

  TextColumn get colorToken => text().withDefault(const Constant('amber'))();

  TextColumn get anchorJson => text().withDefault(const Constant('{}'))();

  DateTimeColumn get createdAt => dateTime()();

  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

// ---------------------------------------------------------------------------
// Schema v10: Ephemeral Quick Ask, Custom Workflows & Study Cards
// ---------------------------------------------------------------------------

/// Conversation-scoped unindexed files/images stored in app scratch.
@DataClassName('EphemeralAttachmentRow')
class EphemeralAttachments extends Table {
  TextColumn get id => text()();

  TextColumn get conversationId => text().references(AgentConversations, #id, onDelete: KeyAction.cascade)();

  TextColumn get fileName => text()();

  TextColumn get mimeType => text()();

  TextColumn get scratchPath => text()();

  IntColumn get fileSizeBytes => integer().withDefault(const Constant(0))();

  IntColumn get chunkCount => integer().withDefault(const Constant(0))();

  BoolColumn get isImage => boolean().withDefault(const Constant(false))();

  IntColumn get imageWidth => integer().nullable()();

  IntColumn get imageHeight => integer().nullable()();

  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// User-defined AI agent workflow presets.
@DataClassName('CustomWorkflowRow')
class CustomWorkflows extends Table {
  TextColumn get id => text()();

  TextColumn get title => text()();

  TextColumn get description => text().withDefault(const Constant(''))();

  TextColumn get iconName => text().withDefault(const Constant('auto_awesome'))();

  TextColumn get promptTemplate => text()();

  TextColumn get agentMode => text().withDefault(const Constant('document_only'))();

  TextColumn get scopeJson => text().withDefault(const Constant('{}'))();

  TextColumn get outputFormat => text().withDefault(const Constant('markdown'))();

  DateTimeColumn get createdAt => dateTime()();

  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Cited active-recall flashcards with SM-2 spaced repetition scheduling.
@DataClassName('StudyFlashcardRow')
class StudyFlashcards extends Table {
  TextColumn get id => text()();

  TextColumn get documentId => text().references(IndexedDocuments, #id, onDelete: KeyAction.cascade)();

  TextColumn get chunkId => text().nullable().references(DocumentChunks, #id, onDelete: KeyAction.setNull)();

  TextColumn get front => text()();

  TextColumn get back => text()();

  TextColumn get hint => text().nullable()();

  DateTimeColumn get dueAt => dateTime()();

  RealColumn get easeFactor => real().withDefault(const Constant(2.5))();

  IntColumn get intervalDays => integer().withDefault(const Constant(0))();

  IntColumn get repetitions => integer().withDefault(const Constant(0))();

  DateTimeColumn get createdAt => dateTime()();

  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

// ---------------------------------------------------------------------------
// Schema v11 — Pillars 4 & 5: Revision Snapshots & Zero-Cloud CRDT Sync
// ---------------------------------------------------------------------------

/// Bounded compressed previous-text snapshots for "What Changed" diffs.
@DataClassName('DocumentRevisionSnapshotRow')
class DocumentRevisionSnapshots extends Table {
  TextColumn get id => text()();

  TextColumn get documentId => text().references(IndexedDocuments, #id, onDelete: KeyAction.cascade)();

  TextColumn get contentHash => text()();

  BlobColumn get compressedText => blob()();

  DateTimeColumn get capturedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Paired peers for zero-cloud CRDT synchronization.
@DataClassName('SyncPeerRow')
class SyncPeers extends Table {
  TextColumn get peerId => text()();

  TextColumn get displayName => text()();

  TextColumn get publicKeyHex => text()();

  DateTimeColumn get lastSyncedAt => dateTime().nullable()();

  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {peerId};
}

/// Signed append-only HLC CRDT operation log.
@DataClassName('SyncCrdtOpRow')
class SyncCrdtOplog extends Table {
  TextColumn get opId => text()();

  TextColumn get peerId => text().references(SyncPeers, #peerId, onDelete: KeyAction.cascade)();

  IntColumn get hlcTimestamp => integer()();

  TextColumn get entityType => text()();

  TextColumn get entityId => text()();

  TextColumn get payloadJson => text()();

  TextColumn get signatureHex => text()();

  DateTimeColumn get appliedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {opId};
}
