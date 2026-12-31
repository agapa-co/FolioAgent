import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:folio_rust/src/folio_rust_bindings.dart';

typedef _JsonInOutNative = Int32 Function(Pointer<Uint8> reqPtr, Size reqLen, Pointer<FolioBuf> outBuf);
typedef _JsonInOutDart = int Function(Pointer<Uint8> reqPtr, int reqLen, Pointer<FolioBuf> outBuf);

typedef _SemanticDupNative =
    Int32 Function(Pointer<Uint8> metaPtr, Size metaLen, Pointer<Uint8> blobPtr, Size blobLen, Pointer<FolioBuf> outBuf);
typedef _SemanticDupDart = int Function(Pointer<Uint8> metaPtr, int metaLen, Pointer<Uint8> blobPtr, int blobLen, Pointer<FolioBuf> outBuf);

typedef _InspectBundleNative = Int32 Function(Pointer<Uint8> pathPtr, Size pathLen, Uint64 maxBytes, Pointer<FolioBuf> outBuf);
typedef _InspectBundleDart = int Function(Pointer<Uint8> pathPtr, int pathLen, int maxBytes, Pointer<FolioBuf> outBuf);

typedef _ExtractBundleNative =
    Int32 Function(
      Pointer<Uint8> zipPtr,
      Size zipLen,
      Pointer<Uint8> destPtr,
      Size destLen,
      Uint64 maxArchiveBytes,
      Uint64 maxUncompressedBytes,
    );
typedef _ExtractBundleDart =
    int Function(Pointer<Uint8> zipPtr, int zipLen, Pointer<Uint8> destPtr, int destLen, int maxArchiveBytes, int maxUncompressedBytes);

typedef _PackBundleNative = Int32 Function(Pointer<Uint8> stagePtr, Size stageLen, Pointer<Uint8> destPtr, Size destLen);
typedef _PackBundleDart = int Function(Pointer<Uint8> stagePtr, int stageLen, Pointer<Uint8> destPtr, int destLen);

/// Result of `folio_rust_analytics_inspect_bundle_json`.
class RustBundleInspectResult {
  final int archiveSizeBytes;
  final String manifestJson;

  const RustBundleInspectResult({required this.archiveSizeBytes, required this.manifestJson});
}

/// Result of `folio_rust_analytics_verify_bundle_files_json`.
class RustBundleVerifyResult {
  final List<String> missingPaths;
  final List<String> mismatchedPaths;
  final List<String> matchedPaths;

  const RustBundleVerifyResult({required this.missingPaths, required this.mismatchedPaths, required this.matchedPaths});
}

/// Native `folio_analytics` FFI bindings: uncapped Myers diff, multi-tier
/// parallel duplicate detection, streaming `.folioindex.zip` verification/packing,
/// and linear-time DFA secret redaction.
class FolioRustAnalytics {
  final FolioRustEngine _engine;

  late final _JsonInOutDart _diffJson;
  late final _JsonInOutDart _lexicalDupJson;
  late final _SemanticDupDart _semanticDupJson;
  late final _InspectBundleDart _inspectBundleJson;
  late final _ExtractBundleDart _extractBundle;
  late final _PackBundleDart _packBundle;
  late final _JsonInOutDart _verifyBundleFilesJson;
  late final _JsonInOutDart _redactSecrets;
  _JsonInOutDart? _buildKnowledgeGraphJson;
  _JsonInOutDart? _syncCryptoJson;

  FolioRustAnalytics(this._engine) {
    final lib = _engine.library;
    _diffJson = lib.lookupFunction<_JsonInOutNative, _JsonInOutDart>('folio_rust_analytics_diff_json');
    _lexicalDupJson = lib.lookupFunction<_JsonInOutNative, _JsonInOutDart>('folio_rust_analytics_lexical_duplicates_json');
    _semanticDupJson = lib.lookupFunction<_SemanticDupNative, _SemanticDupDart>('folio_rust_analytics_semantic_duplicates_json');
    _inspectBundleJson = lib.lookupFunction<_InspectBundleNative, _InspectBundleDart>('folio_rust_analytics_inspect_bundle_json');
    _extractBundle = lib.lookupFunction<_ExtractBundleNative, _ExtractBundleDart>('folio_rust_analytics_extract_bundle');
    _packBundle = lib.lookupFunction<_PackBundleNative, _PackBundleDart>('folio_rust_analytics_pack_bundle');
    _verifyBundleFilesJson = lib.lookupFunction<_JsonInOutNative, _JsonInOutDart>('folio_rust_analytics_verify_bundle_files_json');
    _redactSecrets = lib.lookupFunction<_JsonInOutNative, _JsonInOutDart>('folio_rust_analytics_redact_secrets');
    try {
      _buildKnowledgeGraphJson = lib.lookupFunction<_JsonInOutNative, _JsonInOutDart>('folio_rust_analytics_build_knowledge_graph_json');
    } catch (_) {}
    try {
      _syncCryptoJson = lib.lookupFunction<_JsonInOutNative, _JsonInOutDart>('folio_rust_analytics_sync_crypto_json');
    } catch (_) {}
  }

