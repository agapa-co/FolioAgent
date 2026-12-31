import 'dart:async';
import 'dart:typed_data';

import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/model_asset.dart';
import 'package:folio_agent/domain/models/model_role.dart';
import 'package:folio_agent/services/search/onnx/onnx_tokenizer.dart';
import 'package:folio_agent/services/search/vector/vector_quantizer.dart';

/// Raised internally when cooperative cancellation stops an embedding/reranking pass.
class EmbeddingCancelledException implements Exception {
  const EmbeddingCancelledException();

  @override
  String toString() => 'Embedding operation was cancelled.';
}

/// Pure-Dart local ONNX embedding worker implementing [IEmbeddingProvider].
///
/// Handles model-specific prompt prefixes (e.g. Multilingual E5 `query: ` / `passage: `),
/// batching, dynamic input-tensor binding (`input_ids`, `attention_mask`, optional `token_type_ids`),
/// Mean / CLS / pooled output pooling, L2 normalization, and cooperative cancellation.
class OnnxEmbeddingProvider implements IEmbeddingProvider {
  final ModelAsset asset;
  final OnnxTokenizer tokenizer;
  final IOnnxRuntimeBackend backend;
  final int batchSize;
  final int? intraOpThreads;

  IOnnxSession? _session;
  Future<IOnnxSession>? _openingFuture;
  int _resolvedDimensions;
  bool _disposed = false;

  OnnxEmbeddingProvider({required this.asset, required this.tokenizer, required this.backend, this.batchSize = 12, this.intraOpThreads})
    : _resolvedDimensions = asset.embeddingDimensions ?? 384;

  @override
  String get modelId => asset.id;

  @override
  int get dimensions => _resolvedDimensions;

  @override
  int get maxSequenceLength => asset.maxSequenceLength ?? 256;

  @override
  bool get isReady => !_disposed;

  /// Lazily opens and caches the underlying ONNX Runtime session on first inference.
  Future<IOnnxSession> _ensureSession() async {
    if (_disposed) {
      throw StateError('OnnxEmbeddingProvider for "${asset.name}" has been disposed.');
    }
    if (_session != null) return _session!;
    _openingFuture ??= backend.openSession(asset.modelPath, intraOpThreads: intraOpThreads).then((session) {
      _session = session;
      return session;
    });
    try {
      return await _openingFuture!;
    } catch (e) {
      _openingFuture = null;
      rethrow;
    }
  }

  @override
  Future<Float32List> embedQuery(String query, {EmbeddingCancellationToken? cancelToken}) async {
    final prefixed = _applyPrefix(query, asset.queryPrefix);
    final results = await _embedPreparedTexts([prefixed], cancelToken: cancelToken);
    if (results.isEmpty) {
      return Float32List(dimensions);
    }
    return results.first;
  }

  @override
  Future<List<Float32List>> embedPassages(List<String> passages, {EmbeddingCancellationToken? cancelToken}) async {
    if (passages.isEmpty) return const [];
    final prepared = [for (final text in passages) _applyPrefix(text, asset.passagePrefix)];
    return _embedPreparedTexts(prepared, cancelToken: cancelToken);
  }

