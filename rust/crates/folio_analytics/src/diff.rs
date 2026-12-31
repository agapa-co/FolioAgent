//! Uncapped two-level (paragraph + word) document diff engine using Myers diff (`similar`).

use std::collections::BTreeSet;
use std::sync::OnceLock;

use folio_extract::normalizer::TextNormalizer;
use regex::Regex;
use serde::{Deserialize, Serialize};
use similar::{capture_diff_slices, Algorithm, DiffOp as SimilarDiffOp};

static BLANK_LINE_RE: OnceLock<Regex> = OnceLock::new();
static WHITESPACE_RE: OnceLock<Regex> = OnceLock::new();
static WORD_TOKEN_RE: OnceLock<Regex> = OnceLock::new();
static TOKEN_OR_SPACE_RE: OnceLock<Regex> = OnceLock::new();

fn blank_line_re() -> &'static Regex {
    BLANK_LINE_RE.get_or_init(|| Regex::new(r"\n[ \t\f\v]*\n+").expect("valid blank line regex"))
}

fn whitespace_re() -> &'static Regex {
    WHITESPACE_RE.get_or_init(|| Regex::new(r"\s+").expect("valid whitespace regex"))
}

fn word_token_re() -> &'static Regex {
    WORD_TOKEN_RE.get_or_init(|| {
        Regex::new(r"[\p{L}\p{N}]+(?:[\u{2019}'\-][\p{L}\p{N}]+)*").expect("valid word token regex")
    })
}

