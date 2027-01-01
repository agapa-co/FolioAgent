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
  final OcrHardwareTier? ocrTier;
  final bool isTierPrimary;
  final String? ocrPrompt;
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
    this.ocrTier,
    this.isTierPrimary = false,
    this.ocrPrompt,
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
    if (ocrTier != null) 'ocrTier': ocrTier!.storageKey,
    if (isTierPrimary) 'isTierPrimary': true,
    if (ocrPrompt != null) 'ocrPrompt': ocrPrompt,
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
      ocrTier: OcrHardwareTier.fromStorageKey((raw['ocrTier'] as String?)?.trim()),
      isTierPrimary: raw['isTierPrimary'] == true,
      ocrPrompt: raw['ocrPrompt'] is String ? raw['ocrPrompt'] as String : null,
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
      ocrTier: OcrHardwareTier.eco,
      isTierPrimary: true,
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
      ocrTier: OcrHardwareTier.eco,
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

/// Curated opt-in Vision-Language OCR models across Low, Medium, High, Very High,
/// and Ultra hardware tiers, executed locally via `llama.cpp` multimodal projector
/// (`mmproj`) support (`llamadart`).
///
/// Never downloaded automatically.
abstract final class VlmOcrCatalog {
  static const String markdownPrompt =
      'Extract and transcribe all text, tables, and formulas from this document image verbatim in Markdown. '
      'Preserve the original language, script, and reading order without translating or summarizing.';

  // Low tier (6–8 GB RAM · Mobile & thin laptops)
  static const String lightOnOcr308bGgufId = 'ocr-lightonocr-3-0.8b-gguf';
  static const String glmOcr09bGgufId = 'ocr-glm-ocr-0.9b-gguf';
  static const String paddleOcrVl18GgufId = 'ocr-paddleocr-vl-1.8-gguf';

  // Medium tier (8–16 GB RAM · Flagship mobile & laptops)
  static const String dotsOcr3bGgufId = 'ocr-dots-ocr-3b-gguf';
  static const String qwen352bOcrGgufId = 'ocr-qwen3.5-2b-gguf';
  static const String deepSeekOcr3bGgufId = 'ocr-deepseek-ocr-3b-gguf';

  // High tier (16 GB RAM · Apple Silicon or 6–8 GB GPU)
  static const String lightOnOcr34bGgufId = 'ocr-lightonocr-3-4b-gguf';
  static const String qianfanOcr4bGgufId = 'ocr-qianfan-ocr-4b-gguf';
  static const String chandraOcr2GgufId = 'ocr-chandra-ocr-2-gguf';

  // Very High tier (24–32 GB RAM · 10–16 GB GPU desktop)
  static const String qwen359bOcrGgufId = 'ocr-qwen3.5-9b-gguf';
  static const String olmOcr27bGgufId = 'ocr-olmocr-2-7b-gguf';

  // Ultra tier (32–64+ GB RAM · 24 GB+ GPU workstation)
  static const String qwen3527bOcrGgufId = 'ocr-qwen3.5-27b-gguf';
  static const String gemma426bMoeOcrGgufId = 'ocr-gemma-4-26b-a4b-gguf';
  static const String gemma431bOcrGgufId = 'ocr-gemma-4-31b-gguf';

