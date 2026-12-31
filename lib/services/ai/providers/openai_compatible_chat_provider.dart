import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/i_secure_storage.dart';
import 'package:folio_agent/services/ai/providers/ai_privacy_guard.dart';
import 'package:folio_agent/services/ai/providers/http_error_mapper.dart';
import 'package:folio_agent/services/ai/providers/sse_stream_parser.dart';

/// OpenAI-compatible HTTP chat adapter serving:
/// - External OpenAI & custom OpenAI-compatible APIs (`AiProviderType.openaiCompatible`),
/// - Local `llama.cpp` server (`AiProviderType.llamaCppServer`), and
/// - Generic local OpenAI-compatible inference servers (`AiProviderType.localOpenAiCompatible`).
///
/// Supports SSE token streaming, immediate cancellation, custom HTTP headers,
/// model discovery (`/v1/models`), connectivity testing, and `Retry-After` / timeout
/// error mapping.
class OpenAiCompatibleChatProvider implements IStreamingResponseProvider {
  final ProviderConfiguration config;
  final ISecureStorage secureStorage;
  final AiPrivacyGuard privacyGuard;
  final Dio Function(Duration timeout)? _dioFactory;
  final Dio? _ownedDio;

  OpenAiCompatibleChatProvider({
    required this.config,
    required this.secureStorage,
    this.privacyGuard = const AiPrivacyGuard(),
    Dio Function(Duration timeout)? dioFactory,
  }) : _dioFactory = dioFactory,
       _ownedDio = dioFactory == null ? AiHttpErrorMapper.createAiDio(timeout: Duration(seconds: config.settings.timeoutSeconds)) : null;

  @override
  String get providerId => config.id;

  @override
  AiProviderType get providerType => config.providerType;

  @override
  String get displayName => config.name;

  @override
  bool get isExternal => config.isExternal;

  Dio _client() {
    if (_dioFactory != null) {
      return _dioFactory(Duration(seconds: config.settings.timeoutSeconds));
    }
    return _ownedDio!;
  }

  /// Resolves the chat completions URL from [config.endpoint].
  String get chatCompletionsUrl {
    final base = config.normalizedEndpoint;
    if (base.endsWith('/chat/completions')) return base;
    if (_hasVersionSegment(base)) return '$base/chat/completions';
    return '$base/v1/chat/completions';
  }

  /// Resolves the models listing URL from [config.endpoint].
  String get modelsUrl {
    final base = config.normalizedEndpoint;
    if (base.endsWith('/chat/completions')) {
      return '${base.substring(0, base.length - '/chat/completions'.length)}/models';
    }
    if (_hasVersionSegment(base)) return '$base/models';
    return '$base/v1/models';
  }

  static bool _hasVersionSegment(String endpoint) {
    final uri = Uri.tryParse(endpoint);
    if (uri == null || uri.pathSegments.isEmpty) return false;
    final last = uri.pathSegments.last.toLowerCase();
    return RegExp(r'^v\d').hasMatch(last) || uri.pathSegments.any((seg) => seg.toLowerCase() == 'v1');
  }

  Future<Map<String, String>> _buildRequestHeaders({bool acceptSse = false}) async {
    String? apiKey;
    final ref = config.encryptedApiKeyReference;
    if (ref != null && ref.trim().isNotEmpty) {
      apiKey = await secureStorage.readSecret(key: ref);
    }

    if (config.providerType.requiresApiKey && (apiKey == null || apiKey.trim().isEmpty)) {
      throw UnauthorizedException('No API key is configured for "${config.name}". Add an API key in Settings.');
    }

    final base = <String, String>{
      'Content-Type': 'application/json',
      if (acceptSse) 'Accept': 'text/event-stream',
      if (apiKey != null && apiKey.trim().isNotEmpty) 'Authorization': 'Bearer ${apiKey.trim()}',
    };
    return AiHttpErrorMapper.buildHeaders(baseHeaders: base, customHeaders: config.settings.customHeaders);
  }

