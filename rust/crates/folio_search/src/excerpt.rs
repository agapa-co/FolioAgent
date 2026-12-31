use aho_corasick::AhoCorasickBuilder;
use folio_core::Utf16OffsetMapper;
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct HighlightSpanDto {
    pub start: usize,
    pub end: usize,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ExcerptResultDto {
    pub excerpt: String,
    pub spans: Vec<HighlightSpanDto>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub first_match_offset: Option<usize>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub first_match_length: Option<usize>,
}

/// Finds all non-overlapping case-insensitive matches of `needles` in `text`, returning exact
/// **UTF-16 code-unit** [`HighlightSpanDto`] ranges.
pub fn find_match_spans(text: &str, needles: &[String]) -> Vec<HighlightSpanDto> {
    if text.is_empty() || needles.is_empty() {
        return Vec::new();
    }

    let cleaned: Vec<String> = needles
        .iter()
        .map(|s| s.trim().to_lowercase())
        .filter(|s| !s.is_empty())
        .collect();
    if cleaned.is_empty() {
        return Vec::new();
    }

    let lower_text = text.to_lowercase();
    let mapper = Utf16OffsetMapper::new(&lower_text);

    let Ok(ac) = AhoCorasickBuilder::new().build(&cleaned) else {
        return Vec::new();
    };

    let mut raw: Vec<HighlightSpanDto> = Vec::new();
    for m in ac.find_overlapping_iter(&lower_text) {
        let (start, end) = mapper.byte_range_to_utf16(m.start(), m.end());
        if end > start {
            raw.push(HighlightSpanDto { start, end });
        }
    }

    if raw.is_empty() {
        return Vec::new();
    }
    raw.sort_by(|a, b| a.start.cmp(&b.start).then_with(|| b.end.cmp(&a.end)));

    let mut merged = vec![raw[0].clone()];
    for next in raw.into_iter().skip(1) {
        let prev = merged.last_mut().unwrap();
        if next.start <= prev.end {
            if next.end > prev.end {
                prev.end = next.end;
            }
        } else {
            merged.push(next);
        }
    }
    merged
}

/// Builds a readable single-line excerpt centered around the first match with word-boundary
/// snapping and exact **UTF-16** highlight spans matching Dart `ExcerptBuilder` 1:1.
pub fn build_excerpt(text: &str, needles: &[String], max_chars: usize) -> ExcerptResultDto {
    if text.is_empty() {
        return ExcerptResultDto {
            excerpt: String::new(),
            spans: Vec::new(),
            first_match_offset: None,
            first_match_length: None,
        };
    }

    let mapper = Utf16OffsetMapper::new(text);
    let text_u16_len = mapper.utf16_len();
    let spans = find_match_spans(text, needles);
    let first_match = spans.first().cloned();

    let mut window_start = 0usize;
    let mut window_end = text_u16_len;

    if text_u16_len > max_chars && max_chars > 0 {
        if let Some(ref fm) = first_match {
            let lead = max_chars / 3;
            window_start = fm.start.saturating_sub(lead).min(text_u16_len);
            window_end = (window_start + max_chars).min(text_u16_len);
            if window_end == text_u16_len {
                window_start = window_end.saturating_sub(max_chars);
            }
        } else {
            window_end = max_chars.min(text_u16_len);
        }

        if window_start > 0 {
            let start_b = mapper.utf16_to_byte(window_start);
            if let Some(rel) = text[start_b..].find(char::is_whitespace) {
                let space_u16 = mapper.byte_to_utf16(start_b + rel);
                if space_u16 < window_start + 24
                    && first_match.as_ref().is_none_or(|fm| space_u16 < fm.start)
                {
                    window_start = space_u16 + 1;
                }
            }
        }
        if window_end < text_u16_len {
            let end_b = mapper.utf16_to_byte(window_end);
            if let Some(rel) = text[..end_b].rfind(char::is_whitespace) {
                let space_u16 = mapper.byte_to_utf16(rel);
                if space_u16 > window_end.saturating_sub(24)
                    && space_u16 > window_start + 20
                    && first_match.as_ref().is_none_or(|fm| space_u16 >= fm.end)
                {
                    window_end = space_u16;
                }
            }
        }
    }

    let b_start = mapper.utf16_to_byte(window_start);
    let b_end = mapper.utf16_to_byte(window_end);
    let raw_slice = &text[b_start..b_end];

    let mut compacted = String::with_capacity(raw_slice.len() + 6);
    if window_start > 0 {
        compacted.push('…');
    }
    let mut prev_ws = false;
    for ch in raw_slice.chars() {
        if ch.is_whitespace() {
            if !prev_ws {
                compacted.push(' ');
                prev_ws = true;
            }
        } else {
            compacted.push(ch);
            prev_ws = false;
        }
    }
    if window_end < text_u16_len {
        compacted.push('…');
    }

    let excerpt_spans = find_match_spans(&compacted, needles);

    ExcerptResultDto {
        excerpt: compacted,
        spans: excerpt_spans,
        first_match_offset: first_match.as_ref().map(|m| m.start),
        first_match_length: first_match.as_ref().map(|m| m.end - m.start),
    }
}
