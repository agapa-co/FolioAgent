import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/pages/models/models_screen.dart';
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
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/gguf_fixture_builder.dart';

class _EmptyFolderFs implements IFileSystemAdapter {
  @override
  Future<FolderAccessStatus> checkFolderAccess(DocumentLocator folderLocator) async => FolderAccessStatus.accessible;

  @override
  Future<FileAvailabilityStatus> checkFileAvailability(DocumentLocator documentLocator) async => FileAvailabilityStatus.missing;

  @override
  Future<void> releaseFolderPermission(DocumentLocator folderLocator) async {}

  @override
  Stream<FileEntryMetadata> listFilesRecursively(DocumentLocator folderLocator, {List<FolderExclusion> exclusions = const []}) async* {}

  @override
  Future<FileEntryMetadata?> getFileMetadata(DocumentLocator documentLocator) async => null;

  @override
  Stream<List<int>> openReadStream(DocumentLocator documentLocator) async* {}
}

class _FakeOcrEngine implements IOcrEngine {
  @override
  String get engineName => 'Test OCR';

  @override
  Future<OcrEngineStatus> getStatus() async =>
      const OcrEngineStatus(isAvailable: true, engineName: 'Test OCR', statusMessage: 'Ready', availableLanguages: []);

  @override
  Future<List<OcrLanguagePack>> getAvailableLanguages() async => const [];

  @override
  Future<OcrResult> recognize(OcrImageInput input, {List<String> languages = const ['eng']}) async =>
      const OcrResult(fullText: '', blocks: [], imageWidth: 1, imageHeight: 1, languageCode: 'eng', engineName: 'Test OCR');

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

class _FakePowerMonitor implements IPowerMonitor {
  final _controller = StreamController<BatteryPowerState>.broadcast();
  final _state = BatteryPowerState(hasBattery: false, isCharging: true, sampledAt: DateTime.utc(2026, 8, 1));

  @override
  String get backendName => 'Test Power Monitor';

  @override
  BatteryPowerState get currentState => _state;

  @override
  Future<BatteryPowerState> refreshState() async => _state;

  @override
  Stream<BatteryPowerState> get stateStream => _controller.stream;

