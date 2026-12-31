/// Single file, text snippet, or URL received via Android/iOS Share Sheet.
class SharedCaptureItem {
  final String fileName;
  final String mimeType;
  final String? stagedFilePath;
  final String? textContent;
  final String? sourceUrl;
  final int byteSize;

  const SharedCaptureItem({
    required this.fileName,
    required this.mimeType,
    this.stagedFilePath,
    this.textContent,
    this.sourceUrl,
    this.byteSize = 0,
  });

  bool get hasFile => stagedFilePath != null && stagedFilePath!.trim().isNotEmpty;

  bool get hasText => textContent != null && textContent!.trim().isNotEmpty;

  bool get hasUrl => sourceUrl != null && sourceUrl!.trim().isNotEmpty;

  factory SharedCaptureItem.fromChannelMap(Map<Object?, Object?> raw) {
    return SharedCaptureItem(
      fileName: (raw['fileName'] as String? ?? 'shared_item.txt').trim(),
      mimeType: (raw['mimeType'] as String? ?? 'application/octet-stream').trim(),
      stagedFilePath: raw['stagedFilePath'] as String?,
      textContent: raw['textContent'] as String?,
      sourceUrl: raw['sourceUrl'] as String?,
      byteSize: (raw['byteSize'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Complete payload delivered by the OS share sheet / open-with intent.
class SharedCapturePayload {
  final String id;
  final List<SharedCaptureItem> items;
  final String? sourceApp;
  final String? subject;
  final DateTime receivedAt;

  const SharedCapturePayload({required this.id, required this.items, this.sourceApp, this.subject, required this.receivedAt});

  bool get isEmpty => items.isEmpty;

  int get fileCount => items.where((i) => i.hasFile).length;

  /// Human-friendly headline for the Quick Capture sheet.
  String get displayTitle {
    if (subject != null && subject!.trim().isNotEmpty) return subject!.trim();
    if (items.length == 1) return items.first.fileName;
    if (items.isNotEmpty) return '${items.length} shared items';
    return 'Shared content';
  }

  /// Generates a clean Markdown clip with YAML frontmatter preserving origin
  /// metadata (`source_app`, `captured_at`, `source_url`) for text/URL shares.
  String buildInboxMarkdownClip(SharedCaptureItem item) {
    final buf = StringBuffer();
    final title = (subject != null && subject!.trim().isNotEmpty) ? subject!.trim() : item.fileName;
    buf.writeln('---');
    buf.writeln('title: "${_escapeYaml(title)}"');
    buf.writeln('captured_at: "${receivedAt.toUtc().toIso8601String()}"');
    if (sourceApp != null && sourceApp!.trim().isNotEmpty) {
      buf.writeln('source_app: "${_escapeYaml(sourceApp!.trim())}"');
    }
    if (item.hasUrl) {
      buf.writeln('source_url: "${_escapeYaml(item.sourceUrl!.trim())}"');
    }
    buf.writeln('---');
    buf.writeln();
    buf.writeln('# $title');
    buf.writeln();
    if (item.hasUrl) {
      buf.writeln('Source: ${item.sourceUrl!.trim()}');
      buf.writeln();
    }
    if (item.hasText) {
      buf.writeln(item.textContent!.trim());
    }
    return buf.toString();
  }

  factory SharedCapturePayload.fromChannelMap(Map<Object?, Object?> raw) {
    final rawItems = raw['items'];
    final items = <SharedCaptureItem>[];
    if (rawItems is List) {
      for (final entry in rawItems) {
        if (entry is Map<Object?, Object?>) {
          items.add(SharedCaptureItem.fromChannelMap(entry));
        }
      }
    }
    final tsMs = (raw['receivedAtMs'] as num?)?.toInt();
    return SharedCapturePayload(
      id: (raw['id'] as String?) ?? 'share_${tsMs ?? DateTime.now().millisecondsSinceEpoch}',
      items: List.unmodifiable(items),
      sourceApp: raw['sourceApp'] as String?,
      subject: raw['subject'] as String?,
      receivedAt: tsMs != null ? DateTime.fromMillisecondsSinceEpoch(tsMs, isUtc: true) : DateTime.now().toUtc(),
    );
  }

  static String _escapeYaml(String input) => input.replaceAll(r'\', r'\\').replaceAll('"', r'\"').replaceAll('\n', ' ');
}
