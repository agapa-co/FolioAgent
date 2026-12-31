import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/entities/folder_exclusion.dart';
import 'package:folio_agent/domain/documents/entities/indexed_folder.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/domain/updates/github_release.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/services/platform/apple/apple.dart';
import 'package:folio_agent/services/platform/runtimes/llama/gpu_safe_mode_store.dart';
import 'package:folio_agent/services/platform/runtimes/llama/llamadart_local_runtime.dart';
import 'package:folio_rust/folio_rust.dart';
import 'package:path/path.dart' as p;

class _LowJetsamHardwareDetector implements IHardwareDetector {
  final int availableRamBytes;
  final int totalRamBytes;

  const _LowJetsamHardwareDetector({required this.availableRamBytes, required this.totalRamBytes});

  @override
  Future<HardwareCapabilities> detect({String? storagePath}) async => HardwareCapabilities(
    totalRamBytes: totalRamBytes,
    availableRamBytes: availableRamBytes,
    cpuCores: 6,
    cpuArchitecture: 'arm64',
    simdFeatures: const ['NEON', 'DotProd', 'FP16'],
    gpuBackends: const [GpuBackendInfo(type: GpuBackendType.metal, deviceName: 'Apple A16 GPU (Metal)', isAvailable: true)],
    isLowMemoryDevice: totalRamBytes <= 4 * 1024 * 1024 * 1024,
    platformSummary: 'iOS (arm64) · 6 CPU cores',
    detectedAt: DateTime.utc(2026),
  );

  @override
  Future<int> getAvailableRamBytes() async => availableRamBytes;

  @override
  Future<int?> getFreeDiskSpaceBytes(String directoryPath) async => 20 * 1024 * 1024 * 1024;
}

class _InMemorySafeModeStore implements IGpuSafeModeStore {
  bool _safeMode = false;
  String? _reason;

  @override
  Future<bool> isSafeModeCpuOnly() async => _safeMode;

  @override
  Future<String?> getSafeModeReason() async => _reason;

  @override
  Future<void> markGpuInitStarted() async {}

  @override
  Future<void> markGpuInitCompleted() async {}

  @override
  Future<String?> consumeUncleanCrashIfAny() async => null;

  @override
  Future<void> enableSafeModeCpuOnly(String reason) async {
    _safeMode = true;
    _reason = reason;
  }

