//! Single-pass UTF-8 byte <-> UTF-16 code-unit offset mapper.
//!
//! Dart `String` indexing (`substring`, `codeUnitAt`, `TextNormalizer.originalOffsets`,
//! `HighlightSpan`, viewer jump-to-anchor ranges) uses **UTF-16 code units**, whereas Rust
//! `&str` uses **UTF-8 byte offsets**.
//!
//! Character width mapping:
//! - ASCII (`U+0000..=U+007F`): 1 UTF-8 byte -> 1 UTF-16 code unit
//! - Latin/Persian/Arabic (`U+0080..=U+07FF`): 2 UTF-8 bytes -> 1 UTF-16 code unit
//! - ZWNJ (`\u{200C}`), ZWJ (`\u{200D}`), BOM (`\u{FEFF}`), CJK (`U+0800..=U+FFFF`):
//!   3 UTF-8 bytes -> 1 UTF-16 code unit
//! - Non-BMP emoji / math / supplementary planes (`U+10000..=U+10FFFF`):
//!   4 UTF-8 bytes -> **2 UTF-16 code units** (UTF-16 surrogate pair)

/// Counts total UTF-16 code units in `s` in a single pass with an O(1) ASCII fast path.
#[inline]
pub fn count_utf16_units(s: &str) -> usize {
    if s.is_ascii() {
        return s.len();
    }
    let mut units = 0usize;
    for ch in s.chars() {
        units += ch.len_utf16();
    }
    units
}

/// Fast single-pass UTF-8 byte <-> UTF-16 code-unit offset mapper.
///
/// For pure-ASCII strings (`is_ascii == true`), uses zero extra heap memory and performs
/// O(1) identity mapping. For Unicode strings, stores a compact checkpoint table every
/// `CHECKPOINT_STRIDE` bytes and scans at most `CHECKPOINT_STRIDE` bytes per lookup.
#[derive(Debug, Clone)]
pub struct Utf16OffsetMapper<'a> {
    text: &'a str,
    is_ascii: bool,
    utf16_len: usize,
    /// `(byte_offset, utf16_offset)` checkpoints at valid UTF-8 char boundaries.
    checkpoints: Vec<(usize, usize)>,
}

const CHECKPOINT_STRIDE: usize = 64;

impl<'a> Utf16OffsetMapper<'a> {
    /// Builds a mapper for `text` in a single O(N) pass.
    pub fn new(text: &'a str) -> Self {
        if text.is_ascii() {
            return Self {
                text,
                is_ascii: true,
                utf16_len: text.len(),
                checkpoints: Vec::new(),
            };
        }

        let estimated = (text.len() / CHECKPOINT_STRIDE) + 2;
        let mut checkpoints = Vec::with_capacity(estimated);
        checkpoints.push((0, 0));

        let mut utf16 = 0usize;
        let mut next_checkpoint_byte = CHECKPOINT_STRIDE;

        for (byte_idx, ch) in text.char_indices() {
            if byte_idx >= next_checkpoint_byte {
                checkpoints.push((byte_idx, utf16));
                next_checkpoint_byte = byte_idx + CHECKPOINT_STRIDE;
            }
            utf16 += ch.len_utf16();
        }
        checkpoints.push((text.len(), utf16));

        Self {
            text,
            is_ascii: false,
            utf16_len: utf16,
            checkpoints,
        }
    }

    /// Total UTF-16 code units in the mapped string (matches Dart `String.length`).
    #[inline]
    pub fn utf16_len(&self) -> usize {
        self.utf16_len
    }

    /// Total UTF-8 bytes in the mapped string.
    #[inline]
    pub fn byte_len(&self) -> usize {
        self.text.len()
    }

    /// Returns `true` if the underlying text is pure ASCII.
    #[inline]
    pub fn is_ascii(&self) -> bool {
        self.is_ascii
    }

    /// Converts a UTF-8 `byte_offset` into the exact UTF-16 code-unit offset.
    ///
    /// Out-of-bounds offsets are clamped to `utf16_len()`. If `byte_offset` falls inside
    /// a multi-byte UTF-8 sequence, it snaps to the start of that character.
    pub fn byte_to_utf16(&self, byte_offset: usize) -> usize {
        if byte_offset >= self.text.len() {
            return self.utf16_len;
        }
        if self.is_ascii {
            return byte_offset;
        }

        // Binary search for the largest checkpoint with cp_byte <= byte_offset.
        let idx = self
            .checkpoints
            .partition_point(|&(cp_byte, _)| cp_byte <= byte_offset)
            .saturating_sub(1);
        let (start_byte, mut utf16) = self.checkpoints[idx];

        let target_rel = byte_offset - start_byte;
        let tail = &self.text[start_byte..];
        for (rel_byte, ch) in tail.char_indices() {
            if rel_byte >= target_rel {
                break;
            }
            if rel_byte + ch.len_utf8() > target_rel {
                // `byte_offset` landed inside a multi-byte char; snap to char start.
                break;
            }
            utf16 += ch.len_utf16();
        }
        utf16
    }

