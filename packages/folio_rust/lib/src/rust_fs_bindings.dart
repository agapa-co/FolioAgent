import 'dart:convert';
import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:folio_rust/src/folio_rust_bindings.dart';
import 'package:folio_rust/src/rust_fs_types.dart';

typedef _ScanFolderJsonNative = Int32 Function(Pointer<Uint8> reqPtr, Size reqLen, Pointer<Void> cancelToken, Pointer<FolioBuf> outBuf);
typedef _ScanFolderJsonDart = int Function(Pointer<Uint8> reqPtr, int reqLen, Pointer<Void> cancelToken, Pointer<FolioBuf> outBuf);

typedef _Sha256FileNative = Int32 Function(Pointer<Uint8> pathPtr, Size pathLen, Pointer<Void> cancelToken, Pointer<FolioBuf> outBuf);
typedef _Sha256FileDart = int Function(Pointer<Uint8> pathPtr, int pathLen, Pointer<Void> cancelToken, Pointer<FolioBuf> outBuf);

typedef _Sha256FdNative = Int32 Function(Int32 fd, Pointer<Void> cancelToken, Pointer<FolioBuf> outBuf);
typedef _Sha256FdDart = int Function(int fd, Pointer<Void> cancelToken, Pointer<FolioBuf> outBuf);

typedef _HashBatchJsonNative = Int32 Function(Pointer<Uint8> reqPtr, Size reqLen, Pointer<Void> cancelToken, Pointer<FolioBuf> outBuf);
typedef _HashBatchJsonDart = int Function(Pointer<Uint8> reqPtr, int reqLen, Pointer<Void> cancelToken, Pointer<FolioBuf> outBuf);

typedef _IsExcludedNative = Int32 Function(Pointer<Uint8> reqPtr, Size reqLen, Pointer<Uint8> outExcluded);
typedef _IsExcludedDart = int Function(Pointer<Uint8> reqPtr, int reqLen, Pointer<Uint8> outExcluded);

typedef _BufCallbackNative = Void Function(Pointer<Uint8> ptr, Size len, Size cap);

typedef _WatcherNewNative =
    Int32 Function(
      Pointer<Uint8> cfgPtr,
      Size cfgLen,
      Pointer<NativeFunction<_BufCallbackNative>> batchCb,
      Pointer<NativeFunction<_BufCallbackNative>> warnCb,
      Pointer<Pointer<Void>> outHandle,
    );
typedef _WatcherNewDart =
    int Function(
      Pointer<Uint8> cfgPtr,
      int cfgLen,
      Pointer<NativeFunction<_BufCallbackNative>> batchCb,
      Pointer<NativeFunction<_BufCallbackNative>> warnCb,
      Pointer<Pointer<Void>> outHandle,
    );

typedef _WatcherUpdateExclusionsNative = Int32 Function(Pointer<Void> handle, Pointer<Uint8> reqPtr, Size reqLen);
typedef _WatcherUpdateExclusionsDart = int Function(Pointer<Void> handle, Pointer<Uint8> reqPtr, int reqLen);

typedef _WatcherFreeNative = Void Function(Pointer<Void> handle);
typedef _WatcherFreeDart = void Function(Pointer<Void> handle);

/// Live native OS directory watcher backed by `folio_fs::FolderWatcher` and Dart 3
/// `NativeCallable.listener` callbacks (zero polling, in-Rust exclusion filtering & debounce).
class RustFolderWatcherHandle {
  final FolioRustFs _fs;
  final Pointer<Void> _handle;
  final NativeCallable<_BufCallbackNative> _batchCallable;
  final NativeCallable<_BufCallbackNative> _warnCallable;
  bool _disposed = false;

  RustFolderWatcherHandle._(this._fs, this._handle, this._batchCallable, this._warnCallable);

  bool get isDisposed => _disposed;

  /// Updates exclusion rules in-place without tearing down OS watch handles.
  void updateExclusions(List<RustExclusionRule> exclusions, {bool caseSensitive = false}) {
    if (_disposed) return;
    _fs._updateWatcherExclusions(_handle, exclusions, caseSensitive: caseSensitive);
  }

  /// Stops the background debouncer thread, frees native resources, and closes callbacks.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    // Free Rust watcher FIRST so its thread joins before Dart closes NativeCallables.
    _fs._watcherFree(_handle);
    _batchCallable.close();
    _warnCallable.close();
  }
}

/// Native filesystem, hashing, exclusion, and watcher facade on [FolioRustEngine].
class FolioRustFs {
  final FolioRustEngine _engine;