  /// Builds a deterministic three-layer Knowledge Graph in Rust.
  Map<String, dynamic>? buildKnowledgeGraphJson(Map<String, dynamic> request) {
    final fn = _buildKnowledgeGraphJson;
    if (fn == null) return null;
    final decoded = _callJsonInOut(fn, jsonEncode(request));
    return decoded as Map<String, dynamic>;
  }

  /// Invokes Rust RFC-7748 X25519 + RFC-8439 ChaCha20-Poly1305 sync crypto.
  Map<String, dynamic>? syncCryptoJson(Map<String, dynamic> request) {
    final fn = _syncCryptoJson;
    if (fn == null) return null;
    final decoded = _callJsonInOut(fn, jsonEncode(request));
    return decoded as Map<String, dynamic>;
  }

  /// Computes an uncapped two-level (paragraph + word) Myers document diff.
  Map<String, dynamic> computeDocumentDiffJson(Map<String, dynamic> request) {
    final decoded = _callJsonInOut(_diffJson, jsonEncode(request));
    return decoded as Map<String, dynamic>;
  }

  /// Runs parallel Tier 2 (exact normalized text) and Tier 3 (MinHash + LSH + Jaccard/Containment).
  Map<String, dynamic> analyzeLexicalDuplicatesJson(Map<String, dynamic> request) {
    final decoded = _callJsonInOut(_lexicalDupJson, jsonEncode(request));
    return decoded as Map<String, dynamic>;
  }

  /// Runs parallel Tier 4 SIMD semantic document-centroid clustering.
  List<Map<String, dynamic>> analyzeSemanticDuplicates({required Map<String, dynamic> meta, required Uint8List vectorBlob}) {
    final metaBytes = utf8.encode(jsonEncode(meta));
    final metaPtr = calloc<Uint8>(metaBytes.isEmpty ? 1 : metaBytes.length);
    final blobPtr = vectorBlob.isEmpty ? nullptr : calloc<Uint8>(vectorBlob.length);
    try {
      if (metaBytes.isNotEmpty) {
        metaPtr.asTypedList(metaBytes.length).setAll(0, metaBytes);
      }
      if (vectorBlob.isNotEmpty) {
        blobPtr.asTypedList(vectorBlob.length).setAll(0, vectorBlob);
      }
      final jsonStr = _engine.consumeJsonBuffer(
        (outBuf) => _semanticDupJson(metaPtr, metaBytes.length, blobPtr, vectorBlob.length, outBuf),
      );
      final list = jsonDecode(jsonStr) as List<dynamic>;
      return [for (final item in list) item as Map<String, dynamic>];
    } finally {
      calloc.free(metaPtr);
      if (blobPtr != nullptr) {
        calloc.free(blobPtr);
      }
    }
  }

  /// Validates a `.folioindex.zip` archive without extracting bulk entries and reads `manifest.json`.
  RustBundleInspectResult inspectIndexBundle(String zipPath, {int maxArchiveBytes = 512 * 1024 * 1024}) {
    final pathBytes = utf8.encode(zipPath);
    final pathPtr = calloc<Uint8>(pathBytes.isEmpty ? 1 : pathBytes.length);
    try {
      if (pathBytes.isNotEmpty) {
        pathPtr.asTypedList(pathBytes.length).setAll(0, pathBytes);
      }
      final jsonStr = _engine.consumeJsonBuffer((outBuf) => _inspectBundleJson(pathPtr, pathBytes.length, maxArchiveBytes, outBuf));
      final map = jsonDecode(jsonStr) as Map<String, dynamic>;
      return RustBundleInspectResult(
        archiveSizeBytes: (map['archiveSizeBytes'] as num).toInt(),
        manifestJson: map['manifestJson'] as String,
      );
    } finally {
      calloc.free(pathPtr);
    }
  }

