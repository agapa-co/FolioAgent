import 'package:folio_agent/domain/ai/entities/chat_models.dart';
import 'package:folio_agent/domain/ai/contracts/i_chat_provider.dart';

/// Streaming token-by-token extension of [IChatProvider].
abstract interface class IStreamingResponseProvider implements IChatProvider {
  /// Streams incremental [ChatStreamEvent] deltas until completion or
  /// [cancelToken] cancellation.
  Stream<ChatStreamEvent> streamCompletion(ChatCompletionRequest request, {ChatCancellationToken? cancelToken});
}
