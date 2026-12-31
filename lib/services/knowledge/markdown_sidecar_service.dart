import 'dart:async';
import 'dart:io';

import 'package:folio_agent/domain/documents/entities/indexed_document.dart';
import 'package:folio_agent/domain/knowledge/knowledge.dart';
import 'package:path/path.dart' as p;

/// Obsidian-compatible Markdown exporter and optional debounced sidecar mirror
/// for Active Reading notes, highlights, bookmarks, tags, and collections
///.
///
/// Original user documents are NEVER modified. All sidecar files live strictly
/// inside a user-selected `Notes/` directory.
class MarkdownSidecarService {
  final Duration debounceDuration;
  final Map<String, Timer> _pendingWrites = {};

  MarkdownSidecarService({this.debounceDuration = const Duration(milliseconds: 800)});

  /// Renders an Obsidian-friendly Markdown document with YAML frontmatter,
  /// quoted highlight blockquotes, note commentary, bookmarks, and clickable
  /// `folio://viewer/<documentId>?...` deep links.
  static String renderDocumentNotesMarkdown({
    required IndexedDocument document,
    required List<KnowledgeTag> tags,
    required List<DocumentCollection> collections,
    required List<DocumentBookmark> bookmarks,
    required List<DocumentAnnotation> annotations,
    DateTime? exportedAt,
  }) {
    final ts = (exportedAt ?? DateTime.now()).toUtc().toIso8601String();
    final buf = StringBuffer()
      ..writeln('---')
      ..writeln('document_id: "${_escapeYaml(document.id)}"')
      ..writeln('source_file: "${_escapeYaml(document.fileName)}"')
      ..writeln('relative_path: "${_escapeYaml(document.relativePath)}"')
      ..writeln('folio_link: "folio://viewer/${Uri.encodeComponent(document.id)}"')
      ..writeln('exported_at: "$ts"');

    if (tags.isNotEmpty) {
      buf.writeln('tags:');
      for (final tag in tags) {
        buf.writeln('  - "${_escapeYaml(tag.name)}"');
      }
    }
    if (collections.isNotEmpty) {
      buf.writeln('collections:');
      for (final col in collections) {
        buf.writeln('  - "${_escapeYaml(col.name)}"');
      }
    }
    buf
      ..writeln('---')
      ..writeln()
      ..writeln('# ${document.fileName} — Reading Notes')
      ..writeln()
      ..writeln('[Open in FolioAgent](folio://viewer/${Uri.encodeComponent(document.id)})')
      ..writeln();

    if (bookmarks.isNotEmpty) {
      buf.writeln('## Bookmarks');
      buf.writeln();
      for (final bm in bookmarks) {
        final link = bm.anchor.toDeepLink(document.id);
        buf.writeln('- [${bm.label} (${bm.anchor.displayLabel})]($link)');
      }
      buf.writeln();
    }

    if (annotations.isNotEmpty) {
      buf.writeln('## Highlights & Notes');
      buf.writeln();
      for (final ann in annotations) {
        final link = ann.anchor.toDeepLink(document.id);
        final kindLabel = ann.kind == AnnotationKind.highlight ? 'Highlight' : 'Note';
        buf.writeln('### $kindLabel · [${ann.anchor.displayLabel}]($link) `tone:${ann.colorToken.storageKey}`');
        buf.writeln();
        if (ann.quoteText.trim().isNotEmpty) {
          for (final line in ann.quoteText.trim().split('\n')) {
            buf.writeln('> $line');
          }
          buf.writeln();
        }
        if (ann.noteMarkdown.trim().isNotEmpty) {
          buf.writeln(ann.noteMarkdown.trim());
          buf.writeln();
        }
        buf.writeln('<!-- folio_annotation_id:${ann.id} -->');
        buf.writeln();
      }
    }

    return buf.toString();
  }

  /// Generates a safe deterministic sidecar filename for [document] inside [notesDirectoryPath].
  static String sidecarPathForDocument(String notesDirectoryPath, IndexedDocument document) {
    final safeBase = document.fileName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');
    final shortId = document.id.length > 8 ? document.id.substring(0, 8) : document.id;
    return p.join(notesDirectoryPath, '${safeBase.isEmpty ? 'document' : safeBase}_$shortId.notes.md');
  }

  /// Writes the sidecar Markdown file immediately (atomic temp-then-rename).
  Future<File> writeSidecarNow({
    required String notesDirectoryPath,
    required IndexedDocument document,
    required List<KnowledgeTag> tags,
    required List<DocumentCollection> collections,
    required List<DocumentBookmark> bookmarks,
    required List<DocumentAnnotation> annotations,
  }) async {
    final dir = Directory(notesDirectoryPath);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final targetPath = sidecarPathForDocument(notesDirectoryPath, document);
    final content = renderDocumentNotesMarkdown(
      document: document,
      tags: tags,
      collections: collections,
      bookmarks: bookmarks,
      annotations: annotations,
    );
    final tempFile = File('$targetPath.tmp');
    await tempFile.writeAsString(content, flush: true);
    final targetFile = File(targetPath);
    if (await targetFile.exists()) {
      await targetFile.delete();
    }
    return tempFile.rename(targetPath);
  }

  /// Schedules a debounced sidecar mirror write so rapid annotation edits never trigger watcher loops.
  void scheduleDebouncedSync({
    required String notesDirectoryPath,
    required IndexedDocument document,
    required Future<void> Function() writeTask,
  }) {
    final key = '$notesDirectoryPath|${document.id}';
    _pendingWrites[key]?.cancel();
    _pendingWrites[key] = Timer(debounceDuration, () {
      _pendingWrites.remove(key);
      unawaited(writeTask().catchError((_) {}));
    });
  }

  /// Parses an existing Obsidian sidecar `.notes.md` file back into note entries for two-way import.
  static List<({String? annotationId, String quoteText, String noteMarkdown})> parseSidecarAnnotations(String markdown) {
    final results = <({String? annotationId, String quoteText, String noteMarkdown})>[];
    final sectionPattern = RegExp(r'^###\s+(?:Highlight|Note)\b.*$', multiLine: true);
    final matches = sectionPattern.allMatches(markdown).toList();
    for (var i = 0; i < matches.length; i++) {
      final start = matches[i].end;
      final end = i + 1 < matches.length ? matches[i + 1].start : markdown.length;
      final body = markdown.substring(start, end).trim();
      final idMatch = RegExp(r'<!--\s*folio_annotation_id:([^\s]+)\s*-->').firstMatch(body);
      final annotationId = idMatch?.group(1);
      final cleanedBody = body.replaceAll(RegExp(r'<!--\s*folio_annotation_id:[^\s]+\s*-->'), '').trim();

      final quoteLines = <String>[];
      final noteLines = <String>[];
      for (final line in cleanedBody.split('\n')) {
        if (line.trimLeft().startsWith('>')) {
          quoteLines.add(line.trimLeft().replaceFirst(RegExp(r'^>\s?'), ''));
        } else {
          noteLines.add(line);
        }
      }
      final quote = quoteLines.join('\n').trim();
      final note = noteLines.join('\n').trim();
      if (quote.isNotEmpty || note.isNotEmpty) {
        results.add((annotationId: annotationId, quoteText: quote, noteMarkdown: note));
      }
    }
    return results;
  }

  void dispose() {
    for (final timer in _pendingWrites.values) {
      timer.cancel();
    }
    _pendingWrites.clear();
  }

  static String _escapeYaml(String raw) => raw.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
}
