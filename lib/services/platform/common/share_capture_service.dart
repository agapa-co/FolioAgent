import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/shared_capture.dart';
import 'package:folio_agent/domain/platform_info.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:folio_agent/services/parsers/document_parser_registry.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Result of saving shared content into FolioAgent's managed `Inbox/` folder.
class InboxCaptureResult {
  final IndexedFolder inboxFolder;
  final List<String> savedFilePaths;
  final bool folderCreated;

  const InboxCaptureResult({required this.inboxFolder, required this.savedFilePaths, required this.folderCreated});
}

/// Bridges Android/iOS Share Sheet intents (`dev.folioagent.app/share_capture`)
/// into FolioAgent's two Quick Capture actions:
///
/// 1. **Quick Ask AI:** Extracts text locally from the shared file/text into an
/// ephemeral single-file chat without indexing any parent directory.
/// 2. **Save to Folio Inbox:** Persists the file (or YAML-frontmatter Markdown
/// clip) into `<appSupportDir>/Inbox/` with preserved origin metadata and
/// registers `Inbox` as an automatically indexed library folder.
class ShareCaptureService {
  static const String channelName = 'dev.folioagent.app/share_capture';
  static const String inboxFolderName = 'Inbox';
  static const int maxQuickAskChars = 16000;

  final MethodChannel _channel;
  final IFolderRepository _folderRepository;
  final DocumentParserRegistry _parserRegistry;
  final Future<Directory> Function()? _inboxDirectoryProvider;
  final StreamController<SharedCapturePayload> _controller = StreamController<SharedCapturePayload>.broadcast();
  bool _initialized = false;

  ShareCaptureService({
    required IFolderRepository folderRepository,
    required DocumentParserRegistry parserRegistry,
    MethodChannel? channel,
    Future<Directory> Function()? inboxDirectoryProvider,
  }) : _folderRepository = folderRepository,
       _parserRegistry = parserRegistry,
       _channel = channel ?? const MethodChannel(channelName),
       _inboxDirectoryProvider = inboxDirectoryProvider;

  Stream<SharedCapturePayload> get incomingShares => _controller.stream;

  /// Attaches the MethodChannel listener and returns any cold-start pending share.
  Future<SharedCapturePayload?> initializeAndConsumeInitial() async {
    if (!isAndroid && !isIOS) return null;
    if (!_initialized) {
      _initialized = true;
      _channel.setMethodCallHandler(_handleNativeCall);
    }
    try {
      final raw = await _channel.invokeMethod<Object?>('consumeInitialShare');
      if (raw is Map<Object?, Object?>) {
        final payload = SharedCapturePayload.fromChannelMap(raw);
        if (!payload.isEmpty) return payload;
      }
    } on MissingPluginException {
      // Desktop / headless test environment without native share handler.
    } catch (e) {
      Log.w('Failed to consume initial share payload: $e');
    }
    return null;
  }

  Future<Object?> _handleNativeCall(MethodCall call) async {
    if (call.method == 'onShareReceived' && call.arguments is Map<Object?, Object?>) {
      final payload = SharedCapturePayload.fromChannelMap(call.arguments as Map<Object?, Object?>);
      if (!payload.isEmpty && !_controller.isClosed) {
        _controller.add(payload);
      }
    }
    return null;
  }

  /// Copies shared files (or writes clean Markdown clips with YAML frontmatter)
  /// into FolioAgent's managed `Inbox/` folder and ensures `Inbox` is registered
  /// as an enabled [IndexedFolder].
  Future<InboxCaptureResult> saveToFolioInbox(SharedCapturePayload payload) async {
    if (payload.isEmpty) {
      throw const UserFacingException('Nothing to save from this share.');
    }

    final inboxDir = await _resolveInboxDirectory();
    if (!await inboxDir.exists()) {
      await inboxDir.create(recursive: true);
    }

    final savedPaths = <String>[];
    for (final item in payload.items) {
      if (item.hasFile) {
        final srcFile = File(item.stagedFilePath!);
        if (!await srcFile.exists()) continue;
        final safeName = _sanitizeFileName(item.fileName, fallbackExtension: '.bin');
        final destFile = await _nextAvailableFile(inboxDir, safeName);
        await srcFile.copy(destFile.path);
        savedPaths.add(destFile.path);

        // Write lightweight sidecar origin metadata when sender app or URL is present.
        if ((payload.sourceApp != null && payload.sourceApp!.trim().isNotEmpty) || item.hasUrl) {
          final meta = {
            'captured_at': payload.receivedAt.toUtc().toIso8601String(),
            if (payload.sourceApp != null && payload.sourceApp!.trim().isNotEmpty) 'source_app': payload.sourceApp!.trim(),
            if (payload.subject != null && payload.subject!.trim().isNotEmpty) 'subject': payload.subject!.trim(),
            if (item.hasUrl) 'source_url': item.sourceUrl!.trim(),
            'original_file_name': item.fileName,
          };
          final metaFile = File('${destFile.path}.capture.json');
          try {
            await metaFile.writeAsString(const JsonEncoder.withIndent('  ').convert(meta));
          } catch (_) {}
        }
      } else if (item.hasText || item.hasUrl) {
        final baseTitle = (payload.subject != null && payload.subject!.trim().isNotEmpty)
            ? payload.subject!.trim()
            : 'clip_${payload.receivedAt.toUtc().millisecondsSinceEpoch}';
        final safeName = _sanitizeFileName(baseTitle.endsWith('.md') ? baseTitle : '$baseTitle.md', fallbackExtension: '.md');
        final destFile = await _nextAvailableFile(inboxDir, safeName);
        await destFile.writeAsString(payload.buildInboxMarkdownClip(item), flush: true);
        savedPaths.add(destFile.path);
      }
    }

    if (savedPaths.isEmpty) {
      throw const UserFacingException('Could not access the shared file(s) to save into Inbox.');
    }

    final inboxLocator = DocumentLocator.nativePath(inboxDir.path);
    final existingFolders = await _folderRepository.getFolders();
    IndexedFolder? inboxFolder;
    for (final folder in existingFolders) {
      if (p.normalize(folder.locator.rawValue) == p.normalize(inboxDir.path)) {
        inboxFolder = folder;
        break;
      }
    }

    var created = false;
    if (inboxFolder == null) {
      inboxFolder = await _folderRepository.addFolder(displayName: inboxFolderName, locator: inboxLocator);
      created = true;
    } else if (!inboxFolder.enabled) {
      await _folderRepository.setFolderEnabled(inboxFolder.id, enabled: true);
    }

    return InboxCaptureResult(inboxFolder: inboxFolder, savedFilePaths: List.unmodifiable(savedPaths), folderCreated: created);
  }

