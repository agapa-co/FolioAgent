/// Distinct local ML model roles maintained independently.
///
/// Conversational chat LLMs never replace or invalidate local embedding models.
enum ModelRole {
  embedding,
  reranker,
  chatLlm,
  ocr,
  speechToText;

  String get storageKey => name;

  String get displayName => switch (this) {
    ModelRole.embedding => 'Embedding',
    ModelRole.reranker => 'Reranker',
    ModelRole.chatLlm => 'Chat LLM',
    ModelRole.ocr => 'OCR',
    ModelRole.speechToText => 'Speech-to-Text',
  };

  static ModelRole fromStorageKey(String raw) {
    for (final value in values) {
      if (value.name == raw) return value;
    }
    return ModelRole.embedding;
  }
}

/// Binary container format for a local model asset.
enum ModelFormat {
  onnx,
  gguf,
  litertlm,
  traineddata,
  other;

  String get storageKey => name;

  String get displayLabel => switch (this) {
    ModelFormat.onnx => 'ONNX',
    ModelFormat.gguf => 'GGUF',
    ModelFormat.litertlm => 'LiteRT-LM',
    ModelFormat.traineddata => 'Tesseract',
    ModelFormat.other => 'Other',
  };

  /// Whether this format is a local conversational LLM container executed in-app.
  bool get isChatLlmFormat => this == ModelFormat.gguf || this == ModelFormat.litertlm;

  static ModelFormat fromStorageKey(String raw) {
    for (final value in values) {
      if (value.name == raw) return value;
    }
    return ModelFormat.other;
  }
}

/// Pooling reduction applied to transformer token embeddings.
enum EmbeddingPoolingStrategy {
  mean,
  cls,
  pooledOutput;

  String get storageKey => name;

  static EmbeddingPoolingStrategy fromStorageKey(String? raw) {
    for (final value in values) {
      if (value.name == raw) return value;
    }
    return EmbeddingPoolingStrategy.mean;
  }
}

/// Hardware memory & disk suitability classification displayed in Model Manager.
enum ModelHardwareSuitability {
  compatible,
  tightRam,
  exceedsRam;

  String get label => switch (this) {
    ModelHardwareSuitability.compatible => 'Compatible',
    ModelHardwareSuitability.tightRam => 'Tight RAM',
    ModelHardwareSuitability.exceedsRam => 'Exceeds RAM',
  };
}

/// Predefined hardware performance tier for curated offline OCR models.
enum OcrHardwareTier {
  eco,
  low,
  medium,
  high,
  veryHigh,
  ultra;

  String get storageKey => name;

  String get displayName => switch (this) {
    OcrHardwareTier.eco => 'Eco',
    OcrHardwareTier.low => 'Low',
    OcrHardwareTier.medium => 'Medium',
    OcrHardwareTier.high => 'High',
    OcrHardwareTier.veryHigh => 'Very High',
    OcrHardwareTier.ultra => 'Ultra',
  };

  /// Concise hardware profile description shown in the tiered OCR catalog UI.
  String get hardwareSummary => switch (this) {
    OcrHardwareTier.eco => 'Any device · 2–4 GB RAM · CPU-only ONNX',
    OcrHardwareTier.low => '6–8 GB RAM · Mobile & thin laptops',
    OcrHardwareTier.medium => '8–16 GB RAM · Flagship mobile & laptops',
    OcrHardwareTier.high => '16 GB RAM · Apple Silicon or 6–8 GB GPU',
    OcrHardwareTier.veryHigh => '24–32 GB RAM · 10–16 GB GPU desktop',
    OcrHardwareTier.ultra => '32–64+ GB RAM · 24 GB+ GPU workstation',
  };

  static OcrHardwareTier? fromStorageKey(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    for (final value in values) {
      if (value.name == raw) return value;
    }
    return null;
  }
}

/// Live lifecycle status of an explicit user-triggered model download.
enum ModelDownloadStatus { idle, downloading, paused, verifying, completed, failed, cancelled }
