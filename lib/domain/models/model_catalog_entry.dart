import 'package:folio_agent/domain/models/model_role.dart';
import 'package:folio_agent/domain/search/entities/search_mode.dart';

/// Single file belonging to a multi-file local model bundle (e.g. `OCRia-nano`).
class ModelBundleFile {
  final String relativePath;
  final String downloadUrl;
  final int sizeBytes;
  final String? expectedSha256;

  const ModelBundleFile({required this.relativePath, required this.downloadUrl, required this.sizeBytes, this.expectedSha256});

  Map<String, Object?> toJson() => {
    'relativePath': relativePath,
    'downloadUrl': downloadUrl,
    'sizeBytes': sizeBytes,
    if (expectedSha256 != null) 'expectedSha256': expectedSha256,
  };

  static ModelBundleFile? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final relativePath = (raw['relativePath'] as String?)?.trim() ?? '';
    final downloadUrl = (raw['downloadUrl'] as String?)?.trim() ?? '';
    final sizeBytes = (raw['sizeBytes'] as num?)?.toInt() ?? 0;
    final sha = (raw['expectedSha256'] as String?)?.trim();
    if (relativePath.isEmpty || relativePath.contains('..') || !downloadUrl.startsWith('https://')) {
      return null;
    }
    return ModelBundleFile(
      relativePath: relativePath,
      downloadUrl: downloadUrl,
      sizeBytes: sizeBytes < 0 ? 0 : sizeBytes,
      expectedSha256: (sha == null || sha.isEmpty) ? null : sha.toLowerCase(),
    );
  }
}

/// Curated offline model entry presented in the local Model Manager.
///
/// FolioAgent never downloads any catalog entry automatically.
class ModelCatalogEntry {
  final String id;
  final String name;
  final String description;
  final ModelRole role;
  final ModelFormat format;
  final String architecture;
  final String quantization;
  final String license;
  final String languagesSummary;
  final int sizeBytes;
  final int estimatedRamBytes;
  final int? embeddingDimensions;
  final int maxSequenceLength;
  final EmbeddingPoolingStrategy poolingStrategy;
  final String? queryPrefix;
  final String? passagePrefix;
  final SearchPerformanceProfile recommendedProfile;
  final String downloadUrl;
  final String? tokenizerUrl;
  final String? expectedSha256;
  final String? tokenizerSha256;
  final String? parameterLabel;
  final String? ocrLanguageCode;
  final List<ModelBundleFile>? bundleFiles;

  const ModelCatalogEntry({
    required this.id,
    required this.name,
    required this.description,
    required this.role,
    this.format = ModelFormat.onnx,
    required this.architecture,
    required this.quantization,
    required this.license,
    required this.languagesSummary,
    required this.sizeBytes,
    required this.estimatedRamBytes,
    this.embeddingDimensions,
    required this.maxSequenceLength,
    this.poolingStrategy = EmbeddingPoolingStrategy.mean,
    this.queryPrefix,
    this.passagePrefix,
    required this.recommendedProfile,
    required this.downloadUrl,
    this.tokenizerUrl,
    this.expectedSha256,
    this.tokenizerSha256,
    this.parameterLabel,
    this.ocrLanguageCode,
    this.bundleFiles,
  });

  bool get isMultiFileBundle => bundleFiles != null && bundleFiles!.isNotEmpty;