  static const String _lightOn08bBase = 'https://huggingface.co/richardyoung/LightOnOCR-3-0.8B-GGUF/resolve/main';
  static const String _glmOcrBase = 'https://huggingface.co/ggml-org/GLM-OCR-GGUF/resolve/main';
  static const String paddleOcrVl18BaseUrl = 'https://huggingface.co/PaddlePaddle/PaddleOCR-VL-1.8-GGUF/resolve/main';
  static const String _dotsOcrBase = 'https://huggingface.co/ggml-org/dots.ocr-GGUF/resolve/main';
  static const String _qwen352bBase = 'https://huggingface.co/unsloth/Qwen3.5-2B-GGUF/resolve/main';
  static const String _deepSeekOcrBase = 'https://huggingface.co/ggml-org/DeepSeek-OCR-GGUF/resolve/main';
  static const String _lightOn4bBase = 'https://huggingface.co/richardyoung/LightOnOCR-3-4B-GGUF/resolve/main';
  static const String _qianfanOcrBase = 'https://huggingface.co/ggml-org/Qianfan-OCR-GGUF/resolve/main';
  static const String _chandra2Base = 'https://huggingface.co/mradermacher/chandra-ocr-2-GGUF/resolve/main';
  static const String _qwen359bBase = 'https://huggingface.co/unsloth/Qwen3.5-9B-GGUF/resolve/main';
  static const String _olmOcr27bBase = 'https://huggingface.co/lmstudio-community/olmOCR-2-7B-1025-GGUF/resolve/main';
  static const String _qwen3527bBase = 'https://huggingface.co/unsloth/Qwen3.5-27B-GGUF/resolve/main';
  static const String _gemma426bBase = 'https://huggingface.co/unsloth/gemma-4-26B-A4B-it-GGUF/resolve/main';
  static const String _gemma431bBase = 'https://huggingface.co/unsloth/gemma-4-31B-it-GGUF/resolve/main';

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
    // ── Low Tier ──────────────────────────────────────────────────────────────
    ModelCatalogEntry(
      id: lightOnOcr308bGgufId,
      name: 'LightOnOCR-3 0.8B (Q8_0 · GGUF)',
      description:
          'Fast end-to-end full-page Markdown OCR built on Qwen3.5 vision — handles tables, math, multi-column reading order & RTL cleanly on 6–8 GB devices.',
      role: ModelRole.ocr,
      format: ModelFormat.gguf,
      architecture: 'lightonocr-3-0.8b',
      quantization: 'Q8_0 + F16 mmproj',
      license: 'Apache-2.0',
      languagesSummary: 'Multilingual (English, European, Persian/Arabic RTL, CJK · tables & math)',
      parameterLabel: '0.8B',
      sizeBytes: 1016830752,
      estimatedRamBytes: 1650 * 1024 * 1024,
      maxSequenceLength: 16384,
      recommendedProfile: SearchPerformanceProfile.fast,
      downloadUrl: '$_lightOn08bBase/LightOnOCR-3-0.8B-Q8_0.gguf',
      ocrTier: OcrHardwareTier.low,
      isTierPrimary: true,
      ocrPrompt: '',
      bundleFiles: [
        ModelBundleFile(
          relativePath: 'LightOnOCR-3-0.8B-Q8_0.gguf',
          downloadUrl: '$_lightOn08bBase/LightOnOCR-3-0.8B-Q8_0.gguf',
          sizeBytes: 811843808,
          expectedSha256: '0d79549e53eb328c2d9fb52729cbbad0b274e7ffe97b12a8dc474613de3aba1b',
        ),
        ModelBundleFile(
          relativePath: 'mmproj-LightOnOCR-3-0.8B-F16.gguf',
          downloadUrl: '$_lightOn08bBase/mmproj-LightOnOCR-3-0.8B-F16.gguf',
          sizeBytes: 204986944,
          expectedSha256: '8d9c237ec8ac54b73f17f760f452b5d058c3ab472391ccaa0131705744017cdb',
        ),
      ],
    ),
    ModelCatalogEntry(
      id: glmOcr09bGgufId,
      name: 'GLM-OCR 0.9B (Q8_0 · GGUF)',
      description:
          'Top-scoring compact MIT-licensed OCR parser (~94.6 OmniDocBench) from ggml-org, strong on dense tables, formulas, receipts & natural-scene photos.',
      role: ModelRole.ocr,
      format: ModelFormat.gguf,
      architecture: 'glm-ocr-0.9b',
      quantization: 'Q8_0 + Q8_0 mmproj',
      license: 'MIT',
      languagesSummary: 'English, Chinese, European, Russian, Japanese & Korean · tables & photos',
      parameterLabel: '0.9B',
      sizeBytes: 1434837056,
      estimatedRamBytes: 2150 * 1024 * 1024,
      maxSequenceLength: 16384,
      recommendedProfile: SearchPerformanceProfile.balanced,
      downloadUrl: '$_glmOcrBase/GLM-OCR-Q8_0.gguf',
      ocrTier: OcrHardwareTier.low,
      ocrPrompt: 'Text Recognition:',
      bundleFiles: [
        ModelBundleFile(
          relativePath: 'GLM-OCR-Q8_0.gguf',
          downloadUrl: '$_glmOcrBase/GLM-OCR-Q8_0.gguf',
          sizeBytes: 950433408,
          expectedSha256: '45bc244a6446aff850521dc41f18bc8d7105ad5f0c2c8c28af04e7cc4f4d50b1',
        ),
        ModelBundleFile(
          relativePath: 'mmproj-GLM-OCR-Q8_0.gguf',
          downloadUrl: '$_glmOcrBase/mmproj-GLM-OCR-Q8_0.gguf',
          sizeBytes: 484403648,
          expectedSha256: '9c4b58e33e316ed142eb5dcb41abec3844d3e6e5dc361ffb782c3fa9d175141f',
        ),
      ],
    ),
    ModelCatalogEntry(
      id: paddleOcrVl18GgufId,
      name: 'PaddleOCR-VL 1.8 (0.9B · GGUF)',
      description:
          '0.9B multilingual vision-language OCR model (text, tables, formulas, handwriting & RTL scripts) executed offline via llama.cpp.',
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
      ocrTier: OcrHardwareTier.low,
      ocrPrompt: 'OCR:',
      bundleFiles: paddleOcrVl18Files,
    ),

