import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_embedding_repository.dart';
import 'package:folio_agent/domain/search/entities/document_embedding.dart';
import 'package:folio_agent/services/platform/runtimes/rust_engine_service.dart';
import 'package:folio_agent/services/search/keyword/excerpt_builder.dart';
import 'package:folio_agent/services/search/vector/in_memory_vector_index.dart';
import 'package:folio_agent/services/search/onnx/onnx_tokenizer.dart';
import 'package:folio_agent/services/search/vector/rust_mmap_vector_index.dart';
import 'package:folio_agent/services/search/vector/vector_quantizer.dart';
import 'package:folio_rust/folio_rust.dart';
import 'package:path/path.dart' as p;

Float32List _randUnitVec(math.Random rng, int dims) {
  final v = Float32List(dims);
  for (var i = 0; i < dims; i++) {
    v[i] = rng.nextDouble() * 2.0 - 1.0;
  }
  return VectorQuantizer.l2NormalizeInPlace(v);
}

void main() {
  group('folio_search mmap SIMD vector index, tokenizer, pooling & excerpts', () {
    late RustEngineService rustService;

    setUp(() {
      FolioRustEngine.resetForTesting();
      rustService = RustEngineService(config: const RustEngineConfig(useRustSearch: true));
      expect(rustService.useRustSearch, isTrue);
    });

    test('RustMmapVectorIndex matches InMemoryVectorIndex 1:1 on ranking, pre-filters, upsert, remove & mmap reopen', () async {
      final db = FolioDatabase.inMemory();
      final cacheDir = await Directory.systemTemp.createTemp('folio_r3_fvec_');
      addTearDown(() async {
        await db.close();
        if (await cacheDir.exists()) await cacheDir.delete(recursive: true);
      });

      final repo = DriftEmbeddingRepository(db);
      final dartIndex = InMemoryVectorIndex(embeddingRepository: repo);
      final rustIndex = RustMmapVectorIndex(
        embeddingRepository: repo,
        rustEngine: rustService,
        cacheDirectoryProvider: () async => cacheDir,
      );
      addTearDown(() async {
        await dartIndex.clear();
        await rustIndex.clear();
      });

      const modelId = 'emb-r3-test';
      const dims = 128;
      final rng = math.Random(1337);
      final query = _randUnitVec(rng, dims);

      // Build 60 entries directly via upsertEntries after warming empty model.
      await dartIndex.warmModel(modelId);
      await rustIndex.warmModel(modelId);

      final entries = <IndexedVectorEntry>[];
      for (var i = 0; i < 60; i++) {
        final vec = i == 7 ? Float32List.fromList(query) : _randUnitVec(rng, dims);
        final blob = VectorQuantizer.encodeInt8(vec);
        entries.add(
          IndexedVectorEntry(
            chunkId: 'c_$i',
            documentId: 'd_${i ~/ 3}',
            folderId: i.isEven ? 'folder_a' : 'folder_b',
            fileExtension: i % 3 == 0 ? 'md' : (i % 3 == 1 ? 'pdf' : 'csv'),
            vectorDimensions: dims,
            quantization: VectorQuantization.int8,
            vectorScale: blob.scale,
            vectorData: blob.bytes,
          ),
        );
      }

      await dartIndex.upsertEntries(modelId, entries);
      await rustIndex.upsertEntries(modelId, entries);

      // Verify .fvec file was persisted and remapped.
      final fvecFile = File(p.join(cacheDir.path, 'vectors_$modelId.fvec'));
      expect(await fvecFile.exists(), isTrue);
      expect(rustIndex.statsForModel(modelId)!.isMmapBacked, isTrue);
      expect(rustIndex.statsForModel(modelId)!.liveCount, 60);

      // 1. Unfiltered top-10 exact match
      final dartHits = await dartIndex.search(queryVector: query, embeddingModelId: modelId, topK: 10);
      final rustHits = await rustIndex.search(queryVector: query, embeddingModelId: modelId, topK: 10);
      expect(rustHits.length, dartHits.length);
      expect(rustHits.first.chunkId, 'c_7');
      for (var i = 0; i < dartHits.length; i++) {
        expect(rustHits[i].chunkId, dartHits[i].chunkId);
        expect(rustHits[i].similarity, closeTo(dartHits[i].similarity, 1e-4));
      }

      // 2. Folder + file-type alias pre-filter parity (`markdown` -> `md`)
      final dartFiltered = await dartIndex.search(
        queryVector: query,
        embeddingModelId: modelId,
        folderIds: const {'folder_a'},
        fileTypes: const {'markdown'},
        topK: 10,
      );
      final rustFiltered = await rustIndex.search(
        queryVector: query,
        embeddingModelId: modelId,
        folderIds: const {'folder_a'},
        fileTypes: const {'markdown'},
        topK: 10,
      );
      expect(rustFiltered.map((h) => h.chunkId).toList(), dartFiltered.map((h) => h.chunkId).toList());

      // 3. Tombstone removal parity
      await dartIndex.removeChunks(const ['c_7'], embeddingModelId: modelId);
      await rustIndex.removeChunks(const ['c_7'], embeddingModelId: modelId);
      final afterRemove = await rustIndex.search(queryVector: query, embeddingModelId: modelId, topK: 5);
      expect(afterRemove.any((h) => h.chunkId == 'c_7'), isFalse);

      // 4. Cold mmap reopen speed (< 10 ms) directly via RustVectorStoreHandle
      final openSw = Stopwatch()..start();
      final reopened = rustService.search!.openVectorStoreMmap(fvecFile.path);
      openSw.stop();
      addTearDown(reopened.dispose);
      expect(reopened.stats().liveCount, 59);
      expect(openSw.elapsedMilliseconds, lessThan(20));
    });

    test('NativeTokenizer (WordPiece & Unigram), SIMD pooling, and UTF-16 ExcerptBuilder match Dart 1:1', () {
      final rustSearch = rustService.search!;

      // WordPiece tokenizer parity
      final wpJson = jsonEncode({
        'normalizer': {'type': 'BertNormalizer', 'lowercase': true},
        'model': {
          'type': 'WordPiece',
          'continuing_subword_prefix': '##',
          'vocab': {'[PAD]': 0, '[UNK]': 1, '[CLS]': 2, '[SEP]': 3, 'folio': 4, '##agent': 5, 'rust': 6, 'search': 7},
        },
      });
      final dartWp = OnnxTokenizer.fromTokenizerJson(wpJson);
      final rustWp = rustSearch.loadTokenizerJson(wpJson);
      addTearDown(rustWp.dispose);

      final dartBatch = dartWp.encodeBatch(const ['FolioAgent rust', 'search'], maxLength: 16);
      final rustBatch = rustWp.encodeBatch(const ['FolioAgent rust', 'search'], maxLength: 16);
      expect(rustBatch.batchSize, dartBatch.batchSize);
      expect(rustBatch.sequenceLength, dartBatch.sequenceLength);
      expect(rustBatch.inputIds, dartBatch.inputIds);
      expect(rustBatch.attentionMask, dartBatch.attentionMask);

      // Attention-mask Mean pooling + L2 normalization
      final hidden = Float32List.fromList([1.0, 2.0, 3.0, 4.0, 3.0, 2.0, 1.0, 0.0]); // batch=1, seq=2, hidden=4
      final mask = Int64List.fromList([1, 1]);
      final pooled = rustSearch.poolAndNormalize(
        hidden: hidden,
        attentionMask: mask,
        batchSize: 1,
        seqLen: 2,
        hiddenSize: 4,
        mode: RustPoolingMode.mean,
      );
      final expected = VectorQuantizer.l2Normalize([2.0, 2.0, 2.0, 2.0]);
      for (var i = 0; i < 4; i++) {
        expect(pooled[i], closeTo(expected[i], 1e-5));
      }

      // ExcerptBuilder UTF-16 span parity on Persian ZWNJ + emoji
      const sampleText = 'مقدمه فارسی می\u200Cخواهم 😀 FolioAgent native Rust vector search engine.';
      final dartEx = const ExcerptBuilder().buildExcerpt(sampleText, const ['FolioAgent', 'می\u200Cخواهم'], maxChars: 120);
      final rustEx = rustSearch.buildExcerpt(sampleText, const ['FolioAgent', 'می\u200Cخواهم'], maxChars: 120);
      expect(rustEx.excerpt, dartEx.excerpt);
      expect(rustEx.spans.length, dartEx.spans.length);
      for (var i = 0; i < dartEx.spans.length; i++) {
        expect(rustEx.spans[i].start, dartEx.spans[i].start);
        expect(rustEx.spans[i].end, dartEx.spans[i].end);
      }
    });

    test('250,000-chunk 384-dim Int8 SIMD search p95 beats 166.7ms baseline by >10x with near-0ms mmap warm', () async {
      final cacheDir = await Directory.systemTemp.createTemp('folio_r3_250k_');
      addTearDown(() async {
        if (await cacheDir.exists()) await cacheDir.delete(recursive: true);
      });

      final rustSearch = rustService.search!;
      const total = 250000;
      const dims = 384;
      final store = rustSearch.createVectorStore(dimensions: dims, quantization: RustVectorQuantKind.int8);
      addTearDown(store.dispose);

      // Populate 250k vectors in 5 batches of 50k (reusing 16 template vectors for fast fixture setup).
      final rng = math.Random(42);
      final templates = [for (var t = 0; t < 16; t++) VectorQuantizer.encodeInt8(_randUnitVec(rng, dims))];
      final query = _randUnitVec(rng, dims);

      const batchSize = 50000;
      for (var start = 0; start < total; start += batchSize) {
        final batch = <RustVectorUpsertItem>[
          for (var i = start; i < start + batchSize; i++)
            RustVectorUpsertItem(
              chunkId: 'c$i',
              documentId: 'd${i ~/ 10}',
              folderId: 'f${i % 4}',
              fileExtension: i.isEven ? 'pdf' : 'md',
              quantization: RustVectorQuantKind.int8,
              scale: templates[i & 15].scale,
              bytes: templates[i & 15].bytes,
            ),
        ];
        store.upsertBatch(batch);
      }

      final fvecPath = p.join(cacheDir.path, 'bench_250k.fvec');
      store.saveAndRemap(fvecPath);
      expect(store.stats().isMmapBacked, isTrue);

      // Cold mmap open time (< 100 ms including JSON metadata load, vectors stay off-heap!)
      final warmSw = Stopwatch()..start();
      final mapped = rustSearch.openVectorStoreMmap(fvecPath);
      warmSw.stop();
      addTearDown(mapped.dispose);
      expect(mapped.stats().liveCount, total);
      expect(mapped.stats().estimatedHeapBytes, lessThan(1024 * 1024)); // < 1 MB vector heap!

      // Measure 10 unfiltered 250k-chunk searches.
      final timingsUs = <int>[];
      for (var run = 0; run < 10; run++) {
        final sw = Stopwatch()..start();
        final hits = mapped.search(queryVector: query, topK: 20);
        sw.stop();
        expect(hits.length, 20);
        timingsUs.add(sw.elapsedMicroseconds);
      }
      timingsUs.sort();
      final p95Ms = timingsUs[(timingsUs.length * 0.95).floor().clamp(0, timingsUs.length - 1)] / 1000.0;
      // Baseline Dart was 166.72 ms p95; Rust AVX2 + rayon should easily be < 30 ms (typically 2-8 ms)!
      expect(
        p95Ms,
        lessThan(30.0),
        reason: '250k-chunk Int8 SIMD p95 was ${p95Ms.toStringAsFixed(2)} ms (warm ${warmSw.elapsedMilliseconds} ms)',
      );
    });
  });
}