  /// Returns `true` when [other] has identical download URLs and expected SHA-256 hashes.
  bool hasSameDownloadSpec(ModelCatalogEntry other) {
    if (downloadUrl != other.downloadUrl ||
        tokenizerUrl != other.tokenizerUrl ||
        expectedSha256?.toLowerCase() != other.expectedSha256?.toLowerCase() ||
        tokenizerSha256?.toLowerCase() != other.tokenizerSha256?.toLowerCase()) {
      return false;
    }
    final a = bundleFiles;
    final b = other.bundleFiles;
    if (a == null && b == null) return true;
    if (a == null || b == null || a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].relativePath != b[i].relativePath ||
          a[i].downloadUrl != b[i].downloadUrl ||
          a[i].expectedSha256?.toLowerCase() != b[i].expectedSha256?.toLowerCase()) {
        return false;
      }
    }
    return true;
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'description': description,
    'role': role.storageKey,
    'format': format.storageKey,
    'architecture': architecture,
    'quantization': quantization,
    'license': license,
    'languagesSummary': languagesSummary,
    'sizeBytes': sizeBytes,
    'estimatedRamBytes': estimatedRamBytes,
    if (embeddingDimensions != null) 'embeddingDimensions': embeddingDimensions,
    'maxSequenceLength': maxSequenceLength,
    'poolingStrategy': poolingStrategy.storageKey,
    if (queryPrefix != null) 'queryPrefix': queryPrefix,
    if (passagePrefix != null) 'passagePrefix': passagePrefix,
    'recommendedProfile': recommendedProfile.storageKey,
    'downloadUrl': downloadUrl,
    if (tokenizerUrl != null) 'tokenizerUrl': tokenizerUrl,
    if (expectedSha256 != null) 'expectedSha256': expectedSha256,
    if (tokenizerSha256 != null) 'tokenizerSha256': tokenizerSha256,
    if (parameterLabel != null) 'parameterLabel': parameterLabel,
    if (ocrLanguageCode != null) 'ocrLanguageCode': ocrLanguageCode,
    if (bundleFiles != null) 'bundleFiles': [for (final f in bundleFiles!) f.toJson()],
  };

  static ModelCatalogEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = (raw['id'] as String?)?.trim() ?? '';
    final name = (raw['name'] as String?)?.trim() ?? '';
    final description = (raw['description'] as String?)?.trim() ?? '';
    final roleRaw = (raw['role'] as String?)?.trim() ?? '';
    final formatRaw = (raw['format'] as String?)?.trim() ?? 'onnx';
    final downloadUrl = (raw['downloadUrl'] as String?)?.trim() ?? '';
    if (id.isEmpty || name.isEmpty || roleRaw.isEmpty || !downloadUrl.startsWith('https://')) {
      return null;
    }

    final validRole = ModelRole.values.where((r) => r.storageKey == roleRaw).firstOrNull;
    final validFormat = ModelFormat.values.where((f) => f.storageKey == formatRaw).firstOrNull;
    if (validRole == null || validFormat == null) return null;

    final tokenizerUrlRaw = (raw['tokenizerUrl'] as String?)?.trim();
    if (tokenizerUrlRaw != null && tokenizerUrlRaw.isNotEmpty && !tokenizerUrlRaw.startsWith('https://')) {
      return null;
    }

    List<ModelBundleFile>? bundleFiles;
    if (raw['bundleFiles'] != null) {
      if (raw['bundleFiles'] is! List) return null;
      final parsed = <ModelBundleFile>[];
      for (final item in raw['bundleFiles'] as List) {
        final f = ModelBundleFile.fromJson(item);
        if (f == null) return null;
        parsed.add(f);
      }
      if (parsed.isNotEmpty) {
        bundleFiles = List<ModelBundleFile>.unmodifiable(parsed);
      }
    }

    final sha = (raw['expectedSha256'] as String?)?.trim();
    final tokSha = (raw['tokenizerSha256'] as String?)?.trim();

    return ModelCatalogEntry(
      id: id,
      name: name,
      description: description,
      role: validRole,
      format: validFormat,
      architecture: (raw['architecture'] as String?)?.trim() ?? '',
      quantization: (raw['quantization'] as String?)?.trim() ?? '',
      license: (raw['license'] as String?)?.trim() ?? '',
      languagesSummary: (raw['languagesSummary'] as String?)?.trim() ?? '',
      sizeBytes: ((raw['sizeBytes'] as num?)?.toInt() ?? 0).clamp(0, 1 << 62),
      estimatedRamBytes: ((raw['estimatedRamBytes'] as num?)?.toInt() ?? 0).clamp(0, 1 << 62),
      embeddingDimensions: (raw['embeddingDimensions'] as num?)?.toInt(),
      maxSequenceLength: ((raw['maxSequenceLength'] as num?)?.toInt() ?? 0).clamp(0, 1 << 30),
      poolingStrategy: EmbeddingPoolingStrategy.fromStorageKey(raw['poolingStrategy'] as String?),
      queryPrefix: raw['queryPrefix'] as String?,
      passagePrefix: raw['passagePrefix'] as String?,
      recommendedProfile: SearchPerformanceProfile.fromStorageKey(raw['recommendedProfile'] as String?),
      downloadUrl: downloadUrl,
      tokenizerUrl: (tokenizerUrlRaw == null || tokenizerUrlRaw.isEmpty) ? null : tokenizerUrlRaw,
      expectedSha256: (sha == null || sha.isEmpty) ? null : sha.toLowerCase(),
      tokenizerSha256: (tokSha == null || tokSha.isEmpty) ? null : tokSha.toLowerCase(),
      parameterLabel: (raw['parameterLabel'] as String?)?.trim(),
      ocrLanguageCode: (raw['ocrLanguageCode'] as String?)?.trim(),
      bundleFiles: bundleFiles,
    );
  }

  /// Evaluates hardware RAM suitability given estimated available system RAM bytes.
  ModelHardwareSuitability evaluateSuitability({required int availableRamBytes}) {
    if (availableRamBytes <= 0) return ModelHardwareSuitability.compatible;
    if (estimatedRamBytes > (availableRamBytes * 0.65).round()) {
      return ModelHardwareSuitability.exceedsRam;
    }
    if (estimatedRamBytes > (availableRamBytes * 0.35).round()) {
      return ModelHardwareSuitability.tightRam;
    }
    return ModelHardwareSuitability.compatible;
  }
}

/// Curated catalog of maintained, permissively licensed multilingual ONNX
/// embedding and cross-encoder reranker models.
abstract final class EmbeddingModelCatalog {
  static const String multilingualMiniLmId = 'onnx-multilingual-minilm-l12-v2-int8';
  static const String multilingualE5SmallId = 'onnx-multilingual-e5-small-int8';
  static const String multilingualE5BaseId = 'onnx-multilingual-e5-base-int8';
  static const String multilingualRerankerId = 'onnx-gte-multilingual-reranker-base-int8';
  static const String bgeRerankerV2M3Id = 'onnx-bge-reranker-v2-m3-int8';
  static const String msMarcoMiniLmRerankerId = 'onnx-ms-marco-minilm-l6-v2-int8';

