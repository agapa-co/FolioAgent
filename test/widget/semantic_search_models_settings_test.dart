import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/application/app.dart';
import 'package:folio_agent/application/core/routing/app_router.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_embedding_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/data/repositories/drift_indexing_job_repository.dart';
import 'package:folio_agent/data/repositories/drift_model_repository.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/providers/providers.dart';
import 'package:folio_agent/services/indexing/folder_discovery_service.dart';
import 'package:folio_agent/services/indexing/indexing.dart';
import 'package:folio_agent/services/parsers/parsers.dart';
import 'package:folio_agent/services/search/search.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:io';

class _WidgetMemoryFs implements IFileSystemAdapter {
  final Map<String, List<FileEntryMetadata>> filesByFolder;
  final Map<String, Uint8List> bytesByPath;

  _WidgetMemoryFs({required this.filesByFolder, required this.bytesByPath});

  @override
  Future<FolderAccessStatus> checkFolderAccess(DocumentLocator folderLocator) async => FolderAccessStatus.accessible;

  @override
  Future<FileAvailabilityStatus> checkFileAvailability(DocumentLocator documentLocator) async =>
      bytesByPath.containsKey(documentLocator.rawValue) ? FileAvailabilityStatus.accessible : FileAvailabilityStatus.missing;

  @override
  Future<void> releaseFolderPermission(DocumentLocator folderLocator) async {}

  @override
  Stream<FileEntryMetadata> listFilesRecursively(DocumentLocator folderLocator, {List<FolderExclusion> exclusions = const []}) async* {
    final matcher = ExclusionMatcher(exclusions);
    for (final entry in filesByFolder[folderLocator.rawValue] ?? const <FileEntryMetadata>[]) {
      if (!matcher.isExcluded(entry.relativePath)) yield entry;
    }
  }

  @override
  Future<FileEntryMetadata?> getFileMetadata(DocumentLocator documentLocator) async => null;

  @override
  Stream<List<int>> openReadStream(DocumentLocator documentLocator) async* {
    final bytes = bytesByPath[documentLocator.rawValue];
    if (bytes != null) yield bytes;
  }
}

class _QueuedFilePicker implements IFilePicker {
  final List<PickedFile> queue;
  int _idx = 0;

  _QueuedFilePicker(this.queue);

  @override
  Future<PickedFile?> pickFile({List<FileTypeFilter> allowedTypes = const [], String? dialogTitle}) async {
    if (_idx >= queue.length) return null;
    return queue[_idx++];
  }

  @override
  Future<List<PickedFile>> pickFiles({List<FileTypeFilter> allowedTypes = const [], String? dialogTitle}) async => queue;
}

class _WidgetEmbeddingProvider implements IEmbeddingProvider {
  @override
  final String modelId;

  @override
  final int dimensions = 8;

  @override
  bool isReady = true;

  _WidgetEmbeddingProvider(this.modelId);

  @override
  int get maxSequenceLength => 256;

  @override
  Future<Float32List> embedQuery(String query, {EmbeddingCancellationToken? cancelToken}) async => _vec(query);

  @override
  Future<List<Float32List>> embedPassages(List<String> passages, {EmbeddingCancellationToken? cancelToken}) async => [
    for (final p in passages) _vec(p),
  ];

  Float32List _vec(String text) {
    final lower = text.toLowerCase();
    final v = Float32List(8);
    if (lower.contains('broker') || lower.contains('failover') || lower.contains('outage') || lower.contains('خرابی')) {
      v[0] = 1.0;
    } else if (lower.contains('tls') || lower.contains('security') || lower.contains('امنیت')) {
      v[1] = 1.0;
    } else {
      v[2] = 1.0;
    }
    return VectorQuantizer.l2NormalizeInPlace(v);
  }

  @override
  Future<void> dispose() async {}
}

class _NoopOnnxBackend implements IOnnxRuntimeBackend {
  @override
  Future<List<String>> getAvailableExecutionProviders() async => const ['CPU'];

  @override
  Future<OnnxModelInspection> inspectModel(String modelPath) async {
    return const OnnxModelInspection(
      inputNames: ['input_ids', 'attention_mask'],
      outputNames: ['last_hidden_state'],
      inferredOutputDimensions: 384,
    );
  }

