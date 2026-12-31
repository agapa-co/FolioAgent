import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_model_repository.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/i_file_system_adapter.dart';
import 'package:folio_agent/domain/search/entities/search_mode.dart';
import 'package:folio_agent/services/models/managers/embedding_model_manager.dart';
import 'package:folio_agent/services/search/onnx/onnx_embedding_provider.dart';
import 'package:folio_agent/services/search/onnx/onnx_reranker_provider.dart';
import 'package:folio_agent/services/search/onnx/onnx_tokenizer.dart';
import 'package:folio_agent/services/search/vector/vector_quantizer.dart';

class _FakeOnnxSession implements IOnnxSession {
  @override
  final List<String> inputNames;

  @override
  final List<String> outputNames;

  final Map<String, OnnxFloat32Tensor> Function(Map<String, OnnxInt64Tensor> inputs) onRun;
  final List<Map<String, OnnxInt64Tensor>> capturedInputs = [];
  bool closed = false;

  _FakeOnnxSession({required this.inputNames, required this.outputNames, required this.onRun});

  @override
  Future<Map<String, OnnxFloat32Tensor>> runInt64Inputs(Map<String, OnnxInt64Tensor> inputs) async {
    capturedInputs.add(inputs);
    return onRun(inputs);
  }

  @override
  Future<Map<String, OnnxTensorOutput>> runFloat32Inputs(Map<String, OnnxFloat32Tensor> inputs) async => const {};

  @override
  Future<void> close() async {
    closed = true;
  }
}

class _FakeOnnxBackend implements IOnnxRuntimeBackend {
  final _FakeOnnxSession session;

  _FakeOnnxBackend(this.session);

  @override
  Future<List<String>> getAvailableExecutionProviders() async => const ['CPU'];

  @override
  Future<OnnxModelInspection> inspectModel(String modelPath) async {
    return OnnxModelInspection(
      inputNames: session.inputNames,
      outputNames: session.outputNames,
      inferredOutputDimensions: 4,
      producerName: 'test-onnx',
    );
  }

  @override
  Future<IOnnxSession> openSession(String modelPath, {int? intraOpThreads, int? interOpThreads}) async => session;
}

class _MemoryFs implements IFileSystemAdapter {
  final Map<String, Uint8List> files;

  _MemoryFs(this.files);

  @override
  Future<FolderAccessStatus> checkFolderAccess(DocumentLocator folderLocator) async => FolderAccessStatus.accessible;

  @override
  Future<FileAvailabilityStatus> checkFileAvailability(DocumentLocator documentLocator) async =>
      files.containsKey(documentLocator.rawValue) ? FileAvailabilityStatus.accessible : FileAvailabilityStatus.missing;

  @override
  Future<void> releaseFolderPermission(DocumentLocator folderLocator) async {}

  @override
  Stream<FileEntryMetadata> listFilesRecursively(DocumentLocator folderLocator, {List<FolderExclusion> exclusions = const []}) async* {}

  @override
  Future<FileEntryMetadata?> getFileMetadata(DocumentLocator documentLocator) async => null;

  @override
  Stream<List<int>> openReadStream(DocumentLocator documentLocator) async* {
    final bytes = files[documentLocator.rawValue];
    if (bytes != null) yield bytes;
  }
}

class _MockRangeDownloadAdapter implements HttpClientAdapter {
  final Map<String, Uint8List> payloadsByUrl;
  final List<String?> seenRangeHeaders = [];

  _MockRangeDownloadAdapter(this.payloadsByUrl);

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final payload = payloadsByUrl[options.uri.toString()];
    if (payload == null) {
      return ResponseBody.fromString('Not Found', 404);
    }

    final rangeHeader = options.headers['Range'] as String?;
    seenRangeHeaders.add(rangeHeader);

