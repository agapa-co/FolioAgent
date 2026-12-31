import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/widgets/overlays/app_dialog.dart';
import 'package:folio_agent/application/core/widgets/status/empty_state.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/domain/documents/entities/indexed_document.dart';
import 'package:folio_agent/domain/knowledge/knowledge.dart';
import 'package:folio_agent/domain/search/entities/document_navigation_target.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/library/knowledge_providers.dart';
import 'package:folio_agent/services/knowledge/markdown_sidecar_service.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';

/// Maps a domain [TagColorToken] onto Ink-compliant semantic palette colors.
Color tagTokenColor(TagColorToken token, ShadColorScheme colors) => switch (token) {
  TagColorToken.neutral => colors.mutedForeground,
  TagColorToken.amber => colors.warning,
  TagColorToken.emerald => colors.success,
  TagColorToken.cobalt => colors.primary,
  TagColorToken.rose => colors.destructive,
  TagColorToken.violet => colors.accentForeground,
  TagColorToken.teal => colors.success,
};

/// Active Reading sidebar for any internal document viewer:
/// Bookmarks, Highlights & Markdown Notes, Hierarchical Tags, Virtual Collections,
/// and Obsidian-friendly Markdown export.
class KnowledgeAnnotationPanel extends ConsumerStatefulWidget {
  const KnowledgeAnnotationPanel({super.key, required this.document, this.onNavigateToAnchor, this.onExportMarkdown, this.onClose});

  final IndexedDocument document;
  final ValueChanged<DocumentNavigationTarget>? onNavigateToAnchor;
  final Future<void> Function(String suggestedName, String markdown)? onExportMarkdown;
  final VoidCallback? onClose;

  @override
  ConsumerState<KnowledgeAnnotationPanel> createState() => _KnowledgeAnnotationPanelState();
}

class _KnowledgeAnnotationPanelState extends ConsumerState<KnowledgeAnnotationPanel> {
  final TextEditingController _quoteController = TextEditingController();
  final TextEditingController _noteController = TextEditingController();
  final TextEditingController _tagController = TextEditingController();
  final TextEditingController _bookmarkController = TextEditingController();
  TagColorToken _selectedColor = TagColorToken.amber;
  int _activeTab = 0; // 0: Notes/Highlights, 1: Bookmarks, 2: Tags & Collections

  @override
  void dispose() {
    _quoteController.dispose();
    _noteController.dispose();
    _tagController.dispose();
    _bookmarkController.dispose();
    super.dispose();
  }

  void _scheduleSidecarMirror() {
    ref.read(markdownSidecarControllerProvider.notifier).scheduleMirrorForDocument(widget.document);
  }

  Future<void> _addAnnotation() async {
    final quote = _quoteController.text.trim();
    final note = _noteController.text.trim();
    if (quote.isEmpty && note.isEmpty) return;

    await ref
        .read(knowledgeRepositoryProvider)
        .createAnnotation(
          documentId: widget.document.id,
          kind: quote.isNotEmpty ? AnnotationKind.highlight : AnnotationKind.note,
          quoteText: quote,
          noteMarkdown: note,
          colorToken: _selectedColor,
        );
    _scheduleSidecarMirror();
    _quoteController.clear();
    _noteController.clear();
    showAppToast('Saved annotation locally', type: ToastificationType.success);
  }

  Future<void> _addBookmark() async {
    final label = _bookmarkController.text.trim();
    await ref
        .read(knowledgeRepositoryProvider)
        .createBookmark(documentId: widget.document.id, label: label.isEmpty ? 'Bookmark' : label, anchor: const AnnotationAnchor());
    _scheduleSidecarMirror();
    _bookmarkController.clear();
    showAppToast('Bookmark pinned', type: ToastificationType.success);
  }

  Future<void> _addTag() async {
    final raw = _tagController.text.trim();
    if (raw.isEmpty) return;
    final repo = ref.read(knowledgeRepositoryProvider);
    final tag = await repo.createOrGetTag(name: raw, colorToken: _selectedColor);
    await repo.addTagToDocuments(tag.id, [widget.document.id]);
    _scheduleSidecarMirror();
    _tagController.clear();
    showAppToast('Tagged with #${tag.name}', type: ToastificationType.success);
  }