  static const List<ModelCatalogEntry> entries = [
    ModelCatalogEntry(
      id: multilingualMiniLmId,
      name: 'Multilingual MiniLM L12 v2 (INT8)',
      description: 'Compact 50+ language sentence embedding model optimized for fast indexing and low-memory devices.',
      role: ModelRole.embedding,
      architecture: 'bert-minilm-multilingual',
      quantization: 'INT8',
      license: 'Apache-2.0',
      languagesSummary: '50+ languages (English, Arabic, Persian, European, CJK)',
      sizeBytes: 118308126,
      estimatedRamBytes: 220 * 1024 * 1024,
      embeddingDimensions: 384,
      maxSequenceLength: 128,
      poolingStrategy: EmbeddingPoolingStrategy.mean,
      recommendedProfile: SearchPerformanceProfile.fast,
      downloadUrl: 'https://huggingface.co/Xenova/paraphrase-multilingual-MiniLM-L12-v2/resolve/main/onnx/model_quantized.onnx',
      tokenizerUrl: 'https://huggingface.co/Xenova/paraphrase-multilingual-MiniLM-L12-v2/resolve/main/tokenizer.json',
    ),
    ModelCatalogEntry(
      id: multilingualE5SmallId,
      name: 'Multilingual E5 Small (INT8)',
      description: 'Balanced 100+ language retrieval model using query/passage prompting for strong cross-lingual recall.',
      role: ModelRole.embedding,
      architecture: 'xlm-roberta-e5-small',
      quantization: 'INT8',
      license: 'MIT',
      languagesSummary: '100+ languages (English, Persian, Arabic, European, CJK)',
      sizeBytes: 118308185,
      estimatedRamBytes: 260 * 1024 * 1024,
      embeddingDimensions: 384,
      maxSequenceLength: 512,
      poolingStrategy: EmbeddingPoolingStrategy.mean,
      queryPrefix: 'query: ',
      passagePrefix: 'passage: ',
      recommendedProfile: SearchPerformanceProfile.balanced,
      downloadUrl: 'https://huggingface.co/Xenova/multilingual-e5-small/resolve/main/onnx/model_quantized.onnx',
      tokenizerUrl: 'https://huggingface.co/Xenova/multilingual-e5-small/resolve/main/tokenizer.json',
    ),
    ModelCatalogEntry(
      id: multilingualE5BaseId,
      name: 'Multilingual E5 Base (INT8)',
      description: 'Higher-capacity 768-dimension multilingual model for technical documentation and nuanced conceptual queries.',
      role: ModelRole.embedding,
      architecture: 'xlm-roberta-e5-base',
      quantization: 'INT8',
      license: 'MIT',
      languagesSummary: '100+ languages (English, Persian, Arabic, European, CJK)',
      sizeBytes: 278647662,
      estimatedRamBytes: 520 * 1024 * 1024,
      embeddingDimensions: 768,
      maxSequenceLength: 512,
      poolingStrategy: EmbeddingPoolingStrategy.mean,
      queryPrefix: 'query: ',
      passagePrefix: 'passage: ',
      recommendedProfile: SearchPerformanceProfile.highQuality,
      downloadUrl: 'https://huggingface.co/Xenova/multilingual-e5-base/resolve/main/onnx/model_quantized.onnx',
      tokenizerUrl: 'https://huggingface.co/Xenova/multilingual-e5-base/resolve/main/tokenizer.json',
    ),
    ModelCatalogEntry(
      id: msMarcoMiniLmRerankerId,
      name: 'MS MARCO MiniLM L6 v2 Reranker (INT8)',
      description: 'Ultra-lightweight 22 MB local cross-encoder reranker ideal for fast passage reranking on mobile and laptops.',
      role: ModelRole.reranker,
      architecture: 'bert-minilm-cross-encoder',
      quantization: 'INT8',
      license: 'Apache-2.0',
      languagesSummary: 'English & Latin technical documentation (fast low-RAM cross-encoder)',
      sizeBytes: 23143499,
      estimatedRamBytes: 96 * 1024 * 1024,
      maxSequenceLength: 512,
      poolingStrategy: EmbeddingPoolingStrategy.cls,
      recommendedProfile: SearchPerformanceProfile.balanced,
      downloadUrl: 'https://huggingface.co/Xenova/ms-marco-MiniLM-L-6-v2/resolve/main/onnx/model_quantized.onnx',
      tokenizerUrl: 'https://huggingface.co/Xenova/ms-marco-MiniLM-L-6-v2/resolve/main/tokenizer.json',
    ),
    ModelCatalogEntry(
      id: multilingualRerankerId,
      name: 'GTE Multilingual Reranker Base (INT8)',
      description:
          'Balanced 70+ language local cross-encoder reranker that rescores top hybrid passages for strong multilingual precision.',
      role: ModelRole.reranker,
      architecture: 'gte-multilingual-cross-encoder',
      quantization: 'INT8',
      license: 'Apache-2.0',
      languagesSummary: '70+ languages (English, Persian, Arabic, European, CJK)',
      sizeBytes: 340858200,
      estimatedRamBytes: 560 * 1024 * 1024,
      maxSequenceLength: 512,
      poolingStrategy: EmbeddingPoolingStrategy.cls,
      recommendedProfile: SearchPerformanceProfile.highQuality,
      downloadUrl: 'https://huggingface.co/onnx-community/gte-multilingual-reranker-base/resolve/main/onnx/model_int8.onnx',
      tokenizerUrl: 'https://huggingface.co/onnx-community/gte-multilingual-reranker-base/resolve/main/tokenizer.json',
    ),
    ModelCatalogEntry(
      id: bgeRerankerV2M3Id,
      name: 'BGE Reranker v2 M3 Multilingual (INT8)',
      description: 'High-accuracy 100+ language XLM-RoBERTa cross-encoder reranker for desktop and high-RAM devices.',
      role: ModelRole.reranker,
      architecture: 'xlm-roberta-cross-encoder',
      quantization: 'INT8',
      license: 'Apache-2.0',
      languagesSummary: '100+ languages (English, Persian, Arabic, European, CJK)',
      sizeBytes: 570727094,
      estimatedRamBytes: 850 * 1024 * 1024,
      maxSequenceLength: 512,
      poolingStrategy: EmbeddingPoolingStrategy.cls,
      recommendedProfile: SearchPerformanceProfile.highQuality,
      downloadUrl: 'https://huggingface.co/onnx-community/bge-reranker-v2-m3-ONNX/resolve/main/onnx/model_int8.onnx',
      tokenizerUrl: 'https://huggingface.co/onnx-community/bge-reranker-v2-m3-ONNX/resolve/main/tokenizer.json',
    ),
  ];