  late final _ScanFolderJsonDart _scanFolderJson;
  late final _Sha256FileDart _sha256File;
  late final _Sha256FdDart _sha256Fd;
  late final _HashBatchJsonDart _hashBatchJson;
  late final _IsExcludedDart _isExcluded;
  late final _WatcherNewDart _watcherNew;
  late final _WatcherUpdateExclusionsDart _watcherUpdateExclusions;
  late final _WatcherFreeDart _watcherFree;

  FolioRustFs(this._engine) {
    final lib = _engine.library;
    _scanFolderJson = lib.lookupFunction<_ScanFolderJsonNative, _ScanFolderJsonDart>('folio_rust_fs_scan_folder_json');
    _sha256File = lib.lookupFunction<_Sha256FileNative, _Sha256FileDart>('folio_rust_fs_sha256_file');
    _sha256Fd = lib.lookupFunction<_Sha256FdNative, _Sha256FdDart>('folio_rust_fs_sha256_fd');
    _hashBatchJson = lib.lookupFunction<_HashBatchJsonNative, _HashBatchJsonDart>('folio_rust_fs_hash_files_batch_json');
    _isExcluded = lib.lookupFunction<_IsExcludedNative, _IsExcludedDart>('folio_rust_fs_is_excluded');
    _watcherNew = lib.lookupFunction<_WatcherNewNative, _WatcherNewDart>('folio_rust_fs_watcher_new');
    _watcherUpdateExclusions = lib.lookupFunction<_WatcherUpdateExclusionsNative, _WatcherUpdateExclusionsDart>(
      'folio_rust_fs_watcher_update_exclusions',
    );
    _watcherFree = lib.lookupFunction<_WatcherFreeNative, _WatcherFreeDart>('folio_rust_fs_watcher_free');
  }

  /// Parallel recursive folder discovery with canonical symlink-loop prevention & MIME sniffing.
  List<RustScannedFileEntry> scanFolder(
    String rootPath, {
    List<RustExclusionRule> exclusions = const [],
    bool caseSensitiveExclusions = false,
    RustCancelToken? cancelToken,
  }) {
    final reqBytes = utf8.encode(
      jsonEncode({
        'root_path': rootPath,
        'exclusions': [for (final r in exclusions) r.toJson()],
        'case_sensitive_exclusions': caseSensitiveExclusions,
      }),
    );
    final reqPtr = malloc<Uint8>(reqBytes.length);
    try {
      reqPtr.asTypedList(reqBytes.length).setAll(0, reqBytes);
      final cancelPtr = cancelToken?.rawHandle ?? nullptr;
      final jsonStr = _engine.consumeJsonBuffer((outBuf) => _scanFolderJson(reqPtr, reqBytes.length, cancelPtr, outBuf));
      final rawList = jsonDecode(jsonStr) as List<dynamic>;
      return [
        for (final item in rawList)
          if (item is Map<String, dynamic>) RustScannedFileEntry.fromJson(item),
      ];
    } finally {
      malloc.free(reqPtr);
    }
  }

  /// Hardware-accelerated streaming SHA-256 of a native file path.
  String sha256File(String filePath, {RustCancelToken? cancelToken}) {
    final pathBytes = utf8.encode(filePath);
    final pathPtr = malloc<Uint8>(pathBytes.length);
    try {
      pathPtr.asTypedList(pathBytes.length).setAll(0, pathBytes);
      final cancelPtr = cancelToken?.rawHandle ?? nullptr;
      final bytes = _engine.consumeByteBuffer((outBuf) => _sha256File(pathPtr, pathBytes.length, cancelPtr, outBuf));
      return utf8.decode(bytes);
    } finally {
      malloc.free(pathPtr);
    }
  }

  /// Hardware-accelerated streaming SHA-256 of an owned POSIX/Android detached file descriptor.
  ///
  /// Ownership of [fd] transfers to Rust, which closes it deterministically before returning.
  String sha256OwnedFd(int fd, {RustCancelToken? cancelToken}) {
    final cancelPtr = cancelToken?.rawHandle ?? nullptr;
    final bytes = _engine.consumeByteBuffer((outBuf) => _sha256Fd(fd, cancelPtr, outBuf));
    return utf8.decode(bytes);
  }

  /// Parallel `rayon` batch SHA-256 hashing across multiple native paths.
  List<RustBatchHashItem> hashFilesBatch(List<String> paths, {RustCancelToken? cancelToken}) {
    if (paths.isEmpty) return const [];
    final reqBytes = utf8.encode(jsonEncode({'paths': paths}));
    final reqPtr = malloc<Uint8>(reqBytes.length);
    try {
      reqPtr.asTypedList(reqBytes.length).setAll(0, reqBytes);
      final cancelPtr = cancelToken?.rawHandle ?? nullptr;
      final jsonStr = _engine.consumeJsonBuffer((outBuf) => _hashBatchJson(reqPtr, reqBytes.length, cancelPtr, outBuf));
      final rawList = jsonDecode(jsonStr) as List<dynamic>;
      return [
        for (final item in rawList)
          if (item is Map<String, dynamic>) RustBatchHashItem.fromJson(item),
      ];
    } finally {
      malloc.free(reqPtr);
    }
  }

