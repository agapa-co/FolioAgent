import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/utils/bidi_text.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// Ink-compliant streaming Markdown renderer supporting headings, paragraphs,
/// inline bold (`w600`), italic, inline code, bullet & numbered lists,
/// blockquotes, fenced code blocks (`AppRadii.sm` + monospace + copy-code button),
/// clickable inline citation pills, and search-within-conversation
/// highlights.
class MarkdownMessageView extends StatelessWidget {
  const MarkdownMessageView({
    super.key,
    required this.markdown,
    this.highlightQuery = '',
    this.isStreaming = false,
    this.citations = const [],
    this.onCitationTap,
  });

  final String markdown;
  final String highlightQuery;
  final bool isStreaming;
  final List<AgentCitation> citations;
  final ValueChanged<AgentCitation>? onCitationTap;

  @override
  Widget build(BuildContext context) {
    final blocks = _parseBlocks(markdown);
    if (blocks.isEmpty) {
      return const SizedBox.shrink();
    }

    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final query = highlightQuery.trim();
    final citationsByOrder = {for (final c in citations) c.citationOrder: c};

    return SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < blocks.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            _buildBlock(context, blocks[i], colors: colors, textTheme: textTheme, query: query, citationsByOrder: citationsByOrder),
          ],
        ],
      ),
    );
  }

  Widget _buildBlock(
    BuildContext context,
    _MdBlock block, {
    required ShadColorScheme colors,
    required TextTheme textTheme,
    required String query,
    required Map<int, AgentCitation> citationsByOrder,
  }) {
    final fallbackDir = Directionality.of(context);
    switch (block) {
      case _MdCodeBlock():
        return _CodeBlockCard(language: block.language, code: block.code, highlightQuery: query);
      case _MdHeadingBlock():
        final style = switch (block.level) {
          1 => textTheme.titleLarge!,
          2 => textTheme.titleMedium!,
          _ => textTheme.titleSmall!,
        }.copyWith(color: colors.foreground);
        return Semantics(
          header: true,
          child: Text.rich(
            _buildInlineSpan(
              block.text,
              baseStyle: style,
              colors: colors,
              textTheme: textTheme,
              query: query,
              citationsByOrder: citationsByOrder,
              onCitationTap: onCitationTap,
            ),
            textDirection: BidiText.detectDirection(block.text, fallback: fallbackDir),
          ),
        );
      case _MdQuoteBlock():
        return Container(
          padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 12, 8),
          decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.sm)),
          child: Text.rich(
            _buildInlineSpan(
              block.text,
              baseStyle: textTheme.bodyMedium!.copyWith(color: colors.mutedForeground, fontStyle: FontStyle.italic),
              colors: colors,
              textTheme: textTheme,
              query: query,
              citationsByOrder: citationsByOrder,
              onCitationTap: onCitationTap,
            ),
            textDirection: BidiText.detectDirection(block.text, fallback: fallbackDir),
          ),
        );
      case _MdListBlock():
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < block.items.length; i++) ...[
              if (i > 0) const SizedBox(height: 4),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 24),
                    child: Padding(
                      padding: const EdgeInsetsDirectional.only(end: 4),
                      child: Text(
                        block.ordered ? '${i + 1}.' : '•',
                        style: textTheme.bodyMedium!.copyWith(
                          color: colors.mutedForeground,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text.rich(
                      _buildInlineSpan(
                        block.items[i],
                        baseStyle: textTheme.bodyMedium!.copyWith(color: colors.foreground),
                        colors: colors,
                        textTheme: textTheme,
                        query: query,
                        citationsByOrder: citationsByOrder,
                        onCitationTap: onCitationTap,
                      ),
                      textDirection: BidiText.detectDirection(block.items[i], fallback: fallbackDir),
                    ),
                  ),
                ],
              ),
            ],
          ],
        );
      case _MdParagraphBlock():
        return Text.rich(
          _buildInlineSpan(
            block.text,
            baseStyle: textTheme.bodyMedium!.copyWith(color: colors.foreground),
            colors: colors,
            textTheme: textTheme,
            query: query,
            citationsByOrder: citationsByOrder,
            onCitationTap: onCitationTap,
          ),
          textDirection: BidiText.detectDirection(block.text, fallback: fallbackDir),
        );
    }
  }

  static TextSpan _buildInlineSpan(
    String text, {
    required TextStyle baseStyle,
    required ShadColorScheme colors,
    required TextTheme textTheme,
    required String query,
    Map<int, AgentCitation> citationsByOrder = const {},
    ValueChanged<AgentCitation>? onCitationTap,
  }) {
    final pattern = RegExp(r'`([^`]+)`|\*\*([^*]+)\*\*|\*([^*]+)\*|\[(\d+)\]');
    final spans = <InlineSpan>[];
    var cursor = 0;

    void appendWithQuery(String segment, TextStyle style) {
      if (segment.isEmpty) return;
      if (query.isEmpty) {
        spans.add(TextSpan(text: segment, style: style));
        return;
      }
      final lowerSeg = segment.toLowerCase();
      final lowerQuery = query.toLowerCase();
      var start = 0;
      while (true) {
        final idx = lowerSeg.indexOf(lowerQuery, start);
        if (idx < 0) {
          if (start < segment.length) {
            spans.add(TextSpan(text: segment.substring(start), style: style));
          }
          break;
        }
        if (idx > start) {
          spans.add(TextSpan(text: segment.substring(start, idx), style: style));
        }
        spans.add(
          TextSpan(
            text: segment.substring(idx, idx + query.length),
            style: style.copyWith(backgroundColor: colors.selection, fontWeight: FontWeight.w600),
          ),
        );
        start = idx + query.length;
      }
    }

    for (final match in pattern.allMatches(text)) {
      if (match.start > cursor) {
        appendWithQuery(text.substring(cursor, match.start), baseStyle);
      }
      if (match.group(1) != null) {
        appendWithQuery(match.group(1)!, baseStyle.copyWith(fontFamily: 'monospace', backgroundColor: colors.secondary));
      } else if (match.group(2) != null) {
        appendWithQuery(match.group(2)!, baseStyle.copyWith(fontWeight: FontWeight.w600));
      } else if (match.group(3) != null) {
        appendWithQuery(match.group(3)!, baseStyle.copyWith(fontStyle: FontStyle.italic));
      } else if (match.group(4) != null) {
        final order = int.tryParse(match.group(4)!);
        final citation = order != null ? citationsByOrder[order] : null;
        if (citation != null && onCitationTap != null) {
          spans.add(
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsetsDirectional.symmetric(horizontal: 2),
                child: Semantics(
                  button: true,
                  excludeSemantics: true,
                  label: 'Open citation ${citation.citationOrder}: ${citation.displayFileName}',
                  child: Material(
                    color: colors.primary,
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: Key('inline_citation_${citation.citationOrder}'),
                      onTap: () => onCitationTap(citation),
                      child: Padding(
                        padding: const EdgeInsetsDirectional.symmetric(horizontal: 8, vertical: 2),
                        child: Text(
                          '[${citation.citationOrder}]',
                          style: textTheme.labelSmall!.copyWith(
                            color: colors.primaryForeground,
                            leadingDistribution: TextLeadingDistribution.even,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        } else {
          appendWithQuery(match.group(0)!, baseStyle);
        }
      }
      cursor = match.end;
    }

    if (cursor < text.length) {
      appendWithQuery(text.substring(cursor), baseStyle);
    }

    return TextSpan(children: spans, style: baseStyle);
  }

  static List<_MdBlock> _parseBlocks(String input) {
    final normalized = input.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final lines = normalized.split('\n');
    final blocks = <_MdBlock>[];

    var i = 0;
    while (i < lines.length) {
      final line = lines[i];
      final trimmed = line.trim();

      if (trimmed.isEmpty) {
        i += 1;
        continue;
      }

      // Fenced code block (handles incomplete unclosed fence while streaming).
      if (trimmed.startsWith('```')) {
        final lang = trimmed.substring(3).trim();
        final codeLines = <String>[];
        i += 1;
        while (i < lines.length && !lines[i].trim().startsWith('```')) {
          codeLines.add(lines[i]);
          i += 1;
        }
        if (i < lines.length && lines[i].trim().startsWith('```')) {
          i += 1;
        }
        blocks.add(_MdCodeBlock(language: lang, code: codeLines.join('\n')));
        continue;
      }

      // Heading (#.. ###)
      final headingMatch = RegExp(r'^(#{1,6})\s+(.+)$').firstMatch(trimmed);
      if (headingMatch != null) {
        blocks.add(_MdHeadingBlock(level: headingMatch.group(1)!.length, text: headingMatch.group(2)!.trim()));
        i += 1;
        continue;
      }

      // Blockquote
      if (trimmed.startsWith('>')) {
        final quoteLines = <String>[];
        while (i < lines.length && lines[i].trim().startsWith('>')) {
          quoteLines.add(lines[i].trim().replaceFirst(RegExp(r'^>\s?'), ''));
          i += 1;
        }
        blocks.add(_MdQuoteBlock(quoteLines.join('\n')));
        continue;
      }

      // Unordered list
      if (RegExp(r'^[-*•]\s+').hasMatch(trimmed)) {
        final items = <String>[];
        while (i < lines.length && RegExp(r'^[-*•]\s+').hasMatch(lines[i].trim())) {
          items.add(lines[i].trim().replaceFirst(RegExp(r'^[-*•]\s+'), ''));
          i += 1;
        }
        blocks.add(_MdListBlock(ordered: false, items: items));
        continue;
      }

      // Ordered list
      if (RegExp(r'^\d+\.\s+').hasMatch(trimmed)) {
        final items = <String>[];
        while (i < lines.length && RegExp(r'^\d+\.\s+').hasMatch(lines[i].trim())) {
          items.add(lines[i].trim().replaceFirst(RegExp(r'^\d+\.\s+'), ''));
          i += 1;
        }
        blocks.add(_MdListBlock(ordered: true, items: items));
        continue;
      }

      // Paragraph accumulation
      final paraLines = <String>[line];
      i += 1;
      while (i < lines.length) {
        final next = lines[i].trim();
        if (next.isEmpty ||
            next.startsWith('```') ||
            next.startsWith('#') ||
            next.startsWith('>') ||
            RegExp(r'^[-*•]\s+').hasMatch(next) ||
            RegExp(r'^\d+\.\s+').hasMatch(next)) {
          break;
        }
        paraLines.add(lines[i]);
        i += 1;
      }
      blocks.add(_MdParagraphBlock(paraLines.join('\n')));
    }

    return blocks;
  }
}

class _CodeBlockCard extends StatelessWidget {
  const _CodeBlockCard({required this.language, required this.code, required this.highlightQuery});

  final String language;
  final String code;
  final String highlightQuery;

  Future<void> _copyCode() async {
    await Clipboard.setData(ClipboardData(text: code));
    showAppToast('Code copied to clipboard');
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final codeStyle = textTheme.bodySmall!.copyWith(fontFamily: 'monospace', color: colors.foreground);

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.sm)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 4, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    language.isEmpty ? 'code' : language,
                    style: textTheme.labelMedium!.copyWith(fontFamily: 'monospace', color: colors.mutedForeground),
                  ),
                ),
                IconButton(
                  key: const Key('markdown_copy_code_button'),
                  tooltip: 'Copy code',
                  onPressed: _copyCode,
                  icon: Icon(Icons.content_copy_rounded, size: AppIconSize.inline, color: colors.mutedForeground),
                ),
              ],
            ),
          ),
          Directionality(
            textDirection: TextDirection.ltr,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 12, 12),
              child: Text.rich(
                MarkdownMessageView._buildInlineSpan(
                  code,
                  baseStyle: codeStyle,
                  colors: colors,
                  textTheme: textTheme,
                  query: highlightQuery,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

sealed class _MdBlock {
  const _MdBlock();
}

class _MdHeadingBlock extends _MdBlock {
  final int level;
  final String text;

  const _MdHeadingBlock({required this.level, required this.text});
}

class _MdParagraphBlock extends _MdBlock {
  final String text;

  const _MdParagraphBlock(this.text);
}

class _MdQuoteBlock extends _MdBlock {
  final String text;

  const _MdQuoteBlock(this.text);
}

class _MdListBlock extends _MdBlock {
  final bool ordered;
  final List<String> items;

  const _MdListBlock({required this.ordered, required this.items});
}

class _MdCodeBlock extends _MdBlock {
  final String language;
  final String code;

  const _MdCodeBlock({required this.language, required this.code});
}
