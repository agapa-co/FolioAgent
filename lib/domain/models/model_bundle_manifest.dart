import 'dart:convert';

import 'package:folio_agent/domain/models/model_asset.dart';
import 'package:folio_agent/domain/models/model_role.dart';

/// Metadata manifest stored as `folio_model_manifest.json` inside exported
/// FolioAgent model `.zip` bundles so models round-trip losslessly across
/// Desktop and Android devices.
///
/// Older exported `.zip` bundles without this file are still supported via
/// content & catalog auto-detection during import.
class ModelBundleManifest {
  static const String fileName = 'folio_model_manifest.json';
  static const int currentSchemaVersion = 1;

  final int schemaVersion;
  final String? id;
  final String name;
  final ModelRole role;
  final ModelFormat format;
  final String? modelFile;
  final String? tokenizerFile;
  final String? modelArchitecture;
  final String? quantization;
  final String? license;
  final String? checksum;
  final int? embeddingDimensions;
  final int? maxSequenceLength;
  final EmbeddingPoolingStrategy poolingStrategy;
  final String? queryPrefix;
  final String? passagePrefix;
  final DateTime? exportedAt;

  const ModelBundleManifest({
    this.schemaVersion = currentSchemaVersion,
    this.id,
    required this.name,
    required this.role,
    required this.format,
    this.modelFile,
    this.tokenizerFile,
    this.modelArchitecture,
    this.quantization,
    this.license,
    this.checksum,
    this.embeddingDimensions,
    this.maxSequenceLength,
    this.poolingStrategy = EmbeddingPoolingStrategy.mean,
    this.queryPrefix,
    this.passagePrefix,
    this.exportedAt,
  });

  factory ModelBundleManifest.fromAsset(ModelAsset asset, {String? modelFile, String? tokenizerFile, DateTime? exportedAt}) {
    return ModelBundleManifest(
      id: asset.id,
      name: asset.name,
      role: asset.role,
      format: asset.format,
      modelFile: modelFile,
      tokenizerFile: tokenizerFile,
      modelArchitecture: asset.modelArchitecture,
      quantization: asset.quantization,
      license: asset.license,
      checksum: asset.checksum,
      embeddingDimensions: asset.embeddingDimensions,
      maxSequenceLength: asset.maxSequenceLength,
      poolingStrategy: asset.poolingStrategy,
      queryPrefix: asset.queryPrefix,
      passagePrefix: asset.passagePrefix,
      exportedAt: (exportedAt ?? DateTime.now()).toUtc(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'schemaVersion': schemaVersion,
      if (id != null && id!.trim().isNotEmpty) 'id': id,
      'name': name,
      'role': role.storageKey,
      'format': format.storageKey,
      if (modelFile != null && modelFile!.trim().isNotEmpty) 'modelFile': modelFile,
      if (tokenizerFile != null && tokenizerFile!.trim().isNotEmpty) 'tokenizerFile': tokenizerFile,
      if (modelArchitecture != null && modelArchitecture!.trim().isNotEmpty) 'modelArchitecture': modelArchitecture,
      if (quantization != null && quantization!.trim().isNotEmpty) 'quantization': quantization,
      if (license != null && license!.trim().isNotEmpty) 'license': license,
      if (checksum != null && checksum!.trim().isNotEmpty) 'checksum': checksum,
      if (embeddingDimensions != null) 'embeddingDimensions': embeddingDimensions,
      if (maxSequenceLength != null) 'maxSequenceLength': maxSequenceLength,
      'poolingStrategy': poolingStrategy.storageKey,
      if (queryPrefix != null) 'queryPrefix': queryPrefix,
      if (passagePrefix != null) 'passagePrefix': passagePrefix,
      if (exportedAt != null) 'exportedAt': exportedAt!.toUtc().toIso8601String(),
    };
  }

  String toJsonString() => const JsonEncoder.withIndent('  ').convert(toJson());

  static ModelBundleManifest? tryParseJsonString(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final roleRaw = decoded['role'] as String?;
      final formatRaw = decoded['format'] as String?;
      final nameRaw = (decoded['name'] as String?)?.trim() ?? '';
      if (roleRaw == null || formatRaw == null || nameRaw.isEmpty) return null;

      final role = ModelRole.values.where((r) => r.storageKey == roleRaw).firstOrNull;
      final format = ModelFormat.values.where((f) => f.storageKey == formatRaw).firstOrNull;
      if (role == null || format == null) return null;

      return ModelBundleManifest(
        schemaVersion: (decoded['schemaVersion'] as num?)?.toInt() ?? currentSchemaVersion,
        id: (decoded['id'] as String?)?.trim(),
        name: nameRaw,
        role: role,
        format: format,
        modelFile: (decoded['modelFile'] as String?)?.trim(),
        tokenizerFile: (decoded['tokenizerFile'] as String?)?.trim(),
        modelArchitecture: (decoded['modelArchitecture'] as String?)?.trim(),
        quantization: (decoded['quantization'] as String?)?.trim(),
        license: (decoded['license'] as String?)?.trim(),
        checksum: (decoded['checksum'] as String?)?.trim().toLowerCase(),
        embeddingDimensions: (decoded['embeddingDimensions'] as num?)?.toInt(),
        maxSequenceLength: (decoded['maxSequenceLength'] as num?)?.toInt(),
        poolingStrategy: EmbeddingPoolingStrategy.fromStorageKey(decoded['poolingStrategy'] as String?),
        queryPrefix: decoded['queryPrefix'] as String?,
        passagePrefix: decoded['passagePrefix'] as String?,
        exportedAt: decoded['exportedAt'] is String ? DateTime.tryParse(decoded['exportedAt'] as String)?.toUtc() : null,
      );
    } catch (_) {
      return null;
    }
  }
}
