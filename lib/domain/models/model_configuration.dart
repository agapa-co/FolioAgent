import 'package:folio_agent/domain/models/model_role.dart';

/// Persisted per-role model configuration and active-default selection.
class ModelConfiguration {
  final String id;
  final String modelAssetId;
  final ModelRole role;
  final String configurationJson;
  final bool isDefault;

  const ModelConfiguration({
    required this.id,
    required this.modelAssetId,
    required this.role,
    this.configurationJson = '{}',
    this.isDefault = false,
  });

  ModelConfiguration copyWith({String? id, String? modelAssetId, ModelRole? role, String? configurationJson, bool? isDefault}) {
    return ModelConfiguration(
      id: id ?? this.id,
      modelAssetId: modelAssetId ?? this.modelAssetId,
      role: role ?? this.role,
      configurationJson: configurationJson ?? this.configurationJson,
      isDefault: isDefault ?? this.isDefault,
    );
  }
}