  Future<void> _exportObsidianMarkdown() async {
    final repo = ref.read(knowledgeRepositoryProvider);
    final tags = await repo.getTagsForDocument(widget.document.id);
    final collections = await repo.getCollectionsForDocument(widget.document.id);
    final bookmarks = await repo.getBookmarksForDocument(widget.document.id);
    final annotations = await repo.getAnnotationsForDocument(widget.document.id);
    final markdown = MarkdownSidecarService.renderDocumentNotesMarkdown(
      document: widget.document,
      tags: tags,
      collections: collections,
      bookmarks: bookmarks,
      annotations: annotations,
    );
    final suggested = '${widget.document.fileName}.notes.md';
    if (widget.onExportMarkdown != null) {
      await widget.onExportMarkdown!(suggested, markdown);
    } else {
      showAppToast('Prepared ${markdown.length} chars of Obsidian Markdown');
    }
  }

  Future<void> _editAnnotation(DocumentAnnotation ann) async {
    final noteCtrl = TextEditingController(text: ann.noteMarkdown);
    final quoteCtrl = TextEditingController(text: ann.quoteText);
    var color = ann.colorToken;

    final updated = await showDialog<DocumentAnnotation>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final colors = ShadTheme.of(ctx).colorScheme;
          return AppDialog(
            title: 'Edit annotation',
            maxWidth: 440,
            actions: [
              ShadButton.ghost(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
              ShadButton(
                onPressed: () => Navigator.of(
                  ctx,
                ).pop(ann.copyWith(quoteText: quoteCtrl.text.trim(), noteMarkdown: noteCtrl.text.trim(), colorToken: color)),
                child: const Text('Save'),
              ),
            ],
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Quoted passage', style: AppDialog.fieldLabelStyle(colors)),
                const SizedBox(height: 4),
                ShadInput(controller: quoteCtrl),
                const SizedBox(height: 12),
                Text('Markdown note', style: AppDialog.fieldLabelStyle(colors)),
                const SizedBox(height: 4),
                ShadInput(controller: noteCtrl),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final token in TagColorToken.values)
                      InkWell(
                        borderRadius: BorderRadius.circular(AppRadii.pill),
                        onTap: () => setDialogState(() => color = token),
                        child: StatusPill(
                          label: token.displayName,
                          tone: color == token ? StatusPillTone.primary : StatusPillTone.neutral,
                          filled: color == token,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
    noteCtrl.dispose();
    quoteCtrl.dispose();
    if (updated != null) {
      await ref.read(knowledgeRepositoryProvider).updateAnnotation(updated);
      _scheduleSidecarMirror();
      showAppToast('Updated annotation', type: ToastificationType.success);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final annotations = ref.watch(documentAnnotationsProvider(widget.document.id)).asData?.value ?? const [];
    final bookmarks = ref.watch(documentBookmarksProvider(widget.document.id)).asData?.value ?? const [];
    final docTags = ref.watch(documentTagsProvider(widget.document.id)).asData?.value ?? const [];
    final docCols = ref.watch(documentCollectionsProvider(widget.document.id)).asData?.value ?? const [];
    final allCols = ref.watch(knowledgeCollectionsProvider).asData?.value ?? const [];

    return Container(
      key: const Key('knowledge_annotation_panel'),
      decoration: BoxDecoration(
        color: colors.ground,
        border: BorderDirectional(start: BorderSide(color: colors.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 8, 8),
            child: Row(
              children: [
                Icon(Icons.bookmarks_rounded, size: AppIconSize.control, color: colors.foreground),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('Active Reading', style: textTheme.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
                IconButton(
                  key: const Key('knowledge_export_markdown_button'),
                  tooltip: 'Export Obsidian Markdown',
                  icon: const Icon(Icons.download_rounded, size: AppIconSize.control),
                  onPressed: () => unawaited(_exportObsidianMarkdown()),
                ),
                if (widget.onClose != null)
                  IconButton(
                    tooltip: 'Close panel',
                    icon: const Icon(Icons.close_rounded, size: AppIconSize.control),
                    onPressed: widget.onClose,
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 12, 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _tabChip('Notes (${annotations.length})', 0, colors, textTheme),
                _tabChip('Bookmarks (${bookmarks.length})', 1, colors, textTheme),
                _tabChip('Tags (${docTags.length})', 2, colors, textTheme),
              ],
            ),
          ),
          Divider(height: 1, color: colors.border),
          Expanded(
            child: switch (_activeTab) {
              0 => _buildAnnotationsTab(annotations, colors, textTheme),
              1 => _buildBookmarksTab(bookmarks, colors, textTheme),
              _ => _buildTagsAndCollectionsTab(docTags, docCols, allCols, colors, textTheme),
            },
          ),
        ],
      ),
    );
  }

  Widget _tabChip(String label, int idx, ShadColorScheme colors, TextTheme textTheme) {
    final selected = _activeTab == idx;
    return InkWell(
      key: Key('knowledge_panel_tab_$idx'),
      borderRadius: BorderRadius.circular(AppRadii.pill),
      onTap: () => setState(() => _activeTab = idx),
      child: Container(
        padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(color: selected ? colors.primary : colors.secondary, borderRadius: BorderRadius.circular(AppRadii.pill)),
        child: Text(label, style: textTheme.labelSmall!.copyWith(color: selected ? colors.primaryForeground : colors.foreground)),
      ),
    );
  }

  Widget _buildAnnotationsTab(List<DocumentAnnotation> annotations, ShadColorScheme colors, TextTheme textTheme) {
    return ListView(
      padding: const EdgeInsetsDirectional.all(12),
      children: [
        ShadInput(
          key: const Key('annotation_quote_input'),
          controller: _quoteController,
          placeholder: const Text('Optional highlight quote...'),
        ),
        const SizedBox(height: 8),
        ShadInput(
          key: const Key('annotation_note_input'),
          controller: _noteController,
          placeholder: const Text('Write a Markdown note (stored locally)...'),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final token in TagColorToken.values) ...[
                      InkWell(
                        borderRadius: BorderRadius.circular(AppRadii.pill),
                        onTap: () => setState(() => _selectedColor = token),
                        child: Container(
                          padding: const EdgeInsetsDirectional.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: _selectedColor == token ? colors.secondary : Colors.transparent,
                            borderRadius: BorderRadius.circular(AppRadii.pill),
                            border: Border.all(color: _selectedColor == token ? tagTokenColor(token, colors) : colors.border),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(color: tagTokenColor(token, colors), shape: BoxShape.circle),
                              ),
                              const SizedBox(width: 4),
                              Text(token.displayName, style: textTheme.labelSmall),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            ShadButton(
              key: const Key('annotation_save_button'),
              size: ShadButtonSize.sm,
              onPressed: () => unawaited(_addAnnotation()),
              child: const Text('Save'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (annotations.isEmpty)
          const EmptyState(
            icon: Icons.edit_note_rounded,
            title: 'No highlights or notes yet',
            subtitle: 'Notes are persisted locally in SQLite without altering the original file.',
          )
        else
          for (final ann in annotations) ...[
            DecoratedBox(
              decoration: BoxDecoration(
                color: colors.card,
                borderRadius: BorderRadius.circular(AppRadii.md),
                border: BorderDirectional(start: BorderSide(color: tagTokenColor(ann.colorToken, colors), width: 3)),
              ),
              child: Padding(
                padding: const EdgeInsetsDirectional.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        StatusPill(label: ann.anchor.displayLabel, tone: StatusPillTone.neutral),
                        const Spacer(),
                        IconButton(
                          tooltip: 'Edit',
                          icon: const Icon(Icons.edit_rounded, size: AppIconSize.inline),
                          onPressed: () => unawaited(_editAnnotation(ann)),
                        ),
                        IconButton(
                          tooltip: 'Delete',
                          icon: Icon(Icons.delete_outline_rounded, size: AppIconSize.inline, color: colors.destructive),
                          onPressed: () {
                            unawaited(ref.read(knowledgeRepositoryProvider).deleteAnnotation(ann.id).then((_) => _scheduleSidecarMirror()));
                          },
                        ),
                      ],
                    ),
                    if (ann.quoteText.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        '"${ann.quoteText}"',
                        style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground, fontStyle: FontStyle.italic),
                      ),
                    ],
                    if (ann.noteMarkdown.isNotEmpty) ...[const SizedBox(height: 8), Text(ann.noteMarkdown, style: textTheme.bodyMedium)],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
      ],
    );
  }

  Widget _buildBookmarksTab(List<DocumentBookmark> bookmarks, ShadColorScheme colors, TextTheme textTheme) {
    return ListView(
      padding: const EdgeInsetsDirectional.all(12),
      children: [
        Row(
          children: [
            Expanded(
              child: ShadInput(
                key: const Key('bookmark_label_input'),
                controller: _bookmarkController,
                placeholder: const Text('Bookmark label...'),
              ),
            ),
            const SizedBox(width: 8),
            ShadButton(
              key: const Key('bookmark_add_button'),
              size: ShadButtonSize.sm,
              onPressed: () => unawaited(_addBookmark()),
              child: const Text('Pin'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (bookmarks.isEmpty)
          const EmptyState(icon: Icons.bookmark_border_rounded, title: 'No bookmarks yet', subtitle: 'Pin key pages, lines, or timestamps.')
        else
          for (final bm in bookmarks) ...[
            DecoratedBox(
              decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.md)),
              child: InkWell(
                borderRadius: BorderRadius.circular(AppRadii.md),
                onTap: () {
                  widget.onNavigateToAnchor?.call(
                    DocumentNavigationTarget(
                      documentId: widget.document.id,
                      pageNumber: bm.anchor.pageNumber,
                      startOffset: bm.anchor.startOffset,
                      endOffset: bm.anchor.endOffset,
                      paragraphId: bm.anchor.paragraphId,
                      lineNumber: bm.anchor.lineNumber,
                      rowIndex: bm.anchor.rowIndex,
                      columnIndex: bm.anchor.columnIndex,
                      sheetIndex: bm.anchor.sheetIndex,
                      sheetName: bm.anchor.sheetName,
                      slideNumber: bm.anchor.slideNumber,
                      chapterIndex: bm.anchor.chapterIndex,
                      audioStartMs: bm.anchor.audioStartMs,
                      audioEndMs: bm.anchor.audioEndMs,
                    ),
                  );
                },
                child: Padding(
                  padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
                  child: Row(
                    children: [
                      Icon(Icons.bookmark_rounded, size: AppIconSize.control, color: colors.foreground),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(bm.label, style: textTheme.bodyMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                            Text(bm.anchor.displayLabel, style: textTheme.labelSmall!.copyWith(color: colors.mutedForeground)),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Remove bookmark',
                        icon: Icon(Icons.close_rounded, size: AppIconSize.inline, color: colors.mutedForeground),
                        onPressed: () {
                          unawaited(ref.read(knowledgeRepositoryProvider).deleteBookmark(bm.id).then((_) => _scheduleSidecarMirror()));
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
      ],
    );
  }

  Widget _buildTagsAndCollectionsTab(
    List<KnowledgeTag> docTags,
    List<DocumentCollection> docCols,
    List<DocumentCollection> allCols,
    ShadColorScheme colors,
    TextTheme textTheme,
  ) {
    final docColIds = {for (final c in docCols) c.id};
    return ListView(
      padding: const EdgeInsetsDirectional.all(12),
      children: [
        Text('Hierarchical Tags', style: textTheme.labelMedium!.copyWith(color: colors.mutedForeground)),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: ShadInput(
                key: const Key('document_tag_input'),
                controller: _tagController,
                placeholder: const Text('e.g. research/llm/rag'),
              ),
            ),
            const SizedBox(width: 8),
            ShadButton(
              key: const Key('document_tag_add_button'),
              size: ShadButtonSize.sm,
              onPressed: () => unawaited(_addTag()),
              child: const Text('Add'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (docTags.isEmpty)
          Text('No tags assigned.', style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground))
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final tag in docTags)
                Container(
                  padding: const EdgeInsetsDirectional.fromSTEB(8, 4, 4, 4),
                  decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.pill)),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(color: tagTokenColor(tag.colorToken, colors), shape: BoxShape.circle),
                      ),
                      const SizedBox(width: 4),
                      Text('#${tag.name}', style: textTheme.labelSmall),
                      IconButton(
                        padding: EdgeInsetsDirectional.zero,
                        constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
                        icon: Icon(Icons.close_rounded, size: AppIconSize.inline, color: colors.mutedForeground),
                        onPressed: () => unawaited(
                          ref
                              .read(knowledgeRepositoryProvider)
                              .removeTagFromDocuments(tag.id, [widget.document.id])
                              .then((_) => _scheduleSidecarMirror()),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        const SizedBox(height: 20),
        Text('Virtual Collections', style: textTheme.labelMedium!.copyWith(color: colors.mutedForeground)),
        const SizedBox(height: 8),
        if (allCols.isEmpty)
          Text(
            'Create collections from Library to group documents across folders.',
            style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
          )
        else
          for (final col in allCols)
            Padding(
              padding: const EdgeInsetsDirectional.only(bottom: 4),
              child: Row(
                children: [
                  ShadCheckbox(
                    value: docColIds.contains(col.id),
                    onChanged: (checked) {
                      final repo = ref.read(knowledgeRepositoryProvider);
                      if (checked) {
                        unawaited(repo.addDocumentsToCollection(col.id, [widget.document.id]).then((_) => _scheduleSidecarMirror()));
                      } else {
                        unawaited(repo.removeDocumentsFromCollection(col.id, [widget.document.id]).then((_) => _scheduleSidecarMirror()));
                      }
                    },
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(col.name, style: textTheme.bodyMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ],
              ),
            ),
      ],
    );
  }
}
