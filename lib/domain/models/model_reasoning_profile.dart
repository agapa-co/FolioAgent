import 'package:folio_agent/domain/models/gguf_metadata.dart';

/// Whether a chat LLM is a reasoning (chain-of-thought / thinking) model or a
/// standard non-reasoning instruction model.
///
/// Controls which system-prompt profile is assembled for the model:
/// - [nonReasoning]: uses the structured, step-ordered system prompt tuned
/// for compact non-reasoning instruction models.
/// - [reasoning]: uses the standard reasoning system prompt.
/// - [auto]: infers automatically from GGUF chat-template metadata or known
/// model identifiers; falls back safely when unknown so the user can choose.
enum ModelReasoningProfile {
  auto,
  nonReasoning,
  reasoning;

  String get storageKey => switch (this) {
    ModelReasoningProfile.auto => 'auto',
    ModelReasoningProfile.nonReasoning => 'non_reasoning',
    ModelReasoningProfile.reasoning => 'reasoning',
  };

  String get displayName => switch (this) {
    ModelReasoningProfile.auto => 'Auto',
    ModelReasoningProfile.nonReasoning => 'Non-reasoning',
    ModelReasoningProfile.reasoning => 'Reasoning',
  };

  static ModelReasoningProfile fromStorageKey(String? raw) {
    final normalized = raw?.trim().toLowerCase();
    for (final value in values) {
      if (value.storageKey == normalized || value.name.toLowerCase() == normalized) {
        return value;
      }
    }
    return ModelReasoningProfile.auto;
  }
}

/// Resolved reasoning classification with provenance so the UI can clearly
/// explain whether the model was auto-detected or requires manual selection.
class ResolvedReasoningClassification {
  /// Effective runtime classification (`false` => use the non-reasoning prompt).
  final bool isReasoning;

  /// `true` when the user explicitly selected [ModelReasoningProfile.nonReasoning]
  /// or [ModelReasoningProfile.reasoning].
  final bool isUserOverride;

  /// `true` when [ModelReasoningProfile.auto] could not determine from metadata
  /// or model ID whether the model is reasoning or non-reasoning.
  final bool isUnknown;

  /// Short human-readable explanation suitable for UI helper text.
  final String reason;

  const ResolvedReasoningClassification({
    required this.isReasoning,
    required this.isUserOverride,
    required this.isUnknown,
    required this.reason,
  });

  String get effectiveLabel => isReasoning ? 'Reasoning' : 'Non-reasoning';
}

/// Pure-Dart heuristic & GGUF-template detector for distinguishing reasoning
/// models from non-reasoning instruction models.
abstract final class ModelReasoningDetector {
  static final List<RegExp> _thinkingTemplateMarkers = [
    RegExp(r'<think>', caseSensitive: false),
    RegExp(r'</think>', caseSensitive: false),
    RegExp(r'<\|thought\|>', caseSensitive: false),
    RegExp(r'<\|end_thought\|>', caseSensitive: false),
    RegExp(r'<thought>', caseSensitive: false),
    RegExp(r'<\|thinking\|>', caseSensitive: false),
    RegExp(r'\benable_thinking\b', caseSensitive: false),
    RegExp(r'\breasoning_content\b', caseSensitive: false),
    RegExp(r'<\|channel\|>\s*analysis', caseSensitive: false),
  ];

  static final List<RegExp> _explicitNonReasoningHints = [
    RegExp(r'(?:^|[^a-z0-9])non[-_\s]?reason(?:ing)?(?:$|[^a-z0-9])', caseSensitive: false),
    RegExp(r'(?:^|[^a-z0-9])no[-_\s]?think(?:ing)?(?:$|[^a-z0-9])', caseSensitive: false),
  ];