  Future<List<Float32List>> _embedPreparedTexts(List<String> texts, {EmbeddingCancellationToken? cancelToken}) async {
    if (cancelToken?.isCancelled ?? false) {
      throw const EmbeddingCancelledException();
    }
    final session = await _ensureSession();
    final safeBatch = batchSize.clamp(1, 64);
    final outputs = <Float32List>[];

    for (var start = 0; start < texts.length; start += safeBatch) {
      if (_disposed || (cancelToken?.isCancelled ?? false)) {
        throw const EmbeddingCancelledException();
      }
      final end = (start + safeBatch) > texts.length ? texts.length : (start + safeBatch);
      final slice = texts.sublist(start, end);

      final encoded = tokenizer.encodeBatch(slice, maxLength: maxSequenceLength);
      final inputMap = _buildInputs(session.inputNames, encoded);
      final rawOutputs = await session.runInt64Inputs(inputMap);

      if (_disposed || (cancelToken?.isCancelled ?? false)) {
        throw const EmbeddingCancelledException();
      }

      final pooled = _poolAndNormalize(
        outputs: rawOutputs,
        attentionMask: encoded.attentionMask,
        batchSize: encoded.batchSize,
        seqLen: encoded.sequenceLength,
      );
      outputs.addAll(pooled);

      // Yield cleanly between batches so UI frames and FTS5 queries stay responsive.
      if (end < texts.length) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    return outputs;
  }

  Map<String, OnnxInt64Tensor> _buildInputs(List<String> expectedInputs, EncodedBatch encoded) {
    final map = <String, OnnxInt64Tensor>{};
    final shape = encoded.shape;

    if (expectedInputs.isEmpty) {
      return {
        'input_ids': OnnxInt64Tensor(data: encoded.inputIds, shape: shape),
        'attention_mask': OnnxInt64Tensor(data: encoded.attentionMask, shape: shape),
      };
    }

    for (final name in expectedInputs) {
      final lower = name.toLowerCase();
      if (lower.contains('input_ids') || lower == 'ids' || lower == 'input') {
        map[name] = OnnxInt64Tensor(data: encoded.inputIds, shape: shape);
      } else if (lower.contains('attention_mask') || lower.contains('mask')) {
        map[name] = OnnxInt64Tensor(data: encoded.attentionMask, shape: shape);
      } else if (lower.contains('token_type') || lower.contains('segment')) {
        map[name] = OnnxInt64Tensor(data: encoded.tokenTypeIds, shape: shape);
      }
    }

    if (map.isEmpty) {
      map[expectedInputs.first] = OnnxInt64Tensor(data: encoded.inputIds, shape: shape);
    }
    return map;
  }

  List<Float32List> _poolAndNormalize({
    required Map<String, OnnxFloat32Tensor> outputs,
    required Int64List attentionMask,
    required int batchSize,
    required int seqLen,
  }) {
    if (outputs.isEmpty) {
      throw ModelCompatibilityException('ONNX embedding model "${asset.name}" produced no output tensors.', modelId: asset.id);
    }

    final tensor = _selectEmbeddingTensor(outputs);
    final shape = tensor.shape;
    final data = tensor.data;

    // 2D pooled output: [batch, hidden_dim] (e.g. sentence_embedding / pooler_output).
    if (shape.length == 2 || (asset.poolingStrategy == EmbeddingPoolingStrategy.pooledOutput && shape.length == 2)) {
      final hiddenDim = shape[1];
      _resolvedDimensions = hiddenDim;
      final vectors = <Float32List>[];
      for (var b = 0; b < batchSize; b++) {
        final vec = Float32List(hiddenDim);
        final base = b * hiddenDim;
        for (var d = 0; d < hiddenDim; d++) {
          vec[d] = data[base + d];
        }
        vectors.add(VectorQuantizer.l2NormalizeInPlace(vec));
      }
      return vectors;
    }

    // 3D token-level output: [batch, seq_len, hidden_dim] (last_hidden_state).
    if (shape.length == 3) {
      final outSeqLen = shape[1];
      final hiddenDim = shape[2];
      _resolvedDimensions = hiddenDim;
      final vectors = <Float32List>[];

      for (var b = 0; b < batchSize; b++) {
        final vec = Float32List(hiddenDim);
        final batchBase = b * outSeqLen * hiddenDim;

        if (asset.poolingStrategy == EmbeddingPoolingStrategy.cls) {
          for (var d = 0; d < hiddenDim; d++) {
            vec[d] = data[batchBase + d];
          }
        } else {
          // Attention-mask weighted mean pooling.
          var validTokens = 0.0;
          final effectiveLen = outSeqLen < seqLen ? outSeqLen : seqLen;
          for (var t = 0; t < effectiveLen; t++) {
            final maskVal = attentionMask[b * seqLen + t];
            if (maskVal == 0) continue;
            validTokens += 1.0;
            final tokenBase = batchBase + t * hiddenDim;
            for (var d = 0; d < hiddenDim; d++) {
              vec[d] += data[tokenBase + d];
            }
          }
          if (validTokens > 0) {
            final inv = 1.0 / validTokens;
            for (var d = 0; d < hiddenDim; d++) {
              vec[d] *= inv;
            }
          }
        }

        vectors.add(VectorQuantizer.l2NormalizeInPlace(vec));
      }

      return vectors;
    }

    throw ModelCompatibilityException(
      'Unsupported ONNX embedding output tensor shape $shape for "${asset.name}". Expected [batch, dim] or [batch, seq, dim].',
      modelId: asset.id,
      architecture: asset.modelArchitecture,
    );
  }

  OnnxFloat32Tensor _selectEmbeddingTensor(Map<String, OnnxFloat32Tensor> outputs) {
    if (asset.poolingStrategy == EmbeddingPoolingStrategy.pooledOutput) {
      for (final key in const ['sentence_embedding', 'embeddings', 'pooler_output']) {
        if (outputs.containsKey(key)) return outputs[key]!;
      }
    }
    for (final key in const ['sentence_embedding', 'last_hidden_state', 'token_embeddings', 'embeddings', 'output']) {
      if (outputs.containsKey(key)) return outputs[key]!;
    }
    return outputs.values.first;
  }

  static String _applyPrefix(String raw, String? prefix) {
    final trimmed = raw.trim();
    if (prefix == null || prefix.isEmpty) return trimmed;
    if (trimmed.toLowerCase().startsWith(prefix.toLowerCase())) return trimmed;
    return '$prefix$trimmed';
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final session = _session;
    _session = null;
    if (session != null) {
      await session.close();
    }
  }
}
