import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/i_secure_storage.dart';
import 'package:folio_agent/services/ai/providers/ai_privacy_guard.dart';
import 'package:folio_agent/services/ai/providers/http_error_mapper.dart';
import 'package:folio_agent/services/ai/providers/sse_stream_parser.dart';

/// Local Ollama inference server adapter (`GET /api/tags`, `POST /api/chat` with
/// NDJSON token streaming, cancellation, and loopback validation).
class OllamaChatProvider implements IStreamingResponseProvider {
  final ProviderConfiguration config;
  final ISecureStorage secureStorage;
  final AiPrivacyGuard privacyGuard;
  final Dio Function(Duration timeout)? _dioFactory;
  final Dio? _ownedDio;

  OllamaChatProvider({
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
  bool get isExternal => false;

  Dio _client() {
    if (_dioFactory != null) {
      return _dioFactory(Duration(seconds: config.settings.timeoutSeconds));
    }
    return _ownedDio!;
  }

  String get _apiRoot {
    var base = config.normalizedEndpoint;
    if (base.endsWith('/api/chat')) {
      base = base.substring(0, base.length - '/api/chat'.length);
    } else if (base.endsWith('/api/tags')) {
      base = base.substring(0, base.length - '/api/tags'.length);
    } else if (base.endsWith('/api')) {
      base = base.substring(0, base.length - '/api'.length);
    } else if (base.endsWith('/v1')) {
      base = base.substring(0, base.length - '/v1'.length);
    }
    return base;
  }

  String get chatUrl => '$_apiRoot/api/chat';

  String get tagsUrl => '$_apiRoot/api/tags';

  Future<Map<String, String>> _buildRequestHeaders() async {
    String? apiKey;
    final ref = config.encryptedApiKeyReference;
    if (ref != null && ref.trim().isNotEmpty) {
      apiKey = await secureStorage.readSecret(key: ref);
    }
    final base = <String, String>{
      'Content-Type': 'application/json',
      if (apiKey != null && apiKey.trim().isNotEmpty) 'Authorization': 'Bearer ${apiKey.trim()}',
    };
    return AiHttpErrorMapper.buildHeaders(baseHeaders: base, customHeaders: config.settings.customHeaders);
  }

  Map<String, Object?> _buildRequestBody(ChatCompletionRequest request, {required bool stream}) {
    final options = <String, Object?>{
      'num_predict': request.maxOutputTokens,
      'temperature': request.temperature,
      if ((request.contextLength ?? config.settings.contextLength) > 0) 'num_ctx': request.contextLength ?? config.settings.contextLength,
    };
    final payload = <String, Object?>{
      'model': request.modelId.trim().isEmpty ? config.modelIdentifier : request.modelId.trim(),
      'messages': [
        for (final msg in request.messages)
          {
            'role': msg.role.storageKey,
            'content': msg.content,
            if (msg.toolCalls.isNotEmpty)
              'tool_calls': [
                for (final tc in msg.toolCalls)
                  {
                    'function': {'name': tc.toolName, 'arguments': tc.arguments},
                  },
              ],
          },
      ],
      'stream': stream,
      'options': options,
    };
    if (request.tools.isNotEmpty) {
      payload['tools'] = [
        for (final tool in request.tools)
          {
            'type': 'function',
            'function': {'name': tool.name, 'description': tool.description, 'parameters': tool.inputSchema},
          },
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

    final headers = await _buildRequestHeaders();
    final dioCancel = CancelToken();
    void onCancel() {
      if (!dioCancel.isCancelled) dioCancel.cancel('cancelled_by_user');
    }

    cancelToken?.addListener(onCancel);
    try {
      final response = await _client().post<Object?>(
        chatUrl,
        data: _buildRequestBody(request, stream: false),
        cancelToken: dioCancel,
        options: Options(headers: headers, responseType: ResponseType.json),
      );
      final data = _decodeJsonMap(response.data);
      final message = data['message'];
      final content = (message is Map && message['content'] is String) ? message['content'] as String : '';
      final toolCalls = message is Map ? _parseOllamaToolCalls(message['tool_calls']) : const <AgentToolInvocation>[];
      final usage = _parseUsage(data, contextLength: request.contextLength ?? config.settings.contextLength);
      return ChatCompletionResponse(
        content: content,
        modelId: data['model']?.toString() ?? request.modelId,
        finishReason: data['done_reason']?.toString() ?? 'stop',
        usage: usage,
        toolCalls: toolCalls,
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

    final headers = await _buildRequestHeaders();
    final dioCancel = CancelToken();
    void onCancel() {
      if (!dioCancel.isCancelled) dioCancel.cancel('cancelled_by_user');
    }

    cancelToken?.addListener(onCancel);
    TokenUsage? lastUsage;
    final collectedToolCalls = <AgentToolInvocation>[];

    try {
      final response = await _client().post<ResponseBody>(
        chatUrl,
        data: _buildRequestBody(request, stream: true),
        cancelToken: dioCancel,
        options: Options(headers: headers, responseType: ResponseType.stream),
      );
      final body = response.data;
      if (body == null) {
        yield const ChatStreamEvent(isDone: true, finishReason: 'empty');
        return;
      }

      await for (final line in parseNdjsonStream(body.stream)) {
        if (cancelToken?.isCancelled ?? false) {
          yield ChatStreamEvent(isDone: true, finishReason: 'cancelled', usage: lastUsage);
          return;
        }
        final Map<String, dynamic> decoded;
        try {
          final raw = jsonDecode(line);
          if (raw is! Map) continue;
          decoded = raw.map((k, v) => MapEntry(k.toString(), v));
        } catch (_) {
          continue;
        }

        if (decoded['error'] != null) {
          throw ApiException.fromJson(decoded, statusCode: 500);
        }

        final message = decoded['message'];
        if (message is Map) {
          if (message['content'] is String) {
            final chunk = message['content'] as String;
            if (chunk.isNotEmpty) {
              yield ChatStreamEvent(textDelta: chunk);
            }
          }
          final calls = _parseOllamaToolCalls(message['tool_calls']);
          if (calls.isNotEmpty) {
            collectedToolCalls.addAll(calls);
          }
        }

        final isDone = decoded['done'] == true;
        if (isDone) {
          lastUsage = _parseUsage(decoded, contextLength: request.contextLength ?? config.settings.contextLength);
          yield ChatStreamEvent(
            isDone: true,
            finishReason: decoded['done_reason']?.toString() ?? 'stop',
            usage: lastUsage,
            toolCalls: List.unmodifiable(collectedToolCalls),
          );
          return;
        }
      }

      yield ChatStreamEvent(isDone: true, finishReason: 'stop', usage: lastUsage, toolCalls: List.unmodifiable(collectedToolCalls));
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
    final headers = await _buildRequestHeaders();
    final dioCancel = CancelToken();
    void onCancel() {
      if (!dioCancel.isCancelled) dioCancel.cancel('cancelled_by_user');
    }

    cancelToken?.addListener(onCancel);
    try {
      final response = await _client().get<Object?>(
        tagsUrl,
        cancelToken: dioCancel,
        options: Options(headers: headers, responseType: ResponseType.json),
      );
      final data = _decodeJsonMap(response.data);
      final rawModels = data['models'];
      if (rawModels is! List) return const [];

      final models = <DiscoveredModel>[];
      for (final item in rawModels) {
        if (item is Map) {
          final name = (item['name'] ?? item['model'])?.toString().trim();
          if (name == null || name.isEmpty) continue;
          final details = item['details'];
          models.add(
            DiscoveredModel(
              id: name,
              displayName: name,
              sizeBytes: (item['size'] as num?)?.toInt(),
              family: details is Map ? details['family']?.toString() : null,
              quantization: details is Map ? details['quantization_level']?.toString() : null,
            ),
          );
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

    final nonLoopbackWarning = !config.isLoopbackEndpoint;
    final message = models.isEmpty
        ? 'Connected to Ollama (${sw.elapsedMilliseconds} ms). No models pulled yet (run `ollama pull <model>`).'
        : 'Connected to Ollama (${sw.elapsedMilliseconds} ms) · ${models.length} local ${models.length == 1 ? 'model' : 'models'} ready.';

    return ProviderConnectionTestResult(
      isConnected: true,
      message: message,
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

  static TokenUsage? _parseUsage(Map<String, dynamic> data, {int? contextLength}) {
    final prompt = (data['prompt_eval_count'] as num?)?.toInt() ?? 0;
    final completion = (data['eval_count'] as num?)?.toInt() ?? 0;
    if (prompt == 0 && completion == 0) return null;
    return TokenUsage(promptTokens: prompt, completionTokens: completion, contextWindowTokens: contextLength);
  }

  static List<AgentToolInvocation> _parseOllamaToolCalls(Object? raw) {
    if (raw is! List) return const [];
    final out = <AgentToolInvocation>[];
    for (var i = 0; i < raw.length; i++) {
      final item = raw[i];
      if (item is! Map) continue;
      final fn = item['function'];
      if (fn is! Map) continue;
      final name = fn['name']?.toString().trim() ?? '';
      if (name.isEmpty) continue;
      final argsRaw = fn['arguments'];
      Map<String, Object?> args = const {};
      if (argsRaw is Map) {
        args = argsRaw.map((k, v) => MapEntry(k.toString(), v));
      } else if (argsRaw is String && argsRaw.trim().isNotEmpty) {
        try {
          final parsed = jsonDecode(argsRaw);
          if (parsed is Map) args = parsed.map((k, v) => MapEntry(k.toString(), v));
        } catch (_) {}
      }
      out.add(AgentToolInvocation(callId: item['id']?.toString() ?? 'ollama_call_$i', toolName: name, arguments: args));
    }
    return out;
  }
}
