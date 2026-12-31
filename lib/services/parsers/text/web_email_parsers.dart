import 'dart:convert';
import 'dart:typed_data';

import 'package:folio_agent/domain/documents/entities/extracted_document.dart';
import 'package:folio_agent/domain/documents/contracts/i_document_parser.dart';
import 'package:folio_agent/services/parsers/common/text_decoding.dart';

/// Structured offline reader-mode block for sanitized web pages and email archives.
class WebEmailTextBlock {
  final String text;
  final bool isHeading;
  final int? headingLevel;
  final bool isQuote;
  final bool isListItem;
  final int startOffset;
  final int endOffset;

  const WebEmailTextBlock({
    required this.text,
    this.isHeading = false,
    this.headingLevel,
    this.isQuote = false,
    this.isListItem = false,
    required this.startOffset,
    required this.endOffset,
  });
}

/// Structured RFC-5322 email message parsed from `.eml` or `.mbox` offline.
class EmailMessageModel {
  final String subject;
  final String from;
  final String to;
  final String cc;
  final String date;
  final String? messageId;
  final String? inReplyTo;
  final List<String> attachments;
  final List<WebEmailTextBlock> bodyBlocks;

  const EmailMessageModel({
    required this.subject,
    this.from = '',
    this.to = '',
    this.cc = '',
    this.date = '',
    this.messageId,
    this.inReplyTo,
    this.attachments = const [],
    this.bodyBlocks = const [],
  });
}

/// Unified model rendered by `EmailWebViewerScreen`.
///
/// Guarantees 100% offline rendering with zero remote images, stylesheets, or script execution.
class WebEmailDocumentModel {
  final bool isEmail;
  final String title;
  final String encoding;
  final String rawText;
  final List<WebEmailTextBlock> webBlocks;
  final List<EmailMessageModel> emailMessages;

  const WebEmailDocumentModel({
    required this.isEmail,
    required this.title,
    required this.encoding,
    required this.rawText,
    this.webBlocks = const [],
    this.emailMessages = const [],
  });
}

/// Offline sanitized HTML / XHTML / MHTML document parser.
///
/// Strips `<script>`, `<style>`, `<iframe>`, `<object>`, `<embed>`, `<svg>`, event handlers,
/// and all remote URLs so zero outbound network fetches can ever happen.
class WebPageDocumentParser implements IDocumentParser {
  static final RegExp _stripDangerousTagBlocks = RegExp(
    r'<(script|style|iframe|object|embed|noscript|svg|template|nav)\b[^>]*>[\s\S]*?</\1>',
    caseSensitive: false,
  );
  static final RegExp _stripComments = RegExp(r'<!--[\s\S]*?-->');
  static final RegExp _titleRe = RegExp(r'<title\b[^>]*>([\s\S]*?)</title>', caseSensitive: false);
  static final RegExp _blockRe = RegExp(
    r'<(h[1-6]|p|li|blockquote|pre|tr|div|section|article)\b[^>]*>([\s\S]*?)</\1>',
    caseSensitive: false,
  );
  static final RegExp _anyTagRe = RegExp(r'<[^>]+>');

  const WebPageDocumentParser();

  @override
  String get id => 'html';

  @override
  String get formatName => 'Web Page';

  @override
  Set<String> get supportedExtensions => const {'html', 'htm', 'xhtml', 'mhtml', 'mht'};

  @override
  Set<String> get supportedMimeTypes => const {'text/html', 'application/xhtml+xml', 'multipart/related'};

  @override
  int get maxFileBytes => DocumentParseInput.defaultRichDocumentMaxBytes;

  @override
  bool get runsInDedicatedWorker => false;

  @override
  bool canParse({required String fileName, required String mimeType}) {
    final lower = fileName.toLowerCase();
    final dot = lower.lastIndexOf('.');
    final ext = dot >= 0 ? lower.substring(dot + 1) : '';
    final m = mimeType.toLowerCase();
    return supportedExtensions.contains(ext) || m == 'text/html' || m == 'application/xhtml+xml';
  }

