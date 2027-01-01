import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/gguf_metadata.dart';
import 'package:folio_agent/domain/models/model_catalog_entry.dart';
import 'package:folio_agent/domain/models/model_role.dart';
import 'package:folio_agent/domain/platform/i_hardware_detector.dart';

/// Structured hardware safety assessment produced before downloading or loading
/// a local model.
class ModelMemoryAssessment {
  final ModelHardwareSuitability suitability;
  final int estimatedRequiredRamBytes;
  final int availableRamBytes;
  final int totalRamBytes;
  final int safeRamBudgetBytes;
  final int? freeDiskBytes;
  final bool isDiskSufficient;
  final String summaryMessage;
  final List<String> recommendations;

  const ModelMemoryAssessment({
    required this.suitability,
    required this.estimatedRequiredRamBytes,
    required this.availableRamBytes,
    required this.totalRamBytes,
    required this.safeRamBudgetBytes,
    this.freeDiskBytes,
    this.isDiskSufficient = true,
    required this.summaryMessage,
    this.recommendations = const [],
  });

  bool get canLoadSafely => suitability != ModelHardwareSuitability.exceedsRam;
}

/// Pure-Dart memory & storage safety guardrail preventing OOM crashes on mobile
/// and desktop hosts before native `llama.cpp` model loading.
abstract final class ModelMemoryGuard {
  static const int _minDiskHeadroomBytes = 128 * 1024 * 1024;

  /// Evaluates whether a local GGUF or LiteRT-LM model fits safely in currently available RAM.
  static ModelMemoryAssessment evaluateModelLoad({
    required HardwareCapabilities hardware,
    required int fileSizeBytes,
    GgufModelMetadata? metadata,
    ModelFormat format = ModelFormat.gguf,
    int contextLength = 4096,
    int batchSize = 256,
    bool isMobile = false,
  }) {
    final estimatedRam = metadata != null
        ? metadata.estimateRamBytes(contextLength: contextLength, batchSize: batchSize)
        : (fileSizeBytes * 1.25).round() + (256 * 1024 * 1024);

    final safeBudget = hardware.safeModelRamBudgetBytes(isMobile: isMobile);
    final tightThreshold = hardware.tightRamThresholdBytes(isMobile: isMobile);

    final ModelHardwareSuitability suitability;
    final String summary;
    final recommendations = <String>[];

    if (estimatedRam > safeBudget) {
      suitability = ModelHardwareSuitability.exceedsRam;
      summary =
          'Estimated memory (${_formatGiB(estimatedRam)}) exceeds the safe budget (${_formatGiB(safeBudget)} of ${_formatGiB(hardware.availableRamBytes)} available RAM).';
      recommendations.addAll(_buildRecommendations(metadata: metadata, format: format, contextLength: contextLength, isMobile: isMobile));
    } else if (estimatedRam > tightThreshold) {
      suitability = ModelHardwareSuitability.tightRam;
      summary =
          'Tight memory fit (${_formatGiB(estimatedRam)} estimated vs. ${_formatGiB(hardware.availableRamBytes)} available). Use the Low memory preset or reduce context size if slow.';
      if (contextLength > 2048) {
        recommendations.add('Switch to the Low memory preset (2048 context) to reduce KV-cache overhead.');
      }
    } else {
      suitability = ModelHardwareSuitability.compatible;
      summary =
          'Fits comfortably in memory (${_formatGiB(estimatedRam)} estimated of ${_formatGiB(hardware.availableRamBytes)} available).';
    }

    return ModelMemoryAssessment(
      suitability: suitability,
      estimatedRequiredRamBytes: estimatedRam,
      availableRamBytes: hardware.availableRamBytes,
      totalRamBytes: hardware.totalRamBytes,
      safeRamBudgetBytes: safeBudget,
      freeDiskBytes: hardware.freeDiskBytes,
      summaryMessage: summary,
      recommendations: recommendations,
    );
  }

