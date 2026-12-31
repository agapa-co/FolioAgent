import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/entities/indexed_document.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/knowledge/knowledge.dart';
import 'package:folio_agent/providers/core/core_providers.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/services/knowledge/markdown_sidecar_service.dart';

final knowledgeTagsProvider = StreamProvider<List<KnowledgeTag>>((ref) {
  return ref.watch(knowledgeRepositoryProvider).watchTags();
});

final knowledgeCollectionsProvider = StreamProvider<List<DocumentCollection>>((ref) {
  return ref.watch(knowledgeRepositoryProvider).watchCollections();
});

final documentTagsProvider = StreamProvider.family<List<KnowledgeTag>, String>((ref, documentId) {
  return ref.watch(knowledgeRepositoryProvider).watchTagsForDocument(documentId);
});

final documentCollectionsProvider = StreamProvider.family<List<DocumentCollection>, String>((ref, documentId) {
  return ref.watch(knowledgeRepositoryProvider).watchCollectionsForDocument(documentId);
});

final documentBookmarksProvider = StreamProvider.family<List<DocumentBookmark>, String>((ref, documentId) {
  return ref.watch(knowledgeRepositoryProvider).watchBookmarksForDocument(documentId);
});

final documentAnnotationsProvider = StreamProvider.family<List<DocumentAnnotation>, String>((ref, documentId) {
  return ref.watch(knowledgeRepositoryProvider).watchAnnotationsForDocument(documentId);
});

final markdownSidecarServiceProvider = Provider<MarkdownSidecarService>((ref) {
  final svc = MarkdownSidecarService();
  ref.onDispose(svc.dispose);
  return svc;
});

/// Persisted configuration for optional Obsidian-compatible automatic Markdown
/// sidecar mirroring of Active Reading notes, highlights, bookmarks, and tags.
class MarkdownSidecarConfig {
  final bool enabled;
  final String? notesDirectoryPath;

  const MarkdownSidecarConfig({this.enabled = false, this.notesDirectoryPath});

  bool get isActive => enabled && notesDirectoryPath != null && notesDirectoryPath!.trim().isNotEmpty;

  MarkdownSidecarConfig copyWith({bool? enabled, String? notesDirectoryPath, bool clearNotesDirectoryPath = false}) {
    return MarkdownSidecarConfig(
      enabled: enabled ?? this.enabled,
      notesDirectoryPath: clearNotesDirectoryPath ? null : (notesDirectoryPath ?? this.notesDirectoryPath),
    );
  }
}

/// Controller for Obsidian-compatible Markdown sidecar auto-mirroring.
class MarkdownSidecarController extends Notifier<MarkdownSidecarConfig> {
  static const String storageKey = 'markdown_sidecar_config_v1';

  bool _mutatedLocally = false;
  Future<void>? _loadFuture;

  @override
  MarkdownSidecarConfig build() {
    _mutatedLocally = false;
    _loadFuture = _load();
    return const MarkdownSidecarConfig();
  }

  Future<MarkdownSidecarConfig> ensureLoaded() async {
    final pending = _loadFuture;
    if (pending != null) await pending;
    return ref.mounted ? state : const MarkdownSidecarConfig();
  }

  Future<void> _load() async {
    try {
      final raw = await ref.read(sharedPreferencesServiceProvider).getData(storageKey);
      if (!ref.mounted || _mutatedLocally || raw == null || raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        final dir = decoded['notesDirectoryPath']?.toString().trim();
        state = MarkdownSidecarConfig(
          enabled: decoded['enabled'] is bool ? decoded['enabled'] as bool : false,
          notesDirectoryPath: (dir != null && dir.isNotEmpty) ? dir : null,
        );
      }
    } catch (_) {}
  }

