import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_model_repository.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/entities/folder_exclusion.dart';
import 'package:folio_agent/domain/documents/entities/indexed_folder.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/i_file_system_adapter.dart';
import 'package:folio_agent/domain/platform/i_hardware_detector.dart';
import 'package:folio_agent/services/models/managers/embedding_model_manager.dart';
import 'package:folio_agent/services/models/managers/local_llm_model_manager.dart';
import 'package:folio_agent/services/models/managers/ocr_language_pack_manager.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';
import 'package:folio_agent/services/platform/runtimes/llama/gpu_safe_mode_store.dart';
import 'package:path/path.dart' as p;

import '../helpers/gguf_fixture_builder.dart';

class _FakeHardware implements IHardwareDetector {
  @override
  Future<HardwareCapabilities> detect({String? storagePath}) async => HardwareCapabilities(
    totalRamBytes: 16 * 1024 * 1024 * 1024,
    availableRamBytes: 12 * 1024 * 1024 * 1024,
    freeDiskBytes: 50 * 1024 * 1024 * 1024,
    cpuCores: 8,
    cpuArchitecture: 'x64',
    platformSummary: 'Linux Test',
    detectedAt: DateTime.utc(2026, 1, 1),
  );

  @override
  Future<int> getAvailableRamBytes() async => 12 * 1024 * 1024 * 1024;

  @override
  Future<int?> getFreeDiskSpaceBytes(String directoryPath) async => 50 * 1024 * 1024 * 1024;
}

class _InMemorySafeMode implements IGpuSafeModeStore {
  @override
  Future<void> clearSafeMode() async {}
  @override
  Future<String?> consumeUncleanCrashIfAny() async => null;
  @override
  Future<void> enableSafeModeCpuOnly(String reason) async {}
  @override
  Future<String?> getSafeModeReason() async => null;
  @override
  Future<bool> isSafeModeCpuOnly() async => false;
  @override
  Future<void> markGpuInitCompleted() async {}
  @override
  Future<void> markGpuInitStarted() async {}
}

class _FakeSafFs implements IFileSystemAdapter, INativeFileDescriptorAdapter {
  final Map<String, Uint8List> files;
  bool persistedReadGrant;
  final List<String> releasedUris = [];
  final List<String> openedHandles = [];
  final List<String> closedHandles = [];

  _FakeSafFs(this.files, {this.persistedReadGrant = true});

  @override
  Future<FileAvailabilityStatus> checkFileAvailability(DocumentLocator locator) async =>
      files.containsKey(locator.rawValue) ? FileAvailabilityStatus.accessible : FileAvailabilityStatus.missing;

  @override
  Future<FolderAccessStatus> checkFolderAccess(DocumentLocator folderLocator) async => FolderAccessStatus.accessible;

  @override
  Future<FileEntryMetadata?> getFileMetadata(DocumentLocator locator) async {
    final bytes = files[locator.rawValue];
    if (bytes == null) return null;
    return FileEntryMetadata(
      locator: locator,
      relativePath: locator.displayLabel,
      fileName: locator.displayLabel,
      mimeType: 'application/octet-stream',
      fileSize: bytes.length,
      lastModified: DateTime.utc(2026, 1, 1),
    );
  }

  @override
  Stream<FileEntryMetadata> listFilesRecursively(DocumentLocator folderLocator, {List<FolderExclusion> exclusions = const []}) =>
      const Stream.empty();

  @override
  Stream<List<int>> openReadStream(DocumentLocator locator) async* {
    final bytes = files[locator.rawValue];
    if (bytes == null) throw StorageAccessException('Missing', locator: locator.rawValue);
    yield bytes;
  }

  @override
  Future<void> releaseFolderPermission(DocumentLocator folderLocator) async {}

  @override
  Future<NativeFileDescriptorHandle?> openFileDescriptor(DocumentLocator documentLocator) async {
    final bytes = files[documentLocator.rawValue];
    if (bytes == null) return null;
    final id = 'handle_${openedHandles.length + 1}';
    openedHandles.add(id);
    return NativeFileDescriptorHandle(handleId: id, fd: 42, lengthBytes: bytes.length);
  }

