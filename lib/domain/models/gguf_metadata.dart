import 'dart:convert';

/// Standard GGML/GGUF `general.file_type` quantization metadata mapping.
abstract final class GgufFileType {
  static const Map<int, String> _idToLabel = {
    0: 'F32',
    1: 'F16',
    2: 'Q4_0',
    3: 'Q4_1',
    7: 'Q8_0',
    8: 'Q5_0',
    9: 'Q5_1',
    10: 'Q2_K',
    11: 'Q3_K_S',
    12: 'Q3_K_M',
    13: 'Q3_K_L',
    14: 'Q4_K_S',
    15: 'Q4_K_M',
    16: 'Q5_K_S',
    17: 'Q5_K_M',
    18: 'Q6_K',
    19: 'IQ2_XXS',
    20: 'IQ2_XS',
    21: 'Q2_K_S',
    22: 'IQ3_XS',
    23: 'IQ3_XXS',
    24: 'IQ1_S',
    25: 'IQ4_NL',
    26: 'IQ3_S',
    27: 'IQ3_M',
    28: 'IQ2_S',
    29: 'IQ2_M',
    30: 'IQ4_XS',
    31: 'IQ1_M',
    32: 'BF16',
    36: 'TQ1_0',
    37: 'TQ2_0',
  };

  static final RegExp _filenameQuantPattern = RegExp(
    r'(?:^|[._\-])(IQ[1-4]_[A-Z0-9]+|Q[2-8]_K_[SML]|Q[2-8]_K|Q[458]_[01]|TQ[12]_0|BF16|F16|F32)(?:[._\-]|$)',
    caseSensitive: false,
  );

  /// Resolves a human-readable quantization label from a GGUF `general.file_type` integer ID.
  static String? labelFromFileTypeId(int? fileTypeId) {
    if (fileTypeId == null) return null;
    return _idToLabel[fileTypeId];
  }

  /// Infers quantization label from a GGUF filename when `general.file_type` is absent.
  static String? inferFromFileName(String fileName) {
    final match = _filenameQuantPattern.firstMatch(fileName);
    return match?.group(1)?.toUpperCase();
  }
}

/// Structured GGUF header & KV metadata extracted BEFORE loading model weights
/// into `llama.cpp`.
class GgufModelMetadata {
  static const int defaultContextFallback = 4096;

  final int ggufVersion;
  final int tensorCount;
  final int kvCount;
  final String architecture;
  final String? modelName;
  final String quantization;
  final int? fileTypeId;
  final int fileSizeBytes;
  final int maxContextLength;
  final int? blockCount;
  final int? embeddingLength;
  final int? headCount;
  final int? headCountKv;
  final int? feedForwardLength;
  final String? sizeLabel;
  final bool hasChatTemplate;

  /// `true` when the GGUF `tokenizer.chat_template` declares thinking/reasoning
  /// markers (`<think>`, `enable_thinking`, `reasoning_content`, etc.), `false`
  /// when a template was inspected and contained none, or `null` when unknown.
  final bool? templateSupportsThinking;
  final String? license;
  final String? author;

  const GgufModelMetadata({
    required this.ggufVersion,
    required this.tensorCount,
    required this.kvCount,
    required this.architecture,
    this.modelName,
    required this.quantization,
    this.fileTypeId,
    required this.fileSizeBytes,
    this.maxContextLength = defaultContextFallback,
    this.blockCount,
    this.embeddingLength,
    this.headCount,
    this.headCountKv,
    this.feedForwardLength,
    this.sizeLabel,
    this.hasChatTemplate = false,
    this.templateSupportsThinking,
    this.license,
    this.author,
  });

  /// Estimates KV-cache memory in bytes for a given [contextLength].
  ///
  /// Uses exact GGUF transformer geometry (`2 * n_layers * n_kv_heads * head_dim * n_ctx * bytesPerElement`)
  /// when present, falling back to a conservative scale proportional to file size.
  int estimateKvCacheBytes({required int contextLength, int kvBytesPerElement = 2}) {
    final ctx = contextLength.clamp(256, 262144);
    final layers = blockCount;
    final emb = embeddingLength;
    final heads = headCount;

    if (layers != null && layers > 0 && emb != null && emb > 0) {
      final effectiveHeads = (heads != null && heads > 0) ? heads : (emb >= 2048 ? 16 : 8);
      final effectiveKvHeads = (headCountKv != null && headCountKv! > 0) ? headCountKv! : effectiveHeads;
      final headDim = (emb / effectiveHeads).ceil();
      return 2 * layers * effectiveKvHeads * headDim * ctx * kvBytesPerElement;
    }

    // Conservative fallback (~64 KiB per token for mid-size 3B–7B models, scaled by weight size).
    final weightGiB = fileSizeBytes / (1024 * 1024 * 1024);
    final bytesPerToken = (weightGiB.clamp(0.5, 16.0) * 32 * 1024).round();
    return bytesPerToken * ctx;
  }

