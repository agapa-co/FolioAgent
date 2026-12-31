import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:ffi/ffi.dart';
import 'package:folio_agent/client/dio_client.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:path/path.dart' as p;

typedef _SetEnvironmentVariableWNative = Int32 Function(Pointer<Utf16> lpName, Pointer<Utf16> lpValue);
typedef _SetEnvironmentVariableWDart = int Function(Pointer<Utf16> lpName, Pointer<Utf16> lpValue);

/// Snapshot of the optional Windows x64 CUDA 12 acceleration pack stored
/// outside the app install directory so FolioAgent updates stay lightweight.
class WindowsCudaPackStatus {
  final bool isSupportedHost;
  final bool isInstalled;
  final bool isExternalPack;
  final int installedBytes;
  final String? packPath;
  final String abiTag;

  const WindowsCudaPackStatus({
    required this.isSupportedHost,
    required this.isInstalled,
    required this.isExternalPack,
    this.installedBytes = 0,
    this.packPath,
    this.abiTag = WindowsCudaPackManager.nativeAbiTag,
  });

  const WindowsCudaPackStatus.unsupported()
    : isSupportedHost = false,
      isInstalled = false,
      isExternalPack = false,
      installedBytes = 0,
      packPath = null,
      abiTag = WindowsCudaPackManager.nativeAbiTag;
}

/// Manages the optional, opt-in Windows x64 CUDA 12 native backend pack for
/// `llamadart` (`ggml-cuda.dll` + `cudart64`/`cublas64`/`cublasLt64` DLLs).
///
/// Keeping CUDA out of the base Windows bundle reduces the installer from
/// ~650 MB to ~130 MB and stores the CUDA pack under
/// `%LOCALAPPDATA%\FolioAgent\native_backends\<abiTag>` so routine app updates
/// never re-download the ~500 MB CUDA modules.
///
/// Strictly opt-in: zero network requests occur unless the user
/// explicitly taps Install.
class WindowsCudaPackManager {
  /// Must match `llamaCppTag` pinned by `llamadart` and `windows/runner/main.cpp`.
  static const String nativeAbiTag = 'v1.1.0-6';
  static const String packId = 'windows_cuda12_pack';
  static const String packDisplayName = 'NVIDIA CUDA 12 acceleration pack';
  static const String envVarName = 'LLAMADART_BACKEND_MODULE_DIR';

  static const String archiveFileName = 'llamadart-native-windows-x64-cuda12-$nativeAbiTag.tar.gz';
  static const String defaultDownloadUrl = 'https://github.com/leehack/llamadart-native/releases/download/$nativeAbiTag/$archiveFileName';
  static const String defaultExpectedSha256 = 'a80f9a011fbfde02955200c52139efdab9f016141e16e13bdf79f9ebcb28e9c0';

  static final RegExp _cudaBackendPattern = RegExp(r'^ggml-cuda(?:-[^.\\/]+)*\.dll$');
  static final RegExp _cudartPattern = RegExp(r'^cudart64(?:[_-]?\d+)?\.dll$');
  static final RegExp _cublasPattern = RegExp(r'^cublas64(?:[_-]?\d+)?\.dll$');
  static final RegExp _baseSyncDllPattern = RegExp(
    r'^(?:llama|llamadart|llama-common|ggml|ggml-base|ggml-cpu|ggml-vulkan|mtmd)(?:-[^.\\/]+)*\.dll$',
  );
  static final RegExp _llamaCorePattern = RegExp(r'^llama(?:-[^.\\/]+)*\.dll$');
  static final RegExp _ggmlCorePattern = RegExp(r'^ggml(?:-[^.\\/]+)*\.dll$');
  static final RegExp _ggmlCpuPattern = RegExp(r'^ggml-cpu(?:-[^.\\/]+)*\.dll$');

  final Future<Directory> Function()? _packRootProvider;
  final Directory Function()? _appExecutableDirProvider;
  final Dio Function()? _dioFactory;
  final String _downloadUrl;
  final String _expectedSha256;
  final bool Function(String name, String? value)? _setEnvVar;
  final bool? _isSupportedHostOverride;

  final StreamController<ModelDownloadProgress?> _progressController = StreamController<ModelDownloadProgress?>.broadcast();
  ModelDownloadProgress? _currentProgress;
  CancelToken? _activeCancelToken;
  bool _disposed = false;

