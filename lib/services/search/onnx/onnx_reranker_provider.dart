import 'dart:async';
import 'dart:math' as math;

import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/model_asset.dart';
import 'package:folio_agent/services/search/onnx/onnx_embedding_provider.dart';
import 'package:folio_agent/services/search/onnx/onnx_tokenizer.dart';

/// Optional local cross-encoder ONNX reranker implementing [IRerankerProvider].
///
/// Scores `(query, passage)` pairs completely offline to refine relative passage
/// ordering when the `High quality` profile and a reranker model are active.
class OnnxCrossEncoderReranker implements IRerankerProvider {
  final ModelAsset asset;
  final OnnxTokenizer tokenizer;
  final IOnnxRuntimeBackend backend;
  final int batchSize;
  final int? intraOpThreads;

  IOnnxSession? _session;
  Future<IOnnxSession>? _openingFuture;
  bool _disposed = false;

  OnnxCrossEncoderReranker({required this.asset, required this.tokenizer, required this.backend, this.batchSize = 8, this.intraOpThreads});

  @override
  String get modelId => asset.id;

  @override
  bool get isReady => !_disposed;

  int get maxSequenceLength => asset.maxSequenceLength ?? 512;

  Future<IOnnxSession> _ensureSession() async {
    if (_disposed) {
      throw StateError('OnnxCrossEncoderReranker for "${asset.name}" has been disposed.');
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
  Future<List<double>> scorePairs(String query, List<String> passages, {EmbeddingCancellationToken? cancelToken}) async {
    if (passages.isEmpty) return const [];
    if (cancelToken?.isCancelled ?? false) {
      throw const EmbeddingCancelledException();
    }

    final session = await _ensureSession();
    final safeBatch = batchSize.clamp(1, 32);
    final scores = <double>[];

    for (var start = 0; start < passages.length; start += safeBatch) {
      if (_disposed || (cancelToken?.isCancelled ?? false)) {
        throw const EmbeddingCancelledException();
      }
      final end = (start + safeBatch) > passages.length ? passages.length : (start + safeBatch);
      final slice = passages.sublist(start, end);

      final encoded = tokenizer.encodePairBatch(query, slice, maxLength: maxSequenceLength);
      final inputs = _buildInputs(session.inputNames, encoded);
      final rawOutputs = await session.runInt64Inputs(inputs);

      if (_disposed || (cancelToken?.isCancelled ?? false)) {
        throw const EmbeddingCancelledException();
      }

      scores.addAll(_extractScores(rawOutputs, encoded.batchSize));

      if (end < passages.length) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    return scores;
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
      if (lower.contains('input_ids') || lower == 'ids') {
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

  List<double> _extractScores(Map<String, OnnxFloat32Tensor> outputs, int batchSize) {
    if (outputs.isEmpty) {
      throw ModelCompatibilityException('Reranker model "${asset.name}" produced no output tensor.', modelId: asset.id);
    }
    final tensor = outputs['logits'] ?? outputs.values.first;
    final data = tensor.data;
    final shape = tensor.shape;

    final cols = shape.length >= 2 ? shape.last : 1;
    final result = <double>[];

    for (var b = 0; b < batchSize; b++) {
      if (cols == 1) {
        result.add(_sigmoid(data[b]));
      } else if (cols == 2) {
        // Binary classification cross-encoder: softmax probability of positive class index 1.
        final neg = data[b * 2];
        final pos = data[b * 2 + 1];
        final maxVal = math.max(neg, pos);
        final expNeg = math.exp(neg - maxVal);
        final expPos = math.exp(pos - maxVal);
        result.add(expPos / (expNeg + expPos));
      } else {
        result.add(_sigmoid(data[b * cols]));
      }
    }
    return result;
  }

  static double _sigmoid(double x) {
    if (x >= 0) {
      final z = math.exp(-x);
      return 1.0 / (1.0 + z);
    } else {
      final z = math.exp(x);
      return z / (1.0 + z);
    }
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