  static List<ModelCatalogEntry> forRole(ModelRole role) => [
    for (final entry in entries)
      if (entry.role == role) entry,
  ];

  static ModelCatalogEntry? findById(String id) {
    for (final entry in entries) {
      if (entry.id == id) return entry;
    }
    return null;
  }
}

/// Curated catalog of maintained, permissively licensed local GGUF conversational
/// LLMs executed in-app via `llama.cpp`.
///
/// Nothing in this catalog is downloaded or loaded without an explicit user action.
abstract final class LocalLlmCatalog {
  static const String qwen2515bQ4Id = 'gguf-qwen2.5-1.5b-instruct-q4-k-m';
  static const String llama323bQ4Id = 'gguf-llama-3.2-3b-instruct-q4-k-m';
  static const String gemma34bQ4Id = 'gguf-gemma-3-4b-it-q4-k-m';
  static const String qwen257bQ4Id = 'gguf-qwen2.5-7b-instruct-q4-k-m';

  static const List<ModelCatalogEntry> entries = [
    ModelCatalogEntry(
      id: qwen2515bQ4Id,
      name: 'Qwen 2.5 1.5B Instruct (Q4_K_M)',
      description: 'Lightweight multilingual 1.5B assistant with fast token streaming and low memory footprint for mobile & laptops.',
      role: ModelRole.chatLlm,
      format: ModelFormat.gguf,
      architecture: 'qwen2',
      quantization: 'Q4_K_M',
      license: 'Apache-2.0',
      languagesSummary: '29+ languages (English, Persian, Arabic, European, CJK)',
      parameterLabel: '1.5B',
      sizeBytes: 1117320736,
      estimatedRamBytes: 1850 * 1024 * 1024,
      maxSequenceLength: 32768,
      recommendedProfile: SearchPerformanceProfile.fast,
      downloadUrl: 'https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/qwen2.5-1.5b-instruct-q4_k_m.gguf',
    ),
    ModelCatalogEntry(
      id: llama323bQ4Id,
      name: 'Llama 3.2 3B Instruct (Q4_K_M)',
      description: 'Balanced 3B instruction model for structured document summaries, comparisons, and everyday offline reasoning.',
      role: ModelRole.chatLlm,
      format: ModelFormat.gguf,
      architecture: 'llama',
      quantization: 'Q4_K_M',
      license: 'Llama-3.2',
      languagesSummary: 'Multilingual (English, German, French, Spanish, Italian, Portuguese, Hindi, Thai)',
      parameterLabel: '3B',
      sizeBytes: 2019377696,
      estimatedRamBytes: 2950 * 1024 * 1024,
      maxSequenceLength: 131072,
      recommendedProfile: SearchPerformanceProfile.balanced,
      downloadUrl: 'https://huggingface.co/bartowski/Llama-3.2-3B-Instruct-GGUF/resolve/main/Llama-3.2-3B-Instruct-Q4_K_M.gguf',
    ),
    ModelCatalogEntry(
      id: gemma34bQ4Id,
      name: 'Gemma 3 4B Instruct (Q4_K_M)',
      description: 'Strong 4B multilingual model suited for 8 GB+ laptops and modern high-RAM Android devices.',
      role: ModelRole.chatLlm,
      format: ModelFormat.gguf,
      architecture: 'gemma3',
      quantization: 'Q4_K_M',
      license: 'Gemma-Terms',
      languagesSummary: '140+ languages including English, Persian, Arabic, European, CJK',
      parameterLabel: '4B',
      sizeBytes: 2489758112,
      estimatedRamBytes: 3650 * 1024 * 1024,
      maxSequenceLength: 131072,
      recommendedProfile: SearchPerformanceProfile.balanced,
      downloadUrl: 'https://huggingface.co/bartowski/google_gemma-3-4b-it-GGUF/resolve/main/google_gemma-3-4b-it-Q4_K_M.gguf',
    ),
    ModelCatalogEntry(
      id: qwen257bQ4Id,
      name: 'Qwen 2.5 7B Instruct (Q4_K_M)',
      description: 'Desktop-class 7B technical analysis & reasoning model for 12 GB+ RAM hosts with optional Vulkan/CUDA offload.',
      role: ModelRole.chatLlm,
      format: ModelFormat.gguf,
      architecture: 'qwen2',
      quantization: 'Q4_K_M',
      license: 'Apache-2.0',
      languagesSummary: '29+ languages (English, Persian, Arabic, European, CJK)',
      parameterLabel: '7B',
      sizeBytes: 4683073248,
      estimatedRamBytes: 6400 * 1024 * 1024,
      maxSequenceLength: 32768,
      recommendedProfile: SearchPerformanceProfile.highQuality,
      downloadUrl: 'https://huggingface.co/bartowski/Qwen2.5-7B-Instruct-GGUF/resolve/main/Qwen2.5-7B-Instruct-Q4_K_M.gguf',
    ),
  ];

  static ModelCatalogEntry? findById(String id) {
    for (final entry in entries) {
      if (entry.id == id) return entry;
    }
    return null;
  }
}