  /// Evaluates suitability of a [ModelCatalogEntry] (including disk space check).
  static ModelMemoryAssessment evaluateCatalogEntry({
    required HardwareCapabilities hardware,
    required ModelCatalogEntry entry,
    bool isMobile = false,
  }) {
    final safeBudget = hardware.safeModelRamBudgetBytes(isMobile: isMobile);
    final tightThreshold = hardware.tightRamThresholdBytes(isMobile: isMobile);
    final estimatedRam = entry.estimatedRamBytes;

    final freeDisk = hardware.freeDiskBytes;
    final requiredDisk = (entry.sizeBytes * 1.15).round() + _minDiskHeadroomBytes;
    final diskOk = freeDisk == null || freeDisk >= requiredDisk;

    final ModelHardwareSuitability suitability;
    final String summary;
    final recommendations = <String>[];

    if (estimatedRam > safeBudget) {
      suitability = ModelHardwareSuitability.exceedsRam;
      summary = 'Requires ~${_formatGiB(estimatedRam)} RAM, exceeding safe device budget (${_formatGiB(safeBudget)}).';
      recommendations.add('Choose a smaller 1.5B–3B model quantized to Q4_K_M or Q3_K_M, or connect a local Ollama/llama.cpp server.');
    } else if (estimatedRam > tightThreshold) {
      suitability = ModelHardwareSuitability.tightRam;
      summary = 'Tight RAM fit (~${_formatGiB(estimatedRam)} required of ${_formatGiB(hardware.availableRamBytes)} available).';
    } else {
      suitability = ModelHardwareSuitability.compatible;
      summary = 'Compatible (~${_formatGiB(estimatedRam)} RAM required).';
    }

    if (!diskOk) {
      recommendations.add(
        'Free at least ${_formatGiB(requiredDisk)} of storage (${_formatGiB(freeDisk)} currently available) before downloading.',
      );
    }

    return ModelMemoryAssessment(
      suitability: suitability,
      estimatedRequiredRamBytes: estimatedRam,
      availableRamBytes: hardware.availableRamBytes,
      totalRamBytes: hardware.totalRamBytes,
      safeRamBudgetBytes: safeBudget,
      freeDiskBytes: freeDisk,
      isDiskSufficient: diskOk,
      summaryMessage: summary,
      recommendations: recommendations,
    );
  }

  /// Hard memory safety guardrail invoked immediately before allocating
  /// model weights & KV cache. Throws [InsufficientMemoryException] if unsafe.
  static ModelMemoryAssessment assertCanLoad({
    required HardwareCapabilities hardware,
    required String modelName,
    required int fileSizeBytes,
    GgufModelMetadata? metadata,
    ModelFormat format = ModelFormat.gguf,
    int contextLength = 4096,
    int batchSize = 256,
    bool isMobile = false,
  }) {
    final assessment = evaluateModelLoad(
      hardware: hardware,
      fileSizeBytes: fileSizeBytes,
      metadata: metadata,
      format: format,
      contextLength: contextLength,
      batchSize: batchSize,
      isMobile: isMobile,
    );
    if (!assessment.canLoadSafely) {
      final hint = assessment.recommendations.isNotEmpty ? ' ${assessment.recommendations.first}' : '';
      throw InsufficientMemoryException(
        'Cannot safely load "$modelName": ${assessment.summaryMessage}$hint',
        requiredBytes: assessment.estimatedRequiredRamBytes,
        availableBytes: hardware.availableRamBytes,
      );
    }
    return assessment;
  }

