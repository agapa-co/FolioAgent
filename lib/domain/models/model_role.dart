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

/// Live lifecycle status of an explicit user-triggered model download.
enum ModelDownloadStatus { idle, downloading, paused, verifying, completed, failed, cancelled }