  static WebEmailDocumentModel parseModel(
    Uint8List bytes, {
    required String fileName,
    int maxBytes = DocumentParseInput.defaultRichDocumentMaxBytes,
    String? locator,
  }) {
    final decoded = decodeDocumentText(bytes, maxBytes: maxBytes, locator: locator, format: 'html');
    var html = decoded.text;

    // Extract HTML part from MHTML archives.
    final mhtmlIdx = html.toLowerCase().indexOf('<html');
    if ((fileName.toLowerCase().endsWith('.mhtml') || fileName.toLowerCase().endsWith('.mht')) && mhtmlIdx > 0) {
      html = html.substring(mhtmlIdx);
    }

    final titleMatch = _titleRe.firstMatch(html);
    final title = titleMatch != null ? _cleanInlineText(titleMatch.group(1)!) : fileName;

    final cleaned = html.replaceAll(_stripComments, '').replaceAll(_stripDangerousTagBlocks, '');
    final rawBuf = StringBuffer();
    final blocks = <WebEmailTextBlock>[];

    final matches = _blockRe.allMatches(cleaned).toList();
    if (matches.isNotEmpty) {
      for (final m in matches) {
        final tag = (m.group(1) ?? 'p').toLowerCase();
        final inner = m.group(2) ?? '';
        // Skip outer wrapper divs/sections that contain inner block tags to avoid duplication.
        if ((tag == 'div' || tag == 'section' || tag == 'article') &&
            RegExp(r'<(h[1-6]|p|li|blockquote|tr)\b', caseSensitive: false).hasMatch(inner)) {
          continue;
        }
        final text = _cleanInlineText(inner);
        if (text.isEmpty) continue;
        if (rawBuf.isNotEmpty) rawBuf.write('\n\n');
        final start = rawBuf.length;
        rawBuf.write(text);
        final end = rawBuf.length;
        final isHeading = tag.startsWith('h') && tag.length == 2;
        blocks.add(
          WebEmailTextBlock(
            text: text,
            isHeading: isHeading,
            headingLevel: isHeading ? int.tryParse(tag.substring(1)) : null,
            isQuote: tag == 'blockquote',
            isListItem: tag == 'li',
            startOffset: start,
            endOffset: end,
          ),
        );
      }
    }

    if (blocks.isEmpty) {
      final fallback = _cleanInlineText(cleaned);
      if (fallback.isNotEmpty) {
        rawBuf.write(fallback);
        blocks.add(WebEmailTextBlock(text: fallback, startOffset: 0, endOffset: fallback.length));
      }
    }

    return WebEmailDocumentModel(
      isEmail: false,
      title: title.isEmpty ? fileName : title,
      encoding: decoded.encoding,
      rawText: rawBuf.toString(),
      webBlocks: blocks,
    );
  }

  static String stripHtmlToPlainText(String html) {
    final cleaned = html.replaceAll(_stripComments, '').replaceAll(_stripDangerousTagBlocks, '');
    final withBreaks = cleaned.replaceAll(RegExp(r'</(p|div|li|tr|h[1-6]|blockquote)>|<br\s*/?>', caseSensitive: false), '\n\n');
    final stripped = withBreaks.replaceAll(_anyTagRe, ' ');
    return _decodeEntities(
      stripped,
    ).split('\n').map((l) => l.replaceAll(RegExp(r'\s+'), ' ').trim()).where((l) => l.isNotEmpty).join('\n\n');
  }

  static String _cleanInlineText(String raw) {
    final withoutTags = raw.replaceAll(RegExp(r'</td>|</th>', caseSensitive: false), ' | ').replaceAll(_anyTagRe, ' ');
    return _decodeEntities(withoutTags).replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static String _decodeEntities(String s) {
    return s
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&mdash;', '\u2014')
        .replaceAll('&ndash;', '\u2013');
  }

  @override
  ExtractedDocument parse(DocumentParseInput input) {
    final model = parseModel(input.bytes, fileName: input.fileName, maxBytes: input.maxBytes, locator: input.locator);
    String? currentHeading;
    final blocks = <ExtractedBlock>[];
    for (final b in model.webBlocks) {
      if (b.isHeading) currentHeading = b.text;
      blocks.add(
        ExtractedBlock(
          type: b.isHeading
              ? ExtractedBlockType.heading
              : (b.isQuote ? ExtractedBlockType.quote : (b.isListItem ? ExtractedBlockType.listItem : ExtractedBlockType.paragraph)),
          text: b.text,
          startOffset: b.startOffset,
          endOffset: b.endOffset,
          heading: currentHeading,
          headingLevel: b.headingLevel,
          locationMetadata: const {'kind': 'html', 'sanitizedOffline': true},
        ),
      );
    }
    return ExtractedDocument(
      rawText: model.rawText,
      format: 'html',
      encoding: model.encoding,
      title: model.title,
      metadata: {'sanitizedOffline': true},
      blocks: blocks,
    );
  }
}

/// Offline RFC-5322 MIME `.eml` and `.mbox` email archive parser.
class EmailArchiveDocumentParser implements IDocumentParser {
  const EmailArchiveDocumentParser();

  @override
  String get id => 'email';

  @override
  String get formatName => 'Email Archive';

  @override
  Set<String> get supportedExtensions => const {'eml', 'mbox'};

