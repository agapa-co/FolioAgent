import 'dart:ui' show TextDirection;

/// Bidirectional (RTL/LTR) text helpers for mixed Persian/Arabic + English
/// search excerpts, document snippets, file paths, and AI responses.
class BidiText {
  const BidiText._();

  /// Detects the primary [TextDirection] of [text] using the Unicode Bidirectional
  /// Algorithm's first-strong-character heuristic.
  ///
  /// Inspects code points in order and returns:
  /// - [TextDirection.rtl] if the first strong directional letter is in an RTL
  /// script block (Hebrew, Arabic, Syriac, Thaana, NKo, Samaritan, Mandaic,
  /// Arabic Presentation Forms A/B).
  /// - [TextDirection.ltr] if the first strong directional letter is Latin,
  /// Greek, Cyrillic, CJK, etc.
  /// - [fallback] if the string contains only punctuation, whitespace, or digits.
  static TextDirection detectDirection(String text, {TextDirection fallback = TextDirection.ltr}) {
    for (final rune in text.runes) {
      if (_isStrongRtl(rune)) return TextDirection.rtl;
      if (_isStrongLtr(rune)) return TextDirection.ltr;
    }
    return fallback;
  }

  /// Returns `true` when [text] contains any strong RTL character.
  static bool containsRtl(String text) {
    for (final rune in text.runes) {
      if (_isStrongRtl(rune)) return true;
    }
    return false;
  }

  static bool _isStrongRtl(int rune) {
    return (rune >= 0x0590 && rune <= 0x08FF) || // Hebrew, Arabic, Persian, Syriac, Thaana, Arabic Extended
        (rune >= 0xFB1D && rune <= 0xFDFF) || // Hebrew & Arabic Presentation Forms-A
        (rune >= 0xFE70 && rune <= 0xFEFF); // Arabic Presentation Forms-B
  }

  static bool _isStrongLtr(int rune) {
    return (rune >= 0x0041 && rune <= 0x005A) || // A-Z
        (rune >= 0x0061 && rune <= 0x007A) || // a-z
        (rune >= 0x00C0 && rune <= 0x02AF) || // Latin Extended
        (rune >= 0x0370 && rune <= 0x052F) || // Greek & Cyrillic
        (rune >= 0x4E00 && rune <= 0x9FFF); // CJK Unified Ideographs
  }
}
