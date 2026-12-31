import 'package:folio_agent/domain/search/entities/search_hit.dart';

/// Generated search excerpt with exact highlight spans and source-match coordinates.
class ExcerptResult {
  final String excerpt;
  final List<HighlightSpan> spans;

  /// Character offset of the primary match inside the input chunk text, if found.
  final int? firstMatchOffset;

  /// Character length of the primary match inside the input chunk text, if found.
  final int? firstMatchLength;

  const ExcerptResult({required this.excerpt, required this.spans, this.firstMatchOffset, this.firstMatchLength});
}

/// Builds clean search result excerpts centered around matched terms/phrases
/// with non-overlapping [HighlightSpan] ranges.
class ExcerptBuilder {
  const ExcerptBuilder();

  /// Finds all non-overlapping case-insensitive occurrences of [needles] in [text].
  List<HighlightSpan> findMatchSpans(String text, List<String> needles) {
    if (text.isEmpty || needles.isEmpty) return const [];
    final lowerText = text.toLowerCase();
    final rawSpans = <HighlightSpan>[];

    for (final rawNeedle in needles) {
      final needle = rawNeedle.trim().toLowerCase();
      if (needle.isEmpty) continue;
      var cursor = 0;
      while (cursor <= lowerText.length - needle.length) {
        final idx = lowerText.indexOf(needle, cursor);
        if (idx == -1) break;
        rawSpans.add(HighlightSpan(start: idx, end: idx + needle.length));
        cursor = idx + needle.length;
      }
    }

    if (rawSpans.isEmpty) return const [];
    rawSpans.sort((a, b) {
      final cmp = a.start.compareTo(b.start);
      return cmp != 0 ? cmp : b.end.compareTo(a.end);
    });

    final merged = <HighlightSpan>[rawSpans.first];
    for (var i = 1; i < rawSpans.length; i++) {
      final prev = merged.last;
      final next = rawSpans[i];
      if (next.start <= prev.end) {
        if (next.end > prev.end) {
          merged[merged.length - 1] = HighlightSpan(start: prev.start, end: next.end);
        }
      } else {
        merged.add(next);
      }
    }
    return merged;
  }

  /// Extracts a readable snippet around the first match in [text] (up to
  /// [maxChars]) and translates highlight spans into the returned snippet.
  ExcerptResult buildExcerpt(String text, List<String> needles, {int maxChars = 220}) {
    if (text.isEmpty) {
      return const ExcerptResult(excerpt: '', spans: []);
    }

    final spans = findMatchSpans(text, needles);
    final firstMatch = spans.isNotEmpty ? spans.first : null;

    var windowStart = 0;
    var windowEnd = text.length;

    if (text.length > maxChars) {
      if (firstMatch != null) {
        final lead = maxChars ~/ 3;
        windowStart = (firstMatch.start - lead).clamp(0, text.length);
        windowEnd = (windowStart + maxChars).clamp(0, text.length);
        if (windowEnd == text.length) {
          windowStart = (windowEnd - maxChars).clamp(0, text.length);
        }
      } else {
        windowEnd = maxChars.clamp(0, text.length);
      }

      // Snap window edges to clean word boundaries when possible.
      if (windowStart > 0) {
        final nextSpace = text.indexOf(RegExp(r'\s'), windowStart);
        if (nextSpace != -1 && nextSpace < windowStart + 24 && (firstMatch == null || nextSpace < firstMatch.start)) {
          windowStart = nextSpace + 1;
        }
      }
      if (windowEnd < text.length) {
        final prevSpace = text.lastIndexOf(RegExp(r'\s'), windowEnd);
        if (prevSpace > windowEnd - 24 && prevSpace > windowStart + 20 && (firstMatch == null || prevSpace >= firstMatch.end)) {
          windowEnd = prevSpace;
        }
      }
    }

    final prefix = windowStart > 0 ? '…' : '';
    final suffix = windowEnd < text.length ? '…' : '';
    final slice = text.substring(windowStart, windowEnd).replaceAll(RegExp(r'\s+'), ' ');
    final excerpt = '$prefix$slice$suffix';

    // Recompute exact highlight spans on the compacted single-line excerpt so
    // whitespace compaction never drifts span offsets.
    final excerptSpans = findMatchSpans(excerpt, needles);

    return ExcerptResult(
      excerpt: excerpt,
      spans: excerptSpans,
      firstMatchOffset: firstMatch?.start,
      firstMatchLength: firstMatch != null ? firstMatch.end - firstMatch.start : null,
    );
  }
}