  @override
  Set<String> get supportedMimeTypes => const {'message/rfc822', 'application/mbox'};

  @override
  int get maxFileBytes => DocumentParseInput.defaultRichDocumentMaxBytes;

  @override
  bool get runsInDedicatedWorker => false;

  @override
  bool canParse({required String fileName, required String mimeType}) {
    final lower = fileName.toLowerCase();
    final m = mimeType.toLowerCase();
    return lower.endsWith('.eml') || lower.endsWith('.mbox') || m == 'message/rfc822' || m == 'application/mbox';
  }

  static WebEmailDocumentModel parseModel(
    Uint8List bytes, {
    required String fileName,
    int maxBytes = DocumentParseInput.defaultRichDocumentMaxBytes,
    String? locator,
  }) {
    final decoded = decodeDocumentText(bytes, maxBytes: maxBytes, locator: locator, format: 'email');
    final isMbox = fileName.toLowerCase().endsWith('.mbox');
    final rawMessages = isMbox ? _splitMbox(decoded.text) : [decoded.text];

    final rawBuf = StringBuffer();
    final messages = <EmailMessageModel>[];

    for (var idx = 0; idx < rawMessages.length; idx++) {
      final (headers, bodyRaw) = _splitHeadersAndBody(rawMessages[idx]);
      final subject = headers['subject'] ?? 'Message ${idx + 1}';
      final from = headers['from'] ?? '';
      final to = headers['to'] ?? '';
      final cc = headers['cc'] ?? '';
      final date = headers['date'] ?? '';
      final messageId = headers['message-id'];
      final inReplyTo = headers['in-reply-to'];
      final contentType = headers['content-type'] ?? 'text/plain';
      final transferEncoding = headers['content-transfer-encoding'] ?? '';

      final attachments = <String>[];
      final bodyText = _extractMimeBody(bodyRaw, contentType, transferEncoding, attachments);

      if (rawBuf.isNotEmpty) rawBuf.write('\n\n---\n\n');
      final headerSummary = [
        'Subject: $subject',
        if (from.isNotEmpty) 'From: $from',
        if (to.isNotEmpty) 'To: $to',
        if (cc.isNotEmpty) 'Cc: $cc',
        if (date.isNotEmpty) 'Date: $date',
      ].join('\n');
      rawBuf.write(headerSummary);

      final bodyBlocks = <WebEmailTextBlock>[];
      for (final para in bodyText.split('\n\n')) {
        final trimmed = para.trim();
        if (trimmed.isEmpty) continue;
        rawBuf.write('\n\n');
        final start = rawBuf.length;
        rawBuf.write(trimmed);
        final end = rawBuf.length;
        bodyBlocks.add(WebEmailTextBlock(text: trimmed, startOffset: start, endOffset: end));
      }

      messages.add(
        EmailMessageModel(
          subject: subject,
          from: from,
          to: to,
          cc: cc,
          date: date,
          messageId: messageId,
          inReplyTo: inReplyTo,
          attachments: attachments,
          bodyBlocks: bodyBlocks,
        ),
      );
    }

    return WebEmailDocumentModel(
      isEmail: true,
      title: messages.isNotEmpty ? messages.first.subject : fileName,
      encoding: decoded.encoding,
      rawText: rawBuf.toString(),
      emailMessages: messages,
    );
  }

  @override
  ExtractedDocument parse(DocumentParseInput input) {
    final model = parseModel(input.bytes, fileName: input.fileName, maxBytes: input.maxBytes, locator: input.locator);
    final blocks = <ExtractedBlock>[];
    final threadIds = <String>[];
    final allAttachments = <String>[];

    for (var i = 0; i < model.emailMessages.length; i++) {
      final msg = model.emailMessages[i];
      if (msg.messageId != null && msg.messageId!.isNotEmpty) threadIds.add(msg.messageId!);
      if (msg.inReplyTo != null && msg.inReplyTo!.isNotEmpty) threadIds.add(msg.inReplyTo!);
      allAttachments.addAll(msg.attachments);

      for (final b in msg.bodyBlocks) {
        blocks.add(
          ExtractedBlock(
            type: ExtractedBlockType.paragraph,
            text: b.text,
            startOffset: b.startOffset,
            endOffset: b.endOffset,
            heading: msg.subject,
            locationMetadata: {
              'kind': 'email',
              'messageIndex': i,
              'subject': msg.subject,
              if (msg.from.isNotEmpty) 'from': msg.from,
              if (msg.messageId != null) 'messageId': msg.messageId,
            },
          ),
        );
      }
    }

    return ExtractedDocument(
      rawText: model.rawText,
      format: input.fileName.toLowerCase().endsWith('.mbox') ? 'mbox' : 'eml',
      encoding: model.encoding,
      title: model.title,
      metadata: {
        'messageCount': model.emailMessages.length,
        if (threadIds.isNotEmpty) 'threadIds': threadIds,
        if (allAttachments.isNotEmpty) 'attachments': allAttachments,
      },
      blocks: blocks,
    );
  }

