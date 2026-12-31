/// Runtime Strangler-Fig feature flags controlling which subsystems delegate
/// to the embedded Rust compute engine.
class RustEngineConfig {
  /// Master kill-switch. When `false`, every subsystem runs on pure-Dart paths.
  final bool enableNativeEngine;

  /// Parallel directory scanning, `globset` exclusions, hardware SHA-256 & watcher.
  final bool useRustFs;

  /// SafeZip, streaming DOCX/XLSX/PPTX/EPUB/CSV/MD/TXT parsers, normalizer & chunker.
  final bool useRustExtract;

  /// HuggingFace tokenizer, SIMD pooling/quantization, mmap vector store & hybrid search.
  final bool useRustSearch;

  /// Headless SIMD image ops, PDF visual region detector & OCRia-nano CV.
  final bool useRustVision;

  /// 4-tier duplicate engine, uncapped Myers/Patience diff, `.folioindex.zip` & redactor.
  final bool useRustAnalytics;

  const RustEngineConfig({
    this.enableNativeEngine = true,
    this.useRustFs = true,
    this.useRustExtract = true,
    this.useRustSearch = true,
    this.useRustVision = true,
    this.useRustAnalytics = true,
  });

  /// Enables all subsystems that are currently available on the native engine.
  const RustEngineConfig.allEnabled()
    : enableNativeEngine = true,
      useRustFs = true,
      useRustExtract = true,
      useRustSearch = true,
      useRustVision = true,
      useRustAnalytics = true;

  /// Forces every subsystem onto pure-Dart fallbacks (diagnostic/test toggle).
  const RustEngineConfig.pureDartOnly()
    : enableNativeEngine = false,
      useRustFs = false,
      useRustExtract = false,
      useRustSearch = false,
      useRustVision = false,
      useRustAnalytics = false;

  bool get effectiveFs => enableNativeEngine && useRustFs;
  bool get effectiveExtract => enableNativeEngine && useRustExtract;
  bool get effectiveSearch => enableNativeEngine && useRustSearch;
  bool get effectiveVision => enableNativeEngine && useRustVision;
  bool get effectiveAnalytics => enableNativeEngine && useRustAnalytics;

  List<String> get activeSubsystems => [
    if (effectiveFs) 'fs',
    if (effectiveExtract) 'extract',
    if (effectiveSearch) 'search',
    if (effectiveVision) 'vision',
    if (effectiveAnalytics) 'analytics',
  ];

  RustEngineConfig copyWith({
    bool? enableNativeEngine,
    bool? useRustFs,
    bool? useRustExtract,
    bool? useRustSearch,
    bool? useRustVision,
    bool? useRustAnalytics,
  }) {
    return RustEngineConfig(
      enableNativeEngine: enableNativeEngine ?? this.enableNativeEngine,
      useRustFs: useRustFs ?? this.useRustFs,
      useRustExtract: useRustExtract ?? this.useRustExtract,
      useRustSearch: useRustSearch ?? this.useRustSearch,
      useRustVision: useRustVision ?? this.useRustVision,
      useRustAnalytics: useRustAnalytics ?? this.useRustAnalytics,
    );
  }

  Map<String, dynamic> toJson() => {
    'enableNativeEngine': enableNativeEngine,
    'useRustFs': useRustFs,
    'useRustExtract': useRustExtract,
    'useRustSearch': useRustSearch,
    'useRustVision': useRustVision,
    'useRustAnalytics': useRustAnalytics,
  };

  factory RustEngineConfig.fromJson(Map<String, dynamic> json) {
    return RustEngineConfig(
      enableNativeEngine: json['enableNativeEngine'] as bool? ?? true,
      useRustFs: json['useRustFs'] as bool? ?? true,
      useRustExtract: json['useRustExtract'] as bool? ?? true,
      useRustSearch: json['useRustSearch'] as bool? ?? true,
      useRustVision: json['useRustVision'] as bool? ?? true,
      useRustAnalytics: json['useRustAnalytics'] as bool? ?? true,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is RustEngineConfig &&
        other.enableNativeEngine == enableNativeEngine &&
        other.useRustFs == useRustFs &&
        other.useRustExtract == useRustExtract &&
        other.useRustSearch == useRustSearch &&
        other.useRustVision == useRustVision &&
        other.useRustAnalytics == useRustAnalytics;
  }

  @override
  int get hashCode => Object.hash(enableNativeEngine, useRustFs, useRustExtract, useRustSearch, useRustVision, useRustAnalytics);
}