  static final List<RegExp> _reasoningNamePatterns = [
    RegExp(r'(?:^|[^a-z0-9])deepseek[-_\s]?r1(?:$|[^a-z0-9])', caseSensitive: false),
    RegExp(r'(?:^|[^a-z0-9])deepseek[-_\s]?reasoner(?:$|[^a-z0-9])', caseSensitive: false),
    RegExp(r'(?:^|[^a-z0-9])r1[-_\s]?distill(?:$|[^a-z0-9])', caseSensitive: false),
    RegExp(r'(?:^|[^a-z0-9])qwq(?:$|[^a-z0-9])', caseSensitive: false),
    RegExp(r'(?:^|[^a-z0-9])qvq(?:$|[^a-z0-9])', caseSensitive: false),
    RegExp(r'(?:^|[^a-z0-9])o[134](?:$|[-_:/\s.](?:mini|pro|preview|high|low|medium|20\d\d))', caseSensitive: false),
    RegExp(r'(?:^|[^a-z0-9])(?:thinking|reasoner|reasoning)(?:$|[^a-z0-9])', caseSensitive: false),
    RegExp(r'(?:^|[^a-z0-9])magistral(?:$|[^a-z0-9])', caseSensitive: false),
    RegExp(r'(?:^|[^a-z0-9])cogito(?:$|[^a-z0-9])', caseSensitive: false),
    RegExp(r'(?:^|[^a-z0-9])marco[-_\s]?o1(?:$|[^a-z0-9])', caseSensitive: false),
    RegExp(r'(?:^|[^a-z0-9])sky[-_\s]?t1(?:$|[^a-z0-9])', caseSensitive: false),
    RegExp(r'(?:^|[^a-z0-9])openthinker(?:$|[^a-z0-9])', caseSensitive: false),
    RegExp(r'(?:^|[^a-z0-9])nemotron[-_\s]?ultra(?:$|[^a-z0-9])', caseSensitive: false),
    RegExp(r'(?:^|[^a-z0-9])gpt[-_\s]?oss(?:$|[^a-z0-9])', caseSensitive: false),
  ];

  static final List<RegExp> _nonReasoningNamePatterns = [
    RegExp(r'(?:^|[^a-z0-9])qwen[-_\s]?(?:2\.5|2|1\.5)(?:$|[^a-z0-9])', caseSensitive: false),
    RegExp(r'(?:^|[^a-z0-9])qwen[-_\s]?3[^\n]*(?:instruct|coder)(?:$|[^a-z0-9])', caseSensitive: false),
    RegExp(r'(?:^|[^a-z0-9])llama[-_\s]?[23](?:\.[0-9]+)?(?:$|[^a-z0-9])', caseSensitive: false),
    RegExp(r'(?:^|[^a-z0-9])codellama(?:$|[^a-z0-9])', caseSensitive: false),
    RegExp(r'(?:^|[^a-z0-9])gemma[-_\s]?[123](?:\.[0-9]+)?(?:$|[^a-z0-9])', caseSensitive: false),
    RegExp(r'(?:^|[^a-z0-9])(?:mistral|ministral|mixtral)(?:$|[^a-z0-9])', caseSensitive: false),
    RegExp(r'(?:^|[^a-z0-9])phi[-_\s]?(?:3(?:\.5)?|4[-_\s]?mini)(?:$|[^a-z0-9])', caseSensitive: false),
    RegExp(
      r'(?:^|[^a-z0-9])(?:smollm|tinyllama|yi[-_\s]?1\.5|internlm|granite[-_\s]?3|olmo[-_\s]?2|command[-_\s]?r|aya[-_\s]?expanse)(?:$|[^a-z0-9])',
      caseSensitive: false,
    ),
    RegExp(r'(?:^|[^a-z0-9])gpt[-_\s]?(?:4o|4\.1|4[-_\s]?turbo|4|3\.5)(?:$|[^a-z0-9])', caseSensitive: false),
    RegExp(r'(?:^|[^a-z0-9])claude[-_\s]?3(?:[.-]5)?[-_\s]?(?:haiku|sonnet|opus)(?:$|[^a-z0-9])', caseSensitive: false),
    RegExp(r'(?:^|[^a-z0-9])gemini[-_\s]?(?:1\.5|2\.0[-_\s]?flash)(?:$|[^a-z0-9])', caseSensitive: false),
  ];

