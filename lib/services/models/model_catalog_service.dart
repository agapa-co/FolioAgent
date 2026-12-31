import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:folio_agent/client/dio_client.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:path/path.dart' as p;

/// Outcome of a user-triggered or download-triggered remote catalog refresh.
class ModelCatalogRefreshResult {
  final bool succeeded;
  final bool fromCacheOrSkipped;
  final int entryCount;
  final int updatedCount;
  final String? errorMessage;

  const ModelCatalogRefreshResult({
    required this.succeeded,
    this.fromCacheOrSkipped = false,
    this.entryCount = 0,
    this.updatedCount = 0,
    this.errorMessage,
  });
}

/// Manages FolioAgent's predefined model catalog with:
/// 1. Built-in compiled entries as the 100% offline baseline.
/// 2. Local disk cache (`<storageRoot>/models/model_catalog_cache.json`) loaded
/// offline without initiating any network traffic.
/// 3. Opt-in / download-triggered remote manifest refresh from GitHub so broken
/// URLs, updated commit pins, SHA-256 hashes, or new curated models can be
/// fixed immediately without requiring an app update.
class ModelCatalogService {
  /// Default hosted catalog manifest in the FolioAgent repository.
  static const String defaultManifestUrl = 'https://raw.githubusercontent.com/agapa-co/FolioAgent/main/catalog/models_catalog.json';

  static const int supportedSchemaVersion = 1;

  /// Monotonic version of the built-in compiled catalog. Any cached or remote
  /// manifest with a lower `catalogVersion` is ignored so an older cache never
  /// shadows a newer app release.
  static const int builtInCatalogVersion = 3;

  static const String cacheFileName = 'model_catalog_cache.json';

  final Future<Directory> Function() _storageRootProvider;
  final String _manifestUrl;
  final Dio Function()? _dioFactory;
  final Duration _refreshTtl;
  final DateTime Function() _nowProvider;

  final StreamController<List<ModelCatalogEntry>> _controller = StreamController<List<ModelCatalogEntry>>.broadcast();
  List<ModelCatalogEntry> _entries = List<ModelCatalogEntry>.unmodifiable(ModelCatalogRegistry.allEntries);
  bool _cacheLoaded = false;
  DateTime? _lastRefreshAt;
  Future<ModelCatalogRefreshResult>? _inFlightRefresh;
  bool _disposed = false;

  ModelCatalogService({
    required Future<Directory> Function() storageRootProvider,
    String manifestUrl = defaultManifestUrl,
    Dio Function()? dioFactory,
    Duration refreshTtl = const Duration(minutes: 15),
    DateTime Function()? nowProvider,
  }) : _storageRootProvider = storageRootProvider,
       _manifestUrl = manifestUrl,
       _dioFactory = dioFactory,
       _refreshTtl = refreshTtl,
       _nowProvider = nowProvider ?? DateTime.now;

  /// Current merged catalog entries (built-in + persisted/remote overrides).
  List<ModelCatalogEntry> get allEntries => _entries;

  /// Reactive stream emitted whenever the catalog updates from disk cache or remote.
  Stream<List<ModelCatalogEntry>> get catalogStream => _controller.stream;

  /// All curated entries for [role] matching `ModelCatalogRegistry.forRole` semantics
  /// (Tesseract packs for `ModelRole.ocr`; use [neuralOcrEntries] for OCRia-nano).
  List<ModelCatalogEntry> forRole(ModelRole role) => switch (role) {
    ModelRole.embedding || ModelRole.reranker => [
      for (final entry in _entries)
        if (entry.role == role) entry,
    ],
    ModelRole.chatLlm => [
      for (final entry in _entries)
        if (entry.role == ModelRole.chatLlm) entry,
    ],
    ModelRole.ocr => tesseractOcrEntries,
    ModelRole.speechToText => [
      for (final entry in _entries)
        if (entry.role == ModelRole.speechToText) entry,
    ],
  };

  /// Multi-file ONNX neural OCR bundles (e.g. `OCRia-nano`).
  List<ModelCatalogEntry> get neuralOcrEntries => [
    for (final entry in _entries)
      if (entry.role == ModelRole.ocr && entry.format == ModelFormat.onnx && entry.isMultiFileBundle) entry,
  ];