    // ── Medium Tier ───────────────────────────────────────────────────────────
    ModelCatalogEntry(
      id: dotsOcr3bGgufId,
      name: 'dots.ocr 3B (Q8_0 · GGUF)',
      description:
          'Purpose-built 100+ language end-to-end document parser from ggml-org uniting layout order, tables, formulas, and strong RTL / low-resource script OCR.',
      role: ModelRole.ocr,
      format: ModelFormat.gguf,
      architecture: 'dots.ocr-3b',
      quantization: 'Q8_0 + Q8_0 mmproj',
      license: 'MIT',
      languagesSummary: '100+ languages (English, Persian, Arabic, Hebrew, European, CJK · layouts & tables)',
      parameterLabel: '3B',
      sizeBytes: 3238598784,
      estimatedRamBytes: 4100 * 1024 * 1024,
      maxSequenceLength: 16384,
      recommendedProfile: SearchPerformanceProfile.balanced,
      downloadUrl: '$_dotsOcrBase/dots.ocr-Q8_0.gguf',
      ocrTier: OcrHardwareTier.medium,
      isTierPrimary: true,
      ocrPrompt: markdownPrompt,
      bundleFiles: [
        ModelBundleFile(
          relativePath: 'dots.ocr-Q8_0.gguf',
          downloadUrl: '$_dotsOcrBase/dots.ocr-Q8_0.gguf',
          sizeBytes: 1894530272,
          expectedSha256: '6f2db1a75215893760b7c7185d52f11715d2e0cb7bff9cefd3f6d409fa1de7e9',
        ),
        ModelBundleFile(
          relativePath: 'mmproj-dots.ocr-Q8_0.gguf',
          downloadUrl: '$_dotsOcrBase/mmproj-dots.ocr-Q8_0.gguf',
          sizeBytes: 1344068512,
          expectedSha256: '20d3d35bea3a64ead0b4b213f8db0de136e174bb5b75b8e85786c51e8e822423',
        ),
      ],
    ),
    ModelCatalogEntry(
      id: qwen352bOcrGgufId,
      name: 'Qwen 3.5 2B Vision OCR (Q4_K_M · GGUF)',
      description:
          'Lightweight 2B natively multimodal Qwen 3.5 model with 201-language coverage — crisp on Persian/Arabic RTL, mixed-script scans, and mobile/laptop RAM.',
      role: ModelRole.ocr,
      format: ModelFormat.gguf,
      architecture: 'qwen35-2b',
      quantization: 'Q4_K_M + F16 mmproj',
      license: 'Apache-2.0',
      languagesSummary: '201 languages (English, Persian, Arabic, European, CJK · mixed RTL/LTR)',
      parameterLabel: '2B',
      sizeBytes: 1949063104,
      estimatedRamBytes: 2950 * 1024 * 1024,
      maxSequenceLength: 32768,
      recommendedProfile: SearchPerformanceProfile.balanced,
      downloadUrl: '$_qwen352bBase/Qwen3.5-2B-Q4_K_M.gguf',
      ocrTier: OcrHardwareTier.medium,
      ocrPrompt: markdownPrompt,
      bundleFiles: [
        ModelBundleFile(
          relativePath: 'Qwen3.5-2B-Q4_K_M.gguf',
          downloadUrl: '$_qwen352bBase/Qwen3.5-2B-Q4_K_M.gguf',
          sizeBytes: 1280835840,
          expectedSha256: 'aaf42c8b7c3cab2bf3d69c355048d4a0ee9973d48f16c731c0520ee914699223',
        ),
        ModelBundleFile(
          relativePath: 'mmproj-F16.gguf',
          downloadUrl: '$_qwen352bBase/mmproj-F16.gguf',
          sizeBytes: 668227264,
          expectedSha256: '7035e9cb8d7c6a9681d07eef9a364783e86ea4cd73faab2eabb4f43a101830c7',
        ),
      ],
    ),
    ModelCatalogEntry(
      id: deepSeekOcr3bGgufId,
      name: 'DeepSeek-OCR 3B (Q8_0 · GGUF)',
      description:
          'Token-efficient 3B document OCR parser from ggml-org engineered for dense multi-column pages, financial tables, and long technical documents.',
      role: ModelRole.ocr,
      format: ModelFormat.gguf,
      architecture: 'deepseek-ocr-3b',
      quantization: 'Q8_0 + Q8_0 mmproj',
      license: 'Apache-2.0',
      languagesSummary: 'Multilingual (English, Chinese, European, Arabic · dense PDFs & tables)',
      parameterLabel: '3B',
      sizeBytes: 3573996480,
      estimatedRamBytes: 4450 * 1024 * 1024,
      maxSequenceLength: 16384,
      recommendedProfile: SearchPerformanceProfile.balanced,
      downloadUrl: '$_deepSeekOcrBase/DeepSeek-OCR-Q8_0.gguf',
      ocrTier: OcrHardwareTier.medium,
      ocrPrompt: 'Convert the document to markdown.',
      bundleFiles: [
        ModelBundleFile(
          relativePath: 'DeepSeek-OCR-Q8_0.gguf',
          downloadUrl: '$_deepSeekOcrBase/DeepSeek-OCR-Q8_0.gguf',
          sizeBytes: 3126139712,
          expectedSha256: '81ede3e256230707dccf7fa052570c3a939d57db99de655f43cbb1a830d14d92',
        ),
        ModelBundleFile(
          relativePath: 'mmproj-DeepSeek-OCR-Q8_0.gguf',
          downloadUrl: '$_deepSeekOcrBase/mmproj-DeepSeek-OCR-Q8_0.gguf',
          sizeBytes: 447856768,
          expectedSha256: '786c9b5159898de3d1d94a102836df559fed0bcf09f41a32f62c3219b0e278e0',
        ),
      ],
    ),