  Map<String, Object?> _buildRequestBody(ChatCompletionRequest request, {required bool stream}) {
    final payload = <String, Object?>{
      'model': request.modelId.trim().isEmpty ? config.modelIdentifier : request.modelId.trim(),
      'messages': [
        for (final msg in request.messages)
          {
            'role': msg.role.storageKey,
            'content': msg.content,
            if (msg.toolCallId != null) 'tool_call_id': msg.toolCallId,
            if (msg.toolName != null) 'name': msg.toolName,
            if (msg.toolCalls.isNotEmpty)
              'tool_calls': [
                for (final tc in msg.toolCalls)
                  {
                    'id': tc.callId,
                    'type': 'function',
                    'function': {'name': tc.toolName, 'arguments': jsonEncode(tc.arguments)},
                  },
              ],
          },
      ],
      'max_tokens': request.maxOutputTokens,
      'temperature': request.temperature,
      'stream': stream,
    };
    if (request.tools.isNotEmpty) {
      payload['tools'] = [
        for (final tool in request.tools)
          {
            'type': 'function',
            'function': {'name': tool.name, 'description': tool.description, 'parameters': tool.inputSchema},
          },
      ];
      payload['tool_choice'] = 'auto';
    }
    if (stream && config.providerType == AiProviderType.openaiCompatible) {
      payload['stream_options'] = {'include_usage': true};
    }
    if (request.extraParams.isNotEmpty) {
      payload.addAll(request.extraParams);
    }
    return payload;
  }

  @override
  Future<ChatCompletionResponse> complete(ChatCompletionRequest request, {ChatCancellationToken? cancelToken}) async {
    privacyGuard.assertAllowed(config, requireProviderEnabled: true);
    if (cancelToken?.isCancelled ?? false) {
      return ChatCompletionResponse(content: '', modelId: request.modelId, finishReason: 'cancelled');
    }

    final headers = await _buildRequestHeaders(acceptSse: false);
    final dioCancel = CancelToken();
    void onCancel() {
      if (!dioCancel.isCancelled) dioCancel.cancel('cancelled_by_user');
    }

    cancelToken?.addListener(onCancel);
    try {
      final response = await _client().post<Object?>(
        chatCompletionsUrl,
        data: _buildRequestBody(request, stream: false),
        cancelToken: dioCancel,
        options: Options(headers: headers, responseType: ResponseType.json),
      );
      final data = _decodeJsonMap(response.data);
      final choices = data['choices'];
      String content = '';
      String? finishReason;
      final parsedToolCalls = <AgentToolInvocation>[];
      if (choices is List && choices.isNotEmpty && choices.first is Map) {
        final first = choices.first as Map;
        final message = first['message'];
        if (message is Map) {
          if (message['content'] is String) {
            content = message['content'] as String;
          }
          parsedToolCalls.addAll(_parseCompletedToolCalls(message['tool_calls']));
        }
        finishReason = first['finish_reason']?.toString();
      }
      final usage = _parseUsage(data['usage'], contextLength: request.contextLength ?? config.settings.contextLength);
      return ChatCompletionResponse(
        content: content,
        modelId: data['model']?.toString() ?? request.modelId,
        finishReason: finishReason,
        usage: usage,
        toolCalls: List.unmodifiable(parsedToolCalls),
      );
    } on DioException catch (e) {
      if (CancelToken.isCancel(e) || (cancelToken?.isCancelled ?? false)) {
        return ChatCompletionResponse(content: '', modelId: request.modelId, finishReason: 'cancelled');
      }
      throw await AiHttpErrorMapper.mapDioError(e, providerName: config.name);
    } finally {
      cancelToken?.removeListener(onCancel);
    }
  }

