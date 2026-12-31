import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/application/app.dart';
import 'package:folio_agent/application/core/routing/app_router.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_model_repository.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/globals.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/providers/providers.dart';
import 'package:folio_agent/services/platform/runtimes/llama/gpu_safe_mode_store.dart';
import 'package:folio_agent/services/platform/runtimes/llama/llamadart_local_runtime.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/gguf_fixture_builder.dart';

class _Phase7MemoryFs implements IFileSystemAdapter {
  final Map<String, Uint8List> bytesByPath;

  _Phase7MemoryFs(this.bytesByPath);

  @override
  Future<FolderAccessStatus> checkFolderAccess(DocumentLocator folderLocator) async => FolderAccessStatus.accessible;

  @override
  Future<FileAvailabilityStatus> checkFileAvailability(DocumentLocator documentLocator) async =>
      bytesByPath.containsKey(documentLocator.rawValue) ? FileAvailabilityStatus.accessible : FileAvailabilityStatus.missing;

  @override
  Future<void> releaseFolderPermission(DocumentLocator folderLocator) async {}

  @override
  Stream<FileEntryMetadata> listFilesRecursively(DocumentLocator folderLocator, {List<FolderExclusion> exclusions = const []}) async* {}

  @override
  Future<FileEntryMetadata?> getFileMetadata(DocumentLocator documentLocator) async {
    final bytes = bytesByPath[documentLocator.rawValue];
    if (bytes == null) return null;
    return FileEntryMetadata(
      locator: documentLocator,
      relativePath: documentLocator.rawValue.split('/').last,
      fileName: documentLocator.rawValue.split('/').last,
      mimeType: 'application/octet-stream',
      fileSize: bytes.length,
      lastModified: DateTime.utc(2026, 7, 1),
    );
  }

  @override
  Stream<List<int>> openReadStream(DocumentLocator documentLocator) async* {
    final bytes = bytesByPath[documentLocator.rawValue];
    if (bytes != null) yield bytes;
  }
}

class _SingleFilePicker implements IFilePicker {
  final PickedFile? file;

  _SingleFilePicker(this.file);

  @override
  Future<PickedFile?> pickFile({List<FileTypeFilter> allowedTypes = const [], String? dialogTitle}) async => file;

  @override
  Future<List<PickedFile>> pickFiles({List<FileTypeFilter> allowedTypes = const [], String? dialogTitle}) async =>
      file == null ? const [] : [file!];
}

class _FakeOcrEngine implements IOcrEngine {
  static const _packs = [
    OcrLanguagePack(code: 'eng', displayName: 'English', isInstalled: true, source: 'Bundled'),
    OcrLanguagePack(code: 'fas', displayName: 'Persian', isInstalled: true, source: 'Bundled'),
  ];

  @override
  String get engineName => 'Offline Test OCR';

  @override
  Future<OcrEngineStatus> getStatus() async => const OcrEngineStatus(
    isAvailable: true,
    engineName: 'Offline Test OCR',
    statusMessage: 'Ready 100% offline',
    availableLanguages: _packs,
  );

  @override
  Future<List<OcrLanguagePack>> getAvailableLanguages() async => _packs;

  @override
  Future<OcrResult> recognize(OcrImageInput input, {List<String> languages = const ['eng']}) async =>
      const OcrResult(fullText: '', blocks: [], imageWidth: 1, imageHeight: 1, languageCode: 'eng', engineName: 'Offline Test OCR');

  @override
  Future<void> dispose() async {}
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

void main() {
  late FolioDatabase db;
  late GoRouter router;
  late Directory tempModelRoot;
  late FakeHardwareDetector hardwareDetector;
  late InMemoryGpuSafeModeStore safeModeStore;
  late LlamadartLocalRuntime runtime;
  late FakeLlamaBackend fakeBackend;

  const localGgufPath = '/downloads/qwen2.5-1.5b-q4_k_m.gguf';
  final sampleGgufBytes = Phase7GgufFixtureBuilder.buildGguf(
    architecture: 'qwen2',
    name: 'Qwen2.5 1.5B Local',
    fileTypeId: 15,
    blockCount: 28,
    contextLength: 8192,
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    Globals.resetForTesting();
    db = FolioDatabase.inMemory();
    router = createAppRouter(initialLocation: '/models');
    tempModelRoot = await Directory.systemTemp.createTemp('folio_models_widget_');
    hardwareDetector = FakeHardwareDetector(
      HardwareCapabilities(
        totalRamBytes: 16 * 1024 * 1024 * 1024,
        availableRamBytes: 12 * 1024 * 1024 * 1024,
        freeDiskBytes: 64 * 1024 * 1024 * 1024,
        cpuCores: 8,
        cpuArchitecture: 'x64',
        simdFeatures: const ['AVX2', 'FMA'],
        gpuBackends: const [GpuBackendInfo(type: GpuBackendType.vulkan, deviceName: 'Test Vulkan', isDiscrete: true)],
        platformSummary: 'Linux (x64) · 8 CPU cores',
        detectedAt: DateTime.utc(2026, 7, 1),
      ),
    );
    safeModeStore = InMemoryGpuSafeModeStore();
    fakeBackend = FakeLlamaBackend(streamedChunks: const ['On-device ', 'GGUF ', 'response!']);
    runtime = LlamadartLocalRuntime(
      hardwareDetector: hardwareDetector,
      gpuSafeModeStore: safeModeStore,
      backendFactory: () => fakeBackend,
      isMobile: false,
    );
  });