    // ── High Tier ─────────────────────────────────────────────────────────────
    ModelCatalogEntry(
      id: lightOnOcr34bGgufId,
      name: 'LightOnOCR-3 4B (Q4_K_M · GGUF)',
      description:
          'High-accuracy 4B end-to-end document OCR on Qwen3.5 — excels at dense tables, small print, LaTeX math, charts-to-tables, and clean full-page Markdown.',
      role: ModelRole.ocr,
      format: ModelFormat.gguf,
      architecture: 'lightonocr-3-4b',
      quantization: 'Q4_K_M + F16 mmproj',
      license: 'Apache-2.0',
      languagesSummary: 'Multilingual (English, European, Persian/Arabic RTL, CJK · tables, math & charts)',
      parameterLabel: '4B',
      sizeBytes: 3381227776,
      estimatedRamBytes: 4900 * 1024 * 1024,
      maxSequenceLength: 32768,
      recommendedProfile: SearchPerformanceProfile.highQuality,
      downloadUrl: '$_lightOn4bBase/LightOnOCR-3-4B-Q4_K_M.gguf',
      ocrTier: OcrHardwareTier.high,
      isTierPrimary: true,
      ocrPrompt: '',
      bundleFiles: [
        ModelBundleFile(
          relativePath: 'LightOnOCR-3-4B-Q4_K_M.gguf',
          downloadUrl: '$_lightOn4bBase/LightOnOCR-3-4B-Q4_K_M.gguf',
          sizeBytes: 2708804576,
          expectedSha256: 'b1dd753e6f7d7d7ee3e86134337dd1ae7b08e2ed181989ae8264aa670d8ccc26',
        ),
        ModelBundleFile(
          relativePath: 'mmproj-LightOnOCR-3-4B-F16.gguf',
          downloadUrl: '$_lightOn4bBase/mmproj-LightOnOCR-3-4B-F16.gguf',
          sizeBytes: 672423200,
          expectedSha256: '21eae623f60580f19ae4f04716292cd76ad36b420ee01e761254c8b1ec966321',
        ),
      ],
    ),
    ModelCatalogEntry(
      id: qianfanOcr4bGgufId,
      name: 'Qianfan-OCR 4B (Q8_0 · GGUF)',
      description:
          '192-language end-to-end document intelligence parser (~93.1 OmniDocBench) from ggml-org with AnyResolution vision for complex layouts & RTL scripts.',
      role: ModelRole.ocr,
      format: ModelFormat.gguf,
      architecture: 'qianfan-ocr-4b',
      quantization: 'Q8_0 + F16 mmproj',
      license: 'Apache-2.0',
      languagesSummary: '192 languages (English, Persian, Arabic, Cyrillic, CJK · complex layouts)',
      parameterLabel: '4B',
      sizeBytes: 5348210080,
      estimatedRamBytes: 6600 * 1024 * 1024,
      maxSequenceLength: 32768,
      recommendedProfile: SearchPerformanceProfile.highQuality,
      downloadUrl: '$_qianfanOcrBase/Qianfan-OCR-Q8_0.gguf',
      ocrTier: OcrHardwareTier.high,
      ocrPrompt: markdownPrompt,
      bundleFiles: [
        ModelBundleFile(
          relativePath: 'Qianfan-OCR-Q8_0.gguf',
          downloadUrl: '$_qianfanOcrBase/Qianfan-OCR-Q8_0.gguf',
          sizeBytes: 4703187456,
          expectedSha256: '9d8046a3b5c398a905e9e26237bd66ed5625993c5a95810ccbb33678313e5189',
        ),
        ModelBundleFile(
          relativePath: 'mmproj-Qianfan-OCR-f16.gguf',
          downloadUrl: '$_qianfanOcrBase/mmproj-Qianfan-OCR-f16.gguf',
          sizeBytes: 645022624,
          expectedSha256: 'b446e61214fe8c7a3cadd8ccf03fae1adc6b613a56ba704e098276d81f530403',
        ),
      ],
    ),
    ModelCatalogEntry(
      id: chandraOcr2GgufId,
      name: 'Chandra-OCR 2 (5.3B · Q4_K_M · GGUF)',
      description:
          'Dedicated 5.3B layout & script specialist with leading Persian (75.1%) and Arabic (68.4%) RTL benchmarks, handwriting, forms, and complex tables.',
      role: ModelRole.ocr,
      format: ModelFormat.gguf,
      architecture: 'chandra-ocr-2',
      quantization: 'Q4_K_M + F16 mmproj',
      license: 'Modified OpenRAIL-M',
      languagesSummary: '90+ languages (top Persian & Arabic RTL, European, CJK · forms & handwriting)',
      parameterLabel: '5.3B',
      sizeBytes: 3738808640,
      estimatedRamBytes: 5300 * 1024 * 1024,
      maxSequenceLength: 32768,
      recommendedProfile: SearchPerformanceProfile.highQuality,
      downloadUrl: '$_chandra2Base/chandra-ocr-2.Q4_K_M.gguf',
      ocrTier: OcrHardwareTier.high,
      ocrPrompt: markdownPrompt,
      bundleFiles: [
        ModelBundleFile(
          relativePath: 'chandra-ocr-2.Q4_K_M.gguf',
          downloadUrl: '$_chandra2Base/chandra-ocr-2.Q4_K_M.gguf',
          sizeBytes: 3066385440,
          expectedSha256: '29ec72bf3afa35ca13a017efa696c09ba406671f90bcedbcdcf8e884391d3efb',
        ),
        ModelBundleFile(
          relativePath: 'chandra-ocr-2.mmproj-f16.gguf',
          downloadUrl: '$_chandra2Base/chandra-ocr-2.mmproj-f16.gguf',
          sizeBytes: 672423200,
          expectedSha256: '9235483343937e5a43aa28e4e2f80ca4c8319062595c6ae0784b461772e5df65',
        ),
      ],
    ),