  @override
  Future<void> dispose() => _controller.close();
}

void main() {
  late Directory tempDir;
  late FolioDatabase db;
  late FakeHardwareDetector hardwareDetector;
  late InMemoryGpuSafeModeStore safeModeStore;
  late LlamadartLocalRuntime runtime;
  late _FakePowerMonitor powerMonitor;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    Globals.resetForTesting();
    tempDir = await Directory.systemTemp.createTemp('folio_models_export_widget_');
    db = FolioDatabase.inMemory();
    hardwareDetector = FakeHardwareDetector(
      HardwareCapabilities(
        totalRamBytes: 16 * 1024 * 1024 * 1024,
        availableRamBytes: 12 * 1024 * 1024 * 1024,
        freeDiskBytes: 64 * 1024 * 1024 * 1024,
        cpuCores: 8,
        cpuArchitecture: 'x64',
        platformSummary: 'Linux (x64) · 8 cores',
        detectedAt: DateTime.utc(2026, 8, 1),
      ),
    );
    safeModeStore = InMemoryGpuSafeModeStore();
    runtime = LlamadartLocalRuntime(
      hardwareDetector: hardwareDetector,
      gpuSafeModeStore: safeModeStore,
      backendFactory: () => FakeLlamaBackend(),
      isMobile: false,
    );
    powerMonitor = _FakePowerMonitor();
  });

  tearDown(() async {
    await powerMonitor.dispose();
    await runtime.dispose();
    await db.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<void> pumpUntil(WidgetTester tester, FutureOr<bool> Function() condition, {int maxAttempts = 50}) async {
    for (var i = 0; i < maxAttempts; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
      if (await condition()) break;
    }
    await tester.pump();
  }

  Future<void> settle(WidgetTester tester) =>
      tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 2));

  testWidgets(
    'ModelsScreen displays storage path, opens folder on desktop, and exports GGUF + ONNX zip',
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final ggufBytes = Phase7GgufFixtureBuilder.buildGguf(blockCount: 12, contextLength: 4096);
      final ggufFile = File(p.join(tempDir.path, 'models', 'chatLlm', 'm1', 'model.gguf'))
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(ggufBytes);
      final onnxFile = File(p.join(tempDir.path, 'models', 'embedding', 'e1', 'model.onnx'))
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync([1, 2, 3, 4]);
      final tokFile = File(p.join(tempDir.path, 'models', 'embedding', 'e1', 'tokenizer.json'))..writeAsStringSync('{"version":"1.0"}');

      await tester.runAsync(() async {
        final modelRepo = DriftModelRepository(db);
        await modelRepo.upsertModel(
          ModelAsset(
            id: 'm1',
            name: 'Qwen Exportable',
            role: ModelRole.chatLlm,
            format: ModelFormat.gguf,
            modelPath: ggufFile.path,
            modelSize: ggufBytes.length,
            modelArchitecture: 'qwen2',
            quantization: 'Q4_K_M',
            installedAt: DateTime.utc(2026, 8, 1),
          ),
        );
        await modelRepo.upsertModel(
          ModelAsset(
            id: 'e1',
            name: 'E5 Small',
            role: ModelRole.embedding,
            format: ModelFormat.onnx,
            modelPath: onnxFile.path,
            tokenizerPath: tokFile.path,
            modelSize: 20,
            modelArchitecture: 'xlm-roberta',
            installedAt: DateTime.utc(2026, 8, 1),
          ),
        );
      });

      final exportedFiles = <({String suggestedName, Uint8List bytes})>[];
      String? openedFolder;

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            folioDatabaseProvider.overrideWithValue(db),
            modelStorageRootProvider.overrideWithValue(() async => tempDir),
            hardwareDetectorProvider.overrideWithValue(hardwareDetector),
            gpuSafeModeStoreProvider.overrideWithValue(safeModeStore),
            localModelRuntimeProvider.overrideWithValue(runtime),
            ocrEngineProvider.overrideWithValue(_FakeOcrEngine()),
            secureStorageProvider.overrideWithValue(_FakeSecureStorage()),
            fileSystemAdapterProvider.overrideWithValue(_EmptyFolderFs()),
            powerMonitorProvider.overrideWithValue(powerMonitor),
            openDirectoryInOsProvider.overrideWithValue((dirPath) async {
              openedFolder = dirPath;
            }),
            localFileExportSaverProvider.overrideWithValue(({
              required File sourceFile,
              required String suggestedName,
              String mimeType = 'application/octet-stream',
              List<String> extensions = const [],
              void Function(int bytesCopied)? onProgress,
            }) async {
              final bytes = await sourceFile.readAsBytes();
              onProgress?.call(bytes.length);
              exportedFiles.add((suggestedName: suggestedName, bytes: bytes));
              return '/exported/$suggestedName';
            }),
          ],
          child: ShadApp(
            theme: AppTheme.lightTheme,
            darkTheme: AppTheme.darkTheme,
            materialThemeBuilder: AppTheme.material,
            home: AppToastHost(child: const ModelsScreen()),
          ),
        ),
      );
      await pumpUntil(tester, () => find.byKey(const Key('hardware_summary_toggle')).evaluate().isNotEmpty);
      await tester.tap(find.byKey(const Key('hardware_summary_toggle')));
      await pumpUntil(tester, () => find.byKey(const Key('models_storage_path_text')).evaluate().isNotEmpty);

      expect(find.byKey(const Key('models_storage_path_text')), findsOneWidget);
      expect(find.text(p.join(tempDir.path, 'models')), findsOneWidget);

      await tester.tap(find.byKey(const Key('models_open_storage_folder_button')));
      await pumpUntil(tester, () => openedFolder != null);
      expect(openedFolder, p.join(tempDir.path, 'models'));

      // Export ONNX embedding bundle via model overflow menu -> produces zip with model.onnx + tokenizer.json + manifest.
      await tester.tap(find.byKey(const Key('model_more_e1')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('model_export_e1')));
      await pumpUntil(tester, () => exportedFiles.length == 1);
      expect(exportedFiles.first.suggestedName, 'E5_Small_onnx.zip');
      final zipArchive = ZipDecoder().decodeBytes(exportedFiles.first.bytes);
      expect(zipArchive.files.map((f) => f.name), containsAll(['model.onnx', 'tokenizer.json', ModelBundleManifest.fileName]));

      // Verify ModelsScreen exposes the Import .zip action button.
      expect(find.byKey(const Key('models_import_zip_button')), findsOneWidget);

      await tester.pump(const Duration(seconds: 5));
      await settle(tester);

      // Switch to Chat LLMs and export GGUF model via overflow menu -> produces raw .gguf file.
      await tester.tap(find.byKey(const Key('models_role_chatLlm')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('model_more_m1')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('model_export_m1')));
      await pumpUntil(tester, () => exportedFiles.length == 2);
      expect(exportedFiles.last.suggestedName, 'Qwen_Exportable.gguf');
      expect(exportedFiles.last.bytes, ggufBytes);
    },
  );
}
