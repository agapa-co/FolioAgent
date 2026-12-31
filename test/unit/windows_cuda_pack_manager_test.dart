import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/application/pages/models/widgets/hardware_summary_card.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/i_hardware_detector.dart';
import 'package:folio_agent/domain/platform/i_local_model_runtime.dart';
import 'package:folio_agent/services/platform/runtimes/llama/windows_cuda_pack_manager.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:path/path.dart' as p;

class _MemoryArchiveAdapter implements HttpClientAdapter {
  final Uint8List payload;

  _MemoryArchiveAdapter(this.payload);

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    return ResponseBody.fromBytes(
      payload,
      200,
      headers: {
        Headers.contentLengthHeader: ['${payload.length}'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Uint8List _buildTestCudaTarGz({bool includeTraversal = true}) {
  final archive = Archive();
  void addFile(String name, String body) {
    final bytes = body.codeUnits;
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  }

  addFile('lib/ggml-cuda.dll', 'fake-ggml-cuda-binary');
  addFile('lib/cudart64_12.dll', 'fake-cudart64-12');
  addFile('lib/cublas64_12.dll', 'fake-cublas64-12');
  addFile('lib/cublasLt64_12.dll', 'fake-cublaslt64-12');
  addFile('LICENSE.txt', 'ignored-non-dll');
  if (includeTraversal) {
    addFile('../escape.dll', 'must-not-escape');
  }

  final tarBytes = TarEncoder().encode(archive);
  return Uint8List.fromList(gzip.encode(tarBytes));
}

void main() {
  group('WindowsCudaPackManager', () {
    late Directory tempRoot;
    late Directory packRoot;
    late Directory appDir;
    late Map<String, String?> envUpdates;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('folio_cuda_pack_test_');
      packRoot = Directory(p.join(tempRoot.path, 'native_backends'));
      appDir = Directory(p.join(tempRoot.path, 'app_bin'))..createSync(recursive: true);
      envUpdates = <String, String?>{};

      // Seed base Windows app DLLs (CPU + Vulkan, without CUDA).
      for (final dll in const ['llama.dll', 'llamadart.dll', 'ggml.dll', 'ggml-base.dll', 'ggml-cpu.dll', 'ggml-vulkan.dll']) {
        File(p.join(appDir.path, dll)).writeAsStringSync('base-$dll');
      }
    });

    tearDown(() async {
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test('downloads, SHA-256 verifies, extracts CUDA DLLs, syncs base DLLs, activates env var, and uninstalls cleanly', () async {
      final archiveBytes = _buildTestCudaTarGz();
      final archiveSha = sha256.convert(archiveBytes).toString().toLowerCase();

      // Seed a stale older ABI folder to confirm cleanup after install.
      final staleAbiDir = Directory(p.join(packRoot.path, 'v1.0.0-old'))..createSync(recursive: true);
      File(p.join(staleAbiDir.path, 'ggml-cuda.dll')).writeAsStringSync('old');

      final manager = WindowsCudaPackManager(
        packRootProvider: () async => packRoot,
        appExecutableDirProvider: () => appDir,
        dioFactory: () => Dio()..httpClientAdapter = _MemoryArchiveAdapter(archiveBytes),
        downloadUrl: 'https://releases.local.test/cuda12.tar.gz',
        expectedSha256: archiveSha,
        setEnvVar: (name, value) {
          envUpdates[name] = value;
          return true;
        },
        isSupportedHostOverride: true,
      );
      addTearDown(manager.dispose);

      final before = await manager.getStatus();
      expect(before.isSupportedHost, isTrue);
      expect(before.isInstalled, isFalse);

      final seenStages = <ModelDownloadStatus>[];
      final sub = manager.progressStream.listen((p) {
        if (p != null) seenStages.add(p.status);
      });
      addTearDown(sub.cancel);

      final installed = await manager.installPack();
      expect(installed.isInstalled, isTrue);
      expect(installed.isExternalPack, isTrue);
      expect(installed.installedBytes, greaterThan(0));
      expect(seenStages, containsAll([ModelDownloadStatus.downloading, ModelDownloadStatus.verifying]));

      final packDir = Directory(p.join(packRoot.path, WindowsCudaPackManager.nativeAbiTag));
      expect(WindowsCudaPackManager.isCudaModuleReadySync(packDirOverride: packDir, appDirOverride: appDir), isTrue);
      expect(File(p.join(packDir.path, 'ggml-cuda.dll')).existsSync(), isTrue);
      expect(File(p.join(packDir.path, 'cudart64_12.dll')).existsSync(), isTrue);
      expect(File(p.join(packDir.path, 'cublas64_12.dll')).existsSync(), isTrue);
      expect(File(p.join(packDir.path, 'cublasLt64_12.dll')).existsSync(), isTrue);
      expect(File(p.join(packDir.path, 'ggml-cpu.dll')).existsSync(), isTrue);
      expect(File(p.join(packDir.path, 'ggml-vulkan.dll')).existsSync(), isTrue);
      expect(File(p.join(packDir.path, 'llama.dll')).existsSync(), isTrue);
      expect(File(p.join(packRoot.path, 'escape.dll')).existsSync(), isFalse);
      expect(staleAbiDir.existsSync(), isFalse);
      expect(envUpdates[WindowsCudaPackManager.envVarName], packDir.path);

      final removed = await manager.uninstallPack();
      expect(removed.isInstalled, isFalse);
      expect(packDir.existsSync(), isFalse);
      expect(envUpdates[WindowsCudaPackManager.envVarName], isNull);
    });

    test('rejects SHA-256 mismatch and removes partial archive cleanly', () async {
      final archiveBytes = _buildTestCudaTarGz();
      final manager = WindowsCudaPackManager(
        packRootProvider: () async => packRoot,
        appExecutableDirProvider: () => appDir,
        dioFactory: () => Dio()..httpClientAdapter = _MemoryArchiveAdapter(archiveBytes),
        downloadUrl: 'https://releases.local.test/tampered.tar.gz',
        expectedSha256: '0000000000000000000000000000000000000000000000000000000000000000',
        setEnvVar: (name, value) => true,
        isSupportedHostOverride: true,
      );
      addTearDown(manager.dispose);

      await expectLater(
        manager.installPack(),
        throwsA(isA<ModelCompatibilityException>().having((e) => e.message, 'message', contains('SHA-256'))),
      );
      expect((await manager.getStatus()).isInstalled, isFalse);
      expect(File(p.join(packRoot.path, '${WindowsCudaPackManager.archiveFileName}.part')).existsSync(), isFalse);
    });
  });

  group('HardwareSummaryCard Windows CUDA 12 pack notices', () {
    Widget wrap(Widget child) {
      return ShadTheme(
        data: AppTheme.lightTheme,
        child: MaterialApp(home: Scaffold(body: child)),
      );
    }

    final windowsNvidiaWithoutCudaHw = HardwareCapabilities(
      totalRamBytes: 16 * 1024 * 1024 * 1024,
      availableRamBytes: 10 * 1024 * 1024 * 1024,
      cpuCores: 8,
      cpuArchitecture: 'x64',
      gpuBackends: const [
        GpuBackendInfo(
          type: GpuBackendType.cuda,
          deviceName: 'NVIDIA CUDA GPU',
          isDiscrete: true,
          isAvailable: false,
          unavailableReason: 'Optional CUDA 12 pack is not installed yet.',
        ),
        GpuBackendInfo(type: GpuBackendType.vulkan, deviceName: 'Vulkan GPU', isDiscrete: true, isAvailable: true),
      ],
      platformSummary: 'Windows (x64) · 8 CPU cores',
      detectedAt: DateTime.utc(2026, 12, 13),
    );

    testWidgets('shows opt-in CUDA 12 install notice when pack is missing and triggers install callback', (tester) async {
      var installTapped = false;
      await tester.pumpWidget(
        wrap(
          HardwareSummaryCard(
            hardware: windowsNvidiaWithoutCudaHw,
            storageBreakdown: null,
            runtimeState: const LocalRuntimeState(),
            gpuSafeMode: false,
            gpuSafeModeReason: null,
            onRefresh: () {},
            onUnloadModel: () {},
            onResetGpuSafeMode: () {},
            windowsCudaPackStatus: const WindowsCudaPackStatus(isSupportedHost: true, isInstalled: false, isExternalPack: false),
            onInstallWindowsCudaPack: () => installTapped = true,
          ),
        ),
      );

      expect(find.byKey(const Key('hardware_cuda_pack_notice_banner')), findsOneWidget);
      expect(find.text('Optional NVIDIA CUDA 12 pack available'), findsOneWidget);

      await tester.tap(find.byKey(const Key('hardware_install_cuda_pack_button')));
      expect(installTapped, isTrue);
    });

    testWidgets('shows live download progress with Cancel and Remove action once installed', (tester) async {
      var cancelTapped = false;
      var removeTapped = false;

      await tester.pumpWidget(
        wrap(
          HardwareSummaryCard(
            hardware: windowsNvidiaWithoutCudaHw,
            storageBreakdown: null,
            runtimeState: const LocalRuntimeState(),
            gpuSafeMode: false,
            gpuSafeModeReason: null,
            onRefresh: () {},
            onUnloadModel: () {},
            onResetGpuSafeMode: () {},
            windowsCudaPackStatus: const WindowsCudaPackStatus(isSupportedHost: true, isInstalled: false, isExternalPack: false),
            windowsCudaPackProgress: const ModelDownloadProgress(
              catalogId: WindowsCudaPackManager.packId,
              modelName: WindowsCudaPackManager.packDisplayName,
              status: ModelDownloadStatus.downloading,
              downloadedBytes: 50 * 1024 * 1024,
              totalBytes: 220 * 1024 * 1024,
              stageMessage: 'Downloading CUDA 12 acceleration pack...',
            ),
            onCancelWindowsCudaPack: () => cancelTapped = true,
          ),
        ),
      );

      expect(find.byKey(const Key('hardware_cuda_pack_notice_banner')), findsOneWidget);
      await tester.tap(find.byKey(const Key('hardware_cancel_cuda_pack_button')));
      expect(cancelTapped, isTrue);

      await tester.pumpWidget(
        wrap(
          HardwareSummaryCard(
            initiallyExpanded: true,
            hardware: windowsNvidiaWithoutCudaHw,
            storageBreakdown: null,
            runtimeState: const LocalRuntimeState(),
            gpuSafeMode: false,
            gpuSafeModeReason: null,
            onRefresh: () {},
            onUnloadModel: () {},
            onResetGpuSafeMode: () {},
            windowsCudaPackStatus: const WindowsCudaPackStatus(
              isSupportedHost: true,
              isInstalled: true,
              isExternalPack: true,
              installedBytes: 520 * 1024 * 1024,
            ),
            onUninstallWindowsCudaPack: () => removeTapped = true,
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('hardware_summary_toggle')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('hardware_cuda_pack_notice_banner')), findsNothing);
      expect(find.byKey(const Key('hardware_cuda_pack_installed_text')), findsOneWidget);
      await tester.tap(find.byKey(const Key('hardware_remove_cuda_pack_button')));
      expect(removeTapped, isTrue);
    });
  });
}
