import 'package:folio_agent/domain/models/gguf_metadata.dart';
import 'package:folio_agent/domain/models/model_role.dart';

/// Persisted metadata for a locally installed or linked model binary.
///
/// Downloaded models are stored inside app-managed storage, whereas locally
/// imported models are referenced directly at their original native path or
/// Android SAF `content://` URI without copying weights into app storage.
class ModelAsset {
  final String id;
  final String name;
  final ModelRole role;
  final ModelFormat format;

  /// Absolute native path or Android SAF `content://` URI to the weight file.
  final String modelPath;

  /// Companion tokenizer artifact path or Android SAF URI (`tokenizer.json` or `vocab.txt`) for ONNX text models.
  final String? tokenizerPath;

  /// Total size in bytes of the model file (plus companion tokenizer when bundled).
  final int modelSize;

  /// Model architecture identifier (e.g. `xlm-roberta`, `bert`, `minilm`, `e5-small`).
  final String modelArchitecture;

  /// Quantization level (e.g. `INT8`, `FP16`, `FP32`, `Q4_K_M`).
  final String? quantization;

  /// SPDX or upstream license summary (e.g. `MIT`, `Apache-2.0`).
  final String? license;

  /// Verified lowercase hex SHA-256 digest of the model weight file.
  final String? checksum;

  /// Original catalog/custom URL or `'local_import'`.
  final String? downloadSource;

  /// Output vector dimensionality for embedding models (e.g. `384`, `768`).
  final int? embeddingDimensions;

  /// Maximum token sequence length for transformer inference (e.g. `128`, `256`, `512`).
  final int? maxSequenceLength;

  /// Token pooling strategy for bi-encoder embedding models.
  final EmbeddingPoolingStrategy poolingStrategy;

  /// Optional query prompt prefix (e.g. `'query: '` for Multilingual E5).
  final String? queryPrefix;

  /// Optional passage prompt prefix (e.g. `'passage: '` for Multilingual E5).
  final String? passagePrefix;

  /// Optional serialized JSON metadata extracted from binary model headers (e.g. GGUF KV metadata).
  final String? metadataJson;

  final DateTime installedAt;

  const ModelAsset({
    required this.id,
    required this.name,
    required this.role,
    required this.format,
    required this.modelPath,
    this.tokenizerPath,
    required this.modelSize,
    required this.modelArchitecture,
    this.quantization,
    this.license,
    this.checksum,
    this.downloadSource,
    this.embeddingDimensions,
    this.maxSequenceLength,
    this.poolingStrategy = EmbeddingPoolingStrategy.mean,
    this.queryPrefix,
    this.passagePrefix,
    this.metadataJson,
    required this.installedAt,
  });

  bool get isChecksumVerified => checksum != null && checksum!.trim().length == 64;

  bool get isImportedLocally => downloadSource == 'local_import';

  /// Returns `true` when [modelPath] points to an Android Storage Access Framework `content://` URI.
  bool get isAndroidSafModel => modelPath.startsWith('content://');

  /// Returns `true` when [tokenizerPath] points to an Android SAF `content://` URI.
  bool get isAndroidSafTokenizer => tokenizerPath != null && tokenizerPath!.startsWith('content://');

  /// Parsed GGUF header metadata when [format] is [ModelFormat.gguf] and [metadataJson] was recorded.
  GgufModelMetadata? get ggufMetadata => format == ModelFormat.gguf ? GgufModelMetadata.fromJsonString(metadataJson) : null;

  ModelAsset copyWith({
    String? id,
    String? name,
    ModelRole? role,
    ModelFormat? format,
    String? modelPath,
    String? tokenizerPath,
    int? modelSize,
    String? modelArchitecture,
    String? quantization,
    String? license,
    String? checksum,
    String? downloadSource,
    int? embeddingDimensions,
    int? maxSequenceLength,
    EmbeddingPoolingStrategy? poolingStrategy,
    String? queryPrefix,
    String? passagePrefix,
    String? metadataJson,
    DateTime? installedAt,
  }) {
    return ModelAsset(
      id: id ?? this.id,
      name: name ?? this.name,
      role: role ?? this.role,
      format: format ?? this.format,
      modelPath: modelPath ?? this.modelPath,
      tokenizerPath: tokenizerPath ?? this.tokenizerPath,
      modelSize: modelSize ?? this.modelSize,
      modelArchitecture: modelArchitecture ?? this.modelArchitecture,
      quantization: quantization ?? this.quantization,
      license: license ?? this.license,
      checksum: checksum ?? this.checksum,
      downloadSource: downloadSource ?? this.downloadSource,
      embeddingDimensions: embeddingDimensions ?? this.embeddingDimensions,
      maxSequenceLength: maxSequenceLength ?? this.maxSequenceLength,
      poolingStrategy: poolingStrategy ?? this.poolingStrategy,
      queryPrefix: queryPrefix ?? this.queryPrefix,
      passagePrefix: passagePrefix ?? this.passagePrefix,
      metadataJson: metadataJson ?? this.metadataJson,
      installedAt: installedAt ?? this.installedAt,
    );
  }
}
