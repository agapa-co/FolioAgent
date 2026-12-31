import 'package:folio_agent/domain/ai/entities/chat_models.dart';
import 'package:folio_agent/domain/ai/entities/provider_configuration.dart';

/// Abstract chat inference provider contract.
///
/// Implemented independently by external OpenAI/Anthropic adapters, local
/// Ollama/`llama.cpp` server adapters, and the in-app `llama.cpp` GGUF
/// runtime. Switching chat providers never affects or rebuilds document embeddings.
abstract interface class IChatProvider {
  /// Stable identifier matching [ProviderConfiguration.id].
  String get providerId;

  /// Adapter kind (`openaiCompatible`, `anthropicCompatible`, `ollama`, etc.).
  AiProviderType get providerType;

  /// Human-readable provider display name shown in the UI.
  String get displayName;

  /// Whether requests sent to this provider leave the local device.
  bool get isExternal;

  /// Executes a complete (non-streaming) chat completion request.
  Future<ChatCompletionResponse> complete(ChatCompletionRequest request, {ChatCancellationToken? cancelToken});

  /// Verifies endpoint reachability, authentication, and model availability.
  Future<ProviderConnectionTestResult> testConnection({ChatCancellationToken? cancelToken});

  /// Discovers available models from the provider when supported (`/api/tags`, `/v1/models`).
  Future<List<DiscoveredModel>> listModels({ChatCancellationToken? cancelToken});

  /// Releases any open HTTP/native resources held by this provider instance.
  Future<void> dispose();
}