  /// Vision-language GGUF OCR bundles (e.g. `PaddleOCR-VL-1.8-GGUF`).
  List<ModelCatalogEntry> get vlmOcrEntries => [
    for (final entry in _entries)
      if (entry.role == ModelRole.ocr && entry.format == ModelFormat.gguf) entry,
  ];

  /// Single-file Tesseract `.traineddata` OCR language packs.
  List<ModelCatalogEntry> get tesseractOcrEntries => [
    for (final entry in _entries)
      if (entry.role == ModelRole.ocr && entry.format == ModelFormat.traineddata) entry,
  ];

  /// Looks up a catalog entry by [id] in the live merged catalog.
  ModelCatalogEntry? findById(String id) {
    for (final entry in _entries) {
      if (entry.id == id) return entry;
    }
    return null;
  }

  /// Loads any previously cached remote catalog from local disk without making
  /// any network calls. Safe to call repeatedly.
  Future<void> ensureLoaded() async {
    if (_cacheLoaded || _disposed) return;
    _cacheLoaded = true;
    try {
      final cacheFile = await _resolveCacheFile(createDir: false);
      if (!await cacheFile.exists()) return;
      final raw = await cacheFile.readAsString();
      final parsed = parseManifestJson(raw, minCatalogVersion: builtInCatalogVersion);
      if (parsed == null || parsed.isEmpty) return;
      final merged = mergeCatalogEntries(ModelCatalogRegistry.allEntries, parsed);
      _applyEntries(merged);
    } catch (e) {
      Log.w('Could not read local model catalog cache: $e');
    }
  }

