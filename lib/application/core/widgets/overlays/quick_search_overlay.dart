import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/providers/search/search_providers.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Shows the compact, frameless Spotlight-style Ink Quick-Search Overlay
/// summoned by the global desktop hotkey.
Future<void> showQuickSearchOverlay(BuildContext context) {
  return showDialog<void>(context: context, barrierDismissible: true, builder: (_) => const QuickSearchOverlay());
}

class QuickSearchOverlay extends ConsumerStatefulWidget {
  const QuickSearchOverlay({super.key});

  @override
  ConsumerState<QuickSearchOverlay> createState() => _QuickSearchOverlayState();
}

class _QuickSearchOverlayState extends ConsumerState<QuickSearchOverlay> {
  final TextEditingController _controller = TextEditingController();
  Timer? _debounce;
  List<SearchHit> _hits = const [];
  bool _searching = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _hits = const [];
        _searching = false;
      });
      return;
    }
    setState(() => _searching = true);
    _debounce = Timer(AppMotion.fast, () async {
      final engine = ref.read(hybridSearchEngineProvider);
      final res = await engine.search(SearchQuery(rawText: trimmed, mode: SearchMode.hybrid, filter: const SearchFilter(limit: 8)));
      if (!mounted) return;
      setState(() {
        _hits = res.hits;
        _searching = false;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Dialog(
      key: const Key('quick_search_overlay'),
      backgroundColor: colors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.xl),
        side: BorderSide(color: colors.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620, maxHeight: 460),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.all(12),
              child: ShadInput(
                key: const Key('quick_search_overlay_input'),
                controller: _controller,
                autofocus: true,
                leading: Icon(Icons.search_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                placeholder: const Text('Quick search files, notes, tags, or ask AI...'),
                trailing: _searching
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : IconButton(
                        tooltip: 'Close',
                        icon: const Icon(Icons.close_rounded, size: AppIconSize.control),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                onChanged: _onChanged,
              ),
            ),
            Divider(height: 1, color: colors.border),
            Flexible(
              child: _hits.isEmpty
                  ? Padding(
                      padding: const EdgeInsetsDirectional.all(24),
                      child: Text(
                        _controller.text.trim().isEmpty
                            ? 'Type any keyword, DSL filter (tag:, type:, has:notes), or phrase for instant offline search.'
                            : 'No local matches found.',
                        style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                        textAlign: TextAlign.center,
                      ),
                    )
                  : ListView.separated(
                      shrinkWrap: true,
                      padding: const EdgeInsetsDirectional.all(8),
                      itemCount: _hits.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 4),
                      itemBuilder: (context, index) {
                        final hit = _hits[index];
                        return InkWell(
                          borderRadius: BorderRadius.circular(AppRadii.md),
                          onTap: () {
                            Navigator.of(context).pop();
                            context.push(
                              '/viewer/${Uri.encodeComponent(hit.documentId)}',
                              extra: DocumentNavigationTarget.fromSearchHit(hit, rawQuery: _controller.text.trim()),
                            );
                          },
                          child: Padding(
                            padding: const EdgeInsetsDirectional.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(hit.fileName, style: textTheme.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                                    ),
                                    const SizedBox(width: 8),
                                    StatusPill(label: hit.anchor.displayLabel, tone: StatusPillTone.neutral),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  hit.excerpt,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
