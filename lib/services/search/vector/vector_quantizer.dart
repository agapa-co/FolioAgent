import 'dart:math' as math;
import 'dart:typed_data';

import 'package:folio_agent/domain/search/entities/document_embedding.dart';

/// Quantized vector blob ready for SQLite `DocumentEmbedding` persistence.
class EncodedVectorBlob {
  final Uint8List bytes;
  final int dimensions;
  final VectorQuantization quantization;
  final double scale;

  const EncodedVectorBlob({required this.bytes, required this.dimensions, required this.quantization, required this.scale});
}

/// High-throughput vector normalization, Int8/Float32 serialization, and SIMD/unrolled
/// cosine similarity kernels.
abstract final class VectorQuantizer {
  /// Returns a unit-length (L2-normalized) copy of [vector].
  static Float32List l2Normalize(List<double> vector) {
    final len = vector.length;
    final out = Float32List(len);
    var sumSq = 0.0;
    for (var i = 0; i < len; i++) {
      final v = vector[i];
      sumSq += v * v;
    }
    if (sumSq <= 1e-24) {
      return out;
    }
    final invNorm = 1.0 / math.sqrt(sumSq);
    for (var i = 0; i < len; i++) {
      out[i] = vector[i] * invNorm;
    }
    return out;
  }

  /// Normalizes [vector] in-place to unit L2 norm.
  static Float32List l2NormalizeInPlace(Float32List vector) {
    final len = vector.length;
    var sumSq = 0.0;
    for (var i = 0; i < len; i++) {
      final v = vector[i];
      sumSq += v * v;
    }
    if (sumSq <= 1e-24) return vector;
    final invNorm = 1.0 / math.sqrt(sumSq);
    for (var i = 0; i < len; i++) {
      vector[i] *= invNorm;
    }
    return vector;
  }

  /// Quantizes a normalized [Float32List] to symmetric signed `int8` (`[-127, 127]`),
  /// cutting storage & RAM by 4x with `< 0.002` cosine error on 384/768-dim vectors.
  static EncodedVectorBlob encodeInt8(Float32List vector) {
    final dims = vector.length;
    var maxAbs = 0.0;
    for (var i = 0; i < dims; i++) {
      final abs = vector[i].abs();
      if (abs > maxAbs) maxAbs = abs;
    }
    final scale = maxAbs <= 1e-12 ? 1.0 : (maxAbs / 127.0);
    final invScale = 1.0 / scale;
    final packed = Int8List(dims);
    for (var i = 0; i < dims; i++) {
      final q = (vector[i] * invScale).round();
      packed[i] = q < -127 ? -127 : (q > 127 ? 127 : q);
    }
    return EncodedVectorBlob(
      bytes: Uint8List.fromList(packed.buffer.asUint8List(packed.offsetInBytes, packed.lengthInBytes)),
      dimensions: dims,
      quantization: VectorQuantization.int8,
      scale: scale,
    );
  }

  /// Packs a [Float32List] into little-endian raw bytes.
  static EncodedVectorBlob encodeFloat32(Float32List vector) {
    final dims = vector.length;
    final data = ByteData(dims * 4);
    for (var i = 0; i < dims; i++) {
      data.setFloat32(i * 4, vector[i], Endian.little);
    }
    return EncodedVectorBlob(bytes: data.buffer.asUint8List(), dimensions: dims, quantization: VectorQuantization.float32, scale: 1.0);
  }

  /// Encodes [vector] using the requested [quantization] format.
  static EncodedVectorBlob encode(Float32List vector, {VectorQuantization quantization = VectorQuantization.int8}) {
    return switch (quantization) {
      VectorQuantization.int8 => encodeInt8(vector),
      VectorQuantization.float32 => encodeFloat32(vector),
    };
  }

  /// Decodes a persisted [EncodedVectorBlob] or SQLite blob back into a [Float32List].
  static Float32List decode({
    required Uint8List bytes,
    required int dimensions,
    required VectorQuantization quantization,
    required double scale,
  }) {
    final out = Float32List(dimensions);
    switch (quantization) {
      case VectorQuantization.int8:
        final signed = Int8List.view(bytes.buffer, bytes.offsetInBytes, math.min(dimensions, bytes.lengthInBytes));
        for (var i = 0; i < signed.length; i++) {
          out[i] = signed[i] * scale;
        }
      case VectorQuantization.float32:
        final data = ByteData.sublistView(bytes);
        final count = math.min(dimensions, bytes.lengthInBytes ~/ 4);
        for (var i = 0; i < count; i++) {
          out[i] = data.getFloat32(i * 4, Endian.little);
        }
    }
    return out;
  }

  /// Packs a normalized query [Float32List] into `Float32x4List` lanes for SIMD dot products.
  static Float32x4List packFloat32x4(Float32List vector) {
    final lanes = (vector.length + 3) ~/ 4;
    final out = Float32x4List(lanes);
    var offset = 0;
    for (var i = 0; i < lanes; i++) {
      final a = offset < vector.length ? vector[offset] : 0.0;
      final b = offset + 1 < vector.length ? vector[offset + 1] : 0.0;
      final c = offset + 2 < vector.length ? vector[offset + 2] : 0.0;
      final d = offset + 3 < vector.length ? vector[offset + 3] : 0.0;
      out[i] = Float32x4(a, b, c, d);
      offset += 4;
    }
    return out;
  }

  /// SIMD `Float32x4` dot product between two packed unit vectors (cosine similarity).
  static double dotProductFloat32x4(Float32x4List a, Float32x4List b, int laneOffsetB, int laneCount) {
    var acc = Float32x4.zero();
    for (var i = 0; i < laneCount; i++) {
      acc += a[i] * b[laneOffsetB + i];
    }
    return acc.x + acc.y + acc.z + acc.w;
  }

  /// Fast 8-way unrolled dot product between an `int8`-quantized query vector and a
  /// contiguous slice of a flat `Int8List` table (`offset`..`offset + dims`).
  ///
  /// Uses integer multiply-accumulate inside the inner loop and multiplies by
  /// `queryScale * docScale` once at the end, avoiding float conversions per dimension.
  static double dotProductInt8Flat(Int8List queryQ, double queryScale, Int8List corpusFlat, int offset, int dims, double docScale) {
    var sum = 0;
    var i = 0;
    final unrolledEnd = dims - (dims & 7);
    while (i < unrolledEnd) {
      final j = offset + i;
      sum +=
          queryQ[i] * corpusFlat[j] +
          queryQ[i + 1] * corpusFlat[j + 1] +
          queryQ[i + 2] * corpusFlat[j + 2] +
          queryQ[i + 3] * corpusFlat[j + 3] +
          queryQ[i + 4] * corpusFlat[j + 4] +
          queryQ[i + 5] * corpusFlat[j + 5] +
          queryQ[i + 6] * corpusFlat[j + 6] +
          queryQ[i + 7] * corpusFlat[j + 7];
      i += 8;
    }
    while (i < dims) {
      sum += queryQ[i] * corpusFlat[offset + i];
      i += 1;
    }
    return sum * queryScale * docScale;
  }

  /// Plain scalar cosine similarity between two L2-normalized Float32 vectors.
  static double dotProductFloat32(Float32List a, Float32List b) {
    final len = math.min(a.length, b.length);
    var sum = 0.0;
    for (var i = 0; i < len; i++) {
      sum += a[i] * b[i];
    }
    return sum;
  }
}
