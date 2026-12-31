import 'dart:io';
import 'dart:typed_data';

import 'package:folio_agent/domain/ai/entities/ephemeral_attachment.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/services/indexing/document_extraction_worker.dart';
import 'package:folio_agent/services/parsers/common/image_codec_utils.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

/// Conversation-scoped chunk extracted from an unindexed Quick Ask attachment.
class EphemeralChunk {
  final String attachmentId;
  final String fileName;
  final int chunkIndex;
  final String text;

  const EphemeralChunk({required this.attachmentId, required this.fileName, required this.chunkIndex, required this.text});
}

/// Manages ad-hoc Quick Ask file & image attachments without adding their parent
/// directory to the permanent Library.
///
/// Supports one-click **"Promote to Library Inbox"** to copy a scratch attachment
/// into an indexed `Inbox/` folder permanently.
class EphemeralAttachmentStore {
  static const Uuid _uuid = Uuid();
  static const int maxExtractedCharsPerAttachment = 24000;

  final IEphemeralAttachmentRepository _repository;
  final DocumentExtractionWorker _extractionWorker;
  final Future<Directory> Function() _scratchRootProvider;
  final Map<String, List<EphemeralChunk>> _chunkCache = {};

  EphemeralAttachmentStore({
    required IEphemeralAttachmentRepository repository,
    required DocumentExtractionWorker extractionWorker,
    required Future<Directory> Function() scratchRootProvider,
  }) : _repository = repository,
       _extractionWorker = extractionWorker,
       _scratchRootProvider = scratchRootProvider;

  /// Attaches an unindexed local file or image into [conversationId]'s scratch store.
  Future<({EphemeralAttachment attachment, List<EphemeralChunk> chunks})> attachBytes({
    required String conversationId,
    required String fileName,
    required String mimeType,
    required Uint8List bytes,
  }) async {
    final id = _uuid.v4();
    final scratchRoot = await _scratchRootProvider();
    final convDir = Directory(p.join(scratchRoot.path, 'ephemeral', conversationId));
    if (!await convDir.exists()) {
      await convDir.create(recursive: true);
    }
    final safeName = p.basename(fileName).replaceAll(RegExp(r'[^a-zA-Z0-9._-]+'), '_');
    final scratchPath = p.join(convDir.path, '${id}_$safeName');
    final file = File(scratchPath);
    await file.writeAsBytes(bytes, flush: true);

    final imageHeader = ImageCodecUtils.inspectHeader(bytes);
    final isImage = imageHeader != null || mimeType.toLowerCase().startsWith('image/');

    final now = DateTime.now().toUtc();
    final tempDoc = IndexedDocument(
      id: 'ephemeral_$id',
      folderId: 'ephemeral',
      locator: DocumentLocator.nativePath(scratchPath),
      relativePath: safeName,
      fileName: fileName,
      mimeType: mimeType,
      fileSize: bytes.length,
      lastModified: now,
      extractionStatus: ExtractionStatus.pending,
    );

    final chunks = <EphemeralChunk>[];
    final outcome = await _extractionWorker.extractDocument(
      document: tempDoc,
      fileSystem: const DesktopFileSystemAdapter(),
      forceReindex: true,
    );
    var totalChars = 0;
    for (final c in outcome.chunks) {
      if (totalChars >= maxExtractedCharsPerAttachment) break;
      final remaining = maxExtractedCharsPerAttachment - totalChars;
      final text = c.extractedText.length > remaining ? c.extractedText.substring(0, remaining) : c.extractedText;
      chunks.add(EphemeralChunk(attachmentId: id, fileName: fileName, chunkIndex: c.chunkIndex, text: text));
      totalChars += text.length;
    }

    final attachment = EphemeralAttachment(
      id: id,
      conversationId: conversationId,
      fileName: fileName,
      mimeType: mimeType,
      scratchPath: scratchPath,
      fileSizeBytes: bytes.length,
      chunkCount: chunks.length,
      isImage: isImage,
      imageWidth: imageHeader?.width,
      imageHeight: imageHeader?.height,
      createdAt: now,
    );
    await _repository.upsertAttachment(attachment);
    _chunkCache[id] = chunks;
    return (attachment: attachment, chunks: chunks);
  }

  /// Returns cached or freshly extracted chunks for all attachments in [conversationId].
  Future<List<EphemeralChunk>> getChunksForConversation(String conversationId) async {
    final attachments = await _repository.getForConversation(conversationId);
    final all = <EphemeralChunk>[];
    for (final att in attachments) {
      final cached = _chunkCache[att.id];
      if (cached != null) {
        all.addAll(cached);
        continue;
      }
      final file = File(att.scratchPath);
      if (!await file.exists()) continue;
      final tempDoc = IndexedDocument(
        id: 'ephemeral_${att.id}',
        folderId: 'ephemeral',
        locator: DocumentLocator.nativePath(att.scratchPath),
        relativePath: att.fileName,
        fileName: att.fileName,
        mimeType: att.mimeType,
        fileSize: att.fileSizeBytes,
        lastModified: att.createdAt,
      );
      final outcome = await _extractionWorker.extractDocument(
        document: tempDoc,
        fileSystem: const DesktopFileSystemAdapter(),
        forceReindex: true,
      );
      final extracted = [
        for (final c in outcome.chunks)
          EphemeralChunk(attachmentId: att.id, fileName: att.fileName, chunkIndex: c.chunkIndex, text: c.extractedText),
      ];
      _chunkCache[att.id] = extracted;
      all.addAll(extracted);
    }
    return all;
  }

  /// Formats ephemeral attachment chunks into a bounded system/context prompt block.
  static String buildContextPrompt(List<EphemeralChunk> chunks, {int maxChars = 16000}) {
    if (chunks.isEmpty) return '';
    final buf = StringBuffer()..writeln('## Quick Ask Attached Files (Conversation-Scoped)');
    var used = 0;
    for (final c in chunks) {
      if (used >= maxChars) break;
      final slice = c.text.length > (maxChars - used) ? c.text.substring(0, maxChars - used) : c.text;
      buf
        ..writeln('### ${c.fileName} (chunk ${c.chunkIndex + 1})')
        ..writeln(slice)
        ..writeln();
      used += slice.length;
    }
    return buf.toString();
  }

  /// Copies an ephemeral scratch attachment into [inboxDirectory] so it becomes
  /// permanently indexed in FolioAgent's Library Inbox ("Promote to Library Inbox").
  Future<File> promoteToLibraryInbox({required EphemeralAttachment attachment, required Directory inboxDirectory}) async {
    final source = File(attachment.scratchPath);
    if (!await source.exists()) {
      throw FileSystemException('Scratch attachment file no longer exists.', attachment.scratchPath);
    }
    if (!await inboxDirectory.exists()) {
      await inboxDirectory.create(recursive: true);
    }
    final safeName = p.basename(attachment.fileName).replaceAll(RegExp(r'[^a-zA-Z0-9._ -]+'), '_');
    var target = File(p.join(inboxDirectory.path, safeName));
    if (await target.exists()) {
      final base = p.basenameWithoutExtension(safeName);
      final ext = p.extension(safeName);
      target = File(p.join(inboxDirectory.path, '${base}_${DateTime.now().millisecondsSinceEpoch}$ext'));
    }
    return source.copy(target.path);
  }

  Future<void> removeAttachment(EphemeralAttachment attachment) async {
    _chunkCache.remove(attachment.id);
    await _repository.deleteAttachment(attachment.id);
    final file = File(attachment.scratchPath);
    if (await file.exists()) {
      await file.delete().catchError((_) => file);
    }
  }
}
