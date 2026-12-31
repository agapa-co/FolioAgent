import 'dart:convert';

/// Classification for a persisted cross-conversation [AgentMemoryEntry].
enum AgentMemoryCategory {
  preference('preference', 'Preference'),
  fact('fact', 'Fact'),
  project('project', 'Project'),
  instruction('instruction', 'Instruction');

  const AgentMemoryCategory(this.storageKey, this.displayLabel);

  final String storageKey;
  final String displayLabel;

  static AgentMemoryCategory fromStorageKey(String? raw) {
    final norm = raw?.trim().toLowerCase();
    for (final cat in values) {
      if (cat.storageKey == norm || cat.name.toLowerCase() == norm) return cat;
    }
    return AgentMemoryCategory.fact;
  }
}

/// User-editable memory entry persisted locally across AI Assistant conversations.
class AgentMemoryEntry {
  final String id;
  final AgentMemoryCategory category;
  final String? title;
  final String content;
  final bool enabled;
  final String? sourceConversationId;
  final DateTime createdAt;
  final DateTime updatedAt;

  const AgentMemoryEntry({
    required this.id,
    this.category = AgentMemoryCategory.fact,
    this.title,
    required this.content,
    this.enabled = true,
    this.sourceConversationId,
    required this.createdAt,
    required this.updatedAt,
  });

  String get displayTitle {
    final trimmed = title?.trim();
    if (trimmed != null && trimmed.isNotEmpty) return trimmed;
    final clean = content.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (clean.length <= 48) return clean;
    return '${clean.substring(0, 47).trimRight()}…';
  }

  AgentMemoryEntry copyWith({
    String? id,
    AgentMemoryCategory? category,
    String? title,
    bool clearTitle = false,
    String? content,
    bool? enabled,
    String? sourceConversationId,
    bool clearSourceConversationId = false,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return AgentMemoryEntry(
      id: id ?? this.id,
      category: category ?? this.category,
      title: clearTitle ? null : (title ?? this.title),
      content: content ?? this.content,
      enabled: enabled ?? this.enabled,
      sourceConversationId: clearSourceConversationId ? null : (sourceConversationId ?? this.sourceConversationId),
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'category': category.storageKey,
    if (title != null && title!.trim().isNotEmpty) 'title': title,
    'content': content,
    'enabled': enabled,
    if (sourceConversationId != null) 'sourceConversationId': sourceConversationId,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };

  static AgentMemoryEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final content = raw['content']?.toString().trim() ?? '';
    if (content.isEmpty) return null;
    final now = DateTime.now().toUtc();
    return AgentMemoryEntry(
      id: raw['id']?.toString().trim() ?? '',
      category: AgentMemoryCategory.fromStorageKey(raw['category']?.toString()),
      title: raw['title']?.toString().trim(),
      content: content,
      enabled: raw['enabled'] is bool ? raw['enabled'] as bool : true,
      sourceConversationId: raw['sourceConversationId']?.toString(),
      createdAt: DateTime.tryParse(raw['createdAt']?.toString() ?? '')?.toUtc() ?? now,
      updatedAt: DateTime.tryParse(raw['updatedAt']?.toString() ?? '')?.toUtc() ?? now,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AgentMemoryEntry &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          category == other.category &&
          title == other.title &&
          content == other.content &&
          enabled == other.enabled &&
          sourceConversationId == other.sourceConversationId &&
          createdAt == other.createdAt &&
          updatedAt == other.updatedAt;

  @override
  int get hashCode => Object.hash(id, category, title, content, enabled, sourceConversationId, createdAt, updatedAt);
}

/// Global user preferences governing cross-conversation AI memory privacy and activation.
class MemorySettings {
  /// Master toggle enabling cross-conversation memory injection and memory tools.
  final bool enabled;

  /// Privacy opt-in: defaults strictly to `false` so personal memories
  /// stay local-only unless the user explicitly allows sharing with external APIs.
  final bool shareWithExternalProviders;

  const MemorySettings({this.enabled = true, this.shareWithExternalProviders = false});

  MemorySettings copyWith({bool? enabled, bool? shareWithExternalProviders}) {
    return MemorySettings(
      enabled: enabled ?? this.enabled,
      shareWithExternalProviders: shareWithExternalProviders ?? this.shareWithExternalProviders,
    );
  }

  Map<String, Object?> toJson() => {'enabled': enabled, 'shareWithExternalProviders': shareWithExternalProviders};

  String toJsonString() => jsonEncode(toJson());

  factory MemorySettings.fromJson(Map<String, dynamic> json) {
    return MemorySettings(
      enabled: json['enabled'] is bool ? json['enabled'] as bool : true,
      shareWithExternalProviders: json['shareWithExternalProviders'] is bool ? json['shareWithExternalProviders'] as bool : false,
    );
  }

  static MemorySettings fromJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const MemorySettings();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return MemorySettings.fromJson(decoded);
      }
      if (decoded is Map) {
        return MemorySettings.fromJson(decoded.map((k, v) => MapEntry(k.toString(), v)));
      }
    } catch (_) {}
    return const MemorySettings();
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MemorySettings &&
          runtimeType == other.runtimeType &&
          enabled == other.enabled &&
          shareWithExternalProviders == other.shareWithExternalProviders;

  @override
  int get hashCode => Object.hash(enabled, shareWithExternalProviders);
}