  @override
  Future<void> closeFileDescriptor(String handleId) async {
    closedHandles.add(handleId);
  }

  @override
  Future<bool> hasPersistedReadPermission(DocumentLocator documentLocator) async => persistedReadGrant;

  @override
  Future<void> releaseDocumentPermission(DocumentLocator documentLocator) async {
    releasedUris.add(documentLocator.rawValue);
  }
}

void main() {
  late FolioDatabase db;
  late DriftModelRepository modelRepo;
  late Directory appStorageRoot;
  late Directory userExternalDir;

  setUp(() async {
    db = FolioDatabase.inMemory();
    modelRepo = DriftModelRepository(db);
    appStorageRoot = await Directory.systemTemp.createTemp('folio_zero_copy_app_');
    userExternalDir = await Directory.systemTemp.createTemp('folio_zero_copy_user_');
  });

  tearDown(() async {
    await db.close();
    if (await appStorageRoot.exists()) await appStorageRoot.delete(recursive: true);
    if (await userExternalDir.exists()) await userExternalDir.delete(recursive: true);
  });

  test('Desktop GGUF, ONNX, and OCR local imports link in place with 0 bytes copied into app storage', () async {
    const fs = DesktopFileSystemAdapter();
    final llmManager = LocalLlmModelManager(
      modelRepository: modelRepo,
      fileSystem: fs,
      hardwareDetector: _FakeHardware(),
      storageRootProvider: () async => appStorageRoot,
      gpuSafeModeStore: _InMemorySafeMode(),
      isMobile: false,
    );
    final onnxManager = EmbeddingModelManager(modelRepository: modelRepo, fileSystem: fs, storageRootProvider: () async => appStorageRoot);
    final ocrManager = OcrLanguagePackManager(modelRepository: modelRepo, fileSystem: fs, storageRootProvider: () async => appStorageRoot);
    addTearDown(() async {
      await llmManager.dispose();
      await onnxManager.dispose();
      await ocrManager.dispose();
    });

    // 1. GGUF import
    final ggufBytes = Phase7GgufFixtureBuilder.buildGguf(name: 'External Llama', architecture: 'llama', fileTypeId: 15);
    final ggufFile = File(p.join(userExternalDir.path, 'external-llama-q4_k_m.gguf'));
    await ggufFile.writeAsBytes(ggufBytes);

    final ggufAsset = await llmManager.importLocalChatModel(
      LocalGgufImportRequest(
        displayName: 'External Llama',
        ggufLocator: DocumentLocator.nativePath(ggufFile.path),
        fileName: 'external-llama-q4_k_m.gguf',
      ),
    );
    expect(ggufAsset.modelPath, ggufFile.path);
    expect(ggufAsset.checksum, sha256.convert(ggufBytes).toString());

    // 2. ONNX + tokenizer import
    final onnxFile = File(p.join(userExternalDir.path, 'e5-small.onnx'));
    await onnxFile.writeAsBytes(Uint8List.fromList([0x08, 0x07, ...List<int>.filled(64, 0x11)]));
    final tokFile = File(p.join(userExternalDir.path, 'tokenizer.json'));
    await tokFile.writeAsString(
      jsonEncode({
        'model': {
          'type': 'WordPiece',
          'vocab': {'[PAD]': 0, '[UNK]': 1, '[CLS]': 2, '[SEP]': 3, 'hello': 4},
        },
      }),
    );

    final onnxAsset = await onnxManager.importLocalOnnxModel(
      LocalOnnxImportRequest(
        displayName: 'External E5',
        role: ModelRole.embedding,
        onnxModelLocator: DocumentLocator.nativePath(onnxFile.path),
        onnxFileName: 'e5-small.onnx',
        tokenizerLocator: DocumentLocator.nativePath(tokFile.path),
        tokenizerFileName: 'tokenizer.json',
      ),
    );
    expect(onnxAsset.modelPath, onnxFile.path);
    expect(onnxAsset.tokenizerPath, tokFile.path);

    // 3. OCR .traineddata import
    final ocrFile = File(p.join(userExternalDir.path, 'fas.traineddata'));
    await ocrFile.writeAsBytes(Uint8List.fromList([0x00, 0x01, 0x02, ...List<int>.filled(128, 0x22)]));

    final ocrAsset = await ocrManager.importLocalTrainedData(
      locator: DocumentLocator.nativePath(ocrFile.path),
      fileName: 'fas.traineddata',
    );
    expect(ocrAsset.modelPath, ocrFile.path);

    // Zero files were copied into appStorageRoot/models!
    final modelsDir = Directory(p.join(appStorageRoot.path, 'models'));
    expect(await modelsDir.exists(), isFalse);

    // Storage breakdown reports 0 B app-managed storage and 3 linked external models!
    final breakdown = await llmManager.computeStorageBreakdown();
    expect(breakdown.totalUsedBytes, 0);
    expect(breakdown.linkedExternalCount, 3);
    expect(breakdown.linkedExternalBytes, ggufAsset.modelSize + onnxAsset.modelSize + ocrAsset.modelSize);

    // Unlinking each model deletes DB rows while preserving ALL original user files on disk.
    await llmManager.deleteModel(ggufAsset.id);
    await onnxManager.deleteModel(onnxAsset.id);
    await ocrManager.deletePack(ocrAsset.id);

    expect(await ggufFile.exists(), isTrue);
    expect(await onnxFile.exists(), isTrue);
    expect(await tokFile.exists(), isTrue);
    expect(await ocrFile.exists(), isTrue);
    expect(await modelRepo.getModels(), isEmpty);
  });

  test(
    'Android SAF GGUF import verifies persistable grant, links content:// URI without copying, and releases permission on unlink',
    () async {
      final ggufBytes = Phase7GgufFixtureBuilder.buildGguf(name: 'SAF Gemma', architecture: 'gemma2', fileTypeId: 15);
      const safUri = 'content://com.android.externalstorage.documents/document/primary%3ADownload%2Fsaf-gemma.gguf';
      final safFs = _FakeSafFs({safUri: ggufBytes}, persistedReadGrant: false);

      final llmManager = LocalLlmModelManager(
        modelRepository: modelRepo,
        fileSystem: safFs,
        hardwareDetector: _FakeHardware(),
        storageRootProvider: () async => appStorageRoot,
        gpuSafeModeStore: _InMemorySafeMode(),
        isMobile: true,
      );
      addTearDown(llmManager.dispose);

      // Non-persisted grant is rejected cleanly with actionable error.
      await expectLater(
        llmManager.importLocalChatModel(
          LocalGgufImportRequest(
            displayName: 'SAF Gemma',
            ggufLocator: DocumentLocator.androidSafDocument(safUri),
            fileName: 'saf-gemma.gguf',
          ),
        ),
        throwsA(isA<StorageAccessException>().having((e) => e.message, 'message', contains('temporary access'))),
      );

      // With persisted read permission, links content:// URI with 0 bytes copied.
      safFs.persistedReadGrant = true;
      final linked = await llmManager.importLocalChatModel(
        LocalGgufImportRequest(
          displayName: 'SAF Gemma',
          ggufLocator: DocumentLocator.androidSafDocument(safUri),
          fileName: 'saf-gemma.gguf',
        ),
      );
      expect(linked.isAndroidSafModel, isTrue);
      expect(linked.modelPath, safUri);
      expect(await Directory(p.join(appStorageRoot.path, 'models')).exists(), isFalse);

      final validation = await llmManager.validateInstalledModel(linked);
      expect(validation.isValid, isTrue);
      expect(validation.checksumMatches, isTrue);

      await llmManager.deleteModel(linked.id);
      expect(safFs.releasedUris, contains(safUri));
    },
  );
}