  WindowsCudaPackManager({
    Future<Directory> Function()? packRootProvider,
    Directory Function()? appExecutableDirProvider,
    Dio Function()? dioFactory,
    String downloadUrl = defaultDownloadUrl,
    String expectedSha256 = defaultExpectedSha256,
    bool Function(String name, String? value)? setEnvVar,
    bool? isSupportedHostOverride,
  }) : _packRootProvider = packRootProvider,
       _appExecutableDirProvider = appExecutableDirProvider,
       _dioFactory = dioFactory,
       _downloadUrl = downloadUrl,
       _expectedSha256 = expectedSha256.trim().toLowerCase(),
       _setEnvVar = setEnvVar,
       _isSupportedHostOverride = isSupportedHostOverride;

  ModelDownloadProgress? get currentProgress => _currentProgress;

  Stream<ModelDownloadProgress?> get progressStream => _progressController.stream;

  bool get isSupportedHost => _isSupportedHostOverride ?? isWindowsX64Host();

  static bool isWindowsX64Host() {
    if (!Platform.isWindows) return false;
    final ver = Platform.version.toLowerCase();
    return ver.contains('x64') || ver.contains('x86_64');
  }

  /// Resolves the default `%LOCALAPPDATA%\FolioAgent\native_backends` root on Windows.
  static Directory? defaultWindowsPackRootSync() {
    final localAppData = Platform.environment['LOCALAPPDATA'];
    if (localAppData == null || localAppData.trim().isEmpty) return null;
    return Directory(p.join(localAppData.trim(), 'FolioAgent', 'native_backends'));
  }

  /// Resolves the version-pinned CUDA pack directory synchronously on Windows.
  static Directory? defaultWindowsPackDirectorySync({String abiTag = nativeAbiTag}) {
    final root = defaultWindowsPackRootSync();
    if (root == null) return null;
    return Directory(p.join(root.path, abiTag));
  }

  /// Synchronous readiness check used by `DesktopHardwareDetector` on Windows:
  /// returns `true` when `ggml-cuda.dll` and its CUDA 12 runtime dependencies
  /// (`cudart64`, `cublas64`) are present either in the installed external pack
  /// directory or directly in the app executable directory.
  static bool isCudaModuleReadySync({Directory? packDirOverride, Directory? appDirOverride}) {
    final envOverride = Platform.environment[envVarName] ?? Platform.environment['LLAMADART_NATIVE_LIB_DIR'];
    if (envOverride != null && envOverride.trim().isNotEmpty) {
      final envDir = Directory(envOverride.trim());
      if (_hasCompleteCudaPackSync(envDir, requireCoreModules: true)) {
        return true;
      }
    }

    final packDir = packDirOverride ?? defaultWindowsPackDirectorySync();
    if (packDir != null && _hasCompleteCudaPackSync(packDir, requireCoreModules: true)) {
      return true;
    }

    final appDir = appDirOverride ?? Directory(p.dirname(Platform.resolvedExecutable));
    return _hasCompleteCudaPackSync(appDir, requireCoreModules: false);
  }

  static bool _hasCompleteCudaPackSync(Directory dir, {required bool requireCoreModules}) {
    try {
      if (!dir.existsSync()) return false;
      final names = dir.listSync().whereType<File>().map((f) => p.basename(f.path).toLowerCase()).toSet();
      final hasCuda = names.any(_cudaBackendPattern.hasMatch);
      final hasCudart = names.any(_cudartPattern.hasMatch);
      final hasCublas = names.any(_cublasPattern.hasMatch);
      if (!hasCuda || !hasCudart || !hasCublas) return false;
      if (!requireCoreModules) return true;
      return names.any(_llamaCorePattern.hasMatch) && names.any(_ggmlCorePattern.hasMatch) && names.any(_ggmlCpuPattern.hasMatch);
    } catch (_) {
      return false;
    }
  }

  Future<Directory> _resolvePackRoot({bool create = false}) async {
    final Directory root;
    if (_packRootProvider != null) {
      root = await _packRootProvider();
    } else {
      final defaultRoot = defaultWindowsPackRootSync();
      if (defaultRoot == null) {
        throw const StorageAccessException('Could not determine Windows LOCALAPPDATA directory for native acceleration packs.');
      }
      root = defaultRoot;
    }
    if (create && !await root.exists()) {
      await root.create(recursive: true);
    }
    return root;
  }