    // ── Very High Tier ────────────────────────────────────────────────────────
    ModelCatalogEntry(
      id: qwen359bOcrGgufId,
      name: 'Qwen 3.5 9B Vision OCR (Q4_K_M · GGUF)',
      description:
          'Desktop-class 9B multimodal model across 201 languages — exceptional accuracy on mixed Persian/Arabic + English, handwriting, messy scans & formulas.',
      role: ModelRole.ocr,
      format: ModelFormat.gguf,
      architecture: 'qwen35-9b',
      quantization: 'Q4_K_M + F16 mmproj',
      license: 'Apache-2.0',
      languagesSummary: '201 languages (Persian, Arabic, English, European, CJK · handwriting & tables)',
      parameterLabel: '9B',
      sizeBytes: 6598688544,
      estimatedRamBytes: 9400 * 1024 * 1024,
      maxSequenceLength: 32768,
      recommendedProfile: SearchPerformanceProfile.highQuality,
      downloadUrl: '$_qwen359bBase/Qwen3.5-9B-Q4_K_M.gguf',
      ocrTier: OcrHardwareTier.veryHigh,
      isTierPrimary: true,
      ocrPrompt: markdownPrompt,
      bundleFiles: [
        ModelBundleFile(
          relativePath: 'Qwen3.5-9B-Q4_K_M.gguf',
          downloadUrl: '$_qwen359bBase/Qwen3.5-9B-Q4_K_M.gguf',
          sizeBytes: 5680522464,
          expectedSha256: '03b74727a860a56338e042c4420bb3f04b2fec5734175f4cb9fa853daf52b7e8',
        ),
        ModelBundleFile(
          relativePath: 'mmproj-F16.gguf',
          downloadUrl: '$_qwen359bBase/mmproj-F16.gguf',
          sizeBytes: 918166080,
          expectedSha256: 'f70dc3509053962b0d0d3ee8a7eacebf5d60aa560cad78254ae8698516ae029f',
        ),
      ],
    ),
    ModelCatalogEntry(
      id: olmOcr27bGgufId,
      name: 'olmOCR 2 7B (Q4_K_M · GGUF)',
      description:
          'AllenAI RL-trained 7B PDF-to-Markdown specialist tuned for multi-column academic papers, equations, tables, and faithful natural reading order.',
      role: ModelRole.ocr,
      format: ModelFormat.gguf,
      architecture: 'olmocr-2-7b',
      quantization: 'Q4_K_M + F16 mmproj',
      license: 'Apache-2.0',
      languagesSummary: 'English & multilingual academic/business PDFs · LaTeX math & tables',
      parameterLabel: '7B',
      sizeBytes: 6037234976,
      estimatedRamBytes: 8600 * 1024 * 1024,
      maxSequenceLength: 32768,
      recommendedProfile: SearchPerformanceProfile.highQuality,
      downloadUrl: '$_olmOcr27bBase/olmOCR-2-7B-1025-Q4_K_M.gguf',
      ocrTier: OcrHardwareTier.veryHigh,
      ocrPrompt: markdownPrompt,
      bundleFiles: [
        ModelBundleFile(
          relativePath: 'olmOCR-2-7B-1025-Q4_K_M.gguf',
          downloadUrl: '$_olmOcr27bBase/olmOCR-2-7B-1025-Q4_K_M.gguf',
          sizeBytes: 4683072032,
          expectedSha256: '821ed0a31450d7d265bcc05519a28ebb43eb3cd2738ca543fa11b78f35153e25',
        ),
        ModelBundleFile(
          relativePath: 'mmproj-olmOCR-2-7B-1025-F16.gguf',
          downloadUrl: '$_olmOcr27bBase/mmproj-olmOCR-2-7B-1025-F16.gguf',
          sizeBytes: 1354162944,
          expectedSha256: 'fe90b9db826810aa37a17b53bd575ee15a9947e9075d73a8f68e284a38ab5eb4',
        ),
      ],
    ),

