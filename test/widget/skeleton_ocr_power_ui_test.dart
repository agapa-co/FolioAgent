import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/application/app.dart';
import 'package:folio_agent/application/core/routing/app_router.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/providers/providers.dart';
import 'package:folio_agent/services/indexing/indexing_pipeline.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

class _StubHardwareDetector implements IHardwareDetector {
  @override
  Future<HardwareCapabilities> detect({String? storagePath}) async => HardwareCapabilities(
    totalRamBytes: 8 * 1024 * 1024 * 1024,
    availableRamBytes: 6 * 1024 * 1024 * 1024,
    freeDiskBytes: 32 * 1024 * 1024 * 1024,
    cpuCores: 8,
    cpuArchitecture: 'x64',
    simdFeatures: const ['AVX2'],
    gpuBackends: const [],
    platformSummary: 'Linux x64',
    detectedAt: DateTime.utc(2026),
  );

  @override
  Future<int> getAvailableRamBytes() async => 6 * 1024 * 1024 * 1024;

  @override
  Future<int?> getFreeDiskSpaceBytes(String directoryPath) async => 32 * 1024 * 1024 * 1024;
}

class _ControlledPowerMonitor implements IPowerMonitor {
  final StreamController<BatteryPowerState> _controller = StreamController<BatteryPowerState>.broadcast();
  final BatteryPowerState _state;

  _ControlledPowerMonitor(this._state);

  @override
  String get backendName => 'Test Power Monitor';

  @override
  BatteryPowerState get currentState => _state;

  @override
  Stream<BatteryPowerState> get stateStream => _controller.stream;

  @override
  Future<BatteryPowerState> refreshState() async => _state;

  @override
  Future<void> dispose() async => _controller.close();
}

class _StubOcrEngine implements IOcrEngine {
  @override
  String get engineName => 'Stub Offline OCR';

  @override
  Future<OcrEngineStatus> getStatus() async => const OcrEngineStatus(
    isAvailable: true,
    engineName: 'Stub Offline OCR',
    statusMessage: 'Ready offline',
    availableLanguages: [
      OcrLanguagePack(code: 'eng', displayName: 'English'),
      OcrLanguagePack(code: 'fas', displayName: 'Persian (Farsi)'),
    ],
  );

  @override
  Future<List<OcrLanguagePack>> getAvailableLanguages() async => (await getStatus()).availableLanguages;

  @override
  Future<OcrResult> recognize(OcrImageInput input, {List<String> languages = const ['eng']}) async =>
      const OcrResult(fullText: '', blocks: [], imageWidth: 100, imageHeight: 100, languageCode: 'eng', engineName: 'Stub Offline OCR');

  @override
  Future<void> dispose() async {}
}

class _MemoryTestFs implements IFileSystemAdapter {
  final Map<String, String> files;

  _MemoryTestFs(this.files);

  @override
  Future<FolderAccessStatus> checkFolderAccess(DocumentLocator folderLocator) async => FolderAccessStatus.accessible;

  @override
  Future<FileAvailabilityStatus> checkFileAvailability(DocumentLocator documentLocator) async =>
      files.containsKey(documentLocator.rawValue) ? FileAvailabilityStatus.accessible : FileAvailabilityStatus.missing;

  @override
  Stream<FileEntryMetadata> listFilesRecursively(DocumentLocator folderLocator, {List<FolderExclusion> exclusions = const []}) async* {
    final now = DateTime.utc(2026);
    for (final entry in files.entries) {
      if (!entry.key.startsWith(folderLocator.rawValue)) continue;
      final rel = entry.key.substring(folderLocator.rawValue.length).replaceFirst(RegExp(r'^[/\\]+'), '');
      yield FileEntryMetadata(
        locator: DocumentLocator.nativePath(entry.key),
        relativePath: rel,
        fileName: p.basename(entry.key),
        mimeType: 'text/plain',
        fileSize: entry.value.length,
        lastModified: now,
      );
    }
  }

  @override
  Future<FileEntryMetadata?> getFileMetadata(DocumentLocator documentLocator) async {
    final content = files[documentLocator.rawValue];
    if (content == null) return null;
    return FileEntryMetadata(
      locator: documentLocator,
      relativePath: p.basename(documentLocator.rawValue),
      fileName: p.basename(documentLocator.rawValue),
      mimeType: 'text/plain',
      fileSize: content.length,
      lastModified: DateTime.utc(2026),
    );
  }

