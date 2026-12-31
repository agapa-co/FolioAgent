import 'dart:convert';

import 'package:folio_agent/domain/ai/entities/ephemeral_attachment.dart';
import 'package:folio_agent/domain/ai/contracts/i_tool_executor.dart';

/// Per-conversation AI operating mode.
enum AgentMode {
  documentOnly,
  hybrid,
  generalAssistant;

  String get storageKey => switch (this) {
    AgentMode.documentOnly => 'document_only',
    AgentMode.hybrid => 'hybrid',
    AgentMode.generalAssistant => 'general_assistant',
  };

  static AgentMode fromStorageKey(String raw) {
    for (final mode in AgentMode.values) {
      if (mode.storageKey == raw) return mode;
    }
    return AgentMode.hybrid;
  }

  String get displayName => switch (this) {
    AgentMode.documentOnly => 'Document-only',
    AgentMode.hybrid => 'Hybrid',
    AgentMode.generalAssistant => 'General assistant',
  };
}

/// Role of a chat message in a provider request or persisted conversation.
enum ChatMessageRole {
  system,
  user,
  assistant,
  tool;

  String get storageKey => name;

  static ChatMessageRole fromStorageKey(String raw) {
    for (final role in ChatMessageRole.values) {
      if (role.name == raw) return role;
    }
    return ChatMessageRole.user;
  }
}

/// Token consumption snapshot reported by a chat provider or estimated locally.
class TokenUsage {
  final int promptTokens;
  final int completionTokens;
  final int totalTokens;
  final int? contextWindowTokens;
  final bool isEstimated;

  const TokenUsage({this.promptTokens = 0, this.completionTokens = 0, int? totalTokens, this.contextWindowTokens, this.isEstimated = false})
    : totalTokens = totalTokens ?? (promptTokens + completionTokens);

  Map<String, Object?> toJson() => {
    'promptTokens': promptTokens,
    'completionTokens': completionTokens,
    'totalTokens': totalTokens,
    if (contextWindowTokens != null) 'contextWindowTokens': contextWindowTokens,
    if (isEstimated) 'isEstimated': true,
  };

  String toJsonString() => jsonEncode(toJson());

  static TokenUsage? fromJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final prompt = (decoded['promptTokens'] as num?)?.toInt() ?? 0;
      final completion = (decoded['completionTokens'] as num?)?.toInt() ?? 0;
      final total = (decoded['totalTokens'] as num?)?.toInt() ?? (prompt + completion);
      final ctx = (decoded['contextWindowTokens'] as num?)?.toInt();
      final estimated = decoded['isEstimated'] as bool? ?? false;
      return TokenUsage(
        promptTokens: prompt,
        completionTokens: completion,
        totalTokens: total,
        contextWindowTokens: ctx,
        isEstimated: estimated,
      );
    } catch (_) {
      return null;
    }
  }

  /// Conservative character-based token count fallback (~4 chars/token) when a
  /// provider does not return exact usage telemetry.
  static int estimateTokens(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return 0;
    return (trimmed.length / 4).ceil();
  }
}

/// Cooperative pure-Dart cancellation token for stopping active chat generation
/// and connection tests cleanly.
class ChatCancellationToken {
  bool _cancelled = false;
  final List<void Function()> _listeners = [];

  bool get isCancelled => _cancelled;

  void addListener(void Function() listener) {
    if (_cancelled) {
      listener();
      return;
    }
    _listeners.add(listener);
  }

  void removeListener(void Function() listener) {
    _listeners.remove(listener);
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    final snapshot = List<void Function()>.of(_listeners);
    _listeners.clear();
    for (final listener in snapshot) {
      listener();
    }
  }
}

/// Wire message sent to an [IChatProvider].
class ChatMessagePayload {
  final ChatMessageRole role;
  final String content;
  final String? toolCallId;
  final String? toolName;
  final List<AgentToolInvocation> toolCalls;
  final List<ChatImageAttachment> images;

  const ChatMessagePayload({
    required this.role,
    required this.content,
    this.toolCallId,
    this.toolName,
    this.toolCalls = const [],
    this.images = const [],
  });
}

/// Provider-agnostic chat completion request.
class ChatCompletionRequest {
  final String modelId;
  final List<ChatMessagePayload> messages;
  final int maxOutputTokens;
  final double temperature;
  final bool stream;
  final int? contextLength;
  final List<AgentToolDefinition> tools;
  final Map<String, Object?> extraParams;

  const ChatCompletionRequest({
    required this.modelId,
    required this.messages,
    this.maxOutputTokens = 2048,
    this.temperature = 0.7,
    this.stream = true,
    this.contextLength,
    this.tools = const [],
    this.extraParams = const {},
  });
}

/// Single incremental delta emitted during streaming chat completion.
class ChatStreamEvent {
  final String textDelta;
  final bool isDone;
  final String? finishReason;
  final TokenUsage? usage;
  final List<AgentToolInvocation> toolCalls;

  const ChatStreamEvent({this.textDelta = '', this.isDone = false, this.finishReason, this.usage, this.toolCalls = const []});
}

/// Final non-streaming or accumulated chat completion response.
class ChatCompletionResponse {
  final String content;
  final String modelId;
  final String? finishReason;
  final TokenUsage? usage;
  final List<AgentToolInvocation> toolCalls;

  const ChatCompletionResponse({required this.content, required this.modelId, this.finishReason, this.usage, this.toolCalls = const []});
}

/// Model metadata discovered from an external or local inference server (`/api/tags`, `/v1/models`).
class DiscoveredModel {
  final String id;
  final String? displayName;
  final int? sizeBytes;
  final String? family;
  final String? quantization;

  const DiscoveredModel({required this.id, this.displayName, this.sizeBytes, this.family, this.quantization});

  String get label => (displayName != null && displayName!.trim().isNotEmpty) ? displayName! : id;
}

/// Outcome of testing connectivity against a configured AI provider endpoint.
class ProviderConnectionTestResult {
  final bool isConnected;
  final String message;
  final Duration latency;
  final List<DiscoveredModel> discoveredModels;
  final bool isNonLoopbackWarning;

  const ProviderConnectionTestResult({
    required this.isConnected,
    required this.message,
    this.latency = Duration.zero,
    this.discoveredModels = const [],
    this.isNonLoopbackWarning = false,
  });
}