/// Curated catalog of Apache-2.0 offline Tesseract LSTM language packs installable
/// directly inside FolioAgent (featuring Persian / Farsi Fast & High Accuracy models).
///
/// Nothing in this catalog is downloaded automatically.
abstract final class OcrLanguagePackCatalog {
  static const String persianFastId = 'ocr-tesseract-fas-fast';
  static const String persianBestId = 'ocr-tesseract-fas-best';
  static const String englishFastId = 'ocr-tesseract-eng-fast';
  static const String arabicFastId = 'ocr-tesseract-ara-fast';
  static const String germanFastId = 'ocr-tesseract-deu-fast';
  static const String frenchFastId = 'ocr-tesseract-fra-fast';
  static const String spanishFastId = 'ocr-tesseract-spa-fast';
  static const String turkishFastId = 'ocr-tesseract-tur-fast';
  static const String russianFastId = 'ocr-tesseract-rus-fast';

  static const List<ModelCatalogEntry> entries = [
    ModelCatalogEntry(
      id: persianFastId,
      name: 'Persian (Farsi) OCR — Fast LSTM',
      description: 'Compact, fast offline Persian/Farsi Tesseract LSTM pack for scanned Persian PDFs and images.',
      role: ModelRole.ocr,
      format: ModelFormat.traineddata,
      architecture: 'tesseract-lstm-fast',
      quantization: 'INT8 LSTM',
      license: 'Apache-2.0',
      languagesSummary: 'Persian / Farsi (fas · RTL script)',
      sizeBytes: 431500,
      estimatedRamBytes: 64 * 1024 * 1024,
      maxSequenceLength: 0,
      recommendedProfile: SearchPerformanceProfile.fast,
      downloadUrl: 'https://raw.githubusercontent.com/tesseract-ocr/tessdata_fast/main/fas.traineddata',
      ocrLanguageCode: 'fas',
    ),
    ModelCatalogEntry(
      id: persianBestId,
      name: 'Persian (Farsi) OCR — High Accuracy',
      description: 'Full-precision Persian/Farsi Tesseract LSTM pack for dense scanned Persian books, contracts, and small print.',
      role: ModelRole.ocr,
      format: ModelFormat.traineddata,
      architecture: 'tesseract-lstm-best',
      quantization: 'FP32 LSTM',
      license: 'Apache-2.0',
      languagesSummary: 'Persian / Farsi (fas · RTL script · high accuracy)',
      sizeBytes: 3325955,
      estimatedRamBytes: 128 * 1024 * 1024,
      maxSequenceLength: 0,
      recommendedProfile: SearchPerformanceProfile.highQuality,
      downloadUrl: 'https://raw.githubusercontent.com/tesseract-ocr/tessdata_best/main/fas.traineddata',
      ocrLanguageCode: 'fas',
    ),
    ModelCatalogEntry(
      id: englishFastId,
      name: 'English OCR — Fast LSTM',
      description: 'Offline English Tesseract LSTM language pack — pair with Persian for bilingual English + Persian documents.',
      role: ModelRole.ocr,
      format: ModelFormat.traineddata,
      architecture: 'tesseract-lstm-fast',
      quantization: 'INT8 LSTM',
      license: 'Apache-2.0',
      languagesSummary: 'English (eng · Latin script)',
      sizeBytes: 4113088,
      estimatedRamBytes: 64 * 1024 * 1024,
      maxSequenceLength: 0,
      recommendedProfile: SearchPerformanceProfile.fast,
      downloadUrl: 'https://raw.githubusercontent.com/tesseract-ocr/tessdata_fast/main/eng.traineddata',
      ocrLanguageCode: 'eng',
    ),
    ModelCatalogEntry(
      id: arabicFastId,
      name: 'Arabic OCR — Fast LSTM',
      description: 'Compact offline Arabic Tesseract LSTM language pack for scanned Arabic documents and images.',
      role: ModelRole.ocr,
      format: ModelFormat.traineddata,
      architecture: 'tesseract-lstm-fast',
      quantization: 'INT8 LSTM',
      license: 'Apache-2.0',
      languagesSummary: 'Arabic (ara · RTL script)',
      sizeBytes: 1432056,
      estimatedRamBytes: 64 * 1024 * 1024,
      maxSequenceLength: 0,
      recommendedProfile: SearchPerformanceProfile.fast,
      downloadUrl: 'https://raw.githubusercontent.com/tesseract-ocr/tessdata_fast/main/ara.traineddata',
      ocrLanguageCode: 'ara',
    ),
    ModelCatalogEntry(
      id: germanFastId,
      name: 'German OCR — Fast LSTM',
      description: 'Offline German Tesseract LSTM pack for scanned documents and images.',
      role: ModelRole.ocr,
      format: ModelFormat.traineddata,
      architecture: 'tesseract-lstm-fast',
      quantization: 'INT8 LSTM',
      license: 'Apache-2.0',
      languagesSummary: 'German (deu)',
      sizeBytes: 1525436,
      estimatedRamBytes: 64 * 1024 * 1024,
      maxSequenceLength: 0,
      recommendedProfile: SearchPerformanceProfile.fast,
      downloadUrl: 'https://raw.githubusercontent.com/tesseract-ocr/tessdata_fast/main/deu.traineddata',
      ocrLanguageCode: 'deu',
    ),
    ModelCatalogEntry(
      id: frenchFastId,
      name: 'French OCR — Fast LSTM',
      description: 'Offline French Tesseract LSTM pack for scanned documents and images.',
      role: ModelRole.ocr,
      format: ModelFormat.traineddata,
      architecture: 'tesseract-lstm-fast',
      quantization: 'INT8 LSTM',
      license: 'Apache-2.0',
      languagesSummary: 'French (fra)',
      sizeBytes: 1130365,
      estimatedRamBytes: 64 * 1024 * 1024,
      maxSequenceLength: 0,
      recommendedProfile: SearchPerformanceProfile.fast,
      downloadUrl: 'https://raw.githubusercontent.com/tesseract-ocr/tessdata_fast/main/fra.traineddata',
      ocrLanguageCode: 'fra',
    ),
    ModelCatalogEntry(
      id: spanishFastId,
      name: 'Spanish OCR — Fast LSTM',
      description: 'Offline Spanish Tesseract LSTM pack for scanned documents and images.',
      role: ModelRole.ocr,
      format: ModelFormat.traineddata,
      architecture: 'tesseract-lstm-fast',
      quantization: 'INT8 LSTM',
      license: 'Apache-2.0',
      languagesSummary: 'Spanish (spa)',
      sizeBytes: 2294433,
      estimatedRamBytes: 64 * 1024 * 1024,
      maxSequenceLength: 0,
      recommendedProfile: SearchPerformanceProfile.fast,
      downloadUrl: 'https://raw.githubusercontent.com/tesseract-ocr/tessdata_fast/main/spa.traineddata',
      ocrLanguageCode: 'spa',
    ),
    ModelCatalogEntry(
      id: turkishFastId,
      name: 'Turkish OCR — Fast LSTM',
      description: 'Offline Turkish Tesseract LSTM pack for scanned documents and images.',
      role: ModelRole.ocr,
      format: ModelFormat.traineddata,
      architecture: 'tesseract-lstm-fast',
      quantization: 'INT8 LSTM',
      license: 'Apache-2.0',
      languagesSummary: 'Turkish (tur)',
      sizeBytes: 4550554,
      estimatedRamBytes: 64 * 1024 * 1024,
      maxSequenceLength: 0,
      recommendedProfile: SearchPerformanceProfile.fast,
      downloadUrl: 'https://raw.githubusercontent.com/tesseract-ocr/tessdata_fast/main/tur.traineddata',
      ocrLanguageCode: 'tur',
    ),
    ModelCatalogEntry(
      id: russianFastId,
      name: 'Russian OCR — Fast LSTM',
      description: 'Offline Russian Tesseract LSTM pack for scanned Cyrillic documents and images.',
      role: ModelRole.ocr,
      format: ModelFormat.traineddata,
      architecture: 'tesseract-lstm-fast',
      quantization: 'INT8 LSTM',
      license: 'Apache-2.0',
      languagesSummary: 'Russian (rus · Cyrillic script)',
      sizeBytes: 3861738,
      estimatedRamBytes: 64 * 1024 * 1024,
      maxSequenceLength: 0,
      recommendedProfile: SearchPerformanceProfile.fast,
      downloadUrl: 'https://raw.githubusercontent.com/tesseract-ocr/tessdata_fast/main/rus.traineddata',
      ocrLanguageCode: 'rus',
    ),
  ];

