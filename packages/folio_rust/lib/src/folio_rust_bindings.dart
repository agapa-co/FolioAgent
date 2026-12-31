import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:folio_rust/src/rust_engine_config.dart';
import 'package:folio_rust/src/rust_engine_error.dart';
import 'package:folio_rust/src/rust_engine_info.dart';
import 'package:folio_rust/src/rust_library_loader.dart';

/// Mirror of Rust `#[repr(C)] struct FolioBuf`.
final class FolioBuf extends Struct {
  external Pointer<Uint8> ptr;

  @Size()
  external int len;

  @Size()
  external int cap;
}

typedef _PingNative = Int32 Function();
typedef _PingDart = int Function();

typedef _AbiVersionNative = Uint32 Function();
typedef _AbiVersionDart = int Function();

typedef _BufFreeNative = Void Function(Pointer<Uint8> ptr, Size len, Size cap);
typedef _BufFreeDart = void Function(Pointer<Uint8> ptr, int len, int cap);

typedef _LastErrorJsonNative = Int32 Function(Pointer<FolioBuf> outBuf);
typedef _LastErrorJsonDart = int Function(Pointer<FolioBuf> outBuf);

typedef _ClearLastErrorNative = Void Function();
typedef _ClearLastErrorDart = void Function();

typedef _GetEngineInfoJsonNative = Int32 Function(Pointer<FolioBuf> outBuf);
typedef _GetEngineInfoJsonDart = int Function(Pointer<FolioBuf> outBuf);

typedef _SetRayonThreadsNative = Int32 Function(Uint32 maxThreads);
typedef _SetRayonThreadsDart = int Function(int maxThreads);

typedef _TrimMemoryNative = Int32 Function(Uint32 level);
typedef _TrimMemoryDart = int Function(int level);

typedef _CancelTokenNewNative = Pointer<Void> Function();
typedef _CancelTokenNewDart = Pointer<Void> Function();

typedef _CancelTokenCancelNative = Int32 Function(Pointer<Void> token);
typedef _CancelTokenCancelDart = int Function(Pointer<Void> token);

typedef _CancelTokenIsCancelledNative = Int32 Function(Pointer<Void> token);
typedef _CancelTokenIsCancelledDart = int Function(Pointer<Void> token);

typedef _CancelTokenFreeNative = Void Function(Pointer<Void> token);
typedef _CancelTokenFreeDart = void Function(Pointer<Void> token);

typedef _Utf16LenNative = Int32 Function(Pointer<Uint8> utf8Ptr, Size utf8Len, Pointer<Size> outUtf16Len);
typedef _Utf16LenDart = int Function(Pointer<Uint8> utf8Ptr, int utf8Len, Pointer<Size> outUtf16Len);

/// Opaque cooperative cancellation token backed by Rust `folio_core::CancellationToken`.
class RustCancelToken implements Finalizable {
  static final Finalizer<void Function()> _finalizer = Finalizer<void Function()>((fn) => fn());

  final FolioRustEngine _engine;
  Pointer<Void> _handle;
  bool _disposed = false;

  RustCancelToken._(this._engine, this._handle) {
    final handle = _handle;
    final freeFn = _engine._cancelTokenFree;
    _finalizer.attach(this, () => freeFn(handle), detach: this);
  }

  /// Raw native handle for passing to Rust C-ABI functions.
  Pointer<Void> get rawHandle {
    if (_disposed) {
      throw StateError('RustCancelToken has already been disposed.');
    }
    return _handle;
  }

  bool get isDisposed => _disposed;

  void cancel() {
    if (_disposed) return;
    final code = _engine._cancelTokenCancel(_handle);
    _engine.throwIfError(code);
  }

  bool get isCancelled {
    if (_disposed) return true;
    final res = _engine._cancelTokenIsCancelled(_handle);
    if (res < 0) {
      _engine.throwIfError(RustErrorCode.unknown.code);
    }
    return res == 1;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _finalizer.detach(this);
    _engine._cancelTokenFree(_handle);
    _handle = nullptr;
  }
}

/// Low-level & typed Dart facade over `libfolio_rust`.
class FolioRustEngine {
  final DynamicLibrary library;
  final String resolvedLibraryPath;