  /// Evaluates `folio_fs::ExclusionMatcher` in Rust (used by differential parity tests).
  bool isExcluded(
    String relativePath, {
    bool isDirectory = false,
    List<RustExclusionRule> exclusions = const [],
    bool caseSensitive = false,
  }) {
    final reqBytes = utf8.encode(
      jsonEncode({
        'relative_path': relativePath,
        'is_directory': isDirectory,
        'exclusions': [for (final r in exclusions) r.toJson()],
        'case_sensitive': caseSensitive,
      }),
    );
    final reqPtr = malloc<Uint8>(reqBytes.length);
    final outVal = malloc<Uint8>();
    try {
      reqPtr.asTypedList(reqBytes.length).setAll(0, reqBytes);
      final code = _isExcluded(reqPtr, reqBytes.length, outVal);
      _engine.throwIfError(code);
      return outVal.value != 0;
    } finally {
      malloc.free(reqPtr);
      malloc.free(outVal);
    }
  }

  /// Starts a native OS directory watcher delivering debounced, exclusion-filtered, move-correlated
  /// batches and actionable warnings directly to Dart via `NativeCallable.listener`.
  RustFolderWatcherHandle startFolderWatcher({
    required String folderId,
    required String folderName,
    required String rootPath,
    int debounceMs = 600,
    bool caseSensitiveExclusions = false,
    List<RustExclusionRule> exclusions = const [],
    required void Function(RustWatchBatch batch) onBatch,
    required void Function(RustWatchWarning warning) onWarning,
  }) {
    final batchCallable = NativeCallable<_BufCallbackNative>.listener((Pointer<Uint8> ptr, int len, int cap) {
      try {
        if (ptr == nullptr || len == 0) return;
        final rawJson = utf8.decode(ptr.asTypedList(len));
        final decoded = jsonDecode(rawJson);
        if (decoded is Map<String, dynamic>) {
          onBatch(RustWatchBatch.fromJson(decoded));
        }
      } finally {
        if (ptr != nullptr && cap > 0) {
          _engine.freeNativeBuffer(ptr, len, cap);
        }
      }
    })..keepIsolateAlive = false;

    final warnCallable = NativeCallable<_BufCallbackNative>.listener((Pointer<Uint8> ptr, int len, int cap) {
      try {
        if (ptr == nullptr || len == 0) return;
        final rawJson = utf8.decode(ptr.asTypedList(len));
        final decoded = jsonDecode(rawJson);
        if (decoded is Map<String, dynamic>) {
          onWarning(RustWatchWarning.fromJson(decoded));
        }
      } finally {
        if (ptr != nullptr && cap > 0) {
          _engine.freeNativeBuffer(ptr, len, cap);
        }
      }
    })..keepIsolateAlive = false;

    final cfgBytes = utf8.encode(
      jsonEncode({
        'folder_id': folderId,
        'folder_name': folderName,
        'root_path': rootPath,
        'debounce_ms': debounceMs,
        'case_sensitive_exclusions': caseSensitiveExclusions,
        'exclusions': [for (final r in exclusions) r.toJson()],
      }),
    );
    final cfgPtr = malloc<Uint8>(cfgBytes.length);
    final outHandle = malloc<Pointer<Void>>();
    outHandle.value = nullptr;

    try {
      cfgPtr.asTypedList(cfgBytes.length).setAll(0, cfgBytes);
      final code = _watcherNew(cfgPtr, cfgBytes.length, batchCallable.nativeFunction, warnCallable.nativeFunction, outHandle);
      if (code != 0) {
        batchCallable.close();
        warnCallable.close();
        _engine.throwIfError(code);
      }
      return RustFolderWatcherHandle._(this, outHandle.value, batchCallable, warnCallable);
    } finally {
      malloc.free(cfgPtr);
      malloc.free(outHandle);
    }
  }

  void _updateWatcherExclusions(Pointer<Void> handle, List<RustExclusionRule> exclusions, {required bool caseSensitive}) {
    final reqBytes = utf8.encode(
      jsonEncode({
        'exclusions': [for (final r in exclusions) r.toJson()],
        'case_sensitive_exclusions': caseSensitive,
      }),
    );
    final reqPtr = malloc<Uint8>(reqBytes.length);
    try {
      reqPtr.asTypedList(reqBytes.length).setAll(0, reqBytes);
      final code = _watcherUpdateExclusions(handle, reqPtr, reqBytes.length);
      _engine.throwIfError(code);
    } finally {
      malloc.free(reqPtr);
    }
  }
}