    /// Converts a UTF-8 byte range `[start_byte, end_byte)` into a UTF-16 code-unit range.
    #[inline]
    pub fn byte_range_to_utf16(&self, start_byte: usize, end_byte: usize) -> (usize, usize) {
        let start = self.byte_to_utf16(start_byte);
        let end = self.byte_to_utf16(end_byte.max(start_byte));
        (start, end)
    }

    /// Converts a UTF-16 code-unit offset into the nearest UTF-8 byte offset at or before it.
    ///
    /// If `utf16_offset` falls on the low surrogate of a surrogate pair, snaps to the start
    /// of that supplementary scalar value (valid UTF-8 char boundary).
    pub fn utf16_to_byte(&self, utf16_offset: usize) -> usize {
        if utf16_offset >= self.utf16_len {
            return self.text.len();
        }
        if self.is_ascii {
            return utf16_offset;
        }

        let idx = self
            .checkpoints
            .partition_point(|&(_, cp_u16)| cp_u16 <= utf16_offset)
            .saturating_sub(1);
        let (start_byte, mut utf16) = self.checkpoints[idx];

        for (rel_byte, ch) in self.text[start_byte..].char_indices() {
            let next_u16 = utf16 + ch.len_utf16();
            if utf16 >= utf16_offset || next_u16 > utf16_offset {
                return start_byte + rel_byte;
            }
            utf16 = next_u16;
        }
        self.text.len()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn verify_exhaustive(text: &str) {
        let mapper = Utf16OffsetMapper::new(text);
        let expected_u16_len: usize = text.encode_utf16().count();
        assert_eq!(mapper.utf16_len(), expected_u16_len);
        assert_eq!(count_utf16_units(text), expected_u16_len);

        let mut running_u16 = 0usize;
        for (byte_idx, ch) in text.char_indices() {
            assert_eq!(
                mapper.byte_to_utf16(byte_idx),
                running_u16,
                "byte_to_utf16 mismatch at byte {byte_idx} for char {ch:?}"
            );
            assert_eq!(
                mapper.utf16_to_byte(running_u16),
                byte_idx,
                "utf16_to_byte mismatch at u16 {running_u16} for char {ch:?}"
            );
            running_u16 += ch.len_utf16();
        }
        assert_eq!(mapper.byte_to_utf16(text.len()), expected_u16_len);
        assert_eq!(mapper.byte_to_utf16(text.len() + 42), expected_u16_len);
        assert_eq!(mapper.utf16_to_byte(expected_u16_len), text.len());
    }

    #[test]
    fn ascii_fast_path_exact() {
        let text = "Hello, FolioAgent! 12345\r\nLine 2\nLine 3";
        let mapper = Utf16OffsetMapper::new(text);
        assert!(mapper.is_ascii());
        verify_exhaustive(text);
    }

    #[test]
    fn persian_arabic_zwnj_zwj_exact() {
        // Includes Persian ZWNJ (\u{200C}), ZWJ (\u{200D}), Arabic diacritics, and mixed Latin.
        let text = "می\u{200C}خواهم کتاب\u{200C}های فارسی و العربية\u{200D} را بررسی کنم — FolioAgent 2026!";
        let mapper = Utf16OffsetMapper::new(text);
        assert!(!mapper.is_ascii());
        verify_exhaustive(text);

        // Verify ZWNJ is 3 UTF-8 bytes but 1 UTF-16 code unit.
        let zwnj_byte = text.find('\u{200C}').expect("zwnj present");
        let u16_before = mapper.byte_to_utf16(zwnj_byte);
        let u16_after = mapper.byte_to_utf16(zwnj_byte + '\u{200C}'.len_utf8());
        assert_eq!(u16_after - u16_before, 1);
    }

    #[test]
    fn non_bmp_emoji_cjk_bom_crlf_long_text() {
        let chunk = "\u{FEFF}Hello 😀 𝄞 👨‍👩‍👧‍👦 中文日本語 می\u{200C}رود\r\nLine\n";
        let repeated = chunk.repeat(12); // Crosses multiple 64-byte checkpoints.
        verify_exhaustive(&repeated);

        // Surrogate pair mid-offset snaps cleanly to char start.
        let sample = "A😀B";
        let mapper = Utf16OffsetMapper::new(sample);
        assert_eq!(mapper.utf16_len(), 4); // A(1) + 😀(2) + B(1)
        assert_eq!(mapper.byte_to_utf16(1), 1);
        assert_eq!(mapper.byte_to_utf16(5), 3);
        assert_eq!(mapper.utf16_to_byte(1), 1);
        assert_eq!(mapper.utf16_to_byte(2), 1); // Low surrogate snaps to start of 😀
        assert_eq!(mapper.utf16_to_byte(3), 5);
    }
}