  /// Inspects a GGUF `tokenizer.chat_template` string for explicit thinking /
  /// chain-of-thought tags or variables.
  static bool detectThinkingInChatTemplate(String chatTemplate) {
    if (chatTemplate.trim().isEmpty) return false;
    for (final pattern in _thinkingTemplateMarkers) {
      if (pattern.hasMatch(chatTemplate)) return true;
    }
    return false;
  }

  /// Resolves whether the target model should be treated as a reasoning or
  /// non-reasoning model.
  static ResolvedReasoningClassification resolve({
    required ModelReasoningProfile profile,
    String? modelId,
    String? modelName,
    String? architecture,
    GgufModelMetadata? ggufMetadata,
  }) {
    if (profile == ModelReasoningProfile.nonReasoning) {
      return const ResolvedReasoningClassification(
        isReasoning: false,
        isUserOverride: true,
        isUnknown: false,
        reason: 'Explicitly set to Non-reasoning',
      );
    }
    if (profile == ModelReasoningProfile.reasoning) {
      return const ResolvedReasoningClassification(
        isReasoning: true,
        isUserOverride: true,
        isUnknown: false,
        reason: 'Explicitly set to Reasoning',
      );
    }

    final candidates = [
      if (modelId != null && modelId.trim().isNotEmpty) modelId.trim(),
      if (modelName != null && modelName.trim().isNotEmpty) modelName.trim(),
      if (ggufMetadata?.modelName != null && ggufMetadata!.modelName!.trim().isNotEmpty) ggufMetadata.modelName!.trim(),
    ];
    final combined = candidates.join(' ');

    // 1. Explicit "non-reasoning" / "no-thinking" marker in model name wins before generic reasoning match.
    if (combined.isNotEmpty) {
      for (final pattern in _explicitNonReasoningHints) {
        if (pattern.hasMatch(combined)) {
          return const ResolvedReasoningClassification(
            isReasoning: false,
            isUserOverride: false,
            isUnknown: false,
            reason: 'Detected non-reasoning marker in model name',
          );
        }
      }

      // 2. High-confidence reasoning model families (checked before base family names
      // so e.g. DeepSeek-R1-Distill-Qwen-7B is classified as Reasoning).
      for (final pattern in _reasoningNamePatterns) {
        if (pattern.hasMatch(combined)) {
          return const ResolvedReasoningClassification(
            isReasoning: true,
            isUserOverride: false,
            isUnknown: false,
            reason: 'Detected known reasoning model family',
          );
        }
      }
    }

    // 3. Direct GGUF chat-template signal (thinking tokens/kwargs declared in the model file).
    if (ggufMetadata?.templateSupportsThinking == true) {
      return const ResolvedReasoningClassification(
        isReasoning: true,
        isUserOverride: false,
        isUnknown: false,
        reason: 'GGUF chat template defines thinking tags',
      );
    }

    // 4. High-confidence non-reasoning instruction model families.
    if (combined.isNotEmpty) {
      for (final pattern in _nonReasoningNamePatterns) {
        if (pattern.hasMatch(combined)) {
          return const ResolvedReasoningClassification(
            isReasoning: false,
            isUserOverride: false,
            isUnknown: false,
            reason: 'Detected known non-reasoning instruction model',
          );
        }
      }
    }

    // 5. Direct GGUF chat-template signal proving no thinking tags are defined.
    if (ggufMetadata != null && ggufMetadata.hasChatTemplate && ggufMetadata.templateSupportsThinking == false) {
      return const ResolvedReasoningClassification(
        isReasoning: false,
        isUserOverride: false,
        isUnknown: false,
        reason: 'GGUF chat template has no thinking tags',
      );
    }

    // 6. Cannot determine automatically — default conservatively to standard prompt
    // and surface `isUnknown: true` so the user can choose explicitly.
    return const ResolvedReasoningClassification(
      isReasoning: true,
      isUserOverride: false,
      isUnknown: true,
      reason: 'Could not auto-detect; choose Non-reasoning or Reasoning manually',
    );
  }
}