  /// Builds an ephemeral single-file Quick Ask workflow directly from [payload]
  /// without adding or indexing any parent directory.
  Future<PendingAgentWorkflow> buildQuickAskWorkflow(SharedCapturePayload payload) async {
    if (payload.isEmpty) {
      throw const UserFacingException('Nothing to ask AI about in this share.');
    }

    final sections = <String>[];
    var remainingChars = maxQuickAskChars;

    for (final item in payload.items) {
      if (remainingChars <= 0) break;
      String? extractedText;

      if (item.hasFile) {
        final file = File(item.stagedFilePath!);
        if (await file.exists()) {
          final bytes = await file.readAsBytes();
          final parser = _parserRegistry.resolve(fileName: item.fileName, mimeType: item.mimeType);
          if (parser != null) {
            try {
              final doc = await parser.parse(
                DocumentParseInput(
                  bytes: bytes,
                  fileName: item.fileName,
                  mimeType: item.mimeType,
                  locator: file.path,
                  filePath: file.path,
                  fileSizeBytes: bytes.length,
                ),
              );
              extractedText = doc.rawText.trim();
            } catch (e) {
              Log.w('Quick Ask parse fallback for ${item.fileName}: $e');
            }
          }
          if (extractedText == null || extractedText.isEmpty) {
            try {
              extractedText = utf8.decode(bytes, allowMalformed: true).trim();
            } catch (_) {}
          }
        }
      } else if (item.hasText || item.hasUrl) {
        final buf = StringBuffer();
        if (item.hasUrl) buf.writeln('URL: ${item.sourceUrl!.trim()}');
        if (item.hasText) buf.writeln(item.textContent!.trim());
        extractedText = buf.toString().trim();
      }

      if (extractedText != null && extractedText.isNotEmpty) {
        final truncated = extractedText.length > remainingChars
            ? '${extractedText.substring(0, remainingChars)}\n...[truncated]'
            : extractedText;
        remainingChars -= truncated.length;
        sections.add('--- Shared item: ${item.fileName} ---\n$truncated');
      }
    }

    final contextBody = sections.isEmpty
        ? 'Shared item: ${payload.displayTitle} (binary file; no plain text could be extracted).'
        : sections.join('\n\n');

    final prompt =
        'Analyze this shared content and give a concise summary of key points, entities, and suggested next steps:\n\n$contextBody';

    return PendingAgentWorkflow(
      kind: AgentWorkflowKind.summarizeDocument,
      conversationTitle: 'Quick Ask · ${payload.displayTitle}',
      prompt: prompt,
      recommendedMode: AgentMode.hybrid,
      autoSend: true,
    );
  }

  Future<Directory> _resolveInboxDirectory() async {
    if (_inboxDirectoryProvider != null) {
      return _inboxDirectoryProvider();
    }
    final supportDir = await getApplicationSupportDirectory();
    return Directory(p.join(supportDir.path, inboxFolderName));
  }

  static String _sanitizeFileName(String raw, {required String fallbackExtension}) {
    final base = p.basename(raw.replaceAll(r'\', '/')).trim();
    final cleaned = base.replaceAll(RegExp(r'[^A-Za-z0-9._ -]+'), '_').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') {
      return 'captured_${DateTime.now().millisecondsSinceEpoch}$fallbackExtension';
    }
    return cleaned.length > 120 ? cleaned.substring(0, 120) : cleaned;
  }

  static Future<File> _nextAvailableFile(Directory dir, String fileName) async {
    var candidate = File(p.join(dir.path, fileName));
    if (!await candidate.exists()) return candidate;
    final stem = p.basenameWithoutExtension(fileName);
    final ext = p.extension(fileName);
    for (var i = 2; i < 1000; i++) {
      candidate = File(p.join(dir.path, '$stem ($i)$ext'));
      if (!await candidate.exists()) return candidate;
    }
    return File(p.join(dir.path, '${stem}_${DateTime.now().millisecondsSinceEpoch}$ext'));
  }

  Future<void> dispose() async {
    await _controller.close();
  }
}
