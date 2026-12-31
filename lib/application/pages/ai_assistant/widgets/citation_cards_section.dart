import 'package:material_ui/material_ui.dart';
import 'package:folio_agent/application/core/utils/bidi_text.dart';
import 'package:folio_agent/application/core/utils/formatters.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// Visually distinct, clickable Ink citation cards rendered beneath grounded
/// assistant replies.
///
/// Supports 1 to 10+ distinct source documents cleanly; tapping any card opens
/// the original document directly at the cited page/paragraph/offset/row/slide/bbox,
/// while right-clicking, long-pressing, or tapping `⋮` opens the file context menu.
class CitationCardsSection extends StatelessWidget {
  const CitationCardsSection({super.key, required this.citations, required this.onCitationTap, this.onCitationContextMenu});

  final List<AgentCitation> citations;
  final ValueChanged<AgentCitation> onCitationTap;
  final void Function(AgentCitation citation, Offset globalPosition)? onCitationContextMenu;

  @override
  Widget build(BuildContext context) {
    if (citations.isEmpty) return const SizedBox.shrink();

    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final distinctDocs = {for (final c in citations) c.documentId}.length;

    return Column(
      key: const Key('chat_citations_section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        Row(
          children: [
            Icon(Icons.menu_book_rounded, size: AppIconSize.inline, color: colors.mutedForeground),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Sources (${citations.length} · $distinctDocs ${distinctDocs == 1 ? 'document' : 'documents'})',
                style: textTheme.labelMedium!.copyWith(
                  color: colors.mutedForeground,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        for (var i = 0; i < citations.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          _CitationCard(
            citation: citations[i],
            onTap: () => onCitationTap(citations[i]),
            onContextMenu: onCitationContextMenu == null ? null : (pos) => onCitationContextMenu!(citations[i], pos),
          ),
        ],
      ],
    );
  }
}

class _CitationCard extends StatelessWidget {
  const _CitationCard({required this.citation, required this.onTap, this.onContextMenu});

  final AgentCitation citation;
  final VoidCallback onTap;
  final ValueChanged<Offset>? onContextMenu;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Semantics(
      button: true,
      label: 'Open citation ${citation.citationOrder}: ${citation.displayFileName}, ${citation.locationLabel}',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onSecondaryTapDown: onContextMenu == null ? null : (details) => onContextMenu!(details.globalPosition),
        onLongPressStart: onContextMenu == null ? null : (details) => onContextMenu!(details.globalPosition),
        child: Material(
          // Adjacent-Fill Rule: message bubble sits on `card`, nested citation card uses `secondary`.
          color: colors.secondary,
          borderRadius: BorderRadius.circular(AppRadii.md),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: Key('citation_card_${citation.id}'),
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsetsDirectional.all(12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      key: Key('citation_order_badge_${citation.citationOrder}'),
                      padding: const EdgeInsetsDirectional.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(color: colors.primary, borderRadius: BorderRadius.circular(AppRadii.pill)),
                      child: Text(
                        '[${citation.citationOrder}]',
                        style: textTheme.labelSmall!.copyWith(
                          color: colors.primaryForeground,
                          leadingDistribution: TextLeadingDistribution.even,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                iconForDocumentFormat(citation.displayFileName, citation.mimeType ?? ''),
                                size: AppIconSize.inline,
                                color: colors.foreground,
                              ),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  citation.displayFileName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: textTheme.titleSmall!.copyWith(color: colors.foreground),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              StatusPill(label: citation.locationLabel, icon: Icons.place_rounded, tone: StatusPillTone.neutral),
                              if (citation.folderName != null && citation.folderName!.isNotEmpty)
                                Text(
                                  citation.folderName!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                                ),
                            ],
                          ),
                          if (citation.excerpt != null && citation.excerpt!.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              citation.excerpt!,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              textDirection: BidiText.detectDirection(citation.excerpt!, fallback: Directionality.of(context)),
                              style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 4),
                    if (onContextMenu != null)
                      Builder(
                        builder: (btnCtx) => IconButton(
                          key: Key('citation_menu_button_${citation.id}'),
                          tooltip: 'File options',
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                          icon: Icon(Icons.more_vert_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                          onPressed: () {
                            final box = btnCtx.findRenderObject() as RenderBox?;
                            final origin = box != null ? box.localToGlobal(box.size.bottomRight(Offset.zero)) : Offset.zero;
                            onContextMenu!(origin);
                          },
                        ),
                      )
                    else
                      Icon(Icons.open_in_new_rounded, size: AppIconSize.inline, color: colors.mutedForeground),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