  static List<String> _splitMbox(String raw) {
    final parts = raw.split(RegExp(r'^From [^\n]+\n', multiLine: true)).map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
    return parts.isEmpty ? [raw] : parts;
  }

  static (Map<String, String>, String) _splitHeadersAndBody(String raw) {
    final crlfIdx = raw.indexOf('\r\n\r\n');
    final lfIdx = raw.indexOf('\n\n');
    String headerPart;
    String bodyPart;
    if (crlfIdx >= 0 && (lfIdx < 0 || crlfIdx < lfIdx)) {
      headerPart = raw.substring(0, crlfIdx);
      bodyPart = raw.substring(crlfIdx + 4);
    } else if (lfIdx >= 0) {
      headerPart = raw.substring(0, lfIdx);
      bodyPart = raw.substring(lfIdx + 2);
    } else {
      headerPart = raw;
      bodyPart = '';
    }

    final headers = <String, String>{};
    String? lastKey;
    for (final line in headerPart.split(RegExp(r'\r?\n'))) {
      if ((line.startsWith(' ') || line.startsWith('\t')) && lastKey != null) {
        headers[lastKey] = '${headers[lastKey] ?? ''} ${line.trim()}'.trim();
        continue;
      }
      final colon = line.indexOf(':');
      if (colon > 0) {
        final key = line.substring(0, colon).trim().toLowerCase();
        headers[key] = line.substring(colon + 1).trim();
        lastKey = key;
      }
    }
    return (headers, bodyPart);
  }

  static String _extractMimeBody(String body, String contentType, String transferEncoding, List<String> attachments) {
    final lowerCt = contentType.toLowerCase();
    if (lowerCt.contains('multipart/')) {
      final boundary = _extractParam(contentType, 'boundary');
      if (boundary != null && boundary.isNotEmpty) {
        final parts = body.split('--$boundary').skip(1);
        final plainParts = <String>[];
        final htmlParts = <String>[];
        for (final part in parts) {
          final trimmed = part.trimLeft();
          if (trimmed.isEmpty || trimmed.startsWith('--')) continue;
          final (pHeaders, pBody) = _splitHeadersAndBody(trimmed);
          final disp = pHeaders['content-disposition'] ?? '';
          final pCt = pHeaders['content-type'] ?? 'text/plain';
          final pEnc = pHeaders['content-transfer-encoding'] ?? '';
          if (disp.toLowerCase().contains('attachment')) {
            final name = _extractParam(disp, 'filename') ?? _extractParam(pCt, 'name');
            if (name != null && name.isNotEmpty) attachments.add(name);
            continue;
          }
          if (pCt.toLowerCase().contains('multipart/')) {
            plainParts.add(_extractMimeBody(pBody, pCt, pEnc, attachments));
          } else if (pCt.toLowerCase().contains('text/plain')) {
            plainParts.add(_decodeTransfer(pBody, pEnc));
          } else if (pCt.toLowerCase().contains('text/html')) {
            htmlParts.add(WebPageDocumentParser.stripHtmlToPlainText(_decodeTransfer(pBody, pEnc)));
          }
        }
        if (plainParts.isNotEmpty) return plainParts.join('\n\n');
        return htmlParts.join('\n\n');
      }
    }
    final decoded = _decodeTransfer(body, transferEncoding);
    return lowerCt.contains('text/html') ? WebPageDocumentParser.stripHtmlToPlainText(decoded) : decoded;
  }

  static String? _extractParam(String header, String key) {
    final m = RegExp('$key\\s*=\\s*(?:"([^"]+)"|([^;\\s]+))', caseSensitive: false).firstMatch(header);
    return m?.group(1) ?? m?.group(2);
  }

  static String _decodeTransfer(String raw, String encoding) {
    switch (encoding.trim().toLowerCase()) {
      case 'base64':
        try {
          final compact = raw.replaceAll(RegExp(r'\s+'), '');
          return utf8.decode(base64Decode(compact), allowMalformed: true);
        } catch (_) {
          return raw;
        }
      case 'quoted-printable':
        final unfolded = raw.replaceAll(RegExp(r'=\r?\n'), '');
        return unfolded.replaceAllMapped(RegExp(r'=([0-9A-Fa-f]{2})'), (m) {
          return String.fromCharCode(int.parse(m.group(1)!, radix: 16));
        });
      default:
        return raw;
    }
  }
}