  @override
  Future<IOnnxSession> openSession(String modelPath, {int? intraOpThreads, int? interOpThreads}) {
    throw UnimplementedError();
  }
}

void main() {
  late FolioDatabase db;
  late GoRouter router;
  late Directory tempModelRoot;
  late _WidgetMemoryFs fakeFs;
  IEmbeddingProvider? fakeEmbeddingProvider;

  const folderPath = '/workspace/docs';
  const failoverPath = '/workspace/docs/broker_failover.md';
  const securityPath = '/workspace/docs/tls_security.txt';
  const localOnnxPath = '/downloads/e5_small.onnx';
  const localTokPath = '/downloads/tokenizer.json';

  const failoverContent = '# Standby Broker\n\nAutomatic broker failover promotes a healthy standby node immediately.\n';
  const securityContent = 'Transport Security\n\nUse TLS 1.3 and local key protection for every channel.\n';

  final sampleTokenizerJson = jsonEncode({
    'model': {
      'type': 'WordPiece',
      'unk_token': '[UNK]',
      'vocab': {'[PAD]': 0, '[UNK]': 1, '[CLS]': 2, '[SEP]': 3, 'broker': 4, 'tls': 5},
    },
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = FolioDatabase.inMemory();
    router = createAppRouter(initialLocation: '/search');
    tempModelRoot = await Directory.systemTemp.createTemp('folio_semantic_widget_');
    fakeEmbeddingProvider = null;

    fakeFs = _WidgetMemoryFs(
      filesByFolder: {
        folderPath: [
          FileEntryMetadata(
            locator: DocumentLocator.nativePath(failoverPath),
            relativePath: 'broker_failover.md',
            fileName: 'broker_failover.md',
            mimeType: 'text/markdown',
            fileSize: failoverContent.length,
            lastModified: DateTime.utc(2026, 7, 1),
          ),
          FileEntryMetadata(
            locator: DocumentLocator.nativePath(securityPath),
            relativePath: 'tls_security.txt',
            fileName: 'tls_security.txt',
            mimeType: 'text/plain',
            fileSize: securityContent.length,
            lastModified: DateTime.utc(2026, 7, 2),
          ),
        ],
      },
      bytesByPath: {
        failoverPath: Uint8List.fromList(utf8.encode(failoverContent)),
        securityPath: Uint8List.fromList(utf8.encode(securityContent)),
        localOnnxPath: Uint8List.fromList([0x08, 0x07, 0x12, 0x06, ...List<int>.filled(48, 0x2A)]),
        localTokPath: Uint8List.fromList(utf8.encode(sampleTokenizerJson)),
      },
    );

    final folderRepo = DriftFolderRepository(db);
    final docRepo = DriftDocumentRepository(db);
    final jobRepo = DriftIndexingJobRepository(db);
    final folder = await folderRepo.addFolder(displayName: 'Docs', locator: DocumentLocator.nativePath(folderPath));
    final pipeline = IndexingPipeline(
      folderRepository: folderRepo,
      documentRepository: docRepo,
      jobRepository: jobRepo,
      fileSystem: fakeFs,
      discoveryService: FolderDiscoveryService(folderRepository: folderRepo, documentRepository: docRepo, fileSystem: fakeFs),
      worker: DocumentExtractionWorker(parserRegistry: DocumentParserRegistry.plainTextDefaults(), useIsolate: false),
    );
    await pipeline.indexFolder(folder.id);
    await pipeline.dispose();
  });

  tearDown(() async {
    router.dispose();
    await db.close();
    if (await tempModelRoot.exists()) await tempModelRoot.delete(recursive: true);
  });

  Future<void> pumpApp(
    WidgetTester tester, {
    required Size size,
    required String initialLocation,
    TextDirection textDirection = TextDirection.ltr,
    IFilePicker? filePicker,
  }) async {
    router.dispose();
    router = createAppRouter(initialLocation: initialLocation);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          folioDatabaseProvider.overrideWithValue(db),
          fileSystemAdapterProvider.overrideWithValue(fakeFs),
          modelStorageRootProvider.overrideWithValue(() async => tempModelRoot),
          onnxRuntimeBackendProvider.overrideWithValue(_NoopOnnxBackend()),
          availableRamBytesProvider.overrideWithValue(const AsyncValue.data(8 * 1024 * 1024 * 1024)),
          embeddingProviderResolverProvider.overrideWithValue(() => fakeEmbeddingProvider),
          if (filePicker != null) filePickerProvider.overrideWithValue(filePicker),
        ],
        child: Directionality(
          textDirection: textDirection,
          child: App(routerConfig: router),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('SearchScreen switches Keyword/Semantic/Hybrid and shows graceful fallback without an embedding model', (tester) async {
    await pumpApp(tester, size: const Size(1280, 800), initialLocation: '/search');

    // Open mode dropdown and verify all 3 modes are available, then switch to Hybrid.
    await tester.tap(find.byKey(const Key('search_mode_menu')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('search_mode_keyword')), findsOneWidget);
    expect(find.byKey(const Key('search_mode_semantic')), findsOneWidget);
    expect(find.byKey(const Key('search_mode_hybrid')), findsOneWidget);

    // Switch to Hybrid with NO embedding model installed -> shows fallback notice and still finds keyword hits!
    await tester.tap(find.byKey(const Key('search_mode_hybrid')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('search_fallback_notice')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('search_query_input')), 'failover');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('search_fallback_notice')), findsOneWidget);
    expect(find.text('broker_failover.md'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('SearchScreen retrieves Persian cross-lingual concepts in Semantic mode (compact RTL) with zero % confidence', (
    tester,
  ) async {
    // Seed an active embedding model and embed persisted chunks before mounting the screen.
    final modelRepo = DriftModelRepository(db);
    final embRepo = DriftEmbeddingRepository(db);
    final model = ModelAsset(
      id: 'active-e5',
      name: 'Multilingual E5 Small',
      role: ModelRole.embedding,
      format: ModelFormat.onnx,
      modelPath: '/tmp/e5.onnx',
      modelSize: 124000000,
      modelArchitecture: 'xlm-roberta',
      embeddingDimensions: 8,
      installedAt: DateTime.utc(2026, 7, 1),
    );
    await modelRepo.upsertModel(model);
    await modelRepo.setActiveModelForRole(ModelRole.embedding, model.id);
    fakeEmbeddingProvider = _WidgetEmbeddingProvider(model.id);

    final vectorIndex = InMemoryVectorIndex(embeddingRepository: embRepo);
    final queue = EmbeddingQueueService(embeddingRepository: embRepo, vectorIndex: vectorIndex);
    await queue.reembedLibrary(provider: fakeEmbeddingProvider!, modelName: model.name);
    await queue.dispose();

    await pumpApp(tester, size: const Size(390, 844), initialLocation: '/search', textDirection: TextDirection.rtl);
    // Embedding is already complete, so Hybrid is selected by default.
    expect(find.descendant(of: find.byKey(const Key('search_mode_menu')), matching: find.text('Hybrid')), findsOneWidget);

    await tester.tap(find.byKey(const Key('search_mode_menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('search_mode_semantic')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('search_query_input')), 'خرابی');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('search_fallback_notice')), findsNothing);
    expect(find.text('broker_failover.md'), findsOneWidget);
    // UX Integrity Rule: never show "% confidence"!
    expect(find.textContaining('% confidence'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('SearchScreen defaults to Keyword until embedding is complete, then switches to Hybrid unless user chose a mode', (
    tester,
  ) async {
    final modelRepo = DriftModelRepository(db);
    final embRepo = DriftEmbeddingRepository(db);
    final model = ModelAsset(
      id: 'active-e5',
      name: 'Multilingual E5 Small',
      role: ModelRole.embedding,
      format: ModelFormat.onnx,
      modelPath: '/tmp/e5.onnx',
      modelSize: 124000000,
      modelArchitecture: 'xlm-roberta',
      embeddingDimensions: 8,
      installedAt: DateTime.utc(2026, 7, 1),
    );
    await modelRepo.upsertModel(model);
    await modelRepo.setActiveModelForRole(ModelRole.embedding, model.id);
    fakeEmbeddingProvider = _WidgetEmbeddingProvider(model.id);

    // Embed only 1 of the persisted chunks (incomplete coverage).
    final missingChunks = await embRepo.getChunksMissingEmbeddings(model.id);
    expect(missingChunks.length, greaterThanOrEqualTo(2));
    final firstVec = await fakeEmbeddingProvider!.embedPassages([missingChunks.first.extractedText]);
    final quantized = VectorQuantizer.encodeInt8(firstVec.single);
    await embRepo.upsertEmbeddings([
      DocumentEmbeddingRecord(
        id: 'emb-partial-1',
        chunkId: missingChunks.first.id,
        embeddingModelId: model.id,
        vectorData: quantized.bytes,
        vectorDimensions: firstVec.single.length,
        quantization: VectorQuantization.int8,
        vectorScale: quantized.scale,
        createdAt: DateTime.utc(2026, 7, 1),
      ),
    ]);

    await pumpApp(tester, size: const Size(1280, 800), initialLocation: '/search');
    final modeMenu = find.byKey(const Key('search_mode_menu'));
    expect(find.descendant(of: modeMenu, matching: find.text('Keyword')), findsOneWidget);

    // Finish embedding the remaining chunks while SearchScreen is mounted -> switches default to Hybrid.
    final vectorIndex = InMemoryVectorIndex(embeddingRepository: embRepo);
    final queue = EmbeddingQueueService(embeddingRepository: embRepo, vectorIndex: vectorIndex);
    await queue.reembedLibrary(provider: fakeEmbeddingProvider!, modelName: model.name);
    await queue.dispose();
    await tester.pumpAndSettle();

    expect(find.descendant(of: modeMenu, matching: find.text('Hybrid')), findsOneWidget);

    // Deactivating the embedding model reverts an auto-defaulted Hybrid back to Keyword.
    await modelRepo.setActiveModelForRole(ModelRole.embedding, null);
    await tester.pumpAndSettle();
    expect(find.descendant(of: modeMenu, matching: find.text('Keyword')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('SearchScreen respects persisted explicit Keyword mode even when embedding is complete', (tester) async {
    SharedPreferences.setMockInitialValues({'search_preferred_mode': 'keyword'});

    final modelRepo = DriftModelRepository(db);
    final embRepo = DriftEmbeddingRepository(db);
    final model = ModelAsset(
      id: 'active-e5',
      name: 'Multilingual E5 Small',
      role: ModelRole.embedding,
      format: ModelFormat.onnx,
      modelPath: '/tmp/e5.onnx',
      modelSize: 124000000,
      modelArchitecture: 'xlm-roberta',
      embeddingDimensions: 8,
      installedAt: DateTime.utc(2026, 7, 1),
    );
    await modelRepo.upsertModel(model);
    await modelRepo.setActiveModelForRole(ModelRole.embedding, model.id);
    fakeEmbeddingProvider = _WidgetEmbeddingProvider(model.id);

    final vectorIndex = InMemoryVectorIndex(embeddingRepository: embRepo);
    final queue = EmbeddingQueueService(embeddingRepository: embRepo, vectorIndex: vectorIndex);
    await queue.reembedLibrary(provider: fakeEmbeddingProvider!, modelName: model.name);
    await queue.dispose();

    await pumpApp(tester, size: const Size(1280, 800), initialLocation: '/search');
    final modeMenu = find.byKey(const Key('search_mode_menu'));
    expect(find.descendant(of: modeMenu, matching: find.text('Keyword')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ModelsScreen displays curated catalog, imports local .onnx + tokenizer bundle, and deletes with confirmation', (
    tester,
  ) async {
    final picker = _QueuedFilePicker([
      PickedFile(locator: DocumentLocator.nativePath(localOnnxPath), displayName: 'e5_small.onnx', sizeBytes: 54),
      PickedFile(locator: DocumentLocator.nativePath(localTokPath), displayName: 'tokenizer.json', sizeBytes: 120),
    ]);

    await pumpApp(tester, size: const Size(1280, 800), initialLocation: '/models', filePicker: picker);

    // Empty state + curated catalog entries visible.
    expect(find.byKey(const Key('models_empty_state')), findsOneWidget);
    final listFinder = find
        .descendant(
          of: find.byKey(const Key('models_scroll_list')),
          matching: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down),
        )
        .first;
    await tester.scrollUntilVisible(
      find.byKey(const Key('catalog_model_${EmbeddingModelCatalog.multilingualMiniLmId}')),
      200,
      scrollable: listFinder,
    );
    expect(find.byKey(const Key('catalog_model_${EmbeddingModelCatalog.multilingualMiniLmId}')), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const Key('catalog_model_${EmbeddingModelCatalog.multilingualE5SmallId}')),
      200,
      scrollable: listFinder,
    );
    expect(find.byKey(const Key('catalog_model_${EmbeddingModelCatalog.multilingualE5SmallId}')), findsOneWidget);

    // Scroll back up to role tabs and switch to Reranker and Chat LLM tabs to verify clean role separation.
    await tester.scrollUntilVisible(find.byKey(const Key('models_role_reranker')), -200, scrollable: listFinder);
    await tester.ensureVisible(find.byKey(const Key('models_role_reranker')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('models_role_reranker')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('catalog_model_${EmbeddingModelCatalog.multilingualRerankerId}')),
      200,
      scrollable: listFinder,
    );
    expect(find.byKey(const Key('catalog_model_${EmbeddingModelCatalog.multilingualRerankerId}')), findsOneWidget);

    await tester.scrollUntilVisible(find.byKey(const Key('models_role_chatLlm')), -200, scrollable: listFinder);
    await tester.ensureVisible(find.byKey(const Key('models_role_chatLlm')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('models_role_chatLlm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('models_chat_llm_empty_state')), findsOneWidget);

    // Switch back to Embedding tab and run local .onnx import flow.
    await tester.ensureVisible(find.byKey(const Key('models_role_embedding')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('models_role_embedding')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('models_import_onnx_button')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('import_pick_onnx_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('import_pick_tokenizer_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('import_onnx_submit_button')));
    for (var i = 0; i < 25; i++) {
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
      if ((await DriftModelRepository(db).getModels(role: ModelRole.embedding)).isNotEmpty) break;
    }
    await tester.pumpAndSettle();

    final importedModels = await DriftModelRepository(db).getModels(role: ModelRole.embedding);
    expect(importedModels, hasLength(1));

    // Verify imported model appears as Active with SHA-256 verified badge.
    expect(find.text('e5_small'), findsOneWidget);
    // The Settings page beneath this route can also show an "Active" pill (Rust engine health) when libfolio_rust is present.
    expect(find.text('Active'), findsWidgets);
    expect(find.text('SHA-256 verified'), findsOneWidget);

    // Allow the import success toast to auto-dismiss before tapping the lower card action.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    // Delete via overflow menu + confirmation dialog.
    await tester.tap(find.byKey(Key('model_more_${importedModels.single.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('model_delete_${importedModels.single.id}')));
    await tester.pumpAndSettle();
    expect(find.text('Unlink local model?'), findsOneWidget);
    await tester.tap(find.widgetWithText(GestureDetector, 'Unlink').last);
    for (var i = 0; i < 25; i++) {
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
      if ((await DriftModelRepository(db).getModels(role: ModelRole.embedding)).isEmpty) break;
    }
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('models_empty_state')), findsOneWidget);

    // Drain AppToastHost timer before teardown.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('SettingsScreen Search & Embeddings profiles, hybrid balance, reranker switch, dark mode & compact RTL render cleanly', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'theme': 'dark'});
    await pumpApp(tester, size: const Size(390, 844), initialLocation: '/settings', textDirection: TextDirection.rtl);

    await tester.tap(find.byKey(const Key('settings_category_search-ocr')));
    await tester.pumpAndSettle();

    final listFinder = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.byKey(const Key('search_profile_highQuality')), 250, scrollable: listFinder);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('settings_hybrid_weight_label')), findsOneWidget);
    expect(find.text('Keyword 45% · Semantic 55%'), findsOneWidget);

    // Switch to High quality profile -> enables reranker switch & updates profile summary.
    await tester.tap(find.byKey(const Key('search_profile_highQuality')));
    await tester.pumpAndSettle();
    final summaryText = tester.widget<Text>(find.byKey(const Key('settings_profile_summary'))).data;
    expect(summaryText, contains('optional local reranker'));

    await tester.scrollUntilVisible(find.byKey(const Key('settings_reembed_library_tile')), 200, scrollable: listFinder);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings_reranker_switch')), findsOneWidget);
    expect(find.byKey(const Key('settings_open_models_button')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
