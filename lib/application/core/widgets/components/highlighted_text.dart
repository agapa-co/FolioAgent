import 'package:material_ui/material_ui.dart';
import 'package:folio_agent/application/core/utils/bidi_text.dart';
import 'package:folio_agent/domain/search/entities/search_hit.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// Renders [text] with Ink-compliant match highlights (`colors.selection` +
/// `FontWeight.w600`) and automatic
/// first-strong-character bidirectional text direction.
class HighlightedText extends StatelessWidget {
  const HighlightedText({
    super.key,
    required this.text,
    required this.spans,
    required this.style,
    this.highlightColor,
    this.highlightTextColor,
    this.maxLines,
    this.overflow = TextOverflow.clip,
    this.textDirection,
  });

  final String text;
  final List<HighlightSpan> spans;
  final TextStyle style;
  final Color? highlightColor;
  final Color? highlightTextColor;
  final int? maxLines;
  final TextOverflow overflow;
  final TextDirection? textDirection;

  @override
  Widget build(BuildContext context) {
    final resolvedDirection = textDirection ?? BidiText.detectDirection(text, fallback: Directionality.of(context));

    if (spans.isEmpty || text.isEmpty) {
      return Text(text, style: style, maxLines: maxLines, overflow: overflow, textDirection: resolvedDirection);
    }

    final colors = ShadTheme.of(context).colorScheme;
    final bg = highlightColor ?? colors.selection;
    final fg = highlightTextColor ?? colors.foreground;

    final children = <TextSpan>[];
    var cursor = 0;

    for (final span in spans) {
      final start = span.start.clamp(0, text.length);
      final end = span.end.clamp(start, text.length);
      if (start > cursor) {
        children.add(TextSpan(text: text.substring(cursor, start)));
      }
      if (end > start) {
        children.add(
          TextSpan(
            text: text.substring(start, end),
            style: style.copyWith(backgroundColor: bg, color: fg, fontWeight: FontWeight.w600),
          ),
        );
      }
      cursor = end;
    }

    if (cursor < text.length) {
      children.add(TextSpan(text: text.substring(cursor)));
    }

    return Text.rich(
      TextSpan(style: style, children: children),
      maxLines: maxLines,
      overflow: overflow,
      textDirection: resolvedDirection,
    );
  }
}