  static ModelCatalogEntry? findById(String id) {
    for (final entry in entries) {
      if (entry.id == id) return entry;
    }
    return null;
  }

  /// Returns the recommended lightweight fast pack for ISO-639-3 [languageCode].
  static ModelCatalogEntry? findFastPackForLanguage(String languageCode) {
    final normalized = languageCode.trim().toLowerCase();
    for (final entry in entries) {
      if (entry.ocrLanguageCode == normalized && entry.architecture == 'tesseract-lstm-fast') {
        return entry;
      }
    }
    return null;
  }
}

/// Curated opt-in neural ONNX OCR bundles from `llamaindex/OCRia-nano` (v1.5.1).
///
/// Licensed under the OCRia-nano Model License (modified AI Pubs Open RAIL-M):
/// free for personal, research, and commercial use (< \$2M annual revenue &
/// < \$2M funding); commercial license required to compete with LlamaParse/LlamaCloud.
/// Never downloaded automatically.
///
/// Pinned to an immutable Hugging Face commit SHA so upstream pushes to `main`
/// never cause SHA-256 verification mismatches.
abstract final class OcriaNanoCatalog {
  static const String pinnedRevision = '10a92129ae8185c0b46404e72b6130b127465824';
  static const String baseUrl = 'https://huggingface.co/llamaindex/OCRia-nano/resolve/$pinnedRevision';
  static const String coreId = 'ocr-ocria-nano-1.5-core';
  static const String fullId = 'ocr-ocria-nano-1.5-full';
  static const String licenseName = 'OCRia-nano Model License (RAIL-M)';
  static const String licenseSummary =
      'Free for personal, academic, and commercial use under \$2M annual revenue & \$2M funding. '
      'Commercial license required if competing with LlamaParse/LlamaCloud.';

  static const List<ModelBundleFile> coreFiles = [
    ModelBundleFile(relativePath: 'config.json', downloadUrl: '$baseUrl/config.json', sizeBytes: 655),
    ModelBundleFile(relativePath: 'det.meta.json', downloadUrl: '$baseUrl/det.meta.json', sizeBytes: 17),
    ModelBundleFile(
      relativePath: 'det.onnx',
      downloadUrl: '$baseUrl/det.onnx',
      sizeBytes: 1841589,
      expectedSha256: 'd25798f552d3a8f593d569ebfe4abc0b51b4f546e77dc310dbe49148b1efc3a0',
    ),
    ModelBundleFile(
      relativePath: 'router.onnx',
      downloadUrl: '$baseUrl/router.onnx',
      sizeBytes: 159029,
      expectedSha256: 'daccb2e3ce3891b7cb95037ada3861e05fd288d7678d2a1e662d9483e04dd361',
    ),
    ModelBundleFile(relativePath: 'rec_latin.meta.json', downloadUrl: '$baseUrl/rec_latin.meta.json', sizeBytes: 36),
    ModelBundleFile(relativePath: 'rec_latin.charset.json', downloadUrl: '$baseUrl/rec_latin.charset.json', sizeBytes: 5106),
    ModelBundleFile(
      relativePath: 'rec_latin.onnx',
      downloadUrl: '$baseUrl/rec_latin.onnx',
      sizeBytes: 4908333,
      expectedSha256: '98c4d195af6f9926c96ee0d7c87f5d0dea77f9b868ffb5cba79a616fc5483cc8',
    ),
    ModelBundleFile(relativePath: 'rec_rtl.meta.json', downloadUrl: '$baseUrl/rec_rtl.meta.json', sizeBytes: 35),
    ModelBundleFile(relativePath: 'rec_rtl.charset.json', downloadUrl: '$baseUrl/rec_rtl.charset.json', sizeBytes: 1876),
    ModelBundleFile(
      relativePath: 'rec_rtl.onnx',
      downloadUrl: '$baseUrl/rec_rtl.onnx',
      sizeBytes: 4709843,
      expectedSha256: 'ea55848a6f1c75c60a5a6cd4501394bc4679ec8b9fb409f0444ea9e5b0e92fee',
    ),
  ];

