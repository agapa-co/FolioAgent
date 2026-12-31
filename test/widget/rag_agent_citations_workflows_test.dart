import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/application/app.dart';
import 'package:folio_agent/application/core/routing/app_router.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/data/repositories/drift_model_repository.dart';
import 'package:folio_agent/data/repositories/drift_provider_repository.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/globals.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/providers/providers.dart';
import 'package:folio_agent/services/ai/ai.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/gguf_fixture_builder.dart';

class _MemoryFs implements IFileSystemAdapter {
  final Map<String, Uint8List> files;

  _MemoryFs(this.files);

  @override
  Future<FolderAccessStatus> checkFolderAccess(DocumentLocator folderLocator) async => FolderAccessStatus.accessible;

  @override
  Future<FileAvailabilityStatus> checkFileAvailability(DocumentLocator documentLocator) async =>
      files.containsKey(documentLocator.rawValue) ? FileAvailabilityStatus.accessible : FileAvailabilityStatus.missing;

  @override
  Future<void> releaseFolderPermission(DocumentLocator folderLocator) async {}

  @override
  Stream<FileEntryMetadata> listFilesRecursively(DocumentLocator folderLocator, {List<FolderExclusion> exclusions = const []}) async* {}

  @override
  Future<FileEntryMetadata?> getFileMetadata(DocumentLocator documentLocator) async {
    final data = files[documentLocator.rawValue];
    if (data == null) return null;
    return FileEntryMetadata(
      locator: documentLocator,
      relativePath: documentLocator.rawValue.split('/').last,
      fileName: documentLocator.rawValue.split('/').last,
      mimeType: 'text/markdown',
      fileSize: data.length,
      lastModified: DateTime.utc(2026, 8, 1),
    );
  }

  @override
  Stream<List<int>> openReadStream(DocumentLocator documentLocator) async* {
    final data = files[documentLocator.rawValue];
    if (data != null) yield data;
  }
}

class _FakeSecureStorage implements ISecureStorage {
  @override
  String get backendName => 'Test Keyring';

  @override
  Future<SecureStorageStatus> checkAvailability() async => const SecureStorageStatus(isAvailable: true, backendName: 'Test Keyring');

  @override
  Future<bool> containsSecret({required String key}) async => false;

  @override
  Future<void> deleteAllSecrets() async {}

  @override
  Future<void> deleteSecret({required String key}) async {}

  @override
  Future<String?> readSecret({required String key}) async => null;

  @override
  Future<void> writeSecret({required String key, required String value}) async {}
}

/// Deterministic FakeAsync-friendly [ILocalModelRuntime] exercising the real
/// [InAppLlamaChatProvider] -> [RagAgentOrchestrator] -> UI stack offline.
class _ScriptedInAppRuntime implements ILocalModelRuntime {
  final List<String> replies;
  final StreamController<LocalRuntimeState> _controller = StreamController<LocalRuntimeState>.broadcast();
  LocalRuntimeState _state = const LocalRuntimeState();
  int _idx = 0;

  _ScriptedInAppRuntime(this.replies);

  @override
  Stream<LocalRuntimeState> get stateStream => _controller.stream;

  @override
  LocalRuntimeState get currentState => _state;

  @override
  bool get isModelLoaded => _state.isLoaded;

  @override
  String? get loadedModelId => _state.loadedModelId;

  @override
  Future<void> loadModel({required ModelAsset asset, required LocalModelConfig config, GgufModelMetadata? metadata}) async {
    _state = LocalRuntimeState(
      status: LocalRuntimeStatus.loaded,
      loadedModelId: asset.id,
      loadedModelName: asset.name,
      activeBackendName: 'CPU',
      activeContextSize: config.contextSize,
    );
    if (!_controller.isClosed) _controller.add(_state);
  }

  @override
  Future<void> unloadModel() async {
    _state = const LocalRuntimeState(status: LocalRuntimeStatus.unloaded);
    if (!_controller.isClosed) _controller.add(_state);
  }

  @override
  Stream<ChatStreamEvent> generateStream({
    required List<ChatMessagePayload> messages,
    required LocalModelConfig config,
    int? maxOutputTokens,
    double? temperature,
    double? topP,
    List<AgentToolDefinition> tools = const [],
    ChatCancellationToken? cancelToken,
  }) async* {
    final text = replies[_idx < replies.length ? _idx : replies.length - 1];
    _idx += 1;
    yield ChatStreamEvent(textDelta: text);
    yield ChatStreamEvent(
      isDone: true,
      finishReason: 'stop',
      usage: TokenUsage(promptTokens: 80, completionTokens: 24, contextWindowTokens: config.contextSize),
    );
  }