  late final _PingDart _ping;
  late final _AbiVersionDart _abiVersion;
  late final _BufFreeDart _bufFree;
  late final _LastErrorJsonDart _lastErrorJson;
  late final _ClearLastErrorDart _clearLastError;
  late final _GetEngineInfoJsonDart _getEngineInfoJson;
  late final _SetRayonThreadsDart _setRayonThreads;
  late final _TrimMemoryDart _trimMemory;
  late final _CancelTokenNewDart _cancelTokenNew;
  late final _CancelTokenCancelDart _cancelTokenCancel;
  late final _CancelTokenIsCancelledDart _cancelTokenIsCancelled;
  late final _CancelTokenFreeDart _cancelTokenFree;
  late final _Utf16LenDart _utf16Len;

  FolioRustEngine._(this.library, this.resolvedLibraryPath) {
    _ping = library.lookupFunction<_PingNative, _PingDart>('folio_rust_ping');
    _abiVersion = library.lookupFunction<_AbiVersionNative, _AbiVersionDart>('folio_rust_abi_version');
    _bufFree = library.lookupFunction<_BufFreeNative, _BufFreeDart>('folio_rust_buf_free');
    _lastErrorJson = library.lookupFunction<_LastErrorJsonNative, _LastErrorJsonDart>('folio_rust_last_error_json');
    _clearLastError = library.lookupFunction<_ClearLastErrorNative, _ClearLastErrorDart>('folio_rust_clear_last_error');
    _getEngineInfoJson = library.lookupFunction<_GetEngineInfoJsonNative, _GetEngineInfoJsonDart>('folio_rust_get_engine_info_json');
    _setRayonThreads = library.lookupFunction<_SetRayonThreadsNative, _SetRayonThreadsDart>('folio_rust_set_rayon_threads');
    _trimMemory = library.lookupFunction<_TrimMemoryNative, _TrimMemoryDart>('folio_rust_trim_memory');
    _cancelTokenNew = library.lookupFunction<_CancelTokenNewNative, _CancelTokenNewDart>('folio_rust_cancel_token_new');
    _cancelTokenCancel = library.lookupFunction<_CancelTokenCancelNative, _CancelTokenCancelDart>('folio_rust_cancel_token_cancel');
    _cancelTokenIsCancelled = library.lookupFunction<_CancelTokenIsCancelledNative, _CancelTokenIsCancelledDart>(
      'folio_rust_cancel_token_is_cancelled',
    );
    _cancelTokenFree = library.lookupFunction<_CancelTokenFreeNative, _CancelTokenFreeDart>('folio_rust_cancel_token_free');
    _utf16Len = library.lookupFunction<_Utf16LenNative, _Utf16LenDart>('folio_rust_utf16_len');
  }

  static FolioRustEngine? _sharedInstance;
  static String? _lastLoadError;

  /// Attempts to load (or reuse) the shared native Rust engine instance.
  ///
  /// Returns `null` if the shared library cannot be loaded on the current host,
  /// capturing the reason in [lastLoadError] so callers can degrade gracefully.
  static FolioRustEngine? tryLoad({String? overridePath, bool forceReload = false}) {
    if (!forceReload && _sharedInstance != null) {
      return _sharedInstance;
    }
    try {
      final loaded = RustLibraryLoader.load(overridePath: overridePath);
      final engine = FolioRustEngine._(loaded.library, loaded.resolvedPath);
      final pingCode = engine.ping();
      if (pingCode < 1) {
        throw StateError('folio_rust_ping returned unexpected ABI version: $pingCode');
      }
      _sharedInstance = engine;
      _lastLoadError = null;
      return engine;
    } catch (e) {
      _lastLoadError = '$e';
      return null;
    }
  }

  /// Last error recorded by [tryLoad], if any.
  static String? get lastLoadError => _lastLoadError;

  /// Resets cached singleton state (for isolated unit tests).
  static void resetForTesting() {
    _sharedInstance = null;
    _lastLoadError = null;
  }

  /// Evaluates live native engine health for diagnostics and feature gating.
  static RustEngineHealth probeHealth({RustEngineConfig config = const RustEngineConfig(), String? overridePath}) {
    if (!config.enableNativeEngine) {
      return RustEngineHealth(isAvailable: false, pingOk: false, config: config);
    }
    final engine = tryLoad(overridePath: overridePath);
    if (engine == null) {
      return RustEngineHealth(isAvailable: false, pingOk: false, config: config, loadError: lastLoadError);
    }
    try {
      final pingOk = engine.ping() >= 1;
      final info = engine.getEngineInfo();
      return RustEngineHealth(isAvailable: true, pingOk: pingOk, info: info, config: config);
    } catch (e) {
      return RustEngineHealth(isAvailable: false, pingOk: false, config: config, loadError: '$e');
    }
  }

  /// Pings the native engine and returns the active ABI version (`>= 1`).
  int ping() => _ping();

