import 'dart:convert';

import 'package:folio_agent/domain/ai/ai.dart';
import 'package:uuid/uuid.dart';

/// Result of inspecting a model's output text for structured prompt-based tool
/// invocations.
class ParsedToolCalls {
  final List<AgentToolInvocation> invocations;
  final String cleanedText;

  const ParsedToolCalls({required this.invocations, required this.cleanedText});

  bool get hasToolCalls => invocations.isNotEmpty;
}

/// Parses structured prompt-based tool calls emitted by small local GGUF models
/// that lack native OpenAI/Anthropic JSON function calling.
///
/// Recognizes:
/// - `<tool_call>{"name": "...", "arguments": {...}}</tool_call>` (and unclosed trailing `<tool_call>{...}`)
/// - `<function_call>...</function_call>` / `<tool_use>...</tool_use>`
/// - ```` ```tool_call\n{"name": "...", "arguments": {...}}\n``` ````
/// - ```` ```json\n{"name": "...", "arguments": {...}}\n``` ```` (when shaped as a tool call)
/// - Standalone JSON tool-call objects `{"name": "...", "arguments": {...}}`
class ToolCallParser {
  static const Uuid _uuid = Uuid();

  static final RegExp _xmlToolCallPattern = RegExp(r'<tool_call>\s*([\s\S]*?)\s*</tool_call>', caseSensitive: false);
  static final RegExp _unclosedXmlToolCallPattern = RegExp(r'<tool_call>\s*([\s\S]+)$', caseSensitive: false);
  static final RegExp _xmlFunctionCallPattern = RegExp(
    r'<(?:function_call|tool_use)>\s*([\s\S]*?)\s*</(?:function_call|tool_use)>',
    caseSensitive: false,
  );
  static final RegExp _fencedToolCallPattern = RegExp(r'```tool_call\s*\n([\s\S]*?)\n?```', caseSensitive: false);
  static final RegExp _fencedJsonPattern = RegExp(r'```(?:json)?\s*\n([\s\S]*?)\n?```', caseSensitive: false);

  const ToolCallParser();

  /// Returns `true` only while the beginning of a streaming assistant turn could
  /// still complete into a structured tool-call directive, so normal prose
  /// streams token-by-token with zero perceived latency.
  static bool mightBePendingToolCallPrefix(String accumulated) {
    final trimmed = accumulated.trimLeft();
    if (trimmed.isEmpty) return false;
    final lower = trimmed.toLowerCase();

    const prefixes = ['<tool_call>', '<function_call>', '<tool_use>', '```tool_call', '{"name"'];
    for (final open in prefixes) {
      if (lower.startsWith(open)) {
        return true;
      }
      if (lower.length < open.length && open.startsWith(lower)) {
        return true;
      }
    }
    if (lower.startsWith('```json')) {
      final afterFence = lower.substring('```json'.length).trimLeft();
      if (afterFence.length < 7) {
        return true;
      }
      if (afterFence.startsWith('{"name"') || afterFence.startsWith('{\n"name"') || afterFence.contains('"name"')) {
        return !lower.contains('```', 7);
      }
    }
    return false;
  }

  /// Extracts all structured tool invocations from [rawOutput] and strips raw
  /// tool-call markup from [ParsedToolCalls.cleanedText].
  ParsedToolCalls parse(String rawOutput) {
    if (rawOutput.trim().isEmpty) {
      return const ParsedToolCalls(invocations: [], cleanedText: '');
    }

    final invocations = <AgentToolInvocation>[];
    var cleaned = rawOutput;

    void extractMatches(RegExp pattern, {bool requireArgsField = false}) {
      final matches = pattern.allMatches(cleaned).toList();
      if (matches.isEmpty) return;
      final matchedSpans = <({int start, int end})>[];
      for (final match in matches) {
        final rawJson = match.group(1)?.trim() ?? '';
        final parsed = _parseInvocationJson(rawJson, requireArgsField: requireArgsField);
        if (parsed != null) {
          invocations.addAll(parsed);
          matchedSpans.add((start: match.start, end: match.end));
        }
      }
      if (matchedSpans.isEmpty) return;
      final buf = StringBuffer();
      var cursor = 0;
      for (final span in matchedSpans) {
        if (span.start > cursor) {
          buf.write(cleaned.substring(cursor, span.start));
        }
        cursor = span.end;
      }
      if (cursor < cleaned.length) {
        buf.write(cleaned.substring(cursor));
      }
      cleaned = buf.toString().trim();
    }

    extractMatches(_xmlToolCallPattern);
    extractMatches(_xmlFunctionCallPattern);
    extractMatches(_fencedToolCallPattern);
    extractMatches(_unclosedXmlToolCallPattern);

    // Support ```json { "name": "...", "arguments": {...} } ``` and standalone
    // JSON tool-call objects emitted by models that ignore XML tag wrappers.
    if (invocations.isEmpty) {
      extractMatches(_fencedJsonPattern, requireArgsField: true);
    }
    if (invocations.isEmpty) {
      final bare = _extractStandaloneJsonToolCalls(cleaned);
      if (bare.invocations.isNotEmpty) {
        invocations.addAll(bare.invocations);
        cleaned = bare.cleanedText;
      }
    }

    return ParsedToolCalls(invocations: List.unmodifiable(invocations), cleanedText: cleaned);
  }