  /// Validates and streams the 4 allowed entries of `.folioindex.zip` into [destDir].
  void extractIndexBundle({
    required String zipPath,
    required String destDir,
    int maxArchiveBytes = 512 * 1024 * 1024,
    int maxUncompressedBytes = 2 * 1024 * 1024 * 1024,
  }) {
    final zipBytes = utf8.encode(zipPath);
    final destBytes = utf8.encode(destDir);
    final zipPtr = calloc<Uint8>(zipBytes.isEmpty ? 1 : zipBytes.length);
    final destPtr = calloc<Uint8>(destBytes.isEmpty ? 1 : destBytes.length);
    try {
      if (zipBytes.isNotEmpty) {
        zipPtr.asTypedList(zipBytes.length).setAll(0, zipBytes);
      }
      if (destBytes.isNotEmpty) {
        destPtr.asTypedList(destBytes.length).setAll(0, destBytes);
      }
      final code = _extractBundle(zipPtr, zipBytes.length, destPtr, destBytes.length, maxArchiveBytes, maxUncompressedBytes);
      _engine.throwIfError(code);
    } finally {
      calloc.free(zipPtr);
      calloc.free(destPtr);
    }
  }

  /// Streams the 4 staged `.folioindex.zip` files into [destZipPath].
  void packIndexBundle({required String stagingDir, required String destZipPath}) {
    final stageBytes = utf8.encode(stagingDir);
    final destBytes = utf8.encode(destZipPath);
    final stagePtr = calloc<Uint8>(stageBytes.isEmpty ? 1 : stageBytes.length);
    final destPtr = calloc<Uint8>(destBytes.isEmpty ? 1 : destBytes.length);
    try {
      if (stageBytes.isNotEmpty) {
        stagePtr.asTypedList(stageBytes.length).setAll(0, stageBytes);
      }
      if (destBytes.isNotEmpty) {
        destPtr.asTypedList(destBytes.length).setAll(0, destBytes);
      }
      final code = _packBundle(stagePtr, stageBytes.length, destPtr, destBytes.length);
      _engine.throwIfError(code);
    } finally {
      calloc.free(stagePtr);
      calloc.free(destPtr);
    }
  }

  /// Verifies local native files in parallel (existence, byte size, streaming SHA-256).
  RustBundleVerifyResult verifyBundleFiles(List<Map<String, dynamic>> items) {
    final map = _callJsonInOut(_verifyBundleFilesJson, jsonEncode(items)) as Map<String, dynamic>;
    return RustBundleVerifyResult(
      missingPaths: [for (final s in (map['missingPaths'] as List<dynamic>? ?? const [])) s as String],
      mismatchedPaths: [for (final s in (map['mismatchedPaths'] as List<dynamic>? ?? const [])) s as String],
      matchedPaths: [for (final s in (map['matchedPaths'] as List<dynamic>? ?? const [])) s as String],
    );
  }

  /// Linear-time DFA secret redaction (`SecretRedactor`).
  String redactSecrets(String input) {
    if (input.isEmpty) return '';
    final inBytes = utf8.encode(input);
    final inPtr = calloc<Uint8>(inBytes.length);
    try {
      inPtr.asTypedList(inBytes.length).setAll(0, inBytes);
      return _engine.consumeJsonBuffer((outBuf) => _redactSecrets(inPtr, inBytes.length, outBuf));
    } finally {
      calloc.free(inPtr);
    }
  }

  dynamic _callJsonInOut(_JsonInOutDart fn, String jsonStr) {
    final reqBytes = utf8.encode(jsonStr);
    final reqPtr = calloc<Uint8>(reqBytes.isEmpty ? 1 : reqBytes.length);
    try {
      if (reqBytes.isNotEmpty) {
        reqPtr.asTypedList(reqBytes.length).setAll(0, reqBytes);
      }
      final outJson = _engine.consumeJsonBuffer((outBuf) => fn(reqPtr, reqBytes.length, outBuf));
      return jsonDecode(outJson);
    } finally {
      calloc.free(reqPtr);
    }
  }
}
