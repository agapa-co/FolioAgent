import 'dart:convert';

import 'package:folio_agent/domain/ai/entities/chat_models.dart';
import 'package:folio_agent/domain/ai/entities/conversation_models.dart';

/// Output format produced by a user-defined [CustomAgentWorkflow].
enum WorkflowOutputFormat {
  markdown,
  csv,
  json;

  String get storageKey => name;

  String get displayName => switch (this) {
    WorkflowOutputFormat.markdown => 'Markdown',
    WorkflowOutputFormat.csv => 'CSV',
    WorkflowOutputFormat.json => 'JSON',
  };

  static WorkflowOutputFormat fromStorageKey(String? raw) {
    for (final value in values) {
      if (value.name == raw?.toLowerCase()) return value;
    }
    return WorkflowOutputFormat.markdown;
  }
}

/// User-created, editable, and shareable AI workflow preset.
///
/// Supports `{{file}}`, `{{folder}}`, `{{topic}}`, and `{{selection}}` template placeholders.
class CustomAgentWorkflow {
  final String id;
  final String title;
  final String description;
  final String iconName;
  final String promptTemplate;
  final AgentMode agentMode;
  final ConversationRetrievalSettings retrievalSettings;
  final WorkflowOutputFormat outputFormat;
  final DateTime createdAt;
  final DateTime updatedAt;

  const CustomAgentWorkflow({
    required this.id,
    required this.title,
    this.description = '',
    this.iconName = 'auto_awesome',
    required this.promptTemplate,
    this.agentMode = AgentMode.documentOnly,
    this.retrievalSettings = const ConversationRetrievalSettings(),
    this.outputFormat = WorkflowOutputFormat.markdown,
    required this.createdAt,
    required this.updatedAt,
  });

  /// Returns all placeholder names referenced in [promptTemplate].
  List<String> get placeholders {
    final matches = RegExp(r'\{\{(file|folder|topic|selection)\}\}').allMatches(promptTemplate);
    final seen = <String>{};
    final ordered = <String>[];
    for (final m in matches) {
      final key = m.group(1)!;
      if (seen.add(key)) ordered.add(key);
    }
    return ordered;
  }

  /// Renders [promptTemplate] substituting supplied placeholder values and appending
  /// output-format instructions for `csv`/`json` exports.
  String renderPrompt({String? file, String? folder, String? topic, String? selection}) {
    var out = promptTemplate
        .replaceAll('{{file}}', (file ?? '').trim())
        .replaceAll('{{folder}}', (folder ?? '').trim())
        .replaceAll('{{topic}}', (topic ?? '').trim())
        .replaceAll('{{selection}}', (selection ?? '').trim())
        .trim();

    if (outputFormat == WorkflowOutputFormat.csv) {
      out += '\n\nReturn a valid RFC-4180 CSV table (header row + rows) and preserve inline [N] source citations where applicable.';
    } else if (outputFormat == WorkflowOutputFormat.json) {
      out += '\n\nReturn valid, well-structured JSON (object or array) with cited source references.';
    }
    return out;
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'description': description,
    'iconName': iconName,
    'promptTemplate': promptTemplate,
    'agentMode': agentMode.storageKey,
    'scope': retrievalSettings.toJson(),
    'outputFormat': outputFormat.storageKey,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };

  String toJsonString() => const JsonEncoder.withIndent('  ').convert(toJson());

  static CustomAgentWorkflow? fromJson(Map<String, Object?> raw, {String? fallbackId}) {
    final title = raw['title']?.toString().trim() ?? '';
    final prompt = raw['promptTemplate']?.toString().trim() ?? '';
    if (title.isEmpty || prompt.isEmpty) return null;
    final now = DateTime.now().toUtc();
    final scopeRaw = raw['scope'];
    final scopeJson = scopeRaw is Map ? jsonEncode(scopeRaw) : (scopeRaw is String ? scopeRaw : null);
    return CustomAgentWorkflow(
      id: (raw['id']?.toString().trim().isNotEmpty ?? false)
          ? raw['id']!.toString().trim()
          : (fallbackId ?? 'wf_${now.microsecondsSinceEpoch}'),
      title: title,
      description: raw['description']?.toString() ?? '',
      iconName: raw['iconName']?.toString() ?? 'auto_awesome',
      promptTemplate: prompt,
      agentMode: AgentMode.fromStorageKey(raw['agentMode']?.toString() ?? 'document_only'),
      retrievalSettings: ConversationRetrievalSettings.fromJsonString(scopeJson),
      outputFormat: WorkflowOutputFormat.fromStorageKey(raw['outputFormat']?.toString()),
      createdAt: DateTime.tryParse(raw['createdAt']?.toString() ?? '')?.toUtc() ?? now,
      updatedAt: DateTime.tryParse(raw['updatedAt']?.toString() ?? '')?.toUtc() ?? now,
    );
  }

  CustomAgentWorkflow copyWith({
    String? id,
    String? title,
    String? description,
    String? iconName,
    String? promptTemplate,
    AgentMode? agentMode,
    ConversationRetrievalSettings? retrievalSettings,
    WorkflowOutputFormat? outputFormat,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return CustomAgentWorkflow(
      id: id ?? this.id,
      title: title ?? this.title,
      description: description ?? this.description,
      iconName: iconName ?? this.iconName,
      promptTemplate: promptTemplate ?? this.promptTemplate,
      agentMode: agentMode ?? this.agentMode,
      retrievalSettings: retrievalSettings ?? this.retrievalSettings,
      outputFormat: outputFormat ?? this.outputFormat,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

/// Repository port for persisted user-defined [CustomAgentWorkflow] presets.
abstract interface class ICustomWorkflowRepository {
  Stream<List<CustomAgentWorkflow>> watchWorkflows();
  Future<List<CustomAgentWorkflow>> getWorkflows();
  Future<void> upsertWorkflow(CustomAgentWorkflow workflow);
  Future<void> deleteWorkflow(String id);
}