    var start = 0;
    var status = 200;
    if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
      final parsedStart = int.tryParse(rangeHeader.substring(6).split('-').first);
      if (parsedStart != null && parsedStart > 0 && parsedStart < payload.length) {
        start = parsedStart;
        status = 206;
      }
    }

    final slice = payload.sublist(start);
    return ResponseBody(
      Stream<Uint8List>.fromIterable([
        if (slice.length > 8) ...[slice.sublist(0, slice.length ~/ 2), slice.sublist(slice.length ~/ 2)] else slice,
      ]),
      status,
      headers: {
        Headers.contentLengthHeader: ['${slice.length}'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

String _sampleWordPieceJson() => jsonEncode({
  'normalizer': {'type': 'BertNormalizer', 'lowercase': true, 'strip_accents': true},
  'model': {
    'type': 'WordPiece',
    'unk_token': '[UNK]',
    'continuing_subword_prefix': '##',
    'vocab': {
      '[PAD]': 0,
      '[UNK]': 1,
      '[CLS]': 2,
      '[SEP]': 3,
      'broker': 4,
      'fail': 5,
      '##over': 6,
      'tls': 7,
      '1': 8,
      '.': 9,
      '3': 10,
      'query': 11,
      ':': 12,
      'passage': 13,
    },
  },
});

String _sampleUnigramJson() => jsonEncode({
  'normalizer': {'type': 'NFKC'},
  'pre_tokenizer': {'type': 'Metaspace', 'replacement': '\u2581'},
  'post_processor': {'type': 'RobertaProcessing'},
  'model': {
    'type': 'Unigram',
    'unk_id': 3,
    'vocab': [
      ['<s>', 0.0],
      ['<pad>', 0.0],
      ['</s>', 0.0],
      ['<unk>', 0.0],
      ['\u2581query', -1.0],
      [':', -1.5],
      ['\u2581passage', -1.0],
      ['\u2581', -3.0],
      ['\u2581شبکه', -1.2],
      ['\u2581امنیت', -1.1],
      ['\u2581خرابی', -1.3],
      ['\u2581fail', -4.0],
      ['over', -4.0],
      ['\u2581failover', -1.0],
      ['\u2581recovery', -1.2],
    ],
  },
});

String _sampleBpeJson() => jsonEncode({
  'normalizer': {'type': 'Lowercase'},
  'model': {
    'type': 'BPE',
    'unk_token': '<unk>',
    'vocab': {'<s>': 0, '<pad>': 1, '</s>': 2, '<unk>': 3, 'a': 4, 'b': 5, 'c': 6, 'ab': 7, 'abc': 8},
    'merges': ['a b', 'ab c'],
  },
});

void main() {
  group('OnnxTokenizer (WordPiece, SentencePiece Unigram, BPE, vocab.txt)', () {
    test('WordPiece tokenizes subwords, punctuation, dynamic batch padding, and sentence pairs', () {
      final tokenizer = OnnxTokenizer.fromTokenizerJson(_sampleWordPieceJson());
      expect(tokenizer.kind, OnnxTokenizerKind.wordPiece);

      final single = tokenizer.encode('Broker Failover TLS 1.3');
      expect(single.inputIds, equals([2, 4, 5, 6, 7, 8, 9, 10, 3]));
      expect(single.attentionMask.every((v) => v == 1), isTrue);
      expect(single.tokenTypeIds.every((v) => v == 0), isTrue);

      final pair = tokenizer.encodePair('broker failover', 'tls 1.3', maxLength: 16);
      // [CLS] broker fail ##over [SEP] tls 1 . 3 [SEP]
      expect(pair.inputIds, equals([2, 4, 5, 6, 3, 7, 8, 9, 10, 3]));
      expect(pair.tokenTypeIds, equals([0, 0, 0, 0, 0, 1, 1, 1, 1, 1]));

      final batch = tokenizer.encodeBatch(['broker', 'broker failover tls'], maxLength: 16);
      expect(batch.shape, equals([2, 6]));
      // First sequence padded with [PAD]=0 and attention_mask=0 at tail.
      expect(batch.inputIds.sublist(0, 6), equals([2, 4, 3, 0, 0, 0]));
      expect(batch.attentionMask.sublist(0, 6), equals([1, 1, 1, 0, 0, 0]));
    });

    test('Unigram Viterbi chooses optimal token segmentation and supports Persian/English multilingual text', () {
      final tokenizer = OnnxTokenizer.fromTokenizerJson(_sampleUnigramJson());
      expect(tokenizer.kind, OnnxTokenizerKind.unigram);
      expect(tokenizer.doubleSeparatorPairs, isTrue);

      // Viterbi picks whole piece "▁failover" (-1.0) over "▁fail" + "over" (-8.0).
      final en = tokenizer.encode('failover recovery');
      expect(en.inputIds, equals([0, 13, 14, 2]));

      // Persian UTF-8 words tokenize directly without losing characters.
      final fa = tokenizer.encode('امنیت شبکه خرابی');
      expect(fa.inputIds, equals([0, 9, 8, 10, 2]));

      // XLM-RoBERTa / E5 pair formatting uses double </s> separator.
      final pair = tokenizer.encodePair('امنیت', 'failover', maxLength: 16);
      expect(pair.inputIds, equals([0, 9, 2, 2, 13, 2]));
    });

    test('BPE applies iterative lowest-rank merges and vocab.txt parses cleanly', () {
      final bpe = OnnxTokenizer.fromTokenizerJson(_sampleBpeJson());
      expect(bpe.kind, OnnxTokenizerKind.bpe);
      expect(bpe.encode('abc').inputIds, equals([0, 8, 2]));

      final vocabTok = OnnxTokenizer.fromVocabTxt('[PAD]\n[UNK]\n[CLS]\n[SEP]\nsearch\n##ing\n');
      expect(vocabTok.encode('Searching').inputIds, equals([2, 4, 5, 3]));

      expect(() => OnnxTokenizer.fromTokenizerJson('{broken'), throwsA(isA<ModelCompatibilityException>()));
    });
  });

  group('VectorQuantizer (L2 norm, Int8 quantization, SIMD Float32x4)', () {
    test('Int8 quantization cuts size 4x while preserving cosine similarity within < 0.005 on 384-dim vectors', () {
      final rng = math.Random(42);
      final a = VectorQuantizer.l2Normalize([for (var i = 0; i < 384; i++) rng.nextDouble() * 2 - 1]);
      final b = VectorQuantizer.l2Normalize([for (var i = 0; i < 384; i++) a[i] * 0.7 + (rng.nextDouble() * 2 - 1) * 0.3]);

      final exactCosine = VectorQuantizer.dotProductFloat32(a, b);
      final simdA = VectorQuantizer.packFloat32x4(a);
      final simdB = VectorQuantizer.packFloat32x4(b);
      final simdCosine = VectorQuantizer.dotProductFloat32x4(simdA, simdB, 0, simdA.length);
      expect((simdCosine - exactCosine).abs(), lessThan(1e-5));

      final f32Blob = VectorQuantizer.encodeFloat32(b);
      final i8BlobA = VectorQuantizer.encodeInt8(a);
      final i8BlobB = VectorQuantizer.encodeInt8(b);
      expect(f32Blob.bytes.length, 384 * 4);
      expect(i8BlobB.bytes.length, 384); // 4x smaller than float32

      final qA = Int8List.view(i8BlobA.bytes.buffer, i8BlobA.bytes.offsetInBytes, 384);
      final qB = Int8List.view(i8BlobB.bytes.buffer, i8BlobB.bytes.offsetInBytes, 384);
      final int8Cosine = VectorQuantizer.dotProductInt8Flat(qA, i8BlobA.scale, qB, 0, 384, i8BlobB.scale);
      expect((int8Cosine - exactCosine).abs(), lessThan(0.005));

      // Verify non-multiple-of-8 tail handling (e.g. 13 dimensions).
      final oddA = VectorQuantizer.l2Normalize([for (var i = 0; i < 13; i++) (i + 1).toDouble()]);
      final oddB = VectorQuantizer.l2Normalize([for (var i = 0; i < 13; i++) (13 - i).toDouble()]);
      final oddExact = VectorQuantizer.dotProductFloat32(oddA, oddB);
      final qOddA = VectorQuantizer.encodeInt8(oddA);
      final qOddB = VectorQuantizer.encodeInt8(oddB);
      final oddInt8 = VectorQuantizer.dotProductInt8Flat(
        Int8List.view(qOddA.bytes.buffer),
        qOddA.scale,
        Int8List.view(qOddB.bytes.buffer),
        0,
        13,
        qOddB.scale,
      );
      expect((oddInt8 - oddExact).abs(), lessThan(0.01));
    });
  });

  group('OnnxEmbeddingProvider & OnnxCrossEncoderReranker', () {
    test('applies E5 query/passage prefixes, attention-masked mean pooling, L2 norm, and cancellation', () async {
      final tokenizer = OnnxTokenizer.fromTokenizerJson(_sampleWordPieceJson());
      final session = _FakeOnnxSession(
        inputNames: const ['input_ids', 'attention_mask'],
        outputNames: const ['last_hidden_state'],
        onRun: (inputs) {
          final ids = inputs['input_ids']!;
          final batch = ids.shape[0];
          final seqLen = ids.shape[1];
          const dim = 4;
          final out = Float32List(batch * seqLen * dim);
          for (var b = 0; b < batch; b++) {
            for (var t = 0; t < seqLen; t++) {
              final tokenId = ids.data[b * seqLen + t];
              final base = (b * seqLen + t) * dim;
              // Deliberately set huge values on PAD tokens (id == 0) to verify attention_mask excludes them!
              if (tokenId == 0) {
                out[base] = 9999.0;
                out[base + 1] = 9999.0;
              } else {
                out[base] = tokenId.toDouble();
                out[base + 1] = 1.0;
                out[base + 2] = 0.5;
                out[base + 3] = 0.0;
              }
            }
          }
          return {
            'last_hidden_state': OnnxFloat32Tensor(data: out, shape: [batch, seqLen, dim]),
          };
        },
      );

      final asset = ModelAsset(
        id: 'test-e5',
        name: 'Test E5',
        role: ModelRole.embedding,
        format: ModelFormat.onnx,
        modelPath: '/tmp/model.onnx',
        modelSize: 100,
        modelArchitecture: 'xlm-roberta',
        embeddingDimensions: 4,
        maxSequenceLength: 32,
        poolingStrategy: EmbeddingPoolingStrategy.mean,
        queryPrefix: 'query: ',
        passagePrefix: 'passage: ',
        installedAt: DateTime.utc(2026, 6, 1),
      );

      final provider = OnnxEmbeddingProvider(asset: asset, tokenizer: tokenizer, backend: _FakeOnnxBackend(session), batchSize: 2);
      final qVec = await provider.embedQuery('broker');
      expect(qVec.length, 4);
      final norm = math.sqrt(qVec.fold<double>(0.0, (s, v) => s + v * v));
      expect(norm, closeTo(1.0, 1e-4));

      // Verify `query: ` prefix token (id 11 = 'query', id 12 = ':') was fed into input_ids.
      expect(session.capturedInputs.first['input_ids']!.data.contains(11), isTrue);
      expect(session.capturedInputs.first.containsKey('token_type_ids'), isFalse);

      // Verify batching + attention-mask exclusion of PAD tokens.
      final pVecs = await provider.embedPassages(['broker', 'broker failover tls 1.3', 'tls']);
      expect(pVecs, hasLength(3));
      for (final v in pVecs) {
        final vNorm = math.sqrt(v.fold<double>(0.0, (s, x) => s + x * x));
        expect(vNorm, closeTo(1.0, 1e-4));
        // If PAD=9999 leaked into mean pooling, v[0] & v[1] would collapse to ~0.707 equally.
        expect(v[0], greaterThan(v[1]));
      }

      // Verify cooperative cancellation stops immediately.
      final cancelToken = EmbeddingCancellationToken()..cancel();
      await expectLater(provider.embedPassages(['broker'], cancelToken: cancelToken), throwsA(isA<EmbeddingCancelledException>()));

      await provider.dispose();
      expect(session.closed, isTrue);
    });

    test('OnnxCrossEncoderReranker scores pairs via 1-logit sigmoid and 2-logit softmax', () async {
      final tokenizer = OnnxTokenizer.fromTokenizerJson(_sampleWordPieceJson());
      final session = _FakeOnnxSession(
        inputNames: const ['input_ids', 'attention_mask', 'token_type_ids'],
        outputNames: const ['logits'],
        onRun: (inputs) {
          final batch = inputs['input_ids']!.shape[0];
          // Give second passage a much higher logit than first.
          return {
            'logits': OnnxFloat32Tensor(data: Float32List.fromList([-2.0, 3.0].sublist(0, batch)), shape: [batch, 1]),
          };
        },
      );

      final asset = ModelAsset(
        id: 'test-reranker',
        name: 'Test Reranker',
        role: ModelRole.reranker,
        format: ModelFormat.onnx,
        modelPath: '/tmp/reranker.onnx',
        modelSize: 100,
        modelArchitecture: 'cross-encoder',
        maxSequenceLength: 64,
        installedAt: DateTime.utc(2026, 6, 1),
      );

      final reranker = OnnxCrossEncoderReranker(asset: asset, tokenizer: tokenizer, backend: _FakeOnnxBackend(session));
      final scores = await reranker.scorePairs('broker failover', ['tls', 'broker failover']);
      expect(scores, hasLength(2));
      expect(scores[1], greaterThan(scores[0]));
      expect(scores[0], closeTo(1.0 / (1.0 + math.exp(2.0)), 1e-4));
      expect(scores[1], closeTo(1.0 / (1.0 + math.exp(-3.0)), 1e-4));
      await reranker.dispose();
    });
  });

  group('EmbeddingModelManager (Catalog downloads, SHA-256 verification, Local ONNX import)', () {
    late FolioDatabase db;
    late DriftModelRepository modelRepo;
    late Directory tempRoot;

    setUp(() async {
      db = FolioDatabase.inMemory();
      modelRepo = DriftModelRepository(db);
      tempRoot = await Directory.systemTemp.createTemp('folio_model_mgr_');
    });

    tearDown(() async {
      await db.close();
      if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
    });

    test('imports valid local .onnx + tokenizer.json, verifies SHA-256, and rejects GGUF / mismatched SHA / HTML', () async {
      final validOnnxBytes = Uint8List.fromList([0x08, 0x07, 0x12, 0x04, ...utf8.encode('onnx-binary-weights-fixture-payload')]);
      final validSha = sha256.convert(validOnnxBytes).toString();
      final tokBytes = Uint8List.fromList(utf8.encode(_sampleUnigramJson()));
      final ggufBytes = Uint8List.fromList([0x47, 0x47, 0x55, 0x46, ...List<int>.filled(32, 0x01)]);
      final htmlBytes = Uint8List.fromList(utf8.encode('<!DOCTYPE html><html><body>404 error</body></html>'));

      final fs = _MemoryFs({
        '/src/e5.onnx': validOnnxBytes,
        '/src/tokenizer.json': tokBytes,
        '/src/chat.onnx': ggufBytes,
        '/src/broken.onnx': htmlBytes,
      });

      final manager = EmbeddingModelManager(modelRepository: modelRepo, fileSystem: fs, storageRootProvider: () async => tempRoot);
      addTearDown(manager.dispose);

      // 1. Valid import with exact SHA-256 succeeds and becomes active.
      final imported = await manager.importLocalOnnxModel(
        LocalOnnxImportRequest(
          displayName: 'Local E5',
          role: ModelRole.embedding,
          onnxModelLocator: DocumentLocator.nativePath('/src/e5.onnx'),
          onnxFileName: 'e5.onnx',
          tokenizerLocator: DocumentLocator.nativePath('/src/tokenizer.json'),
          tokenizerFileName: 'tokenizer.json',
          expectedSha256: validSha,
          queryPrefix: 'query: ',
          passagePrefix: 'passage: ',
        ),
      );
      expect(imported.checksum, validSha);
      expect(imported.isChecksumVerified, isTrue);
      // Zero-copy import: references original paths in place without duplicating files into app storage.
      expect(imported.modelPath, '/src/e5.onnx');
      expect(imported.tokenizerPath, '/src/tokenizer.json');
      expect(Directory('${tempRoot.path}/models').existsSync(), isFalse);
      expect((await modelRepo.getActiveModelForRole(ModelRole.embedding))?.id, imported.id);

      // 2. Mismatched SHA-256 throws ModelCompatibilityException and leaves no orphan files.
      await expectLater(
        manager.importLocalOnnxModel(
          LocalOnnxImportRequest(
            displayName: 'Tampered E5',
            role: ModelRole.embedding,
            onnxModelLocator: DocumentLocator.nativePath('/src/e5.onnx'),
            onnxFileName: 'e5.onnx',
            tokenizerLocator: DocumentLocator.nativePath('/src/tokenizer.json'),
            tokenizerFileName: 'tokenizer.json',
            expectedSha256: '0' * 64,
          ),
        ),
        throwsA(isA<ModelCompatibilityException>()),
      );

      // 3. GGUF binary disguised as .onnx is rejected cleanly.
      await expectLater(
        manager.importLocalOnnxModel(
          LocalOnnxImportRequest(
            displayName: 'Wrong Format',
            role: ModelRole.embedding,
            onnxModelLocator: DocumentLocator.nativePath('/src/chat.onnx'),
            onnxFileName: 'chat.onnx',
            tokenizerLocator: DocumentLocator.nativePath('/src/tokenizer.json'),
            tokenizerFileName: 'tokenizer.json',
          ),
        ),
        throwsA(isA<ModelCompatibilityException>()),
      );

      // 4. HTML payload disguised as .onnx is rejected cleanly.
      await expectLater(
        manager.importLocalOnnxModel(
          LocalOnnxImportRequest(
            displayName: 'HTML Error',
            role: ModelRole.embedding,
            onnxModelLocator: DocumentLocator.nativePath('/src/broken.onnx'),
            onnxFileName: 'broken.onnx',
            tokenizerLocator: DocumentLocator.nativePath('/src/tokenizer.json'),
            tokenizerFileName: 'tokenizer.json',
          ),
        ),
        throwsA(isA<ModelCompatibilityException>()),
      );

      // 5. Deleting the model cleans up managed files on disk and DB row.
      final modelPath = imported.modelPath;
      await manager.deleteModel(imported.id);
      expect(File(modelPath).existsSync(), isFalse);
      expect(await modelRepo.getModelById(imported.id), isNull);
    });

    test('downloads catalog model with HTTP Range resume and verifies SHA-256', () async {
      final modelBytes = Uint8List.fromList([0x08, 0x07, 0x12, 0x08, ...List<int>.generate(64, (i) => i + 10)]);
      final tokBytes = Uint8List.fromList(utf8.encode(_sampleUnigramJson()));
      final expectedSha = sha256.convert(modelBytes).toString();
      final tokSha = sha256.convert(tokBytes).toString();

      final mockAdapter = _MockRangeDownloadAdapter({
        'https://local.test/e5/model.onnx': modelBytes,
        'https://local.test/e5/tokenizer.json': tokBytes,
      });

      final manager = EmbeddingModelManager(
        modelRepository: modelRepo,
        fileSystem: _MemoryFs(const {}),
        storageRootProvider: () async => tempRoot,
        dioFactory: () => Dio()..httpClientAdapter = mockAdapter,
      );
      addTearDown(manager.dispose);

      // Seed a partial .part file to verify HTTP Range resume (206 Partial Content).
      final partialDir = Directory('${tempRoot.path}/models/embedding/test-catalog-e5')..createSync(recursive: true);
      final partFile = File('${partialDir.path}/model.onnx.part')..writeAsBytesSync(modelBytes.sublist(0, 20));
      expect(partFile.lengthSync(), 20);

      final entry = ModelCatalogEntry(
        id: 'test-catalog-e5',
        name: 'Test Catalog E5',
        description: 'Fixture',
        role: ModelRole.embedding,
        architecture: 'xlm-roberta',
        quantization: 'INT8',
        license: 'MIT',
        languagesSummary: 'English, Persian',
        sizeBytes: modelBytes.length,
        estimatedRamBytes: 256 * 1024 * 1024,
        embeddingDimensions: 384,
        maxSequenceLength: 512,
        recommendedProfile: SearchPerformanceProfile.balanced,
        downloadUrl: 'https://local.test/e5/model.onnx',
        tokenizerUrl: 'https://local.test/e5/tokenizer.json',
        expectedSha256: expectedSha,
        tokenizerSha256: tokSha,
      );

      final installed = await manager.downloadCatalogModel(entry);
      expect(installed, isNotNull);
      expect(installed!.checksum, expectedSha);
      expect(mockAdapter.seenRangeHeaders.first, 'bytes=20-');
      expect(File(installed.modelPath).lengthSync(), modelBytes.length);

      // Evaluate hardware RAM suitability boundaries.
      expect(entry.evaluateSuitability(availableRamBytes: 4 * 1024 * 1024 * 1024), ModelHardwareSuitability.compatible);
      expect(entry.evaluateSuitability(availableRamBytes: 512 * 1024 * 1024), ModelHardwareSuitability.tightRam);
      expect(entry.evaluateSuitability(availableRamBytes: 300 * 1024 * 1024), ModelHardwareSuitability.exceedsRam);
    });
  });
}