fn token_or_space_re() -> &'static Regex {
    TOKEN_OR_SPACE_RE.get_or_init(|| {
        Regex::new(r"[\p{L}\p{N}]+(?:[\u{2019}'\-][\p{L}\p{N}]+)*|\s+|[^\s\p{L}\p{N}]+")
            .expect("valid token-or-space regex")
    })
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ChunkWire {
    pub text: String,
    #[serde(default)]
    pub page_number: Option<i32>,
    #[serde(default)]
    pub heading: Option<String>,
    #[serde(default)]
    pub start_offset: Option<i64>,
    #[serde(default)]
    pub end_offset: Option<i64>,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DiffRequest {
    pub chunks_a: Vec<ChunkWire>,
    pub chunks_b: Vec<ChunkWire>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct WordDiffSpanWire {
    pub op: &'static str,
    pub text: String,
}

#[derive(Debug, Clone, Serialize)]
#[serde(tag = "kind", rename_all = "camelCase")]
pub enum DiffSegmentWire {
    #[serde(rename = "unchanged", rename_all = "camelCase")]
    Unchanged {
        paragraph_count: usize,
        start_page_a: Option<i32>,
        end_page_a: Option<i32>,
        start_page_b: Option<i32>,
        end_page_b: Option<i32>,
        paragraphs: Vec<String>,
    },
    #[serde(rename = "hunk", rename_all = "camelCase")]
    Hunk {
        hunk_index: usize,
        page_a: Option<i32>,
        page_b: Option<i32>,
        heading: Option<String>,
        spans: Vec<WordDiffSpanWire>,
        text_a: String,
        text_b: String,
        added_words: usize,
        removed_words: usize,
    },
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ComputedDiffWire {
    pub similarity: f64,
    pub total_added_words: usize,
    pub total_removed_words: usize,
    pub total_unchanged_paragraphs: usize,
    pub word_count_a: usize,
    pub word_count_b: usize,
    pub segments: Vec<DiffSegmentWire>,
    pub changed_pages_a: Vec<i32>,
    pub changed_pages_b: Vec<i32>,
    pub truncated_for_performance: bool,
}

#[derive(Debug, Clone)]
struct AnchoredParagraph {
    text: String,
    normalized_key: String,
    page_number: Option<i32>,
    heading: Option<String>,
}

#[derive(Debug, Clone)]
struct LayoutToken {
    raw: String,
    norm: String,
    is_word: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum ParaOpKind {
    Equal,
    Delete,
    Insert,
}

struct ParaOp<'a> {
    op: ParaOpKind,
    para_a: Option<&'a AnchoredParagraph>,
    para_b: Option<&'a AnchoredParagraph>,
}

/// Counts words matching `DocumentDiffService.countWords`.
pub fn count_words(text: &str) -> usize {
    word_token_re().find_iter(text).count()
}

/// Normalizes line endings (`\r\n` and `\r` -> `\n`).
pub(crate) fn normalize_newlines(raw: &str) -> String {
    if !raw.contains('\r') {
        return raw.to_string();
    }
    raw.replace("\r\n", "\n").replace('\r', "\n")
}

/// Slices `s` skipping the first `utf16_skip` UTF-16 code units.
fn slice_after_utf16_units(s: &str, utf16_skip: usize) -> &str {
    if utf16_skip == 0 {
        return s;
    }
    let mut acc = 0usize;
    for (byte_idx, ch) in s.char_indices() {
        if acc >= utf16_skip {
            return &s[byte_idx..];
        }
        acc += ch.len_utf16();
    }
    ""
}

/// Returns the byte index in `s` that starts `max_chars` characters from the end.
fn suffix_start_byte_idx(s: &str, max_chars: usize) -> usize {
    let mut count = 0usize;
    for (byte_idx, _) in s.char_indices().rev() {
        count += 1;
        if count >= max_chars {
            return byte_idx;
        }
    }
    0
}

/// Returns the byte end index of the first `n` chars of `s`, or `None` if `s` has fewer than `n` chars.
fn prefix_end_byte_idx(s: &str, n: usize) -> Option<usize> {
    if n == 0 {
        return Some(0);
    }
    let mut count = 0usize;
    for (byte_idx, ch) in s.char_indices() {
        count += 1;
        if count == n {
            return Some(byte_idx + ch.len_utf8());
        }
    }
    None
}

/// Exact port of `DocumentDiffService._trimChunkOverlap` / `_trimChunkOverlapFast`.
pub(crate) fn trim_chunk_overlap<'a>(
    previous_text: &str,
    current_text: &'a str,
    previous_end_offset: Option<i64>,
    current_start_offset: Option<i64>,
) -> &'a str {
    if let (Some(prev_end), Some(curr_start)) = (previous_end_offset, current_start_offset) {
        if curr_start < prev_end {
            let overlap = (prev_end - curr_start) as usize;
            let curr_u16_len = current_text.encode_utf16().count();
            if overlap > 0 && overlap < curr_u16_len {
                return slice_after_utf16_units(current_text, overlap);
            }
            if overlap >= curr_u16_len {
                return "";
            }
        }
    }

    const MIN_OVERLAP: usize = 24;
    const MAX_CHECK: usize = 240;

    if let Some(anchor_end) = prefix_end_byte_idx(current_text, MIN_OVERLAP) {
        let anchor = &current_text[..anchor_end];
        let search_start = suffix_start_byte_idx(previous_text, MAX_CHECK);
        let mut cursor = search_start;
        while cursor <= previous_text.len() {
            let Some(rel) = previous_text[cursor..].find(anchor) else {
                break;
            };
            let pos = cursor + rel;
            let suffix = &previous_text[pos..];
            if suffix.len() <= current_text.len() && current_text.starts_with(suffix) {
                return &current_text[suffix.len()..];
            }
            // Advance by one char safely.
            let Some(ch) = previous_text[pos..].chars().next() else {
                break;
            };
            cursor = pos + ch.len_utf8();
        }
    }

    current_text
}

pub(crate) fn normalize_for_comparison(raw: &str) -> String {
    let norm = TextNormalizer.normalize(raw, 0, false).text;
    let collapsed = whitespace_re().replace_all(&norm, " ");
    collapsed.trim().to_lowercase()
}

fn reconstruct_paragraphs(chunks: &[ChunkWire]) -> Vec<AnchoredParagraph> {
    if chunks.is_empty() {
        return Vec::new();
    }

    let mut result = Vec::new();
    let mut prev_raw_text: Option<String> = None;
    let mut prev_end_offset: Option<i64> = None;

    for chunk in chunks {
        let raw = normalize_newlines(&chunk.text);
        if raw.trim().is_empty() {
            continue;
        }

        let trimmed_slice = if let Some(ref prev) = prev_raw_text {
            trim_chunk_overlap(prev, &raw, prev_end_offset, chunk.start_offset)
        } else {
            raw.as_str()
        };

        let text_owned = trimmed_slice.to_string();
        prev_raw_text = Some(raw);
        prev_end_offset = chunk.end_offset;

        if text_owned.trim().is_empty() {
            continue;
        }

        for part in blank_line_re().split(&text_owned) {
            let trimmed = part.trim();
            if trimmed.is_empty() {
                continue;
            }
            if trimmed.encode_utf16().count() > 900 {
                for sub in trimmed.split('\n') {
                    let sub_trimmed = sub.trim();
                    if sub_trimmed.is_empty() {
                        continue;
                    }
                    result.push(AnchoredParagraph {
                        text: sub_trimmed.to_string(),
                        normalized_key: normalize_for_comparison(sub_trimmed),
                        page_number: chunk.page_number,
                        heading: chunk.heading.clone(),
                    });
                }
            } else {
                result.push(AnchoredParagraph {
                    text: trimmed.to_string(),
                    normalized_key: normalize_for_comparison(trimmed),
                    page_number: chunk.page_number,
                    heading: chunk.heading.clone(),
                });
            }
        }
    }

    result
}

/// Computes an uncapped two-level (paragraph + word) diff using linear-space Myers diff.
pub fn compute_document_diff(req: &DiffRequest) -> ComputedDiffWire {
    let paras_a = reconstruct_paragraphs(&req.chunks_a);
    let paras_b = reconstruct_paragraphs(&req.chunks_b);

    let word_count_a: usize = paras_a.iter().map(|p| count_words(&p.text)).sum();
    let word_count_b: usize = paras_b.iter().map(|p| count_words(&p.text)).sum();

    if paras_a.is_empty() && paras_b.is_empty() {
        return ComputedDiffWire {
            similarity: 1.0,
            total_added_words: 0,
            total_removed_words: 0,
            total_unchanged_paragraphs: 0,
            word_count_a: 0,
            word_count_b: 0,
            segments: Vec::new(),
            changed_pages_a: Vec::new(),
            changed_pages_b: Vec::new(),
            truncated_for_performance: false,
        };
    }

    let keys_a: Vec<&str> = paras_a.iter().map(|p| p.normalized_key.as_str()).collect();
    let keys_b: Vec<&str> = paras_b.iter().map(|p| p.normalized_key.as_str()).collect();
    let raw_ops = capture_diff_slices(Algorithm::Myers, &keys_a, &keys_b);

    let mut para_ops: Vec<ParaOp<'_>> = Vec::with_capacity(paras_a.len().max(paras_b.len()));
    for op in raw_ops {
        match op {
            SimilarDiffOp::Equal {
                old_index,
                new_index,
                len,
            } => {
                for k in 0..len {
                    para_ops.push(ParaOp {
                        op: ParaOpKind::Equal,
                        para_a: Some(&paras_a[old_index + k]),
                        para_b: Some(&paras_b[new_index + k]),
                    });
                }
            }
            SimilarDiffOp::Delete {
                old_index, old_len, ..
            } => {
                for k in 0..old_len {
                    para_ops.push(ParaOp {
                        op: ParaOpKind::Delete,
                        para_a: Some(&paras_a[old_index + k]),
                        para_b: None,
                    });
                }
            }
            SimilarDiffOp::Insert {
                new_index, new_len, ..
            } => {
                for k in 0..new_len {
                    para_ops.push(ParaOp {
                        op: ParaOpKind::Insert,
                        para_a: None,
                        para_b: Some(&paras_b[new_index + k]),
                    });
                }
            }
            SimilarDiffOp::Replace {
                old_index,
                old_len,
                new_index,
                new_len,
            } => {
                for k in 0..old_len {
                    para_ops.push(ParaOp {
                        op: ParaOpKind::Delete,
                        para_a: Some(&paras_a[old_index + k]),
                        para_b: None,
                    });
                }
                for k in 0..new_len {
                    para_ops.push(ParaOp {
                        op: ParaOpKind::Insert,
                        para_a: None,
                        para_b: Some(&paras_b[new_index + k]),
                    });
                }
            }
        }
    }

    let mut segments = Vec::new();
    let mut changed_pages_a = BTreeSet::new();
    let mut changed_pages_b = BTreeSet::new();
    let mut total_added = 0usize;
    let mut total_removed = 0usize;
    let mut total_unchanged = 0usize;
    let mut hunk_index = 0usize;

    let mut i = 0usize;
    while i < para_ops.len() {
        if para_ops[i].op == ParaOpKind::Equal {
            let mut unchanged_texts = Vec::new();
            let mut start_page_a: Option<i32> = None;
            let mut end_page_a: Option<i32> = None;
            let mut start_page_b: Option<i32> = None;
            let mut end_page_b: Option<i32> = None;

            while i < para_ops.len() && para_ops[i].op == ParaOpKind::Equal {
                let a = para_ops[i].para_a.expect("equal op has para_a");
                let b = para_ops[i].para_b.expect("equal op has para_b");
                unchanged_texts.push(a.text.clone());
                if let Some(pa) = a.page_number {
                    start_page_a.get_or_insert(pa);
                    end_page_a = Some(pa);
                }
                if let Some(pb) = b.page_number {
                    start_page_b.get_or_insert(pb);
                    end_page_b = Some(pb);
                }
                total_unchanged += 1;
                i += 1;
            }

            segments.push(DiffSegmentWire::Unchanged {
                paragraph_count: unchanged_texts.len(),
                start_page_a,
                end_page_a,
                start_page_b,
                end_page_b,
                paragraphs: unchanged_texts,
            });
        } else {
            let mut deleted_paras: Vec<&AnchoredParagraph> = Vec::new();
            let mut inserted_paras: Vec<&AnchoredParagraph> = Vec::new();

            while i < para_ops.len() && para_ops[i].op != ParaOpKind::Equal {
                match para_ops[i].op {
                    ParaOpKind::Delete => {
                        if let Some(p) = para_ops[i].para_a {
                            deleted_paras.push(p);
                        }
                    }
                    ParaOpKind::Insert => {
                        if let Some(p) = para_ops[i].para_b {
                            inserted_paras.push(p);
                        }
                    }
                    ParaOpKind::Equal => unreachable!(),
                }
                i += 1;
            }

            let text_a = deleted_paras
                .iter()
                .map(|p| p.text.as_str())
                .collect::<Vec<_>>()
                .join("\n\n");
            let text_b = inserted_paras
                .iter()
                .map(|p| p.text.as_str())
                .collect::<Vec<_>>()
                .join("\n\n");

            let mut page_a: Option<i32> = None;
            for p in &deleted_paras {
                if let Some(pg) = p.page_number {
                    page_a.get_or_insert(pg);
                    changed_pages_a.insert(pg);
                }
            }
            let mut page_b: Option<i32> = None;
            for p in &inserted_paras {
                if let Some(pg) = p.page_number {
                    page_b.get_or_insert(pg);
                    changed_pages_b.insert(pg);
                }
            }

            let heading = deleted_paras
                .iter()
                .chain(inserted_paras.iter())
                .filter_map(|p| p.heading.as_deref())
                .find(|h| !h.is_empty())
                .map(ToString::to_string);

            let (spans, added_words, removed_words) = diff_words(&text_a, &text_b);
            total_added += added_words;
            total_removed += removed_words;

            segments.push(DiffSegmentWire::Hunk {
                hunk_index,
                page_a,
                page_b,
                heading,
                spans,
                text_a,
                text_b,
                added_words,
                removed_words,
            });
            hunk_index += 1;
        }
    }

    let total_words = word_count_a.max(word_count_b).max(1) as f64;
    let changed_words = total_added.max(total_removed) as f64;
    let similarity = (1.0 - (changed_words / total_words)).clamp(0.0, 1.0);

    ComputedDiffWire {
        similarity,
        total_added_words: total_added,
        total_removed_words: total_removed,
        total_unchanged_paragraphs: total_unchanged,
        word_count_a,
        word_count_b,
        segments,
        changed_pages_a: changed_pages_a.into_iter().collect(),
        changed_pages_b: changed_pages_b.into_iter().collect(),
        truncated_for_performance: false,
    }
}

fn tokenize_preserving_layout(text: &str) -> Vec<LayoutToken> {
    let mut tokens = Vec::new();
    for m in token_or_space_re().find_iter(text) {
        let raw = m.as_str();
        let is_space = raw.trim().is_empty();
        let is_word = !is_space && word_token_re().is_match(raw);
        let norm = if is_space {
            " ".to_string()
        } else {
            raw.to_lowercase()
        };
        tokens.push(LayoutToken {
            raw: raw.to_string(),
            norm,
            is_word,
        });
    }
    tokens
}

fn diff_words(text_a: &str, text_b: &str) -> (Vec<WordDiffSpanWire>, usize, usize) {
    if text_a.is_empty() && text_b.is_empty() {
        return (Vec::new(), 0, 0);
    }
    if text_a.is_empty() {
        return (
            vec![WordDiffSpanWire {
                op: "insert",
                text: text_b.to_string(),
            }],
            count_words(text_b),
            0,
        );
    }
    if text_b.is_empty() {
        return (
            vec![WordDiffSpanWire {
                op: "delete",
                text: text_a.to_string(),
            }],
            0,
            count_words(text_a),
        );
    }

    let tokens_a = tokenize_preserving_layout(text_a);
    let tokens_b = tokenize_preserving_layout(text_b);
    let norms_a: Vec<&str> = tokens_a.iter().map(|t| t.norm.as_str()).collect();
    let norms_b: Vec<&str> = tokens_b.iter().map(|t| t.norm.as_str()).collect();

    let ops = capture_diff_slices(Algorithm::Myers, &norms_a, &norms_b);

    let mut spans: Vec<WordDiffSpanWire> = Vec::new();
    let mut added = 0usize;
    let mut removed = 0usize;

    let mut push = |op: &'static str, token: &LayoutToken| {
        if op == "insert" && token.is_word {
            added += 1;
        } else if op == "delete" && token.is_word {
            removed += 1;
        }
        if let Some(last) = spans.last_mut() {
            if last.op == op {
                last.text.push_str(&token.raw);
                return;
            }
        }
        spans.push(WordDiffSpanWire {
            op,
            text: token.raw.clone(),
        });
    };

    for op in ops {
        match op {
            SimilarDiffOp::Equal { new_index, len, .. } => {
                for tok in &tokens_b[new_index..new_index + len] {
                    push("equal", tok);
                }
            }
            SimilarDiffOp::Delete {
                old_index, old_len, ..
            } => {
                for tok in &tokens_a[old_index..old_index + old_len] {
                    push("delete", tok);
                }
            }
            SimilarDiffOp::Insert {
                new_index, new_len, ..
            } => {
                for tok in &tokens_b[new_index..new_index + new_len] {
                    push("insert", tok);
                }
            }
            SimilarDiffOp::Replace {
                old_index,
                old_len,
                new_index,
                new_len,
            } => {
                for tok in &tokens_a[old_index..old_index + old_len] {
                    push("delete", tok);
                }
                for tok in &tokens_b[new_index..new_index + new_len] {
                    push("insert", tok);
                }
            }
        }
    }

    (spans, added, removed)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn uncapped_diff_handles_1000_paragraphs_without_truncation() {
        let mut chunks_a = Vec::with_capacity(1000);
        let mut chunks_b = Vec::with_capacity(1000);
        for i in 0..1000 {
            let p = format!(
                "Paragraph number {i} discussing offline architecture and deterministic storage."
            );
            chunks_a.push(ChunkWire {
                text: p.clone(),
                page_number: Some((i / 10) + 1),
                heading: None,
                start_offset: None,
                end_offset: None,
            });
            let p_b = if i == 500 {
                format!(
                    "Paragraph number {i} discussing Rust engine architecture and deterministic storage."
                )
            } else {
                p
            };
            chunks_b.push(ChunkWire {
                text: p_b,
                page_number: Some((i / 10) + 1),
                heading: None,
                start_offset: None,
                end_offset: None,
            });
        }

        let res = compute_document_diff(&DiffRequest { chunks_a, chunks_b });
        assert!(!res.truncated_for_performance);
        assert_eq!(res.total_unchanged_paragraphs, 999);
        assert_eq!(res.changed_pages_a, vec![51]);
        assert_eq!(res.changed_pages_b, vec![51]);
        assert_eq!(res.total_added_words, 2);
        assert_eq!(res.total_removed_words, 1);
    }
}
