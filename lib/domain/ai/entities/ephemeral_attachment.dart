import 'dart:typed_data';

/// Conversation-scoped unindexed file or image attached directly in Quick Ask.
class EphemeralAttachment {
  final String id;
  final String conversationId;
  final String fileName;
  final String mimeType;
  final String scratchPath;
  final int fileSizeBytes;
  final int chunkCount;
  final bool isImage;
  final int? imageWidth;
  final int? imageHeight;
  final DateTime createdAt;

  const EphemeralAttachment({
    required this.id,
    required this.conversationId,
    required this.fileName,
    required this.mimeType,
    required this.scratchPath,
    this.fileSizeBytes = 0,
    this.chunkCount = 0,
    this.isImage = false,
    this.imageWidth,
    this.imageHeight,
    required this.createdAt,
  });
}

/// Visual attachment passed in a multimodal chat turn.
class ChatImageAttachment {
  final String label;
  final String mimeType;
  final Uint8List bytes;
  final int width;
  final int height;
  final String? sourceDocumentId;
  final int? pageOrSlideNumber;

  const ChatImageAttachment({
    required this.label,
    required this.mimeType,
    required this.bytes,
    required this.width,
    required this.height,
    this.sourceDocumentId,
    this.pageOrSlideNumber,
  });

  String get resolutionLabel => '${width}x$height px';
}

/// Repository port for conversation-scoped [EphemeralAttachment] rows.
abstract interface class IEphemeralAttachmentRepository {
  Stream<List<EphemeralAttachment>> watchForConversation(String conversationId);
  Future<List<EphemeralAttachment>> getForConversation(String conversationId);
  Future<void> upsertAttachment(EphemeralAttachment attachment);
  Future<void> deleteAttachment(String id);
  Future<void> deleteForConversation(String conversationId);
}
