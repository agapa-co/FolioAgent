import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/utils/formatters.dart';
import 'package:folio_agent/application/core/widgets/overlays/app_dialog.dart';
import 'package:folio_agent/application/core/widgets/layout/centered_page_body.dart';
import 'package:folio_agent/application/core/widgets/status/empty_state.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/services/knowledge/knowledge_graph_service.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Library Activity Timeline & "What Changed" Revision Diff Digest.
class ActivityTimelineScreen extends ConsumerStatefulWidget {
  const ActivityTimelineScreen({super.key});

  @override
  ConsumerState<ActivityTimelineScreen> createState() => _ActivityTimelineScreenState();
}

class _ActivityTimelineScreenState extends ConsumerState<ActivityTimelineScreen> {
  List<LibraryActivityEvent>? _events;
  Map<String, DocumentRevisionSnapshot> _snapshotsById = const {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_loadTimeline());
  }

  Future<void> _loadTimeline() async {
    setState(() => _loading = true);
    final docRepo = ref.read(documentRepositoryProvider);
    final folderRepo = ref.read(folderRepositoryProvider);
    final knowledgeRepo = ref.read(knowledgeRepositoryProvider);
    final snapshotRepo = ref.read(revisionSnapshotRepositoryProvider);

    final folders = {for (final f in await folderRepo.getFolders()) f.id: f.displayName};
    final docs = (await docRepo.getAllDocuments()).take(80).toList();
    final docsById = {for (final d in docs) d.id: d};
    final snapshots = await snapshotRepo.getRecentSnapshots(limit: 50);
    final annotations = await knowledgeRepo.getAllAnnotations(limit: 50);

    final events = <LibraryActivityEvent>[];
    final snapMap = <String, DocumentRevisionSnapshot>{};

    for (final snap in snapshots) {
      snapMap[snap.id] = snap;
      final doc = docsById[snap.documentId] ?? await docRepo.getDocumentById(snap.documentId);
      if (doc == null) continue;
      events.add(
        LibraryActivityEvent(
          id: 'snap_${snap.id}',
          kind: LibraryActivityKind.modified,
          documentId: doc.id,
          fileName: doc.fileName,
          folderName: folders[doc.folderId] ?? 'Folder',
          summary: 'Modified on disk — revision snapshot saved for diff digest',
          occurredAt: snap.capturedAt,
          snapshotId: snap.id,
        ),
      );
    }

    for (final ann in annotations) {
      final doc = docsById[ann.documentId] ?? await docRepo.getDocumentById(ann.documentId);
      if (doc == null) continue;
      events.add(
        LibraryActivityEvent(
          id: 'ann_${ann.id}',
          kind: LibraryActivityKind.annotated,
          documentId: doc.id,
          fileName: doc.fileName,
          folderName: folders[doc.folderId] ?? 'Folder',
          summary: ann.noteMarkdown.isNotEmpty ? ann.noteMarkdown : ann.quoteText,
          occurredAt: ann.updatedAt,
        ),
      );
    }

    for (final doc in docs) {
      final ts = doc.lastIndexedAt ?? doc.lastModified;
      events.add(
        LibraryActivityEvent(
          id: 'doc_${doc.id}',
          kind: LibraryActivityKind.discovered,
          documentId: doc.id,
          fileName: doc.fileName,
          folderName: folders[doc.folderId] ?? 'Folder',
          summary: 'Indexed (${doc.fileExtension.toUpperCase()})',
          occurredAt: ts,
        ),
      );
    }

    events.sort((a, b) => b.occurredAt.compareTo(a.occurredAt));

    if (!mounted) return;
    setState(() {
      _events = events.take(120).toList();
      _snapshotsById = snapMap;
      _loading = false;
    });
  }

  Future<void> _showWhatChanged(LibraryActivityEvent event) async {
    final snap = event.snapshotId != null ? _snapshotsById[event.snapshotId!] : null;
    if (snap == null) return;
    final previousText = KnowledgeGraphService.decompressSnapshotText(snap);
    final chunks = await ref.read(documentRepositoryProvider).getDocumentChunks(event.documentId);
    final currentText = [for (final c in chunks) c.extractedText].join('\n\n');
    final prevLines = previousText.split('\n').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
    final currLines = currentText.split('\n').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
    final prevSet = prevLines.toSet();
    final currSet = currLines.toSet();
    final removed = [
      for (final l in prevLines)
        if (!currSet.contains(l)) l,
    ];
    final added = [
      for (final l in currLines)
        if (!prevSet.contains(l)) l,
    ];
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        final colors = ShadTheme.of(ctx).colorScheme;
        final textTheme = Theme.of(ctx).textTheme;
        return AppDialog(
          title: 'What Changed — ${event.fileName}',
          maxWidth: 680,
          actions: [ShadButton.secondary(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Close'))],
          child: SizedBox(
            height: 420,
            child: ListView(
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    StatusPill(label: '+${added.length} added', tone: StatusPillTone.success),
                    StatusPill(label: '-${removed.length} removed', tone: StatusPillTone.destructive),
                  ],
                ),
                const SizedBox(height: 12),
                for (final line in removed.take(80))
                  Padding(
                    padding: const EdgeInsetsDirectional.only(bottom: 4),
                    child: Text('- $line', style: textTheme.bodySmall!.copyWith(color: colors.destructive)),
                  ),
                for (final line in added.take(80))
                  Padding(
                    padding: const EdgeInsetsDirectional.only(bottom: 4),
                    child: Text('+ $line', style: textTheme.bodySmall!.copyWith(color: colors.success)),
                  ),
                if (added.isEmpty && removed.isEmpty)
                  Text('No textual differences detected.', style: textTheme.bodyMedium!.copyWith(color: colors.mutedForeground)),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      key: const Key('activity_timeline_screen'),
      backgroundColor: colors.ground,
      appBar: AppBar(
        backgroundColor: colors.ground,
        title: Text('Activity Timeline', style: textTheme.titleLarge),
        actions: [
          IconButton(tooltip: 'Refresh timeline', icon: const Icon(Icons.refresh_rounded), onPressed: () => unawaited(_loadTimeline())),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : (_events == null || _events!.isEmpty)
          ? const CenteredPageBody(
              child: EmptyState(
                icon: Icons.history_rounded,
                title: 'No library activity yet',
                subtitle: 'Newly discovered, modified, OCR-completed, and annotated documents appear here chronologically.',
              ),
            )
          : CenteredPageBody(
              child: ListView.separated(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 48),
                itemCount: _events!.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final ev = _events![index];
                  final tone = switch (ev.kind) {
                    LibraryActivityKind.modified => StatusPillTone.warning,
                    LibraryActivityKind.annotated => StatusPillTone.primary,
                    LibraryActivityKind.ocrCompleted => StatusPillTone.success,
                    LibraryActivityKind.discovered => StatusPillTone.neutral,
                  };
                  return DecoratedBox(
                    decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.lg)),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(AppRadii.lg),
                      onTap: () => context.push('/viewer/${Uri.encodeComponent(ev.documentId)}'),
                      child: Padding(
                        padding: const EdgeInsetsDirectional.all(16),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            StatusPill(label: ev.kind.label, tone: tone),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(ev.fileName, style: textTheme.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                                  const SizedBox(height: 4),
                                  Text(
                                    '${ev.folderName} · ${formatTimestamp(ev.occurredAt)}',
                                    style: textTheme.labelSmall!.copyWith(color: colors.mutedForeground),
                                  ),
                                  if (ev.summary.isNotEmpty) ...[
                                    const SizedBox(height: 4),
                                    Text(ev.summary, maxLines: 2, overflow: TextOverflow.ellipsis, style: textTheme.bodySmall),
                                  ],
                                ],
                              ),
                            ),
                            if (ev.snapshotId != null) ...[
                              const SizedBox(width: 8),
                              ShadButton.secondary(
                                key: Key('activity_diff_${ev.id}'),
                                size: ShadButtonSize.sm,
                                onPressed: () => unawaited(_showWhatChanged(ev)),
                                child: const Text('What changed'),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
    );
  }
}
