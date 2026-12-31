/// Deterministically normalized text together with a character-level offset map
/// back into the original raw source string.
class NormalizedText {
  final String text;

  /// Length `text.length + 1`.
  ///
  /// For any `0 <= i < text.length`, `originalOffsets[i]` is the exact character
  /// start offset in the raw document corresponding to `text[i]`.
  /// `originalOffsets[text.length]` is the exclusive end offset in the raw document.
  final List<int> originalOffsets;

  const NormalizedText({required this.text, required this.originalOffsets});

  bool get isEmpty => text.isEmpty;

  /// Maps an inclusive-start, exclusive-end range `[normStart, normEnd)` in
  /// [text] back to exact document-global character offsets.
  ({int start, int end}) mapRangeToOriginal(int normStart, int normEnd) {
    if (text.isEmpty || originalOffsets.isEmpty) {
      final fallback = originalOffsets.isNotEmpty ? originalOffsets.first : 0;
      return (start: fallback, end: fallback);
    }
    final clampedStart = normStart.clamp(0, text.length);
    final clampedEnd = normEnd.clamp(clampedStart, text.length);
    final origStart = originalOffsets[clampedStart];
    final origEnd = originalOffsets[clampedEnd];
    return (start: origStart, end: origEnd < origStart ? origStart : origEnd);
  }
}

/// Deterministic text normalizer that cleans line endings and redundant spaces
/// while maintaining exact original-to-normalized character offset mappings
///.
///
/// Preserves Persian/Arabic ZWNJ (`\u200C`) and ZWJ (`\u200D`) so RTL and
/// multilingual tokens remain intact.
class TextNormalizer {
  const TextNormalizer();

  NormalizedText normalize(String input, {int baseOffset = 0, bool collapseNewlines = false}) {
    if (input.isEmpty) {
      return NormalizedText(text: '', originalOffsets: [baseOffset]);
    }

    final chars = <int>[];
    final charStarts = <int>[];
    final charEnds = <int>[];

    final len = input.length;
    var i = 0;
    var pendingSpace = false;
    var pendingSpaceStart = baseOffset;
    var pendingSpaceEnd = baseOffset;
    var consecutiveNewlines = 0;

    void emitPendingSpaceIfNeeded() {
      if (!pendingSpace) return;
      if (chars.isNotEmpty && chars.last != 0x0A) {
        chars.add(0x20);
        charStarts.add(pendingSpaceStart);
        charEnds.add(pendingSpaceEnd);
      }
      pendingSpace = false;
    }

    while (i < len) {
      final code = input.codeUnitAt(i);
      final origStart = baseOffset + i;

      // Line endings: \r\n, \r, \n
      if (code == 0x0D || code == 0x0A) {
        final origEnd = (code == 0x0D && i + 1 < len && input.codeUnitAt(i + 1) == 0x0A) ? origStart + 2 : origStart + 1;
        i += origEnd - origStart;
        pendingSpace = false;

        if (collapseNewlines) {
          if (chars.isNotEmpty) {
            if (!pendingSpace) {
              pendingSpaceStart = origStart;
            }
            pendingSpaceEnd = origEnd;
            pendingSpace = true;
          }
          continue;
        }

        if (chars.isEmpty) continue;
        consecutiveNewlines += 1;
        if (consecutiveNewlines <= 2) {
          chars.add(0x0A);
          charStarts.add(origStart);
          charEnds.add(origEnd);
        }
        continue;
      }

      // Horizontal whitespace & Unicode compatibility spaces
      if (_isHorizontalSpace(code)) {
        if (!pendingSpace) {
          pendingSpaceStart = origStart;
        }
        pendingSpaceEnd = origStart + 1;
        pendingSpace = true;
        i += 1;
        continue;
      }

      // Strip BOM and invisible control artifacts (keeping ZWNJ 0x200C and ZWJ 0x200D).
      if (_isIgnorableInvisible(code)) {
        i += 1;
        continue;
      }

      // Printable / meaningful character
      emitPendingSpaceIfNeeded();
      consecutiveNewlines = 0;
      chars.add(code);
      charStarts.add(origStart);
      charEnds.add(origStart + 1);
      i += 1;
    }

    // Trim trailing newlines/spaces cleanly.
    while (chars.isNotEmpty && (chars.last == 0x0A || chars.last == 0x20)) {
      chars.removeLast();
      charStarts.removeLast();
      charEnds.removeLast();
    }

    if (chars.isEmpty) {
      return NormalizedText(text: '', originalOffsets: [baseOffset]);
    }

    final offsets = List<int>.filled(chars.length + 1, 0);
    for (var idx = 0; idx < chars.length; idx++) {
      offsets[idx] = charStarts[idx];
    }
    offsets[chars.length] = charEnds.last;

    return NormalizedText(text: String.fromCharCodes(chars), originalOffsets: offsets);
  }

  static bool _isHorizontalSpace(int code) {
    return code == 0x20 ||
        code == 0x09 ||
        code == 0x0B ||
        code == 0x0C ||
        code == 0xA0 ||
        code == 0x1680 ||
        (code >= 0x2000 && code <= 0x200A) ||
        code == 0x202F ||
        code == 0x205F ||
        code == 0x3000;
  }

  static bool _isIgnorableInvisible(int code) {
    if (code == 0xFEFF || code == 0x200B || code == 0x2060 || code == 0x00AD) {
      return true;
    }
    return code < 0x20 && code != 0x0A && code != 0x0D && code != 0x09;
  }
}
