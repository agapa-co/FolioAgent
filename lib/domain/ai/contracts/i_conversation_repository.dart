import 'package:folio_agent/domain/ai/entities/chat_models.dart';
import 'package:folio_agent/domain/ai/entities/conversation_models.dart';

/// Pure-Dart repository port for local AI conversations, messages, and source
/// citations.
abstract interface class IConversationRepository {
  Stream<List<AgentConversation>> watchConversations();

  Future<List<AgentConversation>> getConversations();

  Future<AgentConversation?> getConversationById(String id);

  Future<AgentConversation> createConversation({
    required String title,
    String? providerId,
    String? modelId,
    AgentMode agentMode = AgentMode.hybrid,
    ConversationRetrievalSettings retrievalSettings = const ConversationRetrievalSettings(),
  });

  Future<void> updateConversation(AgentConversation conversation);

  Future<void> deleteConversation(String conversationId);

  Future<void> clearAllConversations();

  Stream<List<AgentMessage>> watchMessages(String conversationId);

  Future<List<AgentMessage>> getMessages(String conversationId);

  Future<void> upsertMessage(AgentMessage message);

  Future<void> deleteMessage(String messageId);

  Future<void> deleteMessagesInConversation(String conversationId);

  Future<void> deleteMessagesFrom(String conversationId, DateTime fromInclusive);

  Future<List<AgentMessage>> searchMessagesInConversation(String conversationId, String query);

  /// Searches past conversation messages and titles across all local chats.
  Future<List<ConversationSearchMatch>> searchMessagesAcrossConversations(String query, {String? excludeConversationId, int limit = 15});

  Future<void> upsertCitations(String messageId, List<AgentCitation> citations);

  Future<List<AgentCitation>> getCitationsForMessage(String messageId);
}