  /// Fetches the hosted `models_catalog.json` manifest, validates every entry,
  /// merges overrides onto the built-in catalog, and persists it locally.
  ///
  /// Only invoked on explicit user action ("Refresh catalog") or during a
  /// user-triggered model download. Never throws on network errors.
  Future<ModelCatalogRefreshResult> refreshFromRemote({bool force = false}) async {
    if (_disposed) {
      return const ModelCatalogRefreshResult(succeeded: false, errorMessage: 'Catalog service disposed.');
    }
    await ensureLoaded();

    final now = _nowProvider().toUtc();
    if (!force && _lastRefreshAt != null && now.difference(_lastRefreshAt!) < _refreshTtl) {
      return ModelCatalogRefreshResult(succeeded: true, fromCacheOrSkipped: true, entryCount: _entries.length);
    }

    if (!force && _inFlightRefresh != null) {
      return _inFlightRefresh!;
    }

    final future = _performRemoteRefresh();
    _inFlightRefresh = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlightRefresh, future)) {
        _inFlightRefresh = null;
      }
    }
  }

  /// Resolves the freshest definition for [entry] before or during a user-triggered
  /// download. Silently falls back to the local/built-in definition if offline.
  Future<ModelCatalogEntry> resolveLatestEntry(ModelCatalogEntry entry, {bool forceRefresh = false}) async {
    await ensureLoaded();
    await refreshFromRemote(force: forceRefresh);
    return findById(entry.id) ?? entry;
  }

  Future<ModelCatalogRefreshResult> _performRemoteRefresh() async {
    final dio =
        _dioFactory?.call() ?? DioClient.createDio(connectTimeout: const Duration(seconds: 6), receiveTimeout: const Duration(seconds: 12));
    try {
      final response = await dio.get<String>(
        _manifestUrl,
        options: Options(
          responseType: ResponseType.plain,
          headers: const {'Accept': 'application/json', 'Cache-Control': 'no-cache'},
          validateStatus: (status) => status != null && status >= 200 && status < 300,
        ),
      );
      final body = response.data;
      if (body == null || body.trim().isEmpty) {
        return const ModelCatalogRefreshResult(succeeded: false, errorMessage: 'Remote catalog response was empty.');
      }

      final parsed = parseManifestJson(body, minCatalogVersion: builtInCatalogVersion);
      if (parsed == null || parsed.isEmpty) {
        return const ModelCatalogRefreshResult(
          succeeded: false,
          errorMessage: 'Remote catalog was incompatible or older than this app version.',
        );
      }

      final previousById = {for (final e in _entries) e.id: e};
      final merged = mergeCatalogEntries(ModelCatalogRegistry.allEntries, parsed);
      var updatedCount = 0;
      for (final entry in merged) {
        final prev = previousById[entry.id];
        if (prev == null || !prev.hasSameDownloadSpec(entry) || prev.sizeBytes != entry.sizeBytes) {
          updatedCount++;
        }
      }

      _applyEntries(merged);
      _lastRefreshAt = _nowProvider().toUtc();
      await _persistCache(body);

      return ModelCatalogRefreshResult(succeeded: true, entryCount: merged.length, updatedCount: updatedCount);
    } on DioException catch (e) {
      final msg = e.message ?? 'Could not reach remote model catalog.';
      Log.d('Remote model catalog refresh skipped/failed: $msg');
      return ModelCatalogRefreshResult(succeeded: false, errorMessage: msg);
    } catch (e) {
      Log.w('Unexpected error refreshing remote model catalog: $e');
      return ModelCatalogRefreshResult(succeeded: false, errorMessage: '$e');
    }
  }

  Future<File> _resolveCacheFile({required bool createDir}) async {
    final root = await _storageRootProvider();
    final dir = Directory(p.join(root.path, 'models'));
    if (createDir && !await dir.exists()) {
      await dir.create(recursive: true);
    }
    return File(p.join(dir.path, cacheFileName));
  }

  Future<void> _persistCache(String rawJson) async {
    try {
      final cacheFile = await _resolveCacheFile(createDir: true);
      final tmpFile = File('${cacheFile.path}.tmp');
      await tmpFile.writeAsString(rawJson, flush: true);
      if (await cacheFile.exists()) {
        await cacheFile.delete();
      }
      await tmpFile.rename(cacheFile.path);
    } catch (e) {
      Log.w('Could not persist model catalog cache: $e');
    }
  }

  void _applyEntries(List<ModelCatalogEntry> entries) {
    if (_disposed) return;
    _entries = List<ModelCatalogEntry>.unmodifiable(entries);
    if (!_controller.isClosed) {
      _controller.add(_entries);
    }
  }

  /// Parses and strictly validates a `models_catalog.json` document.
  ///
  /// Returns `null` if the JSON is malformed, uses an unsupported schema version,
  /// has a `catalogVersion` lower than [minCatalogVersion], or contains no valid entries.
  static List<ModelCatalogEntry>? parseManifestJson(String rawJson, {int? minCatalogVersion}) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map) return null;

      final schemaVersion = (decoded['schemaVersion'] as num?)?.toInt();
      if (schemaVersion != supportedSchemaVersion) return null;

      final catalogVersion = (decoded['catalogVersion'] as num?)?.toInt() ?? 0;
      if (minCatalogVersion != null && catalogVersion < minCatalogVersion) {
        return null;
      }

      final rawEntries = decoded['entries'];
      if (rawEntries is! List || rawEntries.isEmpty) return null;

      final parsed = <ModelCatalogEntry>[];
      final seenIds = <String>{};
      for (final item in rawEntries) {
        final entry = ModelCatalogEntry.fromJson(item);
        if (entry == null) continue;
        if (seenIds.add(entry.id)) {
          parsed.add(entry);
        }
      }
      return parsed.isEmpty ? null : parsed;
    } catch (_) {
      return null;
    }
  }

  /// Merges [remote] overrides onto [builtIn] entries by `id`, preserving built-in
  /// ordering and appending any new remote entries.
  static List<ModelCatalogEntry> mergeCatalogEntries(List<ModelCatalogEntry> builtIn, List<ModelCatalogEntry> remote) {
    final remoteById = {for (final entry in remote) entry.id: entry};
    final merged = <ModelCatalogEntry>[];
    final includedIds = <String>{};

    for (final entry in builtIn) {
      merged.add(remoteById[entry.id] ?? entry);
      includedIds.add(entry.id);
    }
    for (final entry in remote) {
      if (includedIds.add(entry.id)) {
        merged.add(entry);
      }
    }
    return merged;
  }

  /// Encodes [entries] into the canonical `models_catalog.json` manifest format.
  static String encodeManifestJson(List<ModelCatalogEntry> entries, {int catalogVersion = builtInCatalogVersion}) {
    const encoder = JsonEncoder.withIndent('  ');
    return encoder.convert({
      'schemaVersion': supportedSchemaVersion,
      'catalogVersion': catalogVersion,
      'entries': [for (final entry in entries) entry.toJson()],
    });
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _controller.close();
  }
}
