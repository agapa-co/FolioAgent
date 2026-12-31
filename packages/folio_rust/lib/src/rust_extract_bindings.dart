import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:folio_rust/src/folio_rust_bindings.dart';
import 'package:folio_rust/src/rust_extract_types.dart';

typedef _ExtractPathJsonNative = Int32 Function(Pointer<Uint8> reqPtr, Size reqLen, Pointer<Void> cancelToken, Pointer<FolioBuf> outBuf);
typedef _ExtractPathJsonDart = int Function(Pointer<Uint8> reqPtr, int reqLen, Pointer<Void> cancelToken, Pointer<FolioBuf> outBuf);

typedef _ExtractBytesJsonNative =
    Int32 Function(
      Pointer<Uint8> bytesPtr,
      Size bytesLen,
      Pointer<Uint8> reqPtr,
      Size reqLen,
      Pointer<Void> cancelToken,
      Pointer<FolioBuf> outBuf,
    );
typedef _ExtractBytesJsonDart =
    int Function(
      Pointer<Uint8> bytesPtr,
      int bytesLen,
      Pointer<Uint8> reqPtr,
      int reqLen,
      Pointer<Void> cancelToken,
      Pointer<FolioBuf> outBuf,
    );

typedef _ExtractFdJsonNative =
    Int32 Function(Int32 fd, Pointer<Uint8> reqPtr, Size reqLen, Pointer<Void> cancelToken, Pointer<FolioBuf> outBuf);
typedef _ExtractFdJsonDart = int Function(int fd, Pointer<Uint8> reqPtr, int reqLen, Pointer<Void> cancelToken, Pointer<FolioBuf> outBuf);

/// Native streaming document parser, normalizer, and structure-aware chunker bindings.
class FolioRustExtract {
  final FolioRustEngine _engine;

  late final _ExtractPathJsonDart _extractPathJson;
  late final _ExtractBytesJsonDart _extractBytesJson;
  late final _ExtractFdJsonDart? _extractFdJson;

  FolioRustExtract(this._engine) {
    final lib = _engine.library;
    _extractPathJson = lib.lookupFunction<_ExtractPathJsonNative, _ExtractPathJsonDart>('folio_rust_extract_path_json');
    _extractBytesJson = lib.lookupFunction<_ExtractBytesJsonNative, _ExtractBytesJsonDart>('folio_rust_extract_bytes_json');
    _extractFdJson = lib.providesSymbol('folio_rust_extract_fd_json')
        ? lib.lookupFunction<_ExtractFdJsonNative, _ExtractFdJsonDart>('folio_rust_extract_fd_json')
        : null;
  }

  /// Whether the loaded native library exports `folio_rust_extract_fd_json`.
  bool get supportsOwnedFdExtraction => _extractFdJson != null;

  /// Single-pass extraction from an owned POSIX detached read-only file descriptor
  /// (Apple security-scoped bookmarks on macOS/iOS or Android SAF `detachFd()`).
  ///
  /// Ownership of [fd] transfers to Rust, which closes it deterministically.
  RustExtractionOutcome extractOwnedFd(int fd, RustExtractionRequest request, {RustCancelToken? cancelToken}) {
    final fn = _extractFdJson;
    if (fn == null) {
      throw StateError('Loaded libfolio_rust does not export folio_rust_extract_fd_json.');
    }
    final reqBytes = utf8.encode(jsonEncode(request.toJson()));
    final reqPtr = malloc<Uint8>(reqBytes.length);
    try {
      reqPtr.asTypedList(reqBytes.length).setAll(0, reqBytes);
      final cancelPtr = cancelToken?.rawHandle ?? nullptr;
      final jsonStr = _engine.consumeJsonBuffer((outBuf) => fn(fd, reqPtr, reqBytes.length, cancelPtr, outBuf));
      final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;
      return RustExtractionOutcome.fromJson(decoded);
    } finally {
      malloc.free(reqPtr);
    }
  }

  /// Single-pass native extraction (`hash -> early-exit -> parse -> normalize -> chunk`) from a path.
  RustExtractionOutcome extractPath(String path, RustExtractionRequest request, {RustCancelToken? cancelToken}) {
    final reqBytes = utf8.encode(jsonEncode(request.toJson(path: path)));
    final reqPtr = malloc<Uint8>(reqBytes.length);
    try {
      reqPtr.asTypedList(reqBytes.length).setAll(0, reqBytes);
      final cancelPtr = cancelToken?.rawHandle ?? nullptr;
      final jsonStr = _engine.consumeJsonBuffer((outBuf) => _extractPathJson(reqPtr, reqBytes.length, cancelPtr, outBuf));
      final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;
      return RustExtractionOutcome.fromJson(decoded);
    } finally {
      malloc.free(reqPtr);
    }
  }

  /// Single-pass extraction from an in-memory byte buffer.
  RustExtractionOutcome extractBytes(Uint8List bytes, RustExtractionRequest request, {RustCancelToken? cancelToken}) {
    final reqBytes = utf8.encode(jsonEncode(request.toJson()));
    final reqPtr = malloc<Uint8>(reqBytes.length);
    final dataPtr = bytes.isEmpty ? nullptr : malloc<Uint8>(bytes.length);
    try {
      reqPtr.asTypedList(reqBytes.length).setAll(0, reqBytes);
      if (bytes.isNotEmpty) {
        dataPtr.asTypedList(bytes.length).setAll(0, bytes);
      }
      final cancelPtr = cancelToken?.rawHandle ?? nullptr;
      final jsonStr = _engine.consumeJsonBuffer(
        (outBuf) => _extractBytesJson(dataPtr, bytes.length, reqPtr, reqBytes.length, cancelPtr, outBuf),
      );
      final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;
      return RustExtractionOutcome.fromJson(decoded);
    } finally {
      malloc.free(reqPtr);
      if (dataPtr != nullptr) malloc.free(dataPtr);
    }
  }
}