  @override
  Stream<ChatStreamEvent> streamCompletion(ChatCompletionRequest request, {ChatCancellationToken? cancelToken}) async* {
    privacyGuard.assertAllowed(config, requireProviderEnabled: true);
    if (!request.stream || !config.settings.streamingEnabled) {
      final full = await complete(request, cancelToken: cancelToken);
      if (full.content.isNotEmpty) {
        yield ChatStreamEvent(textDelta: full.content);
      }
      yield ChatStreamEvent(isDone: true, finishReason: full.finishReason, usage: full.usage, toolCalls: full.toolCalls);
      return;
    }

    if (cancelToken?.isCancelled ?? false) {
      yield const ChatStreamEvent(isDone: true, finishReason: 'cancelled');
      return;
    }

    final headers = await _buildRequestHeaders(acceptSse: true);
    final dioCancel = CancelToken();
    void onCancel() {
      if (!dioCancel.isCancelled) dioCancel.cancel('cancelled_by_user');
    }

    cancelToken?.addListener(onCancel);
    TokenUsage? lastUsage;
    String? finishReason;
    final pendingToolCalls = <int, ({String id, String name, StringBuffer args})>{};

    List<AgentToolInvocation> finalizeToolCalls() {
      if (pendingToolCalls.isEmpty) return const [];
      final sortedKeys = pendingToolCalls.keys.toList()..sort();
      final result = <AgentToolInvocation>[];
      for (final idx in sortedKeys) {
        final entry = pendingToolCalls[idx]!;
        if (entry.name.trim().isEmpty) continue;
        result.add(
          AgentToolInvocation(
            callId: entry.id.isNotEmpty ? entry.id : 'call_$idx',
            toolName: entry.name.trim(),
            arguments: _decodeToolArgs(entry.args.toString()),
          ),
        );
      }
      return List.unmodifiable(result);
    }

    try {
      final response = await _client().post<ResponseBody>(
        chatCompletionsUrl,
        data: _buildRequestBody(request, stream: true),
        cancelToken: dioCancel,
        options: Options(headers: headers, responseType: ResponseType.stream),
      );
      final body = response.data;
      if (body == null) {
        yield const ChatStreamEvent(isDone: true, finishReason: 'empty');
        return;
      }

      await for (final sse in parseSseStream(body.stream)) {
        if (cancelToken?.isCancelled ?? false) {
          yield ChatStreamEvent(isDone: true, finishReason: 'cancelled', usage: lastUsage);
          return;
        }
        final payload = sse.data.trim();
        if (payload.isEmpty) continue;
        if (payload == '[DONE]') {
          yield ChatStreamEvent(isDone: true, finishReason: finishReason ?? 'stop', usage: lastUsage, toolCalls: finalizeToolCalls());
          return;
        }

        final Map<String, dynamic> decoded;
        try {
          final raw = jsonDecode(payload);
          if (raw is! Map) continue;
          decoded = raw.map((k, v) => MapEntry(k.toString(), v));
        } catch (_) {
          continue;
        }

        if (decoded['error'] != null) {
          throw ApiException.fromJson(decoded, statusCode: 500);
        }

        final parsedUsage = _parseUsage(decoded['usage'], contextLength: request.contextLength ?? config.settings.contextLength);
        if (parsedUsage != null) {
          lastUsage = parsedUsage;
        }

        final choices = decoded['choices'];
        if (choices is List && choices.isNotEmpty && choices.first is Map) {
          final first = choices.first as Map;
          if (first['finish_reason'] != null) {
            finishReason = first['finish_reason'].toString();
          }
          final delta = first['delta'];
          if (delta is Map) {
            final content = delta['content'];
            if (content is String && content.isNotEmpty) {
              yield ChatStreamEvent(textDelta: content);
            }
            final rawToolDeltas = delta['tool_calls'];
            if (rawToolDeltas is List) {
              for (final item in rawToolDeltas) {
                if (item is! Map) continue;
                final idx = (item['index'] as num?)?.toInt() ?? pendingToolCalls.length;
                final existing = pendingToolCalls[idx] ?? (id: '', name: '', args: StringBuffer());
                final id = item['id']?.toString() ?? '';
                final fn = item['function'];
                final namePart = fn is Map ? (fn['name']?.toString() ?? '') : '';
                final argPart = fn is Map ? (fn['arguments']?.toString() ?? '') : '';
                if (argPart.isNotEmpty) existing.args.write(argPart);
                pendingToolCalls[idx] = (
                  id: id.isNotEmpty ? id : existing.id,
                  name: namePart.isNotEmpty ? '${existing.name}$namePart' : existing.name,
                  args: existing.args,
                );
              }
            }
          }
        }
      }

      yield ChatStreamEvent(isDone: true, finishReason: finishReason ?? 'stop', usage: lastUsage, toolCalls: finalizeToolCalls());
    } on DioException catch (e) {
      if (CancelToken.isCancel(e) || (cancelToken?.isCancelled ?? false)) {
        yield ChatStreamEvent(isDone: true, finishReason: 'cancelled', usage: lastUsage);
        return;
      }
      throw await AiHttpErrorMapper.mapDioError(e, providerName: config.name);
    } finally {
      cancelToken?.removeListener(onCancel);
    }
  }

