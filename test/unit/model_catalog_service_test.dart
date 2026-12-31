import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/search/entities/search_mode.dart';
import 'package:folio_agent/services/models/model_catalog_service.dart';
import 'package:path/path.dart' as p;

class _FakeHttpAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;
  int requestCount = 0;

  _FakeHttpAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<List<int>>? requestStream, Future<void>? cancelFuture) {
    requestCount++;
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  group('ModelCatalogService (remote refresh, disk cache, offline fallback)', () {
    late Directory tempRoot;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('folio_catalog_test_');
    });

    tearDown(() async {
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test('catalog/models_catalog.json parses cleanly and stays in sync with built-in registry', () async {
      final manifestFile = File('catalog/models_catalog.json');
      expect(await manifestFile.exists(), isTrue, reason: 'Hosted catalog/models_catalog.json must exist');

      final raw = await manifestFile.readAsString();
      final parsed = ModelCatalogService.parseManifestJson(raw, minCatalogVersion: ModelCatalogService.builtInCatalogVersion);
      expect(parsed, isNotNull);

      final parsedById = {for (final entry in parsed!) entry.id: entry};
      for (final builtIn in ModelCatalogRegistry.allEntries) {
        final hosted = parsedById[builtIn.id];
        expect(hosted, isNotNull, reason: 'Missing built-in model "${builtIn.id}" in catalog/models_catalog.json');
        expect(
          builtIn.hasSameDownloadSpec(hosted!),
          isTrue,
          reason: 'Download spec mismatch between built-in and catalog/models_catalog.json for "${builtIn.id}"',
        );
      }
    });

    test('ensureLoaded makes zero network requests and serves built-in catalog offline', () async {
      final adapter = _FakeHttpAdapter((_) async => throw StateError('Network must not be called on offline load'));
      final service = ModelCatalogService(storageRootProvider: () async => tempRoot, dioFactory: () => Dio()..httpClientAdapter = adapter);
      addTearDown(service.dispose);

      await service.ensureLoaded();
      expect(adapter.requestCount, 0);
      expect(service.allEntries.length, ModelCatalogRegistry.allEntries.length);
      expect(service.findById(OcriaNanoCatalog.coreId), isNotNull);
    });

    test('refreshFromRemote overrides broken URL/SHA-256, persists cache, and reloads offline', () async {
      final updatedCore = ModelCatalogEntry(
        id: OcriaNanoCatalog.coreId,
        name: 'OCRia-nano 1.5.2 — Core',
        description: 'Updated OCRia-nano bundle.',
        role: ModelRole.ocr,
        format: ModelFormat.onnx,
        architecture: 'ocria-nano-1.5-core',
        quantization: 'INT8 ONNX',
        license: OcriaNanoCatalog.licenseName,
        languagesSummary: 'Latin + RTL',
        sizeBytes: 123456,
        estimatedRamBytes: 160 * 1024 * 1024,
        maxSequenceLength: 0,
        recommendedProfile: SearchPerformanceProfile.balanced,
        downloadUrl: 'https://huggingface.co/llamaindex/OCRia-nano/resolve/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa/config.json',
        bundleFiles: const [
          ModelBundleFile(
            relativePath: 'det.onnx',
            downloadUrl: 'https://huggingface.co/llamaindex/OCRia-nano/resolve/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa/det.onnx',
            sizeBytes: 999,
            expectedSha256: 'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff',
          ),
        ],
      );
      final brandNewEntry = const ModelCatalogEntry(
        id: 'gguf-new-model-2026',
        name: 'New Model 2026',
        description: 'Added remotely without an app update.',
        role: ModelRole.chatLlm,
        format: ModelFormat.gguf,
        architecture: 'qwen3',
        quantization: 'Q4_K_M',
        license: 'Apache-2.0',
        languagesSummary: 'Multilingual',
        sizeBytes: 1000000,
        estimatedRamBytes: 2000000,
        maxSequenceLength: 32768,
        recommendedProfile: SearchPerformanceProfile.fast,
        downloadUrl: 'https://huggingface.co/example/new-model/resolve/abc123/model.gguf',
      );

      final manifestJson = ModelCatalogService.encodeManifestJson([
        updatedCore,
        brandNewEntry,
      ], catalogVersion: ModelCatalogService.builtInCatalogVersion + 1);

      final adapter = _FakeHttpAdapter(
        (_) async => ResponseBody.fromString(
          manifestJson,
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        ),
      );
      final service = ModelCatalogService(storageRootProvider: () async => tempRoot, dioFactory: () => Dio()..httpClientAdapter = adapter);
      addTearDown(service.dispose);

      final result = await service.refreshFromRemote(force: true);
      expect(result.succeeded, isTrue);
      expect(result.updatedCount, 2);
      expect(adapter.requestCount, 1);

      final resolvedCore = service.findById(OcriaNanoCatalog.coreId)!;
      expect(resolvedCore.bundleFiles!.single.expectedSha256, 'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff');
      expect(service.findById('gguf-new-model-2026'), isNotNull);

      // Verify cache was persisted on disk and a brand-new instance loads it with 0 network calls.
      final cacheFile = File(p.join(tempRoot.path, 'models', ModelCatalogService.cacheFileName));
      expect(await cacheFile.exists(), isTrue);

      final offlineAdapter = _FakeHttpAdapter((_) async => throw StateError('No network expected'));
      final offlineService = ModelCatalogService(
        storageRootProvider: () async => tempRoot,
        dioFactory: () => Dio()..httpClientAdapter = offlineAdapter,
      );
      addTearDown(offlineService.dispose);

      await offlineService.ensureLoaded();
      expect(offlineAdapter.requestCount, 0);
      expect(
        offlineService.findById(OcriaNanoCatalog.coreId)!.bundleFiles!.single.expectedSha256,
        'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff',
      );
      expect(offlineService.findById('gguf-new-model-2026'), isNotNull);
    });

    test('rejects stale catalogVersion, invalid schema, and non-HTTPS URLs safely', () async {
      // Older catalogVersion must be rejected.
      final olderManifest = ModelCatalogService.encodeManifestJson(
        ModelCatalogRegistry.allEntries,
        catalogVersion: ModelCatalogService.builtInCatalogVersion - 1,
      );
      expect(ModelCatalogService.parseManifestJson(olderManifest, minCatalogVersion: ModelCatalogService.builtInCatalogVersion), isNull);

      // Non-HTTPS URL must be rejected.
      final insecureManifest = jsonEncode({
        'schemaVersion': 1,
        'catalogVersion': ModelCatalogService.builtInCatalogVersion + 5,
        'entries': [
          {
            'id': 'insecure-model',
            'name': 'Insecure',
            'description': 'Bad URL',
            'role': 'chatLlm',
            'format': 'gguf',
            'downloadUrl': 'http://example.com/model.gguf',
          },
        ],
      });
      expect(ModelCatalogService.parseManifestJson(insecureManifest, minCatalogVersion: ModelCatalogService.builtInCatalogVersion), isNull);
    });
  });
}