  Future<Directory> resolvePackDirectory({bool create = false}) async {
    final root = await _resolvePackRoot(create: create);
    final dir = Directory(p.join(root.path, nativeAbiTag));
    if (create && !await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Directory _resolveAppExecutableDir() => _appExecutableDirProvider?.call() ?? Directory(p.dirname(Platform.resolvedExecutable));

  /// Inspects whether the optional CUDA 12 pack is installed and ensures
  /// companion base DLLs and `LLAMADART_BACKEND_MODULE_DIR` stay synced.
  Future<WindowsCudaPackStatus> getStatus() async {
    if (!isSupportedHost) {
      return const WindowsCudaPackStatus.unsupported();
    }

    Directory? packDir;
    try {
      packDir = await resolvePackDirectory(create: false);
    } catch (_) {
      packDir = null;
    }

    if (packDir != null && _hasCompleteCudaPackSync(packDir, requireCoreModules: false)) {
      await _syncBaseDllsInto(packDir);
      if (_hasCompleteCudaPackSync(packDir, requireCoreModules: true)) {
        _applyEnvironmentVariable(packDir.path);
        final bytes = await _computeDirectorySize(packDir);
        return WindowsCudaPackStatus(
          isSupportedHost: true,
          isInstalled: true,
          isExternalPack: true,
          installedBytes: bytes,
          packPath: packDir.path,
          abiTag: nativeAbiTag,
        );
      }
    }

    final appDir = _resolveAppExecutableDir();
    if (_hasCompleteCudaPackSync(appDir, requireCoreModules: false)) {
      return WindowsCudaPackStatus(
        isSupportedHost: true,
        isInstalled: true,
        isExternalPack: false,
        installedBytes: 0,
        packPath: appDir.path,
        abiTag: nativeAbiTag,
      );
    }

    return WindowsCudaPackStatus(
      isSupportedHost: true,
      isInstalled: false,
      isExternalPack: false,
      packPath: packDir?.path,
      abiTag: nativeAbiTag,
    );
  }

  /// Downloads, SHA-256 verifies, extracts, and activates the Windows x64
  /// CUDA 12 native backend pack into `%LOCALAPPDATA%\FolioAgent\native_backends\v1.1.0-6`.
  Future<WindowsCudaPackStatus> installPack() async {
    if (_disposed) {
      throw const UserFacingException('CUDA pack manager has been disposed.');
    }
    if (!isSupportedHost) {
      throw const UserFacingException('The optional CUDA 12 pack is only available on Windows x64.');
    }
    if (_activeCancelToken != null) {
      throw const UserFacingException('CUDA 12 pack download is already in progress.');
    }

    final root = await _resolvePackRoot(create: true);
    final packDir = Directory(p.join(root.path, nativeAbiTag));
    final partFile = File(p.join(root.path, '$archiveFileName.part'));
    final stagingDir = Directory(p.join(root.path, '${nativeAbiTag}_staging'));

    final cancelToken = CancelToken();
    _activeCancelToken = cancelToken;

    final existingPartial = await partFile.exists() ? await partFile.length() : 0;
    _emitProgress(
      ModelDownloadProgress(
        catalogId: packId,
        modelName: packDisplayName,
        status: ModelDownloadStatus.downloading,
        downloadedBytes: existingPartial,
        totalBytes: 0,
        stageMessage: existingPartial > 0 ? 'Resuming CUDA 12 pack download...' : 'Connecting to download CUDA 12 pack...',
      ),
    );

    final dio = _dioFactory != null
        ? _dioFactory()
        : DioClient.createDio(connectTimeout: const Duration(seconds: 30), receiveTimeout: const Duration(minutes: 15));
    try {
      await _downloadWithResume(dio: dio, url: _downloadUrl, partFile: partFile, cancelToken: cancelToken);

      if (cancelToken.isCancelled) {
        _emitProgress(null);
        return await getStatus();
      }

      final archiveBytes = await partFile.length();
      _emitProgress(
        ModelDownloadProgress(
          catalogId: packId,
          modelName: packDisplayName,
          status: ModelDownloadStatus.verifying,
          downloadedBytes: archiveBytes,
          totalBytes: archiveBytes,
          stageMessage: 'Verifying SHA-256 checksum...',
        ),
      );

      final actualSha = await _computeFileSha256(partFile);
      if (actualSha != _expectedSha256) {
        await _safeDeleteFile(partFile);
        throw const ModelCompatibilityException(
          'Downloaded CUDA 12 pack failed SHA-256 integrity verification and was removed.',
          modelId: packId,
        );
      }

      _emitProgress(
        ModelDownloadProgress(
          catalogId: packId,
          modelName: packDisplayName,
          status: ModelDownloadStatus.verifying,
          downloadedBytes: archiveBytes,
          totalBytes: archiveBytes,
          stageMessage: 'Extracting CUDA 12 runtime libraries...',
        ),
      );

      if (await stagingDir.exists()) {
        await stagingDir.delete(recursive: true);
      }
      await stagingDir.create(recursive: true);

      final extractedDlls = await Isolate.run(() => _extractTarGzDlls(partFile.path, stagingDir.path));
      if (extractedDlls.isEmpty || !_hasCompleteCudaPackSync(stagingDir, requireCoreModules: false)) {
        await _safeDeleteDir(stagingDir);
        throw const ModelCompatibilityException(
          'Extracted CUDA 12 archive did not contain the expected ggml-cuda / cudart / cublas DLLs.',
          modelId: packId,
        );
      }

      await _syncBaseDllsInto(stagingDir);

      if (await packDir.exists()) {
        await packDir.delete(recursive: true);
      }
      await stagingDir.rename(packDir.path);
      await _safeDeleteFile(partFile);
      await _pruneOldAbiDirectories(root, keepDirName: nativeAbiTag);

      _applyEnvironmentVariable(packDir.path);

      final status = await getStatus();
      _emitProgress(null);
      return status;
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        _emitProgress(null);
        return getStatus();
      }
      _emitProgress(null);
      throw UserFacingException('Could not download CUDA 12 pack: ${e.message ?? e.type.name}');
    } catch (e) {
      await _safeDeleteDir(stagingDir);
      _emitProgress(null);
      if (e is UserFacingException) rethrow;
      throw UserFacingException('Could not install CUDA 12 pack: $e');
    } finally {
      if (identical(_activeCancelToken, cancelToken)) {
        _activeCancelToken = null;
      }
      dio.close(force: false);
    }
  }

  /// Cancels an active CUDA 12 pack download, keeping partial `.part` bytes for resume.
  void cancelInstall() {
    _activeCancelToken?.cancel('Cancelled by user');
  }

  /// Removes the external CUDA 12 pack from `%LOCALAPPDATA%\FolioAgent\native_backends`
  /// and clears `LLAMADART_BACKEND_MODULE_DIR`.
  Future<WindowsCudaPackStatus> uninstallPack() async {
    cancelInstall();
    final root = await _resolvePackRoot(create: false);
    final packDir = Directory(p.join(root.path, nativeAbiTag));
    final partFile = File(p.join(root.path, '$archiveFileName.part'));
    await _safeDeleteFile(partFile);
    await _safeDeleteDir(packDir);
    _applyEnvironmentVariable(null);
    _emitProgress(null);
    return getStatus();
  }

  Future<void> _downloadWithResume({
    required Dio dio,
    required String url,
    required File partFile,
    required CancelToken cancelToken,
  }) async {
    var resumeOffset = await partFile.exists() ? await partFile.length() : 0;
    final headers = <String, Object?>{if (resumeOffset > 0) 'Range': 'bytes=$resumeOffset-'};

    final response = await dio.get<ResponseBody>(
      url,
      cancelToken: cancelToken,
      options: Options(
        responseType: ResponseType.stream,
        headers: headers,
        receiveTimeout: const Duration(minutes: 15),
        sendTimeout: const Duration(seconds: 30),
        followRedirects: true,
        validateStatus: (status) => status != null && (status == 200 || status == 206 || status == 416),
      ),
    );

    final statusCode = response.statusCode ?? 200;
    if (statusCode == 416) {
      // Partial file is already at or beyond remote length; proceed to SHA-256 check.
      return;
    }

    final isResuming = statusCode == 206 && resumeOffset > 0;
    if (!isResuming) {
      resumeOffset = 0;
    }

    final rawContentLength = int.tryParse(response.headers.value(Headers.contentLengthHeader) ?? '') ?? 0;
    final totalBytes = rawContentLength > 0 ? (isResuming ? resumeOffset + rawContentLength : rawContentLength) : 0;

    final sink = partFile.openWrite(mode: isResuming ? FileMode.append : FileMode.write);
    var downloaded = resumeOffset;
    var lastEmitMs = 0;

    try {
      final stream = response.data?.stream;
      if (stream == null) {
        throw const UserFacingException('Empty response stream while downloading CUDA 12 pack.');
      }
      await for (final chunk in stream) {
        if (cancelToken.isCancelled) break;
        sink.add(chunk);
        downloaded += chunk.length;
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        if (nowMs - lastEmitMs >= 120 || (totalBytes > 0 && downloaded >= totalBytes)) {
          lastEmitMs = nowMs;
          _emitProgress(
            ModelDownloadProgress(
              catalogId: packId,
              modelName: packDisplayName,
              status: ModelDownloadStatus.downloading,
              downloadedBytes: downloaded,
              totalBytes: totalBytes,
              stageMessage: 'Downloading CUDA 12 acceleration pack...',
            ),
          );
        }
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
  }

  /// Mirrors the small core & CPU/Vulkan DLLs from the app executable directory
  /// into [packDir] so `llamadart`'s `LLAMADART_BACKEND_MODULE_DIR` check passes
  /// and CPU/Vulkan/CUDA stay usable together without duplicating the large CUDA DLLs.
  Future<void> _syncBaseDllsInto(Directory packDir) async {
    final appDir = _resolveAppExecutableDir();
    if (!await appDir.exists()) return;
    if (p.equals(p.normalize(appDir.path), p.normalize(packDir.path))) return;

    await for (final entity in appDir.list()) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      final lower = name.toLowerCase();
      if (!_baseSyncDllPattern.hasMatch(lower) || _cudaBackendPattern.hasMatch(lower)) {
        continue;
      }
      final target = File(p.join(packDir.path, name));
      try {
        final srcStat = await entity.stat();
        if (await target.exists()) {
          final dstStat = await target.stat();
          if (dstStat.size == srcStat.size && !srcStat.modified.isAfter(dstStat.modified)) {
            continue;
          }
        }
        await entity.copy(target.path);
      } catch (e) {
        Log.d('Could not sync companion DLL "$name" into CUDA pack dir: $e');
      }
    }
  }

  Future<void> _pruneOldAbiDirectories(Directory root, {required String keepDirName}) async {
    try {
      await for (final entity in root.list()) {
        if (entity is! Directory) continue;
        final name = p.basename(entity.path);
        if (name == keepDirName) continue;
        await _safeDeleteDir(entity);
      }
    } catch (_) {}
  }

  void _applyEnvironmentVariable(String? directoryPath) {
    final override = _setEnvVar;
    if (override != null) {
      override(envVarName, directoryPath);
      return;
    }
    if (!Platform.isWindows) return;
    _setWindowsProcessEnv(envVarName, directoryPath);
  }

  static bool _setWindowsProcessEnv(String name, String? value) {
    Pointer<Utf16>? namePtr;
    Pointer<Utf16>? valuePtr;
    try {
      final kernel32 = DynamicLibrary.open('kernel32.dll');
      final fn = kernel32.lookupFunction<_SetEnvironmentVariableWNative, _SetEnvironmentVariableWDart>('SetEnvironmentVariableW');
      namePtr = name.toNativeUtf16();
      valuePtr = value != null ? value.toNativeUtf16() : nullptr;
      return fn(namePtr, valuePtr) != 0;
    } catch (e) {
      Log.d('Win32 SetEnvironmentVariableW($name) failed: $e');
      return false;
    } finally {
      if (namePtr != null) calloc.free(namePtr);
      if (valuePtr != null && valuePtr != nullptr) calloc.free(valuePtr);
    }
  }

  static Future<List<String>> _extractTarGzDlls(String archivePath, String outputDirPath) async {
    final tempTarFile = File(p.join(outputDirPath, '_staging_extract.tar'));
    final extracted = <String>[];
    try {
      // Stream gzip decompression to a temporary.tar file so 500+ MB CUDA
      // archives never spike process RAM.
      final tarSink = tempTarFile.openWrite();
      try {
        await File(archivePath).openRead().transform(gzip.decoder).pipe(tarSink);
      } catch (_) {
        await tarSink.close();
        rethrow;
      }

      final input = InputFileStream(tempTarFile.path);
      try {
        TarDecoder().decodeStream(
          input,
          keepEntries: false,
          callback: (entry) {
            if (!entry.isFile) return;
            final normalized = entry.name.replaceAll('\\', '/');
            if (normalized.contains('..')) return;
            final fileName = p.basename(normalized);
            if (fileName.isEmpty || !fileName.toLowerCase().endsWith('.dll')) return;

            final output = OutputFileStream(p.join(outputDirPath, fileName));
            try {
              entry.writeContent(output);
            } finally {
              output.closeSync();
            }
            extracted.add(fileName);
          },
        );
      } finally {
        await input.close();
      }
      return extracted;
    } finally {
      await _safeDeleteFile(tempTarFile);
    }
  }

  static Future<String> _computeFileSha256(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString().toLowerCase();
  }

  static Future<int> _computeDirectorySize(Directory dir) async {
    var total = 0;
    try {
      await for (final entity in dir.list()) {
        if (entity is File) {
          total += await entity.length();
        }
      }
    } catch (_) {}
    return total;
  }

  static Future<void> _safeDeleteFile(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  static Future<void> _safeDeleteDir(Directory dir) async {
    try {
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
  }

  void _emitProgress(ModelDownloadProgress? progress) {
    _currentProgress = progress;
    if (!_disposed && !_progressController.isClosed) {
      _progressController.add(progress);
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    cancelInstall();
    if (!_progressController.isClosed) {
      await _progressController.close();
    }
  }
}