  @override
  Stream<List<int>> openReadStream(DocumentLocator documentLocator) async* {
    final content = files[documentLocator.rawValue];
    if (content != null) yield content.codeUnits;
  }

  @override
  Future<void> releaseFolderPermission(DocumentLocator folderLocator) async {}
}

void main() {
  testWidgets('Home, Folders, Indexing & Documents show skeletons while loading and never flash empty Add folder CTA', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final db = FolioDatabase.inMemory();
    final statsStream = StreamController<LibraryStats>.broadcast();
    final foldersStream = StreamController<List<IndexedFolder>>.broadcast();
    final docsStream = StreamController<List<IndexedDocument>>.broadcast();
    addTearDown(() async {
      await statsStream.close();
      await foldersStream.close();
      await docsStream.close();
      await db.close();
    });

    final now = DateTime.utc(2026);
    final seededFolder = IndexedFolder(
      id: 'f1',
      displayName: 'Engineering',
      locator: DocumentLocator.nativePath('/eng'),
      enabled: true,
      createdAt: now,
      lastScannedAt: now,
      documentCount: 2,
      totalSizeBytes: 4096,
    );

    final router = createAppRouter(initialLocation: '/home');
    addTearDown(router.dispose);
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          folioDatabaseProvider.overrideWithValue(db),
          libraryStatsProvider.overrideWith((ref) => statsStream.stream),
          indexedFoldersStreamProvider.overrideWith((ref) => foldersStream.stream),
          allDocumentsStreamProvider.overrideWith((ref) => docsStream.stream),
          filteredDocumentsProvider.overrideWith((ref) => docsStream.stream),
          indexingSnapshotProvider.overrideWith((ref) => Stream.value(IndexingPipelineSnapshot(updatedAt: now))),
          powerMonitorProvider.overrideWithValue(_ControlledPowerMonitor(BatteryPowerState.acPower())),
        ],
        child: App(routerConfig: router),
      ),
    );
    await tester.pump(const Duration(milliseconds: 80));

    // Initial cold-start loading state on Search: never flashes empty Add folder CTA while loading!
    expect(find.byKey(const Key('search_empty_state')), findsNothing);

    // Check Library Folders and Files skeletons while still loading.
    router.go('/folders');
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byKey(const Key('folders_loading_skeleton')), findsOneWidget);
    expect(find.byKey(const Key('folders_empty_state')), findsNothing);

    router.go('/documents');
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byKey(const Key('documents_loading_skeleton')), findsOneWidget);
    expect(find.byKey(const Key('documents_empty_state')), findsNothing);

    // Deliver folder data -> Folders tab transitions directly to watched folder card!
    router.go('/folders');
    statsStream.add(const LibraryStats(totalFolders: 1, totalDocuments: 2, indexedDocuments: 2, totalSizeBytes: 4096));
    foldersStream.add([seededFolder]);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 2));

    expect(find.byKey(const Key('folders_loading_skeleton')), findsNothing);
    expect(find.byKey(const Key('folders_empty_state')), findsNothing);
    expect(find.text('Engineering'), findsOneWidget);
  });

  testWidgets('ModelsScreen OCR tab displays Persian Fast & Best packs and power pill on battery', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final db = FolioDatabase.inMemory();
    final tmpDir = Directory.systemTemp.createTempSync('folio_p10_models_');
    addTearDown(() async {
      await db.close();
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    });

    final router = createAppRouter(initialLocation: '/models');
    addTearDown(router.dispose);
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          folioDatabaseProvider.overrideWithValue(db),
          modelStorageRootProvider.overrideWithValue(() async => tmpDir),
          hardwareDetectorProvider.overrideWithValue(_StubHardwareDetector()),
          ocrEngineProvider.overrideWithValue(_StubOcrEngine()),
          powerMonitorProvider.overrideWithValue(
            _ControlledPowerMonitor(
              BatteryPowerState(
                batteryPercent: 18,
                isCharging: false,
                hasBattery: true,
                isPowerSaveMode: false,
                powerSource: PowerSource.battery,
                sampledAt: DateTime.utc(2026),
              ),
            ),
          ),
        ],
        child: App(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    // Expand hardware summary to verify battery pill.
    await tester.tap(find.byKey(const Key('hardware_summary_toggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('hardware_power_pill')), findsOneWidget);

    // Switch to OCR tab -> verify Persian Fast & Best installable packs + local import button!
    final ocrTab = find.byKey(const Key('models_role_ocr'));
    await tester.ensureVisible(ocrTab);
    await tester.pumpAndSettle();
    await tester.tap(ocrTab);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('models_import_traineddata_button')), findsOneWidget);
    final listScroll = find
        .descendant(
          of: find.byKey(const Key('models_scroll_list')),
          matching: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down),
        )
        .first;
    await tester.scrollUntilVisible(
      find.byKey(const Key('catalog_model_${OcrLanguagePackCatalog.persianFastId}')),
      200,
      scrollable: listScroll,
    );
    expect(find.byKey(const Key('catalog_model_${OcrLanguagePackCatalog.persianFastId}')), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const Key('catalog_model_${OcrLanguagePackCatalog.persianBestId}')),
      200,
      scrollable: listScroll,
    );
    expect(find.byKey(const Key('catalog_model_${OcrLanguagePackCatalog.persianBestId}')), findsOneWidget);

    // Compact Tesseract language pack search filters cleanly to matching packs.
    await tester.enterText(find.byKey(const Key('models_ocr_pack_search_input')), 'persian');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('catalog_model_${OcrLanguagePackCatalog.persianFastId}')), findsOneWidget);
    expect(find.byKey(const Key('catalog_model_${OcrLanguagePackCatalog.russianFastId}')), findsNothing);
  });

  testWidgets('Settings power controls & IndexingScreen power override dialog allow user override on low battery', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final db = FolioDatabase.inMemory();
    addTearDown(db.close);

    final folderRepo = DriftFolderRepository(db);
    final docRepo = DriftDocumentRepository(db);
    final folder = await folderRepo.addFolder(displayName: 'BatteryDocs', locator: DocumentLocator.nativePath('/batt'));
    await docRepo.upsertDocuments([
      IndexedDocument(
        id: 'd_batt',
        folderId: folder.id,
        locator: DocumentLocator.nativePath('/batt/note.txt'),
        relativePath: 'note.txt',
        fileName: 'note.txt',
        mimeType: 'text/plain',
        fileSize: 32,
        lastModified: DateTime.utc(2026),
        extractionStatus: ExtractionStatus.pending,
      ),
    ]);

    final monitor = _ControlledPowerMonitor(
      BatteryPowerState(
        batteryPercent: 12,
        isCharging: false,
        hasBattery: true,
        isPowerSaveMode: true,
        powerSource: PowerSource.battery,
        sampledAt: DateTime.utc(2026),
      ),
    );
    final router = createAppRouter(initialLocation: '/settings');
    addTearDown(router.dispose);
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          folioDatabaseProvider.overrideWithValue(db),
          hardwareDetectorProvider.overrideWithValue(_StubHardwareDetector()),
          fileSystemAdapterProvider.overrideWithValue(_MemoryTestFs({'/batt/note.txt': 'battery override test token'})),
          powerMonitorProvider.overrideWithValue(monitor),
        ],
        child: App(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    // Select Sync & Power category in Settings hub.
    await tester.tap(find.byKey(const Key('settings_category_sync-power')));
    await tester.pumpAndSettle();

    final settingsScroll = find.byType(Scrollable).last;
    await tester.scrollUntilVisible(find.byKey(const Key('settings_power_status_tile')), 200, scrollable: settingsScroll);
    expect(find.byKey(const Key('settings_power_status_tile')), findsOneWidget);
    expect(find.byKey(const Key('settings_power_low_battery_switch')), findsOneWidget);
    expect(find.byKey(const Key('settings_power_saver_switch')), findsOneWidget);
    expect(find.byKey(const Key('settings_power_models_switch')), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const Key('settings_power_threshold_25')), 150, scrollable: settingsScroll);
    expect(find.byKey(const Key('settings_power_threshold_25')), findsOneWidget);

    // Go to Library -> Folders tab -> banner shown, tapping Index all prompts explicit override -> Run anyway indexes document!
    router.go('/folders');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('indexing_power_guard_banner')), findsOneWidget);

    await tester.tap(find.byKey(const Key('indexing_index_all_button')));
    await tester.pumpAndSettle();
    expect(find.text('Battery saver is active'), findsOneWidget);

    await tester.tap(find.text('Run anyway'));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 30));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      final doc = await docRepo.getDocumentById('d_batt');
      if (doc?.extractionStatus == ExtractionStatus.indexed) break;
    }
    await tester.pumpAndSettle();

    final indexed = await docRepo.getDocumentById('d_batt');
    expect(indexed?.extractionStatus, ExtractionStatus.indexed);
  });
}