  @override
  Future<List<DiscoveredModel>> listModels({ChatCancellationToken? cancelToken}) async {
    privacyGuard.assertAllowed(config, requireProviderEnabled: false);
    final headers = await _buildRequestHeaders(acceptSse: false);
    final dioCancel = CancelToken();
    void onCancel() {
      if (!dioCancel.isCancelled) dioCancel.cancel('cancelled_by_user');
    }

    cancelToken?.addListener(onCancel);
    try {
      final response = await _client().get<Object?>(
        modelsUrl,
        cancelToken: dioCancel,
        options: Options(headers: headers, responseType: ResponseType.json),
      );
      final data = _decodeJsonMap(response.data);
      final rawModels = data['data'] ?? data['models'];
      if (rawModels is! List) return const [];

      final models = <DiscoveredModel>[];
      for (final item in rawModels) {
        if (item is Map) {
          final id = (item['id'] ?? item['name'])?.toString().trim();
          if (id != null && id.isNotEmpty) {
            models.add(DiscoveredModel(id: id, displayName: item['display_name']?.toString(), family: item['owned_by']?.toString()));
          }
        }
      }
      models.sort((a, b) => a.id.compareTo(b.id));
      return models;
    } on DioException catch (e) {
      if (CancelToken.isCancel(e) || (cancelToken?.isCancelled ?? false)) {
        return const [];
      }
      throw await AiHttpErrorMapper.mapDioError(e, providerName: config.name);
    } finally {
      cancelToken?.removeListener(onCancel);
    }
  }

  @override
  Future<ProviderConnectionTestResult> testConnection({ChatCancellationToken? cancelToken}) async {
    privacyGuard.assertAllowed(config, requireProviderEnabled: false);
    final sw = Stopwatch()..start();
    final models = await listModels(cancelToken: cancelToken);
    sw.stop();

    final nonLoopbackWarning = config.isLocalServer && !config.isLoopbackEndpoint;
    final countText = models.isEmpty
        ? 'Connected (${sw.elapsedMilliseconds} ms). No model list returned; enter a model ID manually.'
        : 'Connected (${sw.elapsedMilliseconds} ms) · ${models.length} ${models.length == 1 ? 'model' : 'models'} discovered.';

    return ProviderConnectionTestResult(
      isConnected: true,
      message: countText,
      latency: sw.elapsed,
      discoveredModels: models,
      isNonLoopbackWarning: nonLoopbackWarning,
    );
  }

  @override
  Future<void> dispose() async {
    _ownedDio?.close(force: false);
  }

  static Map<String, dynamic> _decodeJsonMap(Object? raw) {
    if (raw is Map) {
      return raw.map((k, v) => MapEntry(k.toString(), v));
    }
    if (raw is String && raw.trim().isNotEmpty) {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return decoded.map((k, v) => MapEntry(k.toString(), v));
      }
    }
    return const {};
  }

  static TokenUsage? _parseUsage(Object? raw, {int? contextLength}) {
    if (raw is! Map) return null;
    final prompt = (raw['prompt_tokens'] as num?)?.toInt() ?? 0;
    final completion = (raw['completion_tokens'] as num?)?.toInt() ?? 0;
    final total = (raw['total_tokens'] as num?)?.toInt() ?? (prompt + completion);
    if (prompt == 0 && completion == 0 && total == 0) return null;
    return TokenUsage(promptTokens: prompt, completionTokens: completion, totalTokens: total, contextWindowTokens: contextLength);
  }

  static List<AgentToolInvocation> _parseCompletedToolCalls(Object? raw) {
    if (raw is! List) return const [];
    final out = <AgentToolInvocation>[];
    for (var i = 0; i < raw.length; i++) {
      final item = raw[i];
      if (item is! Map) continue;
      final fn = item['function'];
      if (fn is! Map) continue;
      final name = fn['name']?.toString().trim() ?? '';
      if (name.isEmpty) continue;
      final id = item['id']?.toString().trim();
      out.add(
        AgentToolInvocation(
          callId: (id != null && id.isNotEmpty) ? id : 'call_$i',
          toolName: name,
          arguments: _decodeToolArgs(fn['arguments']),
        ),
      );
    }
    return out;
  }

  static Map<String, Object?> _decodeToolArgs(Object? raw) {
    if (raw is Map) return raw.map((k, v) => MapEntry(k.toString(), v));
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) return decoded.map((k, v) => MapEntry(k.toString(), v));
      } catch (_) {}
    }
    return const {};
  }
}