  tearDown(() async {
    router.dispose();
    await runtime.dispose();
    await db.close();
    if (await tempModelRoot.exists()) await tempModelRoot.delete(recursive: true);
  });

  Future<void> pumpApp(
    WidgetTester tester, {
    required Size size,
    required String initialLocation,
    TextDirection textDirection = TextDirection.ltr,
    IFilePicker? filePicker,
    IFileSystemAdapter? fs,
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
          modelStorageRootProvider.overrideWithValue(() async => tempModelRoot),
          hardwareDetectorProvider.overrideWithValue(hardwareDetector),
          gpuSafeModeStoreProvider.overrideWithValue(safeModeStore),
          localModelRuntimeProvider.overrideWithValue(runtime),
          ocrEngineProvider.overrideWithValue(_FakeOcrEngine()),
          secureStorageProvider.overrideWithValue(_FakeSecureStorage()),
          fileSystemAdapterProvider.overrideWithValue(fs ?? _Phase7MemoryFs({localGgufPath: sampleGgufBytes})),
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

  Future<void> settle(WidgetTester tester) =>
      tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 4));

  Future<void> pumpUntil(WidgetTester tester, FutureOr<bool> Function() condition, {int maxAttempts = 40}) async {
    for (var i = 0; i < maxAttempts; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
      if (await condition()) break;
    }
    await tester.pump();
  }

