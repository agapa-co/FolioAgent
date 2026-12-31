import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/i_secure_storage.dart';
import 'package:folio_agent/services/ai/providers/ai_privacy_guard.dart';
import 'package:folio_agent/services/ai/providers/http_error_mapper.dart';
import 'package:folio_agent/services/ai/providers/sse_stream_parser.dart';

/// Anthropic Messages API adapter supporting SSE streaming, cancellation,
/// system prompt separation, model listing, connectivity testing, and typed
/// error/rate-limit handling.
class AnthropicChatProvider implements IStreamingResponseProvider {
  static const String defaultAnthropicVersion = '2023-06-01';

  final ProviderConfiguration config;
  final ISecureStorage secureStorage;
  final AiPrivacyGuard privacyGuard;
  final Dio Function(Duration timeout)? _dioFactory;
  final Dio? _ownedDio;

  AnthropicChatProvider({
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

  String get messagesUrl {
    final base = config.normalizedEndpoint;
    if (base.endsWith('/messages')) return base;
    if (base.endsWith('/v1')) return '$base/messages';
    return '$base/v1/messages';
  }

  String get modelsUrl {
    final base = config.normalizedEndpoint;
    if (base.endsWith('/messages')) {
      return '${base.substring(0, base.length - '/messages'.length)}/models';
    }
    if (base.endsWith('/v1')) return '$base/models';
    return '$base/v1/models';
  }

  Future<Map<String, String>> _buildRequestHeaders({bool acceptSse = false}) async {
    String? apiKey;
    final ref = config.encryptedApiKeyReference;
    if (ref != null && ref.trim().isNotEmpty) {
      apiKey = await secureStorage.readSecret(key: ref);
    }

    if (apiKey == null || apiKey.trim().isEmpty) {
      throw UnauthorizedException('No API key is configured for "${config.name}". Add your Anthropic API key in Settings.');
    }

    final base = <String, String>{
      'Content-Type': 'application/json',
      'x-api-key': apiKey.trim(),
      'anthropic-version': defaultAnthropicVersion,
      if (acceptSse) 'Accept': 'text/event-stream',
    };
    return AiHttpErrorMapper.buildHeaders(baseHeaders: base, customHeaders: config.settings.customHeaders);
  }

  Map<String, Object?> _buildRequestBody(ChatCompletionRequest request, {required bool stream}) {
    final systemParts = <String>[];
    final conversationMessages = <Map<String, Object?>>[];

    for (final msg in request.messages) {
      if (msg.role == ChatMessageRole.system) {
        if (msg.content.trim().isNotEmpty) {
          systemParts.add(msg.content.trim());
        }
      } else if (msg.role == ChatMessageRole.tool) {
        conversationMessages.add({
          'role': 'user',
          'content': [
            {'type': 'tool_result', 'tool_use_id': msg.toolCallId ?? '', 'content': msg.content},
          ],
        });
      } else if (msg.role == ChatMessageRole.assistant && msg.toolCalls.isNotEmpty) {
        final blocks = <Map<String, Object?>>[
          if (msg.content.trim().isNotEmpty) {'type': 'text', 'text': msg.content},
          for (final tc in msg.toolCalls) {'type': 'tool_use', 'id': tc.callId, 'name': tc.toolName, 'input': tc.arguments},
        ];
        conversationMessages.add({'role': 'assistant', 'content': blocks});
      } else {
        final role = msg.role == ChatMessageRole.assistant ? 'assistant' : 'user';
        conversationMessages.add({'role': role, 'content': msg.content});
      }
    }

    final payload = <String, Object?>{
      'model': request.modelId.trim().isEmpty ? config.modelIdentifier : request.modelId.trim(),
      'max_tokens': request.maxOutputTokens,
      'temperature': request.temperature,
      'stream': stream,
      'messages': conversationMessages,
    };
    if (systemParts.isNotEmpty) {
      payload['system'] = systemParts.join('\n\n');
    }
    if (request.tools.isNotEmpty) {
      payload['tools'] = [
        for (final tool in request.tools) {'name': tool.name, 'description': tool.description, 'input_schema': tool.inputSchema},
      ];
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
        messagesUrl,
        data: _buildRequestBody(request, stream: false),
        cancelToken: dioCancel,
        options: Options(headers: headers, responseType: ResponseType.json),
      );
      final data = _decodeJsonMap(response.data);
      final buffer = StringBuffer();
      final toolCalls = <AgentToolInvocation>[];
      final contentBlocks = data['content'];
      if (contentBlocks is List) {
        for (final block in contentBlocks) {
          if (block is! Map) continue;
          if (block['type'] == 'text' && block['text'] is String) {
            buffer.write(block['text'] as String);
          } else if (block['type'] == 'tool_use') {
            final name = block['name']?.toString().trim() ?? '';
            if (name.isEmpty) continue;
            final input = block['input'];
            toolCalls.add(
              AgentToolInvocation(
                callId: block['id']?.toString() ?? 'tool_${toolCalls.length}',
                toolName: name,
                arguments: input is Map ? input.map((k, v) => MapEntry(k.toString(), v)) : const {},
              ),
            );
          }
        }
      }

      final usageRaw = data['usage'];
      TokenUsage? usage;
      if (usageRaw is Map) {
        final inputTokens = (usageRaw['input_tokens'] as num?)?.toInt() ?? 0;
        final outputTokens = (usageRaw['output_tokens'] as num?)?.toInt() ?? 0;
        if (inputTokens > 0 || outputTokens > 0) {
          usage = TokenUsage(
            promptTokens: inputTokens,
            completionTokens: outputTokens,
            contextWindowTokens: request.contextLength ?? config.settings.contextLength,
          );
        }
      }

      return ChatCompletionResponse(
        content: buffer.toString(),
        modelId: data['model']?.toString() ?? request.modelId,
        finishReason: data['stop_reason']?.toString(),
        usage: usage,
        toolCalls: List.unmodifiable(toolCalls),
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
    var inputTokens = 0;
    var outputTokens = 0;
    String? stopReason;
    final pendingToolBlocks = <int, ({String id, String name, StringBuffer inputJson})>{};

    List<AgentToolInvocation> finalizeToolCalls() {
      if (pendingToolBlocks.isEmpty) return const [];
      final keys = pendingToolBlocks.keys.toList()..sort();
      final out = <AgentToolInvocation>[];
      for (final idx in keys) {
        final b = pendingToolBlocks[idx]!;
        if (b.name.trim().isEmpty) continue;
        Map<String, Object?> args = const {};
        final rawJson = b.inputJson.toString().trim();
        if (rawJson.isNotEmpty) {
          try {
            final parsed = jsonDecode(rawJson);
            if (parsed is Map) args = parsed.map((k, v) => MapEntry(k.toString(), v));
          } catch (_) {}
        }
        out.add(AgentToolInvocation(callId: b.id.isNotEmpty ? b.id : 'tool_$idx', toolName: b.name.trim(), arguments: args));
      }
      return List.unmodifiable(out);
    }

    TokenUsage? buildUsage() {
      if (inputTokens == 0 && outputTokens == 0) return null;
      return TokenUsage(
        promptTokens: inputTokens,
        completionTokens: outputTokens,
        contextWindowTokens: request.contextLength ?? config.settings.contextLength,
      );
    }

    try {
      final response = await _client().post<ResponseBody>(
        messagesUrl,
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
          yield ChatStreamEvent(isDone: true, finishReason: 'cancelled', usage: buildUsage());
          return;
        }
        final payload = sse.data.trim();
        if (payload.isEmpty) continue;

        final Map<String, dynamic> decoded;
        try {
          final raw = jsonDecode(payload);
          if (raw is! Map) continue;
          decoded = raw.map((k, v) => MapEntry(k.toString(), v));
        } catch (_) {
          continue;
        }

        final eventType = sse.event ?? decoded['type']?.toString();
        switch (eventType) {
          case 'message_start':
            final msg = decoded['message'];
            if (msg is Map && msg['usage'] is Map) {
              inputTokens = ((msg['usage'] as Map)['input_tokens'] as num?)?.toInt() ?? inputTokens;
            }
          case 'content_block_start':
            final idx = (decoded['index'] as num?)?.toInt() ?? pendingToolBlocks.length;
            final block = decoded['content_block'];
            if (block is Map && block['type'] == 'tool_use') {
              pendingToolBlocks[idx] = (
                id: block['id']?.toString() ?? 'tool_$idx',
                name: block['name']?.toString() ?? '',
                inputJson: StringBuffer(),
              );
            }
          case 'content_block_delta':
            final delta = decoded['delta'];
            if (delta is Map && delta['type'] == 'text_delta') {
              final text = delta['text'];
              if (text is String && text.isNotEmpty) {
                yield ChatStreamEvent(textDelta: text);
              }
            } else if (delta is Map && delta['type'] == 'input_json_delta') {
              final idx = (decoded['index'] as num?)?.toInt();
              final partial = delta['partial_json']?.toString() ?? '';
              if (idx != null && pendingToolBlocks.containsKey(idx) && partial.isNotEmpty) {
                pendingToolBlocks[idx]!.inputJson.write(partial);
              }
            }
          case 'message_delta':
            final delta = decoded['delta'];
            if (delta is Map && delta['stop_reason'] != null) {
              stopReason = delta['stop_reason'].toString();
            }
            final usage = decoded['usage'];
            if (usage is Map) {
              outputTokens = (usage['output_tokens'] as num?)?.toInt() ?? outputTokens;
            }
          case 'message_stop':
            yield ChatStreamEvent(
              isDone: true,
              finishReason: stopReason ?? 'end_turn',
              usage: buildUsage(),
              toolCalls: finalizeToolCalls(),
            );
            return;
          case 'error':
            throw ApiException.fromJson(decoded, statusCode: 500);
        }
      }

      yield ChatStreamEvent(isDone: true, finishReason: stopReason ?? 'end_turn', usage: buildUsage(), toolCalls: finalizeToolCalls());
    } on DioException catch (e) {
      if (CancelToken.isCancel(e) || (cancelToken?.isCancelled ?? false)) {
        yield ChatStreamEvent(isDone: true, finishReason: 'cancelled', usage: buildUsage());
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
      final rawModels = data['data'];
      if (rawModels is! List) return const [];

      final models = <DiscoveredModel>[];
      for (final item in rawModels) {
        if (item is Map) {
          final id = item['id']?.toString().trim();
          if (id != null && id.isNotEmpty) {
            models.add(DiscoveredModel(id: id, displayName: item['display_name']?.toString()));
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

    final countText = models.isEmpty
        ? 'Connected (${sw.elapsedMilliseconds} ms). Enter an Anthropic model ID manually.'
        : 'Connected (${sw.elapsedMilliseconds} ms) · ${models.length} ${models.length == 1 ? 'model' : 'models'} discovered.';

    return ProviderConnectionTestResult(isConnected: true, message: countText, latency: sw.elapsed, discoveredModels: models);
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
}