  @override
  Future<void> cancelGeneration() async {}

  @override
  Future<void> handleMemoryPressure() async => unloadModel();

  @override
  Future<void> dispose() async {
    await _controller.close();
  }
}

void main() {
  late FolioDatabase db;
  late GoRouter router;
  late FakeHardwareDetector hardwareDetector;
  late _ScriptedInAppRuntime runtime;
  late Map<String, Uint8List> memFiles;
  late IndexedFolder engFolder;

  Future<void> seedLibraryAndOfflineModel(List<String> scriptedReplies) async {
    final now = DateTime.utc(2026, 8, 1);
    final modelRepo = DriftModelRepository(db);
    await modelRepo.upsertModel(
      ModelAsset(
        id: 'gguf-offline',
        name: 'Qwen Offline',
        role: ModelRole.chatLlm,
        format: ModelFormat.gguf,
        modelPath: '/models/qwen_local.gguf',
        modelSize: 1024 * 1024,
        modelArchitecture: 'qwen2',
        quantization: 'Q4_K_M',
        installedAt: now,
      ),
    );
    await modelRepo.setActiveModelForRole(ModelRole.chatLlm, 'gguf-offline');

    await DriftProviderRepository(db).upsertProvider(
      ProviderConfiguration(
        id: InAppLlamaChatProvider.builtInProviderId,
        providerType: AiProviderType.inAppLlama,
        name: 'On-device GGUF',
        endpoint: InAppLlamaChatProvider.builtInEndpoint,
        modelIdentifier: 'gguf-offline',
        enabled: true,
        isDefault: true,
        createdAt: now,
        updatedAt: now,
      ),
    );

    runtime = _ScriptedInAppRuntime(scriptedReplies);

    final folderRepo = DriftFolderRepository(db);
    final docRepo = DriftDocumentRepository(db);
    engFolder = await folderRepo.addFolder(displayName: 'Architecture', locator: DocumentLocator.nativePath('/arch'));

    final docsData = [
      (id: 'd1', name: 'broker.md', text: '# Broker\n\nQuantum sync uses port 8883 with TLS.'),
      (id: 'd2', name: 'ingest.md', text: '# Ingest\n\nQuantum sync batches 64 messages per frame.'),
      (id: 'd3', name: 'storage.md', text: '# Storage\n\nQuantum sync compacts WAL files hourly.'),
      (id: 'd4', name: 'alerts.md', text: '# Alerts\n\nQuantum sync alerts fire above 250ms lag.'),
      (id: 'd5', name: 'security.md', text: '# Security\n\nQuantum sync rotates certificates weekly.'),
    ];

    memFiles = {for (final d in docsData) '/arch/${d.name}': Uint8List.fromList(utf8.encode(d.text))};

    await docRepo.upsertDocuments([
      for (final d in docsData)
        IndexedDocument(
          id: d.id,
          folderId: engFolder.id,
          locator: DocumentLocator.nativePath('/arch/${d.name}'),
          relativePath: d.name,
          fileName: d.name,
          mimeType: 'text/markdown',
          fileSize: d.text.length,
          lastModified: now,
          extractionStatus: ExtractionStatus.indexed,
          lastIndexedAt: now,
        ),
    ]);
    for (final d in docsData) {
      await docRepo.replaceDocumentChunks(d.id, [
        DocumentChunk(
          id: 'chunk-${d.id}',
          documentId: d.id,
          chunkIndex: 0,
          extractedText: d.text,
          heading: d.name.replaceAll('.md', ''),
          startOffset: 0,
          endOffset: d.text.length,
          locationMetadata: '{"lineStart": 1, "lineEnd": 3}',
        ),
      ]);
    }
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Globals.resetForTesting();
    db = FolioDatabase.inMemory();
    router = createAppRouter(initialLocation: '/assistant');
    hardwareDetector = FakeHardwareDetector(
      HardwareCapabilities(
        totalRamBytes: 16 * 1024 * 1024 * 1024,
        availableRamBytes: 12 * 1024 * 1024 * 1024,
        freeDiskBytes: 64 * 1024 * 1024 * 1024,
        cpuCores: 8,
        cpuArchitecture: 'x64',
        simdFeatures: const ['AVX2'],
        gpuBackends: const [],
        platformSummary: 'Linux x64',
        detectedAt: DateTime.utc(2026, 8, 1),
      ),
    );
  });

  tearDown(() async {
    router.dispose();
    await runtime.dispose();
    await db.close();
  });

  Future<void> pumpApp(
    WidgetTester tester, {
    required Size size,
    required String initialLocation,
    TextDirection textDirection = TextDirection.ltr,
    Future<String?> Function({required String suggestedName, required String content})? markdownSaver,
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
          hardwareDetectorProvider.overrideWithValue(hardwareDetector),
          localModelRuntimeProvider.overrideWithValue(runtime),
          secureStorageProvider.overrideWithValue(_FakeSecureStorage()),
          fileSystemAdapterProvider.overrideWithValue(_MemoryFs(memFiles)),
          if (markdownSaver != null) markdownFileSaverProvider.overrideWithValue(markdownSaver),
        ],
        child: Directionality(
          textDirection: textDirection,
          child: App(routerConfig: router),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> settle(WidgetTester tester) =>
      tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 4));

  Future<void> pumpUntil(WidgetTester tester, bool Function() condition, {int maxAttempts = 50}) async {
    for (var i = 0; i < maxAttempts; i++) {
      await tester.pump(const Duration(milliseconds: 40));
      if (condition()) break;
    }
    await tester.pump();
  }

  testWidgets(
    'AI Assistant renders 5+ clickable citations that open original viewers, collapsible tool activity, mode switch, retrieval scope & approval-gated export',
    (tester) async {
      await seedLibraryAndOfflineModel([
        'Quantum sync operates across all 5 services: broker TLS [1], frame batching [2], WAL compaction [3], lag alerts [4], and cert rotation [5].',
        '<tool_call>{"name": "export_summary", "arguments": {"title": "Quantum Sync Report", "content": "Grounded findings [1].", "suggested_filename": "quantum_report.md"}}</tool_call>',
        'Exported Quantum Sync Report successfully.',
      ]);

      final savedExports = <({String name, String content})>[];
      await pumpApp(
        tester,
        size: const Size(1280, 900),
        initialLocation: '/assistant',
        markdownSaver: ({required String suggestedName, required String content}) async {
          savedExports.add((name: suggestedName, content: content));
          return '/tmp/$suggestedName';
        },
      );

      // 0. Hybrid mode is selected by default on AI Assistant startup (in composer toolbar).
      expect(find.descendant(of: find.byKey(const Key('chat_mode_menu')), matching: find.text('Hybrid')), findsOneWidget);

      // 1. Switch conversation to Document-only mode and configure Retrieval Scope.
      await tester.tap(find.byKey(const Key('chat_mode_menu')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('chat_mode_document_only')));
      await settle(tester);

      await tester.tap(find.byKey(const Key('chat_retrieval_scope_button')));
      await settle(tester);
      expect(find.byKey(const Key('retrieval_scope_dialog')), findsOneWidget);
      await tester.tap(find.byKey(Key('retrieval_scope_folder_${engFolder.id}')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('retrieval_scope_apply_button')));
      await settle(tester);
      expect(find.text('1 folder'), findsOneWidget);

      // Drain toast before sending.
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);

      // 2. Ask multi-document question offline -> 5 verified citations + collapsible Tool Activity!
      await tester.enterText(find.byKey(const Key('chat_prompt_input')), 'Summarize Quantum sync across all documents');
      await tester.tap(find.byKey(const Key('chat_send_button')));
      await pumpUntil(
        tester,
        () =>
            find.byKey(const Key('chat_citations_section')).evaluate().isNotEmpty &&
            find.byKey(const Key('chat_stop_button')).evaluate().isEmpty,
      );
      await settle(tester);

      expect(find.text('Sources (5 · 5 documents)'), findsOneWidget);
      for (var i = 1; i <= 5; i++) {
        expect(find.byKey(Key('citation_order_badge_$i')), findsOneWidget);
      }

      // Expand collapsible Tool Activity inspector.
      final toggleFinder = find.byWidgetPredicate(
        (w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('tool_activity_toggle_'),
      );
      expect(toggleFinder, findsOneWidget);
      await tester.ensureVisible(toggleFinder);
      await settle(tester);
      await tester.tap(toggleFinder);
      await settle(tester);
      expect(find.text('search_documents'), findsOneWidget);

      // 3. Click a verified citation card -> opens original document directly in internal Markdown viewer!
      final firstCard = find
          .byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('citation_card_'))
          .first;
      await tester.ensureVisible(firstCard);
      await settle(tester);
      await tester.tap(firstCard);
      await settle(tester);
      expect(find.textContaining('Quantum sync'), findsWidgets);

      // Navigate back to AI Assistant!
      router.pop();
      await settle(tester);
      expect(find.byKey(const Key('chat_citations_section')), findsOneWidget);

      // 4. Switch to General assistant mode and trigger approval-gated export_summary.
      await tester.tap(find.byKey(const Key('chat_mode_menu')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('chat_mode_general_assistant')));
      await settle(tester);

      await tester.enterText(find.byKey(const Key('chat_prompt_input')), 'Export a Markdown report of Quantum sync');
      await tester.tap(find.byKey(const Key('chat_send_button')));
      await pumpUntil(tester, () => find.byKey(const Key('tool_approval_dialog')).evaluate().isNotEmpty);

      // Explicit Ink approval dialog shows destination filename and Markdown preview!
      expect(find.text('Approve Markdown export?'), findsOneWidget);
      expect(find.text('quantum_report.md'), findsWidgets);
      expect(find.byKey(const Key('tool_approval_payload_preview')), findsOneWidget);

      await tester.tap(find.byKey(const Key('tool_approval_approve_button')));
      await pumpUntil(
        tester,
        () => savedExports.isNotEmpty && find.text('Exported Quantum Sync Report successfully.').evaluate().isNotEmpty,
      );
      await settle(tester);

      expect(savedExports.single.name, 'quantum_report.md');
      expect(find.text('Exported Quantum Sync Report successfully.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Assistant guided workflows & Library document AI actions launch cleanly in compact RTL dark', (tester) async {
    SharedPreferences.setMockInitialValues({'theme': 'dark'});
    await seedLibraryAndOfflineModel([
      'Comparison summary: broker.md [1] vs ingest.md [2] both participate in Quantum sync.',
      'Document summary of broker.md [1].',
    ]);

    await pumpApp(tester, size: const Size(390, 844), initialLocation: '/assistant', textDirection: TextDirection.rtl);

    // Launch Compare documents workflow from AI Assistant starter chips -> opens picker & executes!
    expect(find.byKey(const Key('chat_quick_workflow_compareDocuments')), findsOneWidget);
    await tester.tap(find.byKey(const Key('chat_quick_workflow_compareDocuments')));
    await settle(tester);
    expect(find.byKey(const Key('guided_workflow_dialog_compareDocuments')), findsOneWidget);

    await tester.tap(find.byKey(const Key('guided_workflow_run_button')));
    await pumpUntil(
      tester,
      () =>
          find.byKey(const Key('chat_citations_section')).evaluate().isNotEmpty &&
          find.byKey(const Key('chat_stop_button')).evaluate().isEmpty,
    );
    await settle(tester);
    expect(find.byKey(const Key('chat_citations_section')), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Navigate to Library Files -> open detail sheet -> verify AI document actions launch cleanly!
    router.go('/documents');
    await settle(tester);
    await tester.tap(find.byKey(const Key('document_row_d1')));
    await settle(tester);

    final detailScroll = find.byType(Scrollable).last;
    await tester.scrollUntilVisible(find.byKey(const Key('document_ai_summarize_d1')), 200, scrollable: detailScroll);
    await settle(tester);
    expect(find.byKey(const Key('document_ai_summarize_d1')), findsOneWidget);
    expect(find.byKey(const Key('document_ai_explain_d1')), findsOneWidget);
    expect(find.byKey(const Key('document_ai_extract_d1')), findsOneWidget);
    expect(find.byKey(const Key('document_ai_compare_d1')), findsOneWidget);

    await tester.tap(find.byKey(const Key('document_ai_summarize_d1')));
    await pumpUntil(
      tester,
      () =>
          find.textContaining('Document summary of broker.md').evaluate().isNotEmpty &&
          find.byKey(const Key('chat_stop_button')).evaluate().isEmpty,
    );
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
    expect(tester.takeException(), isNull);
  });
}