  testWidgets(
    'ModelsScreen manages all 4 roles, imports .gguf offline, configures presets, loads/unloads in-app runtime, and chats offline in AI Assistant',
    (tester) async {
      final externalDir = Directory.systemTemp.createTempSync('folio_ext_gguf_');
      addTearDown(() {
        if (externalDir.existsSync()) externalDir.deleteSync(recursive: true);
      });
      final externalGguf = File('${externalDir.path}/qwen2.5-1.5b-q4_k_m.gguf');
      externalGguf.writeAsBytesSync(sampleGgufBytes);

      final picker = _SingleFilePicker(
        PickedFile(
          locator: DocumentLocator.nativePath(externalGguf.path),
          displayName: 'qwen2.5-1.5b-q4_k_m.gguf',
          sizeBytes: sampleGgufBytes.length,
        ),
      );

      await pumpApp(
        tester,
        size: const Size(1280, 860),
        initialLocation: '/models',
        filePicker: picker,
        fs: _Phase7MemoryFs({externalGguf.path: sampleGgufBytes}),
      );

      // Collapsible hardware summary bar & all 4 separated model role tabs are rendered.
      expect(find.byKey(const Key('models_hardware_summary_card')), findsOneWidget);
      await tester.tap(find.byKey(const Key('hardware_summary_toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('hardware_ram_pill')), findsOneWidget);
      expect(find.byKey(const Key('hardware_gpu_pill')), findsOneWidget);
      expect(find.byKey(const Key('models_role_embedding')), findsOneWidget);
      expect(find.byKey(const Key('models_role_chatLlm')), findsOneWidget);
      expect(find.byKey(const Key('models_role_reranker')), findsOneWidget);
      expect(find.byKey(const Key('models_role_ocr')), findsOneWidget);

      // Check OCR role tab focuses on OCR model & language pack downloads/imports
      // (OCR behavior settings, engine status & language toggles live in Search & OCR).
      await tester.ensureVisible(find.byKey(const Key('models_role_ocr')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('models_role_ocr')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('models_ocr_section')), findsOneWidget);
      expect(find.byKey(const Key('models_vlm_ocr_catalog_card')), findsOneWidget);
      expect(find.byKey(const Key('models_ocr_pack_search_input')), findsOneWidget);
      expect(find.byKey(const Key('models_ocr_open_settings_button')), findsNothing);
      expect(find.byKey(const Key('models_ocr_lang_toggle_eng')), findsNothing);

      // Switch to Chat LLMs tab -> empty state + curated GGUF catalog + Import .gguf + URL buttons.
      await tester.tap(find.byKey(const Key('models_role_chatLlm')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('models_chat_llm_empty_state')), findsOneWidget);
      expect(find.byKey(const Key('models_import_gguf_button')), findsOneWidget);
      expect(find.byKey(const Key('models_custom_url_button')), findsOneWidget);

      // Verify custom URL dialog validates URL cleanly.
      await tester.tap(find.byKey(const Key('models_custom_url_button')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('custom_url_input')), 'not-a-url');
      await tester.tap(find.byKey(const Key('custom_url_submit_button')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Enter a valid http:// or https://'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // Import local .gguf file offline!
      await tester.tap(find.byKey(const Key('models_import_gguf_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('import_pick_gguf_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('import_gguf_submit_button')));
      await pumpUntil(tester, () async => (await DriftModelRepository(db).getModels(role: ModelRole.chatLlm)).isNotEmpty);
      await tester.pumpAndSettle();

      final chatModels = await DriftModelRepository(db).getModels(role: ModelRole.chatLlm);
      expect(chatModels, hasLength(1));
      final imported = chatModels.single;

      expect(find.byKey(Key('installed_model_${imported.id}')), findsOneWidget);
      expect(find.text('SHA-256 verified'), findsOneWidget);
      expect(find.text('Q4_K_M'), findsWidgets);

      // Let the floating import-success toast dismiss so it doesn't sit over dialog actions.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      // Open Model Presets & Advanced Configuration dialog via overflow menu -> switch to Low memory -> Save!
      await tester.tap(find.byKey(Key('model_more_${imported.id}')));
      await settle(tester);
      await tester.tap(find.byKey(Key('model_configure_${imported.id}')));
      await settle(tester);
      expect(find.byKey(const Key('model_config_memory_preview')), findsOneWidget);
      await tester.tap(find.byKey(const Key('preset_lowMemory')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('model_config_save_button')));
      await settle(tester);

      final savedCfgRow = await DriftModelRepository(db).getConfigurationForModel(imported.id, ModelRole.chatLlm);
      expect(LocalModelConfig.fromJsonString(savedCfgRow?.configurationJson).preset, LocalModelPreset.lowMemory);

      // Explicitly load model into in-app llama.cpp runtime -> verify Loaded status & runtime banner -> Unload!
      await tester.tap(find.byKey(Key('model_load_${imported.id}')));
      await pumpUntil(tester, () => runtime.isModelLoaded);
      await settle(tester);
      expect(find.byKey(Key('model_loaded_pill_${imported.id}')), findsOneWidget);
      expect(find.byKey(const Key('models_runtime_status_banner')), findsOneWidget);

      await tester.tap(find.byKey(const Key('runtime_unload_button')));
      await pumpUntil(tester, () => !runtime.isModelLoaded);
      await settle(tester);
      expect(find.byKey(Key('model_loaded_pill_${imported.id}')), findsNothing);
      expect(runtime.isModelLoaded, isFalse);

      // Navigate to AI Assistant -> built-in On-device GGUF provider is ready offline with monochrome badge!
      router.go('/assistant');
      await settle(tester);
      expect(find.byKey(const Key('chat_local_provider_badge')), findsOneWidget);
      expect(find.byKey(const Key('chat_external_provider_badge')), findsNothing);
      expect(find.textContaining('On-device'), findsWidgets);

      await tester.enterText(find.byKey(const Key('chat_prompt_input')), 'Hello offline GGUF');
      await tester.tap(find.byKey(const Key('chat_send_button')));
      await pumpUntil(
        tester,
        () => runtime.currentState.status == LocalRuntimeStatus.loaded && find.text('On-device GGUF response!').evaluate().isNotEmpty,
      );
      await settle(tester);
      expect(find.text('On-device GGUF response!'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Drain toast timers cleanly.
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);
    },
  );

  testWidgets('ModelsScreen warns but still allows oversized GGUF download/load on low-RAM device in dark theme, compact width & RTL', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'theme': 'dark'});
    hardwareDetector.capabilities = hardwareDetector.capabilities.copyWith(
      totalRamBytes: 128 * 1024 * 1024,
      availableRamBytes: 64 * 1024 * 1024,
      isLowMemoryDevice: true,
    );

    // Pre-install a GGUF file whose RAM estimate exceeds the tiny 64 MB available RAM.
    final ggufFile = File('${tempModelRoot.path}/big_model.gguf');
    ggufFile.writeAsBytesSync(sampleGgufBytes);
    final repo = DriftModelRepository(db);
    await repo.upsertModel(
      ModelAsset(
        id: 'oversized-gguf',
        name: 'Oversized 7B Model',
        role: ModelRole.chatLlm,
        format: ModelFormat.gguf,
        modelPath: ggufFile.path,
        modelSize: 4 * 1024 * 1024 * 1024,
        modelArchitecture: 'qwen2',
        quantization: 'Q4_K_M',
        installedAt: DateTime.utc(2026, 7, 1),
      ),
    );

    await pumpApp(tester, size: const Size(390, 844), initialLocation: '/models', textDirection: TextDirection.rtl);

    await tester.tap(find.byKey(const Key('models_role_chatLlm')));
    await tester.pumpAndSettle();

    expect(find.text('Exceeds RAM'), findsWidgets);

    // Tapping Load on an oversized model shows a warning and still loads into llama.cpp!
    final verticalScroll = find
        .descendant(
          of: find.byKey(const Key('models_scroll_list')),
          matching: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down),
        )
        .first;
    await tester.scrollUntilVisible(find.byKey(const Key('model_load_oversized-gguf')), 200, scrollable: verticalScroll);
    await tester.ensureVisible(find.byKey(const Key('model_load_oversized-gguf')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('model_load_oversized-gguf')));
    await pumpUntil(tester, () => runtime.isModelLoaded);
    await settle(tester);

    expect(runtime.isModelLoaded, isTrue);
    expect(runtime.currentState.memoryWarning, isNotNull);
    expect(fakeBackend.recordedLoadParams, isNotEmpty);

    // Catalog Download button for an oversized model remains enabled (warning-only).
    await tester.scrollUntilVisible(
      find.byKey(const Key('catalog_download_${LocalLlmCatalog.qwen257bQ4Id}')),
      250,
      scrollable: verticalScroll,
    );
    await settle(tester);
    final dlFinder = find.byKey(const Key('catalog_download_${LocalLlmCatalog.qwen257bQ4Id}'));
    expect(dlFinder, findsOneWidget);
    expect(tester.takeException(), isNull);

    // Drain AppToastHost timer cleanly.
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
  });

  testWidgets('ModelsScreen completes in-flight _loadChatModel safely after widget unmounts', (tester) async {
    final loadGate = Completer<void>();
    fakeBackend = FakeLlamaBackend(holdLoadGate: loadGate);
    runtime = LlamadartLocalRuntime(
      hardwareDetector: hardwareDetector,
      gpuSafeModeStore: safeModeStore,
      backendFactory: () => fakeBackend,
      isMobile: false,
    );

    final ggufFile = File('${tempModelRoot.path}/async_load_model.gguf');
    ggufFile.writeAsBytesSync(sampleGgufBytes);
    final repo = DriftModelRepository(db);
    await repo.upsertModel(
      ModelAsset(
        id: 'unmount-load-gguf',
        name: 'Unmount Safe Model',
        role: ModelRole.chatLlm,
        format: ModelFormat.gguf,
        modelPath: ggufFile.path,
        modelSize: sampleGgufBytes.length,
        modelArchitecture: 'qwen2',
        quantization: 'Q4_K_M',
        installedAt: DateTime.utc(2026, 12, 13),
      ),
    );

    await pumpApp(tester, size: const Size(1280, 900), initialLocation: '/models');
    await tester.tap(find.byKey(const Key('models_role_chatLlm')));
    await settle(tester);

    // Trigger load, then navigate away so ModelsScreen unmounts before load finishes.
    await tester.tap(find.byKey(const Key('model_load_unmount-load-gguf')));
    await tester.pump();
    router.go('/assistant');
    await settle(tester);

    // Finish the in-flight load after ModelsScreen is disposed — must not throw StateError.
    loadGate.complete();
    await pumpUntil(tester, () => runtime.isModelLoaded);
    await settle(tester);

    expect(runtime.isModelLoaded, isTrue);
    expect(tester.takeException(), isNull);

    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
  });
}