  @override
  Future<void> clearSafeMode() async {
    _safeMode = false;
    _reason = null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DocumentLocator Apple security-scoped bookmarks', () {
    test('constructs, persists, and displays Apple security-scoped folder and file locators', () {
      final folder = DocumentLocator.appleSecurityScopedFolder('/Users/alice/Documents/Research');
      expect(folder.kind, DocumentLocatorKind.appleSecurityScopedFolder);
      expect(folder.isAppleSecurityScoped, isTrue);
      expect(folder.isNativePath, isFalse);
      expect(folder.isAndroidSaf, isFalse);
      expect(folder.rootTreeUri, '/Users/alice/Documents/Research');
      expect(folder.displayLabel, 'Research');
      expect(folder.displayPath, '/Users/alice/Documents/Research');

      final file = DocumentLocator.appleSecurityScopedFile(
        '/Users/alice/Documents/Research/paper.pdf',
        rootFolderPath: '/Users/alice/Documents/Research',
      );
      expect(file.kind, DocumentLocatorKind.appleSecurityScopedFile);
      expect(file.isAppleSecurityScoped, isTrue);
      expect(file.rootTreeUri, '/Users/alice/Documents/Research');
      expect(file.displayLabel, 'paper.pdf');

      final restored = DocumentLocator.fromStored(rawValue: file.rawValue, kindKey: file.kind.name, rootTreeUri: file.rootTreeUri);
      expect(restored, equals(file));

      expect(() => DocumentLocator.appleSecurityScopedFolder('   '), throwsArgumentError);
      expect(() => DocumentLocator.appleSecurityScopedFile(''), throwsArgumentError);
    });
  });

  group('RustLibraryLoader Apple packaging paths & FD extraction binding', () {
    test('resolves macOS Contents/Frameworks dylib before rpath and workspace outputs', () {
      final candidates = RustLibraryLoader.buildCandidatesForPlatform(
        operatingSystem: 'macos',
        pathSeparator: '/',
        executableDir: '/Applications/FolioAgent.app/Contents/MacOS',
        currentDirectory: '/workspace',
        existingFileCheck: (path) => path == '/workspace/rust/target/release/libfolio_rust.dylib',
      );

      expect(candidates.first, '/Applications/FolioAgent.app/Contents/MacOS/../Frameworks/libfolio_rust.dylib');
      expect(candidates, contains('libfolio_rust.dylib'));
      expect(candidates, contains('/workspace/rust/target/release/libfolio_rust.dylib'));
    });

    test('resolves iOS folio_rust.xcframework binary before executable Frameworks fallback', () {
      final candidates = RustLibraryLoader.buildCandidatesForPlatform(
        operatingSystem: 'ios',
        pathSeparator: '/',
        executableDir: '/var/containers/Bundle/Application/UUID/Runner.app',
      );

      expect(candidates.first, RustLibraryLoader.iosFrameworkBinaryPath);
      expect(candidates, contains('/var/containers/Bundle/Application/UUID/Runner.app/Frameworks/folio_rust.framework/folio_rust'));
      expect(candidates, contains('libfolio_rust.dylib'));
    });

    test('compiled native libfolio_rust exports folio_rust_extract_fd_json when available on host', () {
      final engine = FolioRustEngine.tryLoad();
      if (engine == null) return;
      final extract = FolioRustExtract(engine);
      expect(extract.supportsOwnedFdExtraction, isTrue);
    });
  });

  group('AppleVisionOcrEngine (Vision.framework)', () {
    const channel = MethodChannel('dev.folioagent.app/test_apple_ocr');

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    });

    test('reports status, maps BCP-47 language hints, and parses normalized bounding boxes', () async {
      Map<Object?, Object?>? lastRecognizeArgs;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'getStatus':
            return {
              'isAvailable': true,
              'engineName': 'macOS Vision OCR',
              'statusMessage': 'Ready offline via Apple Vision (2 languages)',
              'availableLanguages': [
                {'code': 'en-US', 'displayName': 'English (United States)', 'source': 'Apple Vision'},
                {'code': 'ar-SA', 'displayName': 'Arabic', 'source': 'Apple Vision'},
              ],
            };
          case 'recognize':
            lastRecognizeArgs = Map<Object?, Object?>.from(call.arguments as Map);
            return {
              'fullText': 'Offline Apple Vision',
              'imageWidth': 800,
              'imageHeight': 600,
              'languageCode': 'en-US',
              'engineName': 'macOS Vision OCR',
              'blocks': [
                {
                  'text': 'Offline Apple Vision',
                  'bbox': {'x': 0.1, 'y': 0.2, 'width': 0.5, 'height': 0.08},
                  'words': [
                    {
                      'text': 'Offline',
                      'bbox': {'x': 0.1, 'y': 0.2, 'width': 0.15, 'height': 0.08},
                      'confidence': 0.98,
                    },
                  ],
                },
              ],
            };
          case 'dispose':
            return null;
        }
        return null;
      });

      final engine = AppleVisionOcrEngine(channel: channel, platformLabel: 'macOS Vision OCR');
      final status = await engine.getStatus();
      expect(status.isAvailable, isTrue);
      expect(status.engineName, 'macOS Vision OCR');
      expect(status.availableLanguages.map((l) => l.code), containsAll(['eng', 'ara']));

      expect(AppleVisionOcrEngine.toVisionLanguageHints(['eng', 'deu', 'fas']), ['en-US', 'de-DE', 'fa-IR']);

      // Verify raw BGRA bitmap input is encoded cleanly to BMP before crossing MethodChannel.
      final bgra = Uint8List(4 * 2 * 2);
      final res = await engine.recognize(
        OcrImageInput.bgraBitmap(pixels: bgra, width: 2, height: 2, sourceName: 'scan_page_1.bmp'),
        languages: const ['eng'],
      );
      expect(res.fullText, 'Offline Apple Vision');
      expect(res.languageCode, 'eng');
      expect(res.blocks, hasLength(1));
      expect(res.blocks.first.boundingBox.x, closeTo(0.1, 1e-6));
      expect(res.blocks.first.boundingBox.y, closeTo(0.2, 1e-6));
      expect(res.blocks.first.words.single.text, 'Offline');
      expect(lastRecognizeArgs?['languages'], ['en-US']);
      expect((lastRecognizeArgs?['imageBytes'] as Uint8List).take(2).toList(), [0x42, 0x4D]); // BMP header 'BM'

      await engine.dispose();
    });
  });

  group('AppleSecurityScopedFileSystemAdapter, Pickers & Opener', () {
    const channel = MethodChannel('dev.folioagent.app/test_apple_bookmarks');

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    });

    test('picks folders/files, lists with exclusions, streams chunks, hands off POSIX FDs, and handles app-container paths', () async {
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        switch (call.method) {
          case 'pickFolder':
            return {'path': '/Users/alice/Notes', 'displayName': 'Notes'};
          case 'pickFiles':
            return [
              {'path': '/Users/alice/Notes/spec.pdf', 'displayName': 'spec.pdf', 'mimeType': 'application/pdf', 'sizeBytes': 4096},
            ];
          case 'checkFolderAccess':
            return 'accessible';
          case 'checkFileAvailability':
            return 'accessible';
          case 'listFilesRecursively':
            return [
              {
                'path': '/Users/alice/Notes/readme.md',
                'rootFolderPath': '/Users/alice/Notes',
                'relativePath': 'readme.md',
                'fileName': 'readme.md',
                'mimeType': 'text/markdown',
                'fileSize': 128,
                'lastModifiedMs': 1700000000000,
              },
              {
                'path': '/Users/alice/Notes/.git/config',
                'rootFolderPath': '/Users/alice/Notes',
                'relativePath': '.git/config',
                'fileName': 'config',
                'mimeType': 'text/plain',
                'fileSize': 42,
                'lastModifiedMs': 1700000000000,
              },
            ];
          case 'readChunk':
            final args = Map<Object?, Object?>.from(call.arguments as Map);
            final offset = (args['offset'] as num).toInt();
            if (offset == 0) return Uint8List.fromList('Hello Apple'.codeUnits);
            return Uint8List(0);
          case 'openReadOnlyFd':
            return {'fd': 42, 'length': 11};
          case 'openFileDescriptor':
            return {'handleId': 'h-1', 'fd': 43, 'length': 4096};
          case 'closeFileDescriptor':
            return null;
          case 'hasPersistedBookmark':
            return true;
          case 'releaseBookmark':
            return null;
          case 'deleteDocument':
            throw PlatformException(code: 'PERMISSION_DENIED', message: 'Read-only volume');
          case 'openDocument':
          case 'revealInFinder':
            return null;
        }
        return null;
      });

      final folderPicker = AppleSecurityScopedFolderPicker(channel: channel);
      final pickedFolder = await folderPicker.pickFolder(dialogTitle: 'Select Research Folder');
      expect(pickedFolder?.locator.kind, DocumentLocatorKind.appleSecurityScopedFolder);
      expect(pickedFolder?.displayName, 'Notes');

      final filePicker = AppleSecurityScopedFilePicker(channel: channel);
      final pickedFiles = await filePicker.pickFiles(
        allowedTypes: const [
          FileTypeFilter(label: 'PDF', extensions: ['pdf']),
        ],
      );
      expect(pickedFiles.single.locator.kind, DocumentLocatorKind.appleSecurityScopedFile);
      expect(pickedFiles.single.sizeBytes, 4096);

      final fs = AppleSecurityScopedFileSystemAdapter(channel: channel);
      final folderLoc = pickedFolder!.locator;
      expect(await fs.checkFolderAccess(folderLoc), FolderAccessStatus.accessible);

      final entries = await fs
          .listFilesRecursively(
            folderLoc,
            exclusions: [FolderExclusion(id: 'ex1', folderId: 'f1', pattern: '.git', isDirectory: true, createdAt: DateTime.utc(2026))],
          )
          .toList();
      expect(entries, hasLength(1));
      expect(entries.single.fileName, 'readme.md');
      expect(entries.single.locator.kind, DocumentLocatorKind.appleSecurityScopedFile);
      expect(entries.single.locator.rootTreeUri, '/Users/alice/Notes');

      final streamed = await fs.openReadStream(entries.single.locator).expand((e) => e).toList();
      expect(String.fromCharCodes(streamed), 'Hello Apple');

      final detached = await fs.openReadOnlyDetachedFd(entries.single.locator);
      expect(detached?.fd, 42);
      expect(detached?.length, 11);

      final managed = await fs.openFileDescriptor(entries.single.locator);
      expect(managed?.handleId, 'h-1');
      expect(managed?.fd, 43);
      expect(await fs.hasPersistedReadPermission(entries.single.locator), isTrue);
      await fs.closeFileDescriptor('h-1');
      await fs.releaseFolderPermission(folderLoc);

      await expectLater(
        () => fs.deleteFile(entries.single.locator),
        throwsA(isA<StorageAccessException>().having((e) => e.writePermissionRequired, 'writePermissionRequired', isTrue)),
      );

      // Native app-container path (e.g. Share Extension Inbox/) seamlessly falls back to native IO.
      final tmpDir = await Directory.systemTemp.createTemp('folio_apple_inbox_');
      addTearDown(() async {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });
      final inboxFile = File(p.join(tmpDir.path, 'clip.md'));
      await inboxFile.writeAsString('# Shared clip');
      final nativeLoc = DocumentLocator.nativePath(inboxFile.path);
      expect(await fs.checkFileAvailability(nativeLoc), FileAvailabilityStatus.accessible);
      final nativeBytes = await fs.openReadStream(nativeLoc).expand((e) => e).toList();
      expect(String.fromCharCodes(nativeBytes), '# Shared clip');

      // AppleDocumentOpener behavior on macOS vs iOS.
      final macOpener = AppleDocumentOpener(channel: channel, isMacOSOverride: true);
      expect(macOpener.supportsRevealInExplorer, isTrue);
      await macOpener.openExternally(entries.single.locator);
      await macOpener.revealInExplorer(entries.single.locator);

      final iosOpener = AppleDocumentOpener(channel: channel, isMacOSOverride: false);
      expect(iosOpener.supportsRevealInExplorer, isFalse);
      await expectLater(() => iosOpener.revealInExplorer(entries.single.locator), throwsA(isA<UserFacingException>()));
      expect(calls, containsAll(['openDocument', 'revealInFinder', 'openReadOnlyFd', 'openFileDescriptor', 'closeFileDescriptor']));
    });
  });

  group('ApplePowerAndMemoryMonitor, AppleHardwareDetector & iOS Jetsam Guard', () {
    const powerChannel = MethodChannel('dev.folioagent.app/test_apple_power');
    const hwChannel = MethodChannel('dev.folioagent.app/test_apple_hw');
    const bgChannel = MethodChannel('dev.folioagent.app/test_apple_bg');
    const notifChannel = MethodChannel('dev.folioagent.app/test_apple_notif');

    tearDown(() {
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(powerChannel, null);
      messenger.setMockMethodCallHandler(hwChannel, null);
      messenger.setMockMethodCallHandler(bgChannel, null);
      messenger.setMockMethodCallHandler(notifChannel, null);
    });

    test('monitors Apple battery/Low Power Mode, Jetsam headroom, and throttles Rust rayon threads', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(powerChannel, (call) async {
        if (call.method == 'getPowerState') {
          return {'hasBattery': true, 'batteryPercent': 18, 'isCharging': false, 'isLowPowerModeEnabled': true};
        }
        if (call.method == 'getMemoryHeadroom') {
          return {
            'availableMemoryBytes': 180 * 1024 * 1024,
            'totalMemoryBytes': 6 * 1024 * 1024 * 1024,
            'isWarning': true,
            'isCritical': false,
            'thermalState': 'serious',
          };
        }
        return null;
      });

      final monitor = ApplePowerAndMemoryMonitor(channel: powerChannel, isIosOverride: true);
      addTearDown(monitor.dispose);

      final power = await monitor.refreshState();
      expect(power.hasBattery, isTrue);
      expect(power.batteryPercent, 18);
      expect(power.isPowerSaveMode, isTrue);
      expect(power.isCharging, isFalse);

      // Low Power Mode unplugged must clamp Rust rayon workers to 1.
      final threads = computeEffectiveRustRayonThreads(
        isMobile: true,
        configuredDesktopConcurrency: 4,
        powerState: power,
        powerPolicy: const PowerGuardPolicy(),
      );
      expect(threads, 1);

      final headroom = await monitor.probeMemoryHeadroom();
      expect(headroom, isNotNull);
      expect(headroom!.shouldUnloadIdleSessions, isTrue);
      expect(headroom.thermalState, 'serious');

      // Verify native push `onMemoryPressure` emits on `memoryHeadroomStream`.
      final pressureFuture = monitor.memoryHeadroomStream.first;
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
        powerChannel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('onMemoryPressure', {
            'availableMemoryBytes': 96 * 1024 * 1024,
            'totalMemoryBytes': 4 * 1024 * 1024 * 1024,
            'isWarning': true,
            'isCritical': true,
            'thermalState': 'critical',
          }),
        ),
        (_) {},
      );
      final pushed = await pressureFuture;
      expect(pushed.isCritical, isTrue);
      expect(pushed.shouldUnloadIdleSessions, isTrue);
    });

    test('detects Apple Silicon Metal + CoreML vs Intel macOS CPU-only hardware capabilities', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(hwChannel, (call) async {
        if (call.method == 'detectHardware') {
          return {
            'totalRamBytes': 32 * 1024 * 1024 * 1024,
            'availableRamBytes': 22 * 1024 * 1024 * 1024,
            'freeDiskBytes': 250 * 1024 * 1024 * 1024,
            'cpuCores': 12,
            'cpuArchitecture': 'arm64',
            'simdFeatures': ['NEON', 'DotProd', 'FP16'],
            'osName': 'macOS',
            'hasMetal': true,
            'metalDeviceName': 'Apple M3 Pro',
            'metalRecommendedMaxWorkingSetBytes': 24 * 1024 * 1024 * 1024,
            'metalHasUnifiedMemory': true,
          };
        }
        return null;
      });

      final detector = AppleHardwareDetector(
        channel: hwChannel,
        probeOnnxProviders: () async => const ['CORE_ML', 'CPU'],
        isIosOverride: false,
      );
      final caps = await detector.detect(storagePath: '/Users/alice');
      expect(caps.cpuArchitecture, 'arm64');
      expect(caps.preferredGpuBackend?.type, GpuBackendType.metal);
      expect(caps.preferredGpuBackend?.deviceName, contains('Apple M3 Pro'));
      expect(caps.preferredNpuBackend?.type, NpuBackendType.coreMl);
      expect(caps.freeDiskBytes, 250 * 1024 * 1024 * 1024);

      // Intel x64 macOS intentionally keeps Metal GGUF offload disabled (pubspec macos-x64: [cpu]).
      final intelCaps = AppleHardwareDetector.parseHardwareMap({
        'totalRamBytes': 16 * 1024 * 1024 * 1024,
        'availableRamBytes': 10 * 1024 * 1024 * 1024,
        'cpuCores': 8,
        'cpuArchitecture': 'x64',
        'simdFeatures': ['AVX2'],
        'hasMetal': true,
        'metalDeviceName': 'Intel UHD Graphics',
        'metalHasUnifiedMemory': true,
      }, isIos: false);
      expect(intelCaps.hasGpuAcceleration, isFalse);
      expect(intelCaps.gpuBackends.single.unavailableReason, contains('Apple Silicon'));
    });

    test('LlamadartLocalRuntime strict iOS Jetsam guard blocks oversized GGUF model before native load', () async {
      final tmpDir = await Directory.systemTemp.createTemp('folio_ios_jetsam_');
      addTearDown(() async {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });
      final fakeGguf = File(p.join(tmpDir.path, 'huge_7b.gguf'));
      await fakeGguf.writeAsBytes(const [0x47, 0x47, 0x55, 0x46]); // minimal file on disk

      final runtime = LlamadartLocalRuntime(
        hardwareDetector: const _LowJetsamHardwareDetector(
          availableRamBytes: 900 * 1024 * 1024, // 900 MB Jetsam headroom
          totalRamBytes: 4 * 1024 * 1024 * 1024,
        ),
        gpuSafeModeStore: _InMemorySafeModeStore(),
        isMobile: true,
        strictMemoryHeadroomGuard: true,
      );
      addTearDown(runtime.dispose);

      final asset = ModelAsset(
        id: 'huge-ios-model',
        name: 'Huge 7B Q4',
        role: ModelRole.chatLlm,
        format: ModelFormat.gguf,
        modelPath: fakeGguf.path,
        modelSize: 4500 * 1024 * 1024, // 4.5 GB model far exceeding 900 MB Jetsam headroom
        modelArchitecture: 'llama',
        installedAt: DateTime.utc(2026),
      );
      final meta = GgufModelMetadata(
        ggufVersion: 3,
        tensorCount: 291,
        kvCount: 24,
        architecture: 'llama',
        modelName: 'Huge 7B Q4',
        quantization: 'Q4_K_M',
        fileSizeBytes: 4500 * 1024 * 1024,
        blockCount: 32,
        headCount: 32,
        headCountKv: 8,
        embeddingLength: 4096,
        maxContextLength: 8192,
      );

      await expectLater(
        () => runtime.loadModel(asset: asset, config: const LocalModelConfig(contextSize: 4096), metadata: meta),
        throwsA(isA<InsufficientMemoryException>()),
      );
    });

    test('AppleBackgroundJobRunner and AppleNotificationService bridge BGTaskScheduler and UNUserNotificationCenter', () async {
      final recorded = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(bgChannel, (call) async {
        recorded.add(call.method);
        return null;
      });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(notifChannel, (call) async {
        recorded.add(call.method);
        if (call.method == 'checkPermission') return 'granted';
        if (call.method == 'requestPermission') return true;
        return null;
      });

      final runner = AppleBackgroundJobRunner(channel: bgChannel);
      addTearDown(runner.dispose);
      await runner.configurePeriodicRescan(
        const BackgroundSyncSettings(rescanInterval: BackgroundRescanInterval.every30Minutes, requireCharging: true),
      );
      expect(runner.isPeriodicSyncEnabled, isTrue);

      final triggerFuture = runner.rescanTriggers.first;
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
        bgChannel.name,
        const StandardMethodCodec().encodeMethodCall(const MethodCall('onBackgroundSyncRequested', {'source': 'ios_bg_processing_task'})),
        (_) {},
      );
      final trigger = await triggerFuture;
      expect(trigger.reason, 'ios_bg_processing_task');

      final notif = AppleNotificationService(channel: notifChannel, isIosOverride: true);
      expect(await notif.checkPermission(), NotificationPermissionStatus.granted);
      expect(await notif.requestPermission(), isTrue);
      await notif.showNotification(const AppNotification(id: 7, channel: NotificationChannelKind.indexing, title: 'Indexed', body: 'Done'));
      expect(recorded, containsAll(['configurePeriodicSync', 'checkPermission', 'requestPermission', 'showNotification']));
    });
  });

  group('Apple Packaging, Entitlements, Xcode & CI/CD Integrity', () {
    test('PlatformAssetMatcher selects universal macOS DMG over ZIP', () {
      const assets = [
        ReleaseAsset(
          id: 1,
          name: 'FolioAgent-v0.4.0-macos-universal.zip',
          downloadUrl: 'https://github.com/agapa-co/FolioAgent/releases/download/v0.4.0/FolioAgent-v0.4.0-macos-universal.zip',
          sizeBytes: 90 * 1024 * 1024,
        ),
        ReleaseAsset(
          id: 2,
          name: 'FolioAgent-v0.4.0-macos-universal.dmg',
          downloadUrl: 'https://github.com/agapa-co/FolioAgent/releases/download/v0.4.0/FolioAgent-v0.4.0-macos-universal.dmg',
          sizeBytes: 85 * 1024 * 1024,
        ),
      ];
      final picked = PlatformAssetMatcher.selectBestAsset(assets, platform: UpdateTargetPlatform.macos, cpuArchitecture: 'arm64');
      expect(picked?.name, 'FolioAgent-v0.4.0-macos-universal.dmg');
    });

    test('pubspec.yaml, entitlements, Info.plists, Xcode projects, and release.yml satisfy Apple platform config', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('macos-arm64: [cpu, metal]'));
      expect(pubspec, contains('macos-x64: [cpu]'));
      expect(pubspec, contains('ios-arm64: [cpu, metal]'));

      final macAppInfo = File('macos/Runner/Configs/AppInfo.xcconfig').readAsStringSync();
      expect(macAppInfo, contains('PRODUCT_BUNDLE_IDENTIFIER = dev.agapa.folioagent'));

      final macReleaseEnt = File('macos/Runner/Release.entitlements').readAsStringSync();
      expect(macReleaseEnt, contains('com.apple.security.files.user-selected.read-write'));
      expect(macReleaseEnt, contains('com.apple.security.files.bookmarks.app-scope'));
      expect(macReleaseEnt, contains('com.apple.security.network.client'));

      final iosEnt = File('ios/Runner/Runner.entitlements').readAsStringSync();
      expect(iosEnt, contains('group.dev.agapa.folioagent'));
      final shareEnt = File('ios/ShareExtension/ShareExtension.entitlements').readAsStringSync();
      expect(shareEnt, contains('group.dev.agapa.folioagent'));

      final iosPlist = File('ios/Runner/Info.plist').readAsStringSync();
      expect(iosPlist, contains('UISupportsDocumentBrowser'));
      expect(iosPlist, contains('LSSupportsOpeningDocumentsInPlace'));
      expect(iosPlist, contains('dev.agapa.folioagent.background_sync'));

      final macPbx = File('macos/Runner.xcodeproj/project.pbxproj').readAsStringSync();
      expect(macPbx, contains('AppleVisionOcrHandler.swift'));
      expect(macPbx, contains('AppleBookmarkFileSystemHandler.swift'));
      expect(macPbx, contains('ApplePowerAndHardwareHandler.swift'));
      expect(macPbx, contains('MACOSX_DEPLOYMENT_TARGET = 14.0;'));

      final iosPbx = File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync();
      expect(iosPbx, contains('AppleVisionOcrHandler.swift'));
      expect(iosPbx, contains('AppleBookmarkFileSystemHandler.swift'));
      expect(iosPbx, contains('ApplePowerAndHardwareHandler.swift'));
      expect(iosPbx, contains('IPHONEOS_DEPLOYMENT_TARGET = 16.4;'));
      expect(iosPbx, contains('PRODUCT_BUNDLE_IDENTIFIER = dev.agapa.folioagent;'));

      final releaseWorkflow = File('.github/workflows/release.yml').readAsStringSync();
      expect(releaseWorkflow, contains('build-macos:'));
      expect(releaseWorkflow, contains('build-ios:'));
      expect(releaseWorkflow, contains('packaging/macos/build_macos_release.sh'));
      expect(releaseWorkflow, contains('packaging/ios/build_ios_release.sh'));

      expect(File('rust/linker/folio_rust_apple.exp').readAsStringSync().trim(), '_folio_rust_*');
    });
  });
}
