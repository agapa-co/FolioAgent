import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/widgets/status/empty_state.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/ai/model_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/services/knowledge/knowledge_graph_service.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';

/// Collapsible `"Related Across Library"` viewer sidebar.
///
/// Queries the local vector index + shared tags/collections for the currently open
/// document, surfacing serendipitous cross-file jump links in < 20 ms offline.
class RelatedDocumentsPanel extends ConsumerStatefulWidget {
  const RelatedDocumentsPanel({super.key, required this.document, required this.onOpenDocument, this.onClose});

  final IndexedDocument document;
  final ValueChanged<String> onOpenDocument;
  final VoidCallback? onClose;

  @override
  ConsumerState<RelatedDocumentsPanel> createState() => _RelatedDocumentsPanelState();
}

class _RelatedDocumentsPanelState extends ConsumerState<RelatedDocumentsPanel> {
  List<RelatedDocumentMatch>? _matches;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_loadRelated());
  }

  @override
  void didUpdateWidget(covariant RelatedDocumentsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.document.id != widget.document.id) {
      unawaited(_loadRelated());
    }
  }

  Future<void> _loadRelated() async {
    setState(() => _loading = true);
    final svc = KnowledgeGraphService(
      documentRepository: ref.read(documentRepositoryProvider),
      folderRepository: ref.read(folderRepositoryProvider),
      knowledgeRepository: ref.read(knowledgeRepositoryProvider),
      embeddingRepository: ref.read(embeddingRepositoryProvider),
      rustEngine: ref.read(rustEngineServiceProvider),
    );
    final activeModelId = ref.read(activeEmbeddingModelProvider).asData?.value?.id;
    final vectorIndex = ref.read(vectorIndexProvider);
    final results = await svc.findRelatedDocuments(
      sourceDocument: widget.document,
      activeEmbeddingModelId: activeModelId,
      vectorIndex: vectorIndex,
    );
    if (!mounted) return;
    setState(() {
      _matches = results;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      key: const Key('related_documents_panel'),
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
                Icon(Icons.hub_rounded, size: AppIconSize.control, color: colors.foreground),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('Related Across Library', style: textTheme.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
                if (widget.onClose != null)
                  IconButton(
                    tooltip: 'Close related panel',
                    icon: const Icon(Icons.close_rounded, size: AppIconSize.control),
                    onPressed: widget.onClose,
                  ),
              ],
            ),
          ),
          Divider(height: 1, color: colors.border),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : (_matches == null || _matches!.isEmpty)
                ? const EmptyState(
                    icon: Icons.link_off_rounded,
                    title: 'No related files found',
                    subtitle: 'Add tags or generate local embeddings to surface cross-document links.',
                  )
                : ListView.separated(
                    padding: const EdgeInsetsDirectional.all(12),
                    itemCount: _matches!.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final m = _matches![index];
                      return DecoratedBox(
                        decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.md)),
                        child: InkWell(
                          key: Key('related_doc_${m.documentId}'),
                          borderRadius: BorderRadius.circular(AppRadii.md),
                          onTap: () => widget.onOpenDocument(m.documentId),
                          child: Padding(
                            padding: const EdgeInsetsDirectional.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(m.fileName, style: textTheme.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                                const SizedBox(height: 4),
                                Wrap(
                                  spacing: 4,
                                  runSpacing: 4,
                                  children: [for (final r in m.reasons) StatusPill(label: r, tone: StatusPillTone.neutral)],
                                ),
                                if (m.topExcerpt != null && m.topExcerpt!.isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Text(
                                    m.topExcerpt!,
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                    style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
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
        ],
      ),
    );
  }
}
