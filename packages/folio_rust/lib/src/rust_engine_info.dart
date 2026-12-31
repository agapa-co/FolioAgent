import 'package:folio_rust/src/rust_engine_config.dart';

/// Memory pressure levels forwarded to `folio_rust_trim_memory`.
enum RustMemoryPressureLevel {
  moderate(1),
  critical(2),
  background(3);

  final int code;
  const RustMemoryPressureLevel(this.code);
}

/// Live runtime metadata returned by `folio_rust_get_engine_info_json`.
class RustEngineInfo {
  final String engineVersion;
  final int abiVersion;
  final String targetArch;
  final String targetOs;
  final List<String> simdFeatures;
  final int rayonMaxThreads;
  final int rayonActiveThreads;
  final int memoryTrimCount;
  final String? libraryPath;

  const RustEngineInfo({
    required this.engineVersion,
    required this.abiVersion,
    required this.targetArch,
    required this.targetOs,
    required this.simdFeatures,
    required this.rayonMaxThreads,
    required this.rayonActiveThreads,
    required this.memoryTrimCount,
    this.libraryPath,
  });

  factory RustEngineInfo.fromJson(Map<String, dynamic> json, {String? libraryPath}) {
    final rawSimd = json['simd_features'];
    final simd = rawSimd is List ? rawSimd.map((e) => '$e').toList(growable: false) : const <String>[];
    return RustEngineInfo(
      engineVersion: json['engine_version'] as String? ?? '0.0.0',
      abiVersion: (json['abi_version'] as num?)?.toInt() ?? 0,
      targetArch: json['target_arch'] as String? ?? 'unknown',
      targetOs: json['target_os'] as String? ?? 'unknown',
      simdFeatures: simd,
      rayonMaxThreads: (json['rayon_max_threads'] as num?)?.toInt() ?? 1,
      rayonActiveThreads: (json['rayon_active_threads'] as num?)?.toInt() ?? 0,
      memoryTrimCount: (json['memory_trim_count'] as num?)?.toInt() ?? 0,
      libraryPath: libraryPath,
    );
  }

  String get simdSummary => simdFeatures.isEmpty ? 'Scalar' : simdFeatures.join(', ');
}

/// Diagnostic health snapshot exposed to Settings -> About and telemetry checks.
class RustEngineHealth {
  final bool isAvailable;
  final bool pingOk;
  final RustEngineInfo? info;
  final String? loadError;
  final RustEngineConfig config;

  const RustEngineHealth({required this.isAvailable, required this.pingOk, required this.config, this.info, this.loadError});

  String get statusLabel {
    if (!config.enableNativeEngine) return 'Pure-Dart mode';
    if (isAvailable && pingOk) return 'Active';
    return 'Dart fallback';
  }

  String get copyableSummary {
    if (info == null) {
      return 'FolioAgent Rust Engine: $statusLabel${loadError != null ? ' ($loadError)' : ''}';
    }
    final active = config.activeSubsystems.isEmpty ? 'core' : config.activeSubsystems.join(',');
    return 'FolioAgent Rust Engine v${info!.engineVersion} (ABI ${info!.abiVersion}) '
        '· ${info!.targetOs}/${info!.targetArch} '
        '· SIMD: ${info!.simdSummary} '
        '· Threads: ${info!.rayonMaxThreads} '
        '· Subsystems: $active';
  }
}
