//! Single-pass UTF-16-aware `TextNormalizer` with 1:1 parity with Dart `TextNormalizer`.
//!
//! Operates directly on UTF-16 code-unit offsets while preserving Persian/Arabic
//! ZWNJ (`\u{200C}`) and ZWJ (`\u{200D}`).

/// Deterministically normalized text together with a UTF-16 code-unit offset map
/// back into the original raw source string.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct NormalizedText {
    pub text: String,
    /// Length `utf16_len(text) + 1`.
    /// `original_offsets[i]` is the exact UTF-16 start offset in the raw document for
    /// normalized UTF-16 code unit `i`; `original_offsets.last()` is the exclusive end offset.
    pub original_offsets: Vec<usize>,
    pub utf16_len: usize,
}

impl NormalizedText {
    #[inline]
    pub fn is_empty(&self) -> bool {
        self.text.is_empty()
    }

    /// Maps an inclusive-start, exclusive-end UTF-16 range `[norm_start, norm_end)` in
    /// `self.text` back to exact document-global UTF-16 character offsets.
    pub fn map_range_to_original(&self, norm_start: usize, norm_end: usize) -> (usize, usize) {
        if self.text.is_empty() || self.original_offsets.is_empty() {
            let fallback = self.original_offsets.first().copied().unwrap_or(0);
            return (fallback, fallback);
        }
        let clamped_start = norm_start.min(self.utf16_len);
        let clamped_end = norm_end.clamp(clamped_start, self.utf16_len);
        let orig_start = self.original_offsets[clamped_start];
        let orig_end = self.original_offsets[clamped_end];
        (orig_start, orig_end.max(orig_start))
    }
}

/// Deterministic text normalizer mirroring Dart `TextNormalizer` 1:1.
#[derive(Debug, Default, Clone, Copy)]
pub struct TextNormalizer;

impl TextNormalizer {
    pub fn normalize(
        &self,
        input: &str,
        base_offset_u16: usize,
        collapse_newlines: bool,
    ) -> NormalizedText {
        if input.is_empty() {
            return NormalizedText {
                text: String::new(),
                original_offsets: vec![base_offset_u16],
                utf16_len: 0,
            };
        }

        // Work directly on UTF-16 code units so surrogate pairs, CRLF, ZWNJ, ZWJ, and offsets
        // match Dart's `String.codeUnitAt` loop identically.
        let units: Vec<u16> = input.encode_utf16().collect();
        let len = units.len();

        let mut out_units: Vec<u16> = Vec::with_capacity(len);
        let mut char_starts: Vec<usize> = Vec::with_capacity(len);
        let mut char_ends: Vec<usize> = Vec::with_capacity(len);

        let mut i = 0usize;
        let mut pending_space = false;
        let mut pending_space_start = base_offset_u16;
        let mut pending_space_end = base_offset_u16;
        let mut consecutive_newlines = 0usize;

        while i < len {
            let code = units[i];
            let orig_start = base_offset_u16 + i;

            // Line endings: \r\n, \r, \n
            if code == 0x0D || code == 0x0A {
                let orig_end = if code == 0x0D && i + 1 < len && units[i + 1] == 0x0A {
                    orig_start + 2
                } else {
                    orig_start + 1
                };
                i += orig_end - orig_start;
                pending_space = false;

                if collapse_newlines {
                    if !out_units.is_empty() {
                        pending_space_start = orig_start;
                        pending_space_end = orig_end;
                        pending_space = true;
                    }
                    continue;
                }

                if out_units.is_empty() {
                    continue;
                }
                consecutive_newlines += 1;
                if consecutive_newlines <= 2 {
                    out_units.push(0x0A);
                    char_starts.push(orig_start);
                    char_ends.push(orig_end);
                }
                continue;
            }

            // Horizontal whitespace & Unicode compatibility spaces
            if is_horizontal_space(code) {
                if !pending_space {
                    pending_space_start = orig_start;
                }
                pending_space_end = orig_start + 1;
                pending_space = true;
                i += 1;
                continue;
            }

            // Strip BOM and invisible control artifacts (preserving ZWNJ 0x200C and ZWJ 0x200D).
            if is_ignorable_invisible(code) {
                i += 1;
                continue;
            }

            // Printable / meaningful code unit
            if pending_space {
                if !out_units.is_empty() && *out_units.last().unwrap() != 0x0A {
                    out_units.push(0x20);
                    char_starts.push(pending_space_start);
                    char_ends.push(pending_space_end);
                }
                pending_space = false;
            }

            consecutive_newlines = 0;
            out_units.push(code);
            char_starts.push(orig_start);
            char_ends.push(orig_start + 1);
            i += 1;
        }

        // Trim trailing newlines/spaces cleanly.
        while let Some(&last) = out_units.last() {
            if last == 0x0A || last == 0x20 {
                out_units.pop();
                char_starts.pop();
                char_ends.pop();
            } else {
                break;
            }
        }

        if out_units.is_empty() {
            return NormalizedText {
                text: String::new(),
                original_offsets: vec![base_offset_u16],
                utf16_len: 0,
            };
        }

        let u16_len = out_units.len();
        let mut offsets = Vec::with_capacity(u16_len + 1);
        offsets.extend_from_slice(&char_starts);
        offsets.push(*char_ends.last().unwrap());

        let text = String::from_utf16_lossy(&out_units);
        NormalizedText {
            text,
            original_offsets: offsets,
            utf16_len: u16_len,
        }
    }
}

#[inline]
fn is_horizontal_space(code: u16) -> bool {
    code == 0x20
        || code == 0x09
        || code == 0x0B
        || code == 0x0C
        || code == 0xA0
        || code == 0x1680
        || (0x2000..=0x200A).contains(&code)
        || code == 0x202F
        || code == 0x205F
        || code == 0x3000
}

#[inline]
fn is_ignorable_invisible(code: u16) -> bool {
    if code == 0xFEFF || code == 0x200B || code == 0x2060 || code == 0x00AD {
        return true;
    }
    code < 0x20 && code != 0x0A && code != 0x0D && code != 0x09
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn preserves_zwnj_zwj_and_maps_utf16_offsets_across_crlf_and_emoji() {
        let input = "\u{FEFF}  می\u{200C}خواهم   😀\r\n\r\n\r\nبعدی\u{200D}  ";
        let norm = TextNormalizer.normalize(input, 10, false);
        assert_eq!(norm.text, "می\u{200C}خواهم 😀\n\nبعدی\u{200D}");
        assert_eq!(norm.utf16_len, norm.text.encode_utf16().count());
        let (start, end) = norm.map_range_to_original(0, norm.utf16_len);
        assert_eq!(start, 13); // base 10 + BOM(1) + 2 spaces
        assert!(end > start);
    }
}