  /// Active native ABI version.
  int get abiVersion => _abiVersion();

  /// Releases a Rust-allocated [`FolioBuf`] transferred via FFI callback.
  void freeNativeBuffer(Pointer<Uint8> ptr, int len, int cap) => _bufFree(ptr, len, cap);

  /// Reads a live [`RustEngineInfo`] diagnostic snapshot from Rust.
  RustEngineInfo getEngineInfo() {
    final jsonStr = consumeJsonBuffer((outBuf) => _getEngineInfoJson(outBuf));
    final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;
    return RustEngineInfo.fromJson(decoded, libraryPath: resolvedLibraryPath);
  }

  /// Updates the dynamic `rayon` worker thread cap (`1..64`).
  void setRayonThreads(int maxThreads) {
    final code = _setRayonThreads(maxThreads);
    throwIfError(code);
  }

  /// Signals memory pressure to drop idle caches, arenas, and worker stacks.
  void trimMemory(RustMemoryPressureLevel level) {
    final code = _trimMemory(level.code);
    throwIfError(code);
  }

  /// Allocates a cooperative cancellation token backed by Rust atomic state.
  RustCancelToken createCancelToken() {
    final handle = _cancelTokenNew();
    if (handle == nullptr) {
      throwIfError(RustErrorCode.insufficientMemory.code);
    }
    return RustCancelToken._(this, handle);
  }

  /// Computes exact UTF-16 code-unit length for `text` inside Rust for offset parity checks.
  int utf16Len(String text) {
    final encoded = utf8.encode(text);
    final ptr = encoded.isEmpty ? nullptr : malloc<Uint8>(encoded.length);
    final outLen = malloc<Size>();
    try {
      if (encoded.isNotEmpty) {
        ptr.asTypedList(encoded.length).setAll(0, encoded);
      }
      final code = _utf16Len(ptr, encoded.length, outLen);
      throwIfError(code);
      return outLen.value;
    } finally {
      if (ptr != nullptr) malloc.free(ptr);
      malloc.free(outLen);
    }
  }

  /// Consumes a Rust-allocated UTF-8 JSON [`FolioBuf`] and guarantees `folio_rust_buf_free`.
  String consumeJsonBuffer(int Function(Pointer<FolioBuf> outBuf) call) {
    final bytes = consumeByteBuffer(call);
    return utf8.decode(bytes);
  }

  /// Consumes a Rust-allocated [`FolioBuf`] into a Dart [Uint8List] and frees the native buffer.
  Uint8List consumeByteBuffer(int Function(Pointer<FolioBuf> outBuf) call) {
    final outBuf = malloc<FolioBuf>();
    outBuf.ref.ptr = nullptr;
    outBuf.ref.len = 0;
    outBuf.ref.cap = 0;
    try {
      final code = call(outBuf);
      throwIfError(code);
      final ptr = outBuf.ref.ptr;
      final len = outBuf.ref.len;
      final cap = outBuf.ref.cap;
      try {
        if (ptr == nullptr || len == 0) {
          return Uint8List(0);
        }
        return Uint8List.fromList(ptr.asTypedList(len));
      } finally {
        if (ptr != nullptr && cap > 0) {
          _bufFree(ptr, len, cap);
        }
      }
    } finally {
      malloc.free(outBuf);
    }
  }

  /// Checks an FFI status code and throws a structured [RustFfiException] on non-zero return.
  void throwIfError(int code) {
    if (code == 0) return;

    final outBuf = malloc<FolioBuf>();
    outBuf.ref.ptr = nullptr;
    outBuf.ref.len = 0;
    outBuf.ref.cap = 0;
    try {
      final errCode = _lastErrorJson(outBuf);
      if (errCode == 0 && outBuf.ref.ptr != nullptr && outBuf.ref.len > 0) {
        final ptr = outBuf.ref.ptr;
        final len = outBuf.ref.len;
        final cap = outBuf.ref.cap;
        try {
          final rawJson = utf8.decode(ptr.asTypedList(len));
          final decoded = jsonDecode(rawJson);
          if (decoded is Map<String, dynamic>) {
            throw RustFfiException.fromJson(decoded, fallbackCode: code);
          }
        } finally {
          _bufFree(ptr, len, cap);
        }
      }
    } finally {
      malloc.free(outBuf);
      _clearLastError();
    }

    throw RustFfiException(
      code: RustErrorCode.fromCode(code),
      kind: RustErrorCode.fromCode(code).name,
      message: 'Rust engine call failed with status code $code',
    );
  }
}