  /// Removes any stray tool-call blocks from final user-facing assistant text.
  String stripToolCallMarkup(String rawOutput) {
    var result = rawOutput
        .replaceAll(_xmlToolCallPattern, '')
        .replaceAll(_xmlFunctionCallPattern, '')
        .replaceAll(_fencedToolCallPattern, '')
        .replaceAll(_unclosedXmlToolCallPattern, '');
    final fencedMatches = _fencedJsonPattern.allMatches(result).toList();
    if (fencedMatches.isNotEmpty) {
      final buf = StringBuffer();
      var cursor = 0;
      for (final m in fencedMatches) {
        final body = m.group(1)?.trim() ?? '';
        if (_parseInvocationJson(body, requireArgsField: true) != null) {
          buf.write(result.substring(cursor, m.start));
          cursor = m.end;
        }
      }
      if (cursor > 0) {
        buf.write(result.substring(cursor));
        result = buf.toString();
      }
    }
    return result.trim();
  }

  ParsedToolCalls _extractStandaloneJsonToolCalls(String text) {
    final trimmed = text.trim();
    if (!trimmed.contains('{') || !trimmed.contains('"name"')) {
      return ParsedToolCalls(invocations: const [], cleanedText: text);
    }

    final invocations = <AgentToolInvocation>[];
    final removals = <({int start, int end})>[];

    var i = 0;
    while (i < text.length) {
      if (text[i] != '{') {
        i++;
        continue;
      }
      final endIdx = _findMatchingBraceEnd(text, i);
      if (endIdx == null) {
        i++;
        continue;
      }
      final candidate = text.substring(i, endIdx + 1);
      final parsed = _parseInvocationJson(candidate, requireArgsField: true);
      if (parsed != null) {
        invocations.addAll(parsed);
        removals.add((start: i, end: endIdx + 1));
        i = endIdx + 1;
      } else {
        i++;
      }
    }

    if (invocations.isEmpty) {
      return ParsedToolCalls(invocations: const [], cleanedText: text);
    }

    final buf = StringBuffer();
    var cursor = 0;
    for (final span in removals) {
      if (span.start > cursor) {
        buf.write(text.substring(cursor, span.start));
      }
      cursor = span.end;
    }
    if (cursor < text.length) {
      buf.write(text.substring(cursor));
    }
    return ParsedToolCalls(invocations: invocations, cleanedText: buf.toString().trim());
  }

  static int? _findMatchingBraceEnd(String text, int start) {
    var depth = 0;
    var inString = false;
    var escaped = false;
    for (var i = start; i < text.length; i++) {
      final ch = text[i];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (ch == r'\') {
          escaped = true;
        } else if (ch == '"') {
          inString = false;
        }
        continue;
      }
      if (ch == '"') {
        inString = true;
      } else if (ch == '{') {
        depth += 1;
      } else if (ch == '}') {
        depth -= 1;
        if (depth == 0) return i;
      }
    }
    return null;
  }

  List<AgentToolInvocation>? _parseInvocationJson(String rawBody, {bool requireArgsField = false}) {
    if (rawBody.isEmpty) return null;
    // Strip optional ```json... ``` wrapper inside <tool_call>...</tool_call>.
    var candidate = rawBody.trim();
    if (candidate.startsWith('```')) {
      candidate = candidate.replaceFirst(RegExp(r'^```[a-zA-Z0-9_-]*\s*'), '').replaceFirst(RegExp(r'\s*```$'), '').trim();
    }

    // Attempt direct decode first, then relaxed trailing-comma cleanup.
    Object? decoded;
    try {
      decoded = jsonDecode(candidate);
    } catch (_) {
      final cleaned = candidate.replaceAllMapped(RegExp(r',\s*([}\]])'), (m) => m.group(1)!);
      try {
        decoded = jsonDecode(cleaned);
      } catch (_) {
        return null;
      }
    }

    if (decoded is Map) {
      final single = _invocationFromMap(decoded, requireArgsField: requireArgsField);
      return single == null ? null : [single];
    }
    if (decoded is List) {
      final list = <AgentToolInvocation>[];
      for (final item in decoded) {
        if (item is Map) {
          final inv = _invocationFromMap(item, requireArgsField: requireArgsField);
          if (inv != null) list.add(inv);
        }
      }
      return list.isEmpty ? null : list;
    }
    return null;
  }

  AgentToolInvocation? _invocationFromMap(Map<dynamic, dynamic> map, {bool requireArgsField = false}) {
    final nameRaw = (map['name'] ?? map['tool'] ?? map['tool_name'])?.toString().trim();
    if (nameRaw == null || nameRaw.isEmpty) return null;
    if (!RegExp(r'^[a-zA-Z][a-zA-Z0-9_]*$').hasMatch(nameRaw)) return null;

    final hasArgsKey = map.containsKey('arguments') || map.containsKey('args') || map.containsKey('parameters');
    if (requireArgsField && !hasArgsKey) return null;

    final argsRaw = map['arguments'] ?? map['args'] ?? map['parameters'] ?? const <String, Object?>{};
    Map<String, Object?> args = const {};
    if (argsRaw is Map) {
      args = argsRaw.map((k, v) => MapEntry(k.toString(), v));
    } else if (argsRaw is String && argsRaw.trim().isNotEmpty) {
      try {
        final parsed = jsonDecode(argsRaw);
        if (parsed is Map) {
          args = parsed.map((k, v) => MapEntry(k.toString(), v));
        }
      } catch (_) {
        args = const {};
      }
    }

    final callId = map['id']?.toString().trim();
    return AgentToolInvocation(
      callId: (callId != null && callId.isNotEmpty) ? callId : 'call_${_uuid.v4().substring(0, 8)}',
      toolName: nameRaw,
      arguments: args,
    );
  }
}