  static const List<ModelBundleFile> extraFullFiles = [
    ModelBundleFile(relativePath: 'rec_cjk.meta.json', downloadUrl: '$baseUrl/rec_cjk.meta.json', sizeBytes: 36),
    ModelBundleFile(relativePath: 'rec_cjk.charset.json', downloadUrl: '$baseUrl/rec_cjk.charset.json', sizeBytes: 43274),
    ModelBundleFile(
      relativePath: 'rec_cjk.onnx',
      downloadUrl: '$baseUrl/rec_cjk.onnx',
      sizeBytes: 5533963,
      expectedSha256: '075fc393410aaa706f1230932e83550c20bcb86ef09f6d37711c705befa0997b',
    ),
    ModelBundleFile(relativePath: 'rec_world.meta.json', downloadUrl: '$baseUrl/rec_world.meta.json', sizeBytes: 36),
    ModelBundleFile(relativePath: 'rec_world.charset.json', downloadUrl: '$baseUrl/rec_world.charset.json', sizeBytes: 11602),
    ModelBundleFile(
      relativePath: 'rec_world.onnx',
      downloadUrl: '$baseUrl/rec_world.onnx',
      sizeBytes: 11030166,
      expectedSha256: '196a9a0da8a6503ce5ba6cab2eea6338c06b90ed1788393463cfbc677a341143',
    ),
  ];

  static const List<ModelBundleFile> fullFiles = [...coreFiles, ...extraFullFiles];

  static const int coreSizeBytes = 11626519;
  static const int fullSizeBytes = 28245596;

  static const List<ModelCatalogEntry> entries = [
    ModelCatalogEntry(
      id: coreId,
      name: 'OCRia-nano 1.5 — Core (Latin + Persian/Arabic RTL)',
      description:
          'Fast in-app ONNX neural OCR with automatic script & orientation detection. Runs 100% offline on CPU with zero external Tesseract setup.',
      role: ModelRole.ocr,
      format: ModelFormat.onnx,
      architecture: 'ocria-nano-1.5-core',
      quantization: 'INT8 ONNX',
      license: licenseName,
      languagesSummary: 'English, European Latin, Persian (Farsi), Arabic & Hebrew (auto-routed)',
      sizeBytes: coreSizeBytes,
      estimatedRamBytes: 160 * 1024 * 1024,
      maxSequenceLength: 0,
      recommendedProfile: SearchPerformanceProfile.balanced,
      downloadUrl: '$baseUrl/config.json',
      bundleFiles: coreFiles,
    ),
    ModelCatalogEntry(
      id: fullId,
      name: 'OCRia-nano 1.5 — Full (All World Scripts)',
      description:
          'Complete multilingual ONNX neural OCR adding Chinese/Japanese/Korean (CJK) and 17+ World scripts (Cyrillic, Devanagari, Greek, Thai, etc.).',
      role: ModelRole.ocr,
      format: ModelFormat.onnx,
      architecture: 'ocria-nano-1.5-full',
      quantization: 'INT8 ONNX',
      license: licenseName,
      languagesSummary: 'Latin, Persian/Arabic/Hebrew RTL, CJK & 17+ global scripts (auto-routed)',
      sizeBytes: fullSizeBytes,
      estimatedRamBytes: 240 * 1024 * 1024,
      maxSequenceLength: 0,
      recommendedProfile: SearchPerformanceProfile.highQuality,
      downloadUrl: '$baseUrl/config.json',
      bundleFiles: fullFiles,
    ),
  ];

  static ModelCatalogEntry? findById(String id) {
    for (final entry in entries) {
      if (entry.id == id) return entry;
    }
    return null;
  }
}

/// Curated opt-in Vision-Language OCR models executed locally via `llama.cpp`
/// multimodal projector (`mmproj`) support (`llamadart`).
///
/// Never downloaded automatically.
abstract final class VlmOcrCatalog {
  static const String paddleOcrVl18GgufId = 'ocr-paddleocr-vl-1.8-gguf';
  static const String paddleOcrVl18BaseUrl = 'https://huggingface.co/PaddlePaddle/PaddleOCR-VL-1.8-GGUF/resolve/main';

  static const List<ModelBundleFile> paddleOcrVl18Files = [
    ModelBundleFile(
      relativePath: 'PaddleOCR-VL-1.8-GGUF.gguf',
      downloadUrl: '$paddleOcrVl18BaseUrl/PaddleOCR-VL-1.8-GGUF.gguf',
      sizeBytes: 981467136,
    ),
    ModelBundleFile(
      relativePath: 'PaddleOCR-VL-1.8-GGUF-mmproj.gguf',
      downloadUrl: '$paddleOcrVl18BaseUrl/PaddleOCR-VL-1.8-GGUF-mmproj.gguf',
      sizeBytes: 924844032,
    ),
  ];