    // ── Ultra Tier ────────────────────────────────────────────────────────────
    ModelCatalogEntry(
      id: qwen3527bOcrGgufId,
      name: 'Qwen 3.5 27B Vision OCR (Q4_K_M · GGUF)',
      description:
          'Workstation flagship 27B multimodal model delivering near-frontier accuracy on degraded/historical scans, Persian/Arabic cursive & nested tables.',
      role: ModelRole.ocr,
      format: ModelFormat.gguf,
      architecture: 'qwen35-27b',
      quantization: 'Q4_K_M + F16 mmproj',
      license: 'Apache-2.0',
      languagesSummary: '201 languages (historical scans, Persian/Arabic handwriting, scientific layouts)',
      parameterLabel: '27B',
      sizeBytes: 17668419744,
      estimatedRamBytes: 22000 * 1024 * 1024,
      maxSequenceLength: 32768,
      recommendedProfile: SearchPerformanceProfile.highQuality,
      downloadUrl: '$_qwen3527bBase/Qwen3.5-27B-Q4_K_M.gguf',
      ocrTier: OcrHardwareTier.ultra,
      isTierPrimary: true,
      ocrPrompt: markdownPrompt,
      bundleFiles: [
        ModelBundleFile(
          relativePath: 'Qwen3.5-27B-Q4_K_M.gguf',
          downloadUrl: '$_qwen3527bBase/Qwen3.5-27B-Q4_K_M.gguf',
          sizeBytes: 16740812704,
          expectedSha256: '84b5f7f112156d63836a01a69dc3f11a6ba63b10a23b8ca7a7efaf52d5a2d806',
        ),
        ModelBundleFile(
          relativePath: 'mmproj-F16.gguf',
          downloadUrl: '$_qwen3527bBase/mmproj-F16.gguf',
          sizeBytes: 927607040,
          expectedSha256: '458bc46d8f275866fde5d88c9c554d9d462a6e8e3a028090d9850e17ab6a1217',
        ),
      ],
    ),
    ModelCatalogEntry(
      id: gemma426bMoeOcrGgufId,
      name: 'Gemma 4 26B-A4B MoE OCR (UD-Q4_K_M · GGUF)',
      description:
          'Fast sparse Mixture-of-Experts (only 4B active params per token) with variable-resolution vision encoder — high workstation accuracy at rapid speed.',
      role: ModelRole.ocr,
      format: ModelFormat.gguf,
      architecture: 'gemma4-26b-a4b',
      quantization: 'UD-Q4_K_M + F16 mmproj',
      license: 'Apache-2.0',
      languagesSummary: '140+ languages (English, Persian, Arabic, European, CJK · fast MoE decode)',
      parameterLabel: '26B MoE',
      sizeBytes: 18140600512,
      estimatedRamBytes: 22500 * 1024 * 1024,
      maxSequenceLength: 32768,
      recommendedProfile: SearchPerformanceProfile.highQuality,
      downloadUrl: '$_gemma426bBase/gemma-4-26B-A4B-it-UD-Q4_K_M.gguf',
      ocrTier: OcrHardwareTier.ultra,
      ocrPrompt: markdownPrompt,
      bundleFiles: [
        ModelBundleFile(
          relativePath: 'gemma-4-26B-A4B-it-UD-Q4_K_M.gguf',
          downloadUrl: '$_gemma426bBase/gemma-4-26B-A4B-it-UD-Q4_K_M.gguf',
          sizeBytes: 16947541728,
          expectedSha256: 'f2c28b3dc4776931ac6f879e11f203dec637ea0f14267a86ec8f6165f63f293f',
        ),
        ModelBundleFile(
          relativePath: 'mmproj-F16.gguf',
          downloadUrl: '$_gemma426bBase/mmproj-F16.gguf',
          sizeBytes: 1193058784,
          expectedSha256: '418a6d8723067cd712235facbbc5cba6c8fbbd413fc1292d2aace5a027d5a42f',
        ),
      ],
    ),
    ModelCatalogEntry(
      id: gemma431bOcrGgufId,
      name: 'Gemma 4 31B Dense OCR (Q4_K_M · GGUF)',
      description:
          'Maximum-capacity 31B dense Google Gemma 4 vision model with variable aspect-ratio encoding for dense archival documents, charts & subtle scripts.',
      role: ModelRole.ocr,
      format: ModelFormat.gguf,
      architecture: 'gemma4-31b',
      quantization: 'Q4_K_M + F16 mmproj',
      license: 'Apache-2.0',
      languagesSummary: '140+ languages (English, Persian, Arabic, European, CJK · archival & charts)',
      parameterLabel: '31B',
      sizeBytes: 19522690464,
      estimatedRamBytes: 24500 * 1024 * 1024,
      maxSequenceLength: 32768,
      recommendedProfile: SearchPerformanceProfile.highQuality,
      downloadUrl: '$_gemma431bBase/gemma-4-31B-it-Q4_K_M.gguf',
      ocrTier: OcrHardwareTier.ultra,
      ocrPrompt: markdownPrompt,
      bundleFiles: [
        ModelBundleFile(
          relativePath: 'gemma-4-31B-it-Q4_K_M.gguf',
          downloadUrl: '$_gemma431bBase/gemma-4-31B-it-Q4_K_M.gguf',
          sizeBytes: 18323733440,
          expectedSha256: '38bd64c852c4b460434cc7162fa9bdcf242faf86502581a754cb72956bb17f84',
        ),
        ModelBundleFile(
          relativePath: 'mmproj-F16.gguf',
          downloadUrl: '$_gemma431bBase/mmproj-F16.gguf',
          sizeBytes: 1198957024,
          expectedSha256: '6edcca228213c28d3567a35d22f849eea52d8360875093851959adf5d2f270eb',
        ),
      ],
    ),
  ];

  static ModelCatalogEntry? findById(String id) {
    for (final entry in entries) {
      if (entry.id == id) return entry;
    }
    return null;
  }

  /// Returns all curated VLM OCR entries belonging to [tier].
  static List<ModelCatalogEntry> forTier(OcrHardwareTier tier) => [
    for (final entry in entries)
      if (entry.ocrTier == tier) entry,
  ];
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