  /// Estimates total host/device RAM required to safely load and run this GGUF model
  /// at [contextLength] and [batchSize] (weights + mmap overhead + KV cache + compute buffers).
  int estimateRamBytes({required int contextLength, int batchSize = 256, int kvBytesPerElement = 2}) {
    final weightsBytes = (fileSizeBytes * 1.08).round();
    final kvBytes = estimateKvCacheBytes(contextLength: contextLength, kvBytesPerElement: kvBytesPerElement);
    final emb = embeddingLength ?? 2048;
    final scratchRaw = batchSize.clamp(32, 2048) * emb * 16;
    const minOverheadBytes = 128 * 1024 * 1024;
    const maxScratchBytes = 512 * 1024 * 1024;
    final computeOverhead = scratchRaw.clamp(minOverheadBytes, maxScratchBytes);
    return weightsBytes + kvBytes + computeOverhead;
  }

  /// Suggested default context size clamped cleanly to the model's trained maximum.
  int clampContextLength(int desired) {
    final upper = maxContextLength > 0 ? maxContextLength : defaultContextFallback;
    return desired.clamp(512, upper);
  }

  Map<String, Object?> toJson() => {
    'ggufVersion': ggufVersion,
    'tensorCount': tensorCount,
    'kvCount': kvCount,
    'architecture': architecture,
    if (modelName != null) 'modelName': modelName,
    'quantization': quantization,
    if (fileTypeId != null) 'fileTypeId': fileTypeId,
    'fileSizeBytes': fileSizeBytes,
    'maxContextLength': maxContextLength,
    if (blockCount != null) 'blockCount': blockCount,
    if (embeddingLength != null) 'embeddingLength': embeddingLength,
    if (headCount != null) 'headCount': headCount,
    if (headCountKv != null) 'headCountKv': headCountKv,
    if (feedForwardLength != null) 'feedForwardLength': feedForwardLength,
    if (sizeLabel != null) 'sizeLabel': sizeLabel,
    'hasChatTemplate': hasChatTemplate,
    if (templateSupportsThinking != null) 'templateSupportsThinking': templateSupportsThinking,
    if (license != null) 'license': license,
    if (author != null) 'author': author,
  };

  String toJsonString() => jsonEncode(toJson());

  static GgufModelMetadata? fromJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final arch = decoded['architecture']?.toString();
      if (arch == null || arch.trim().isEmpty) return null;
      return GgufModelMetadata(
        ggufVersion: (decoded['ggufVersion'] as num?)?.toInt() ?? 3,
        tensorCount: (decoded['tensorCount'] as num?)?.toInt() ?? 0,
        kvCount: (decoded['kvCount'] as num?)?.toInt() ?? 0,
        architecture: arch,
        modelName: decoded['modelName']?.toString(),
        quantization: decoded['quantization']?.toString() ?? 'Unknown',
        fileTypeId: (decoded['fileTypeId'] as num?)?.toInt(),
        fileSizeBytes: (decoded['fileSizeBytes'] as num?)?.toInt() ?? 0,
        maxContextLength: (decoded['maxContextLength'] as num?)?.toInt() ?? defaultContextFallback,
        blockCount: (decoded['blockCount'] as num?)?.toInt(),
        embeddingLength: (decoded['embeddingLength'] as num?)?.toInt(),
        headCount: (decoded['headCount'] as num?)?.toInt(),
        headCountKv: (decoded['headCountKv'] as num?)?.toInt(),
        feedForwardLength: (decoded['feedForwardLength'] as num?)?.toInt(),
        sizeLabel: decoded['sizeLabel']?.toString(),
        hasChatTemplate: decoded['hasChatTemplate'] as bool? ?? false,
        templateSupportsThinking: decoded['templateSupportsThinking'] as bool?,
        license: decoded['license']?.toString(),
        author: decoded['author']?.toString(),
      );
    } catch (_) {
      return null;
    }
  }
}