  static const int paddleOcrVl18SizeBytes = 1906311168;

  static const List<ModelCatalogEntry> entries = [
    ModelCatalogEntry(
      id: paddleOcrVl18GgufId,
      name: 'PaddleOCR-VL 1.8 (0.9B · GGUF)',
      description:
          'High-accuracy 0.9B multilingual vision-language OCR model (text, tables, formulas, handwriting & RTL scripts) executed offline via llama.cpp.',
      role: ModelRole.ocr,
      format: ModelFormat.gguf,
      architecture: 'paddleocr-vl-1.8',
      quantization: 'BF16 GGUF',
      license: 'Apache-2.0',
      languagesSummary: '109+ languages (English, Persian, Arabic, European, CJK · tables & formulas)',
      parameterLabel: '0.9B',
      sizeBytes: paddleOcrVl18SizeBytes,
      estimatedRamBytes: 2660 * 1024 * 1024,
      maxSequenceLength: 16384,
      recommendedProfile: SearchPerformanceProfile.highQuality,
      downloadUrl: '$paddleOcrVl18BaseUrl/PaddleOCR-VL-1.8-GGUF.gguf',
      bundleFiles: paddleOcrVl18Files,
    ),
  ];

  static ModelCatalogEntry? findById(String id) {
    for (final entry in entries) {
      if (entry.id == id) return entry;
    }
    return null;
  }
}

/// Curated opt-in quantized ONNX Speech-to-Text (Whisper / Moonshine) packs.
///
/// Never downloaded automatically; enables offline transcription of
/// `.mp3`, `.wav`, `.m4a`, `.ogg`, and `.flac` voice memos and lectures.
abstract final class SpeechToTextCatalog {
  static const List<ModelCatalogEntry> entries = [
    ModelCatalogEntry(
      id: 'whisper-tiny-int8-onnx',
      name: 'Whisper Tiny (Multilingual Int8 ONNX)',
      description: 'Fast 39M-parameter multilingual offline speech-to-text pack for voice memos and lectures with timestamped segments.',
      role: ModelRole.speechToText,
      format: ModelFormat.onnx,
      architecture: 'whisper',
      quantization: 'INT8',
      license: 'MIT',
      languagesSummary: '99 languages (EN, FA, AR, DE, FR, ES, ZH, JA...)',
      sizeBytes: 42 * 1024 * 1024,
      estimatedRamBytes: 240 * 1024 * 1024,
      maxSequenceLength: 448,
      recommendedProfile: SearchPerformanceProfile.fast,
      downloadUrl: 'https://huggingface.co/onnx-community/whisper-tiny/resolve/main/onnx/encoder_model_quantized.onnx',
      tokenizerUrl: 'https://huggingface.co/onnx-community/whisper-tiny/resolve/main/tokenizer.json',
      parameterLabel: '39M',
    ),
    ModelCatalogEntry(
      id: 'moonshine-tiny-int8-onnx',
      name: 'Moonshine Tiny (English Fast Int8 ONNX)',
      description: 'Ultra-low-latency variable-length ASR model optimized for short voice notes and mobile CPUs.',
      role: ModelRole.speechToText,
      format: ModelFormat.onnx,
      architecture: 'moonshine',
      quantization: 'INT8',
      license: 'MIT',
      languagesSummary: 'English',
      sizeBytes: 28 * 1024 * 1024,
      estimatedRamBytes: 180 * 1024 * 1024,
      maxSequenceLength: 448,
      recommendedProfile: SearchPerformanceProfile.fast,
      downloadUrl: 'https://huggingface.co/onnx-community/moonshine-tiny-ONNX/resolve/main/onnx/encoder_model_quantized.onnx',
      tokenizerUrl: 'https://huggingface.co/onnx-community/moonshine-tiny-ONNX/resolve/main/tokenizer.json',
      parameterLabel: '27M',
    ),
  ];

  static ModelCatalogEntry? findById(String id) {
    for (final entry in entries) {
      if (entry.id == id) return entry;
    }
    return null;
  }
}

/// Unified lookup across ONNX (embedding/reranker/STT), GGUF (Chat LLM & VLM OCR), OCRia-nano ONNX, and Tesseract OCR pack catalogs.
abstract final class ModelCatalogRegistry {
  static List<ModelCatalogEntry> get allEntries => [
    ...EmbeddingModelCatalog.entries,
    ...LocalLlmCatalog.entries,
    ...OcrLanguagePackCatalog.entries,
    ...OcriaNanoCatalog.entries,
    ...VlmOcrCatalog.entries,
    ...SpeechToTextCatalog.entries,
  ];

  static List<ModelCatalogEntry> forRole(ModelRole role) => switch (role) {
    ModelRole.embedding || ModelRole.reranker => EmbeddingModelCatalog.forRole(role),
    ModelRole.chatLlm => LocalLlmCatalog.entries,
    ModelRole.ocr => OcrLanguagePackCatalog.entries,
    ModelRole.speechToText => SpeechToTextCatalog.entries,
  };

  static ModelCatalogEntry? findById(String id) =>
      EmbeddingModelCatalog.findById(id) ??
      LocalLlmCatalog.findById(id) ??
      OcrLanguagePackCatalog.findById(id) ??
      OcriaNanoCatalog.findById(id) ??
      VlmOcrCatalog.findById(id) ??
      SpeechToTextCatalog.findById(id);
}