  /// Ensures sufficient free storage exists before downloading or copying a model binary.
  static void assertSufficientDiskSpace({required HardwareCapabilities hardware, required int requiredBytes, String? modelName}) {
    final freeDisk = hardware.freeDiskBytes;
    if (freeDisk == null) return;
    final minimumNeeded = (requiredBytes * 1.15).round() + _minDiskHeadroomBytes;
    if (freeDisk < minimumNeeded) {
      final label = modelName == null ? 'this model' : '"$modelName"';
      throw StorageAccessException(
        'Not enough free storage to install $label. Needed ${_formatGiB(minimumNeeded)}, but only ${_formatGiB(freeDisk)} is available.',
      );
    }
  }

  static List<String> _buildRecommendations({
    required GgufModelMetadata? metadata,
    required ModelFormat format,
    required int contextLength,
    required bool isMobile,
  }) {
    final tips = <String>[];
    final quant = metadata?.quantization.toUpperCase() ?? '';
    if (format == ModelFormat.litertlm) {
      tips.add('Try a smaller .litertlm bundle (such as 1B–2B INT4) or connect a local llama.cpp/Ollama server.');
    } else if (quant.contains('F16') || quant.contains('BF16') || quant.contains('Q8') || quant.contains('Q6') || quant.contains('Q5')) {
      tips.add('Try a smaller quantization such as Q4_K_M, IQ4_XS, or Q3_K_M to cut RAM usage substantially.');
    } else {
      tips.add('Try a smaller parameter model (such as 1.5B–3B Q4_K_M or Q3_K_M) or connect a local llama.cpp/Ollama server.');
    }
    if (contextLength > 2048) {
      tips.add('Lower the context size to 2048 tokens using the Low memory preset.');
    }
    if (isMobile) {
      tips.add('Close background apps to free RAM before loading local models on mobile.');
    }
    return tips;
  }

  /// Recommends the best predefined [OcrHardwareTier] for the detected host
  /// memory, GPU/VRAM, and mobile vs. desktop profile without risking OOM kills.
  static OcrHardwareTier recommendOcrTier({required HardwareCapabilities? hardware, bool isMobile = false}) {
    if (hardware == null) {
      return isMobile ? OcrHardwareTier.eco : OcrHardwareTier.medium;
    }
    const gib = 1024 * 1024 * 1024;
    final totalGiB = hardware.totalRamBytes / gib;
    final safeBudgetGiB = hardware.safeModelRamBudgetBytes(isMobile: isMobile) / gib;
    final vramGiB = (hardware.preferredGpuBackend?.vramTotalBytes ?? 0) / gib;
    final hasGpu = hardware.hasGpuAcceleration;

    if (isMobile || hardware.isLowMemoryDevice) {
      if (totalGiB >= 11.0 && safeBudgetGiB >= 4.2) return OcrHardwareTier.medium;
      if (totalGiB >= 5.5 && safeBudgetGiB >= 1.8) return OcrHardwareTier.low;
      return OcrHardwareTier.eco;
    }

    if ((totalGiB >= 48.0 && safeBudgetGiB >= 22.0) || vramGiB >= 22.0) {
      return OcrHardwareTier.ultra;
    }
    if ((totalGiB >= 22.0 && safeBudgetGiB >= 9.5) || vramGiB >= 10.0) {
      return OcrHardwareTier.veryHigh;
    }
    if ((totalGiB >= 14.0 && safeBudgetGiB >= 5.0) || (hasGpu && vramGiB >= 6.0)) {
      return OcrHardwareTier.high;
    }
    if (totalGiB >= 7.5 && safeBudgetGiB >= 3.2) {
      return OcrHardwareTier.medium;
    }
    if (totalGiB >= 5.5 && safeBudgetGiB >= 1.6) {
      return OcrHardwareTier.low;
    }
    return OcrHardwareTier.eco;
  }

  static String _formatGiB(int bytes) {
    if (bytes <= 0) return '0 MB';
    const gib = 1024 * 1024 * 1024;
    const mib = 1024 * 1024;
    if (bytes >= gib) {
      return '${(bytes / gib).toStringAsFixed(1)} GB';
    }
    return '${(bytes / mib).round()} MB';
  }
}