  Future<void> _persist(MarkdownSidecarConfig next) async {
    _mutatedLocally = true;
    state = next;
    try {
      await ref
          .read(sharedPreferencesServiceProvider)
          .saveData(
            storageKey,
            jsonEncode({'enabled': next.enabled, if (next.notesDirectoryPath != null) 'notesDirectoryPath': next.notesDirectoryPath}),
          );
    } catch (_) {}
  }

  Future<void> setEnabled(bool enabled) async {
    await ensureLoaded();
    await _persist(state.copyWith(enabled: enabled));
  }

  Future<void> setNotesDirectoryPath(String? path) async {
    await ensureLoaded();
    final trimmed = path?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      await _persist(state.copyWith(clearNotesDirectoryPath: true, enabled: false));
    } else {
      await _persist(state.copyWith(notesDirectoryPath: trimmed));
    }
  }

  Future<String?> pickNotesDirectory() async {
    final picked = await ref.read(folderPickerProvider).pickFolder(dialogTitle: 'Select Obsidian / Markdown Notes sidecar folder');
    if (picked == null) return null;
    if (picked.locator.kind == DocumentLocatorKind.androidSafTree) {
      throw const UserFacingException(
        'Android SAF (content://) folders cannot host direct Markdown sidecar writes yet. Use manual Markdown export in the viewer instead.',
      );
    }
    final path = picked.locator.rawValue.trim();
    if (path.isEmpty) return null;
    await _persist(state.copyWith(notesDirectoryPath: path, enabled: true));
    return path;
  }

  /// Schedules a debounced `.notes.md` sidecar write for [document] when auto-mirroring is active.
  void scheduleMirrorForDocument(IndexedDocument document) {
    final cfg = state;
    if (!cfg.isActive) return;
    final notesDir = cfg.notesDirectoryPath!;
    final svc = ref.read(markdownSidecarServiceProvider);
    svc.scheduleDebouncedSync(
      notesDirectoryPath: notesDir,
      document: document,
      writeTask: () async {
        await writeSidecarForDocumentNow(document, notesDirectoryPath: notesDir);
      },
    );
  }

  Future<File> writeSidecarForDocumentNow(IndexedDocument document, {String? notesDirectoryPath}) async {
    final dir = (notesDirectoryPath ?? state.notesDirectoryPath)?.trim() ?? '';
    if (dir.isEmpty) {
      throw const UserFacingException('Choose a Markdown Notes folder first.');
    }
    final repo = ref.read(knowledgeRepositoryProvider);
    final tags = await repo.getTagsForDocument(document.id);
    final collections = await repo.getCollectionsForDocument(document.id);
    final bookmarks = await repo.getBookmarksForDocument(document.id);
    final annotations = await repo.getAnnotationsForDocument(document.id);
    return ref
        .read(markdownSidecarServiceProvider)
        .writeSidecarNow(
          notesDirectoryPath: dir,
          document: document,
          tags: tags,
          collections: collections,
          bookmarks: bookmarks,
          annotations: annotations,
        );
  }

  /// Immediately mirrors all documents that currently have annotations into the configured Notes folder.
  Future<int> mirrorAllAnnotatedDocumentsNow() async {
    await ensureLoaded();
    final dir = state.notesDirectoryPath?.trim() ?? '';
    if (dir.isEmpty) {
      throw const UserFacingException('Choose a Markdown Notes folder before mirroring.');
    }
    final annotations = await ref.read(knowledgeRepositoryProvider).getAllAnnotations(limit: 2000);
    final docIds = <String>{for (final a in annotations) a.documentId};
    final docRepo = ref.read(documentRepositoryProvider);
    var written = 0;
    for (final docId in docIds) {
      final doc = await docRepo.getDocumentById(docId);
      if (doc == null) continue;
      await writeSidecarForDocumentNow(doc, notesDirectoryPath: dir);
      written += 1;
    }
    return written;
  }
}

final markdownSidecarControllerProvider = NotifierProvider<MarkdownSidecarController, MarkdownSidecarConfig>(MarkdownSidecarController.new);
