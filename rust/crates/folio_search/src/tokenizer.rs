use std::collections::HashMap;

use folio_core::FolioError;
use serde::{Deserialize, Serialize};
use serde_json::Value;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TokenizerKind {
    WordPiece,
    Unigram,
    Bpe,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct EncodedBatchDto {
    pub batch_size: usize,
    pub sequence_length: usize,
    pub input_ids: Vec<i64>,
    pub attention_mask: Vec<i64>,
    pub token_type_ids: Vec<i64>,
}

/// Fast native HuggingFace `tokenizer.json` / `vocab.txt` tokenizer supporting WordPiece
/// (BERT/MiniLM/BGE), SentencePiece Unigram Viterbi (Multilingual E5 / XLM-RoBERTa), and BPE
/// with exact parity to Dart `OnnxTokenizer`.
pub struct NativeTokenizer {
    kind: TokenizerKind,
    vocab: HashMap<String, i64>,
    unigram_scores: HashMap<String, f64>,
    bpe_merge_ranks: HashMap<(String, String), usize>,
    max_piece_chars: usize,
    cls_token_id: i64,
    sep_token_id: i64,
    pad_token_id: i64,
    unk_token_id: i64,
    double_separator_pairs: bool,
    continuing_prefix: String,
    metaspace_char: char,
    lowercase: bool,
    use_metaspace: bool,
    max_input_chars_per_word: usize,
}

impl NativeTokenizer {
    pub fn from_tokenizer_json(raw_json: &str) -> Result<Self, FolioError> {
        let decoded: Value =
            serde_json::from_str(raw_json).map_err(|e| FolioError::ModelCompatibility {
                message: format!("Tokenizer JSON is malformed: {e}"),
                model_id: None,
                architecture: None,
            })?;

        let model = decoded
            .get("model")
            .and_then(Value::as_object)
            .ok_or_else(|| FolioError::ModelCompatibility {
                message: "Tokenizer JSON is missing the required \"model\" section.".into(),
                model_id: None,
                architecture: None,
            })?;

        let model_type = model
            .get("type")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_ascii_lowercase();

        let lowercase = json_contains_bool_flag(decoded.get("normalizer"), "lowercase");
        let use_metaspace = json_has_type(decoded.get("pre_tokenizer"), "Metaspace");
        let metaspace_char =
            extract_metaspace_char(decoded.get("pre_tokenizer")).unwrap_or('\u{2581}');

        let mut vocab: HashMap<String, i64> = HashMap::new();
        let mut unigram_scores: HashMap<String, f64> = HashMap::new();
        let mut bpe_merge_ranks: HashMap<(String, String), usize> = HashMap::new();
        let mut max_piece_chars = 1usize;
        let mut continuing_prefix = "##".to_string();
        let mut max_word_chars = 100usize;
        let mut explicit_unk_id: Option<i64> = None;

        let kind = if model_type == "unigram"
            || (model_type.is_empty() && model.get("vocab").is_some_and(Value::is_array))
        {
            let arr = model
                .get("vocab")
                .and_then(Value::as_array)
                .ok_or_else(|| FolioError::ModelCompatibility {
                    message: "Unigram tokenizer missing vocabulary array.".into(),
                    model_id: None,
                    architecture: None,
                })?;
            explicit_unk_id = model.get("unk_id").and_then(Value::as_i64);
            for (i, entry) in arr.iter().enumerate() {
                if let Some(pair) = entry.as_array() {
                    if let Some(piece) = pair.first().and_then(Value::as_str) {
                        let score = pair.get(1).and_then(Value::as_f64).unwrap_or(-10.0);
                        max_piece_chars = max_piece_chars.max(piece.chars().count());
                        vocab.insert(piece.to_string(), i as i64);
                        unigram_scores.insert(piece.to_string(), score);
                    }
                }
            }
            TokenizerKind::Unigram
        } else if model_type == "bpe" || model.contains_key("merges") {
            let map = model
                .get("vocab")
                .and_then(Value::as_object)
                .ok_or_else(|| FolioError::ModelCompatibility {
                    message: "BPE tokenizer missing vocabulary map.".into(),
                    model_id: None,
                    architecture: None,
                })?;
            for (piece, id_val) in map {
                if let Some(id) = id_val.as_i64() {
                    max_piece_chars = max_piece_chars.max(piece.chars().count());
                    vocab.insert(piece.clone(), id);
                }
            }
            if let Some(merges) = model.get("merges").and_then(Value::as_array) {
                for (rank, merge) in merges.iter().enumerate() {
                    if let Some(s) = merge.as_str() {
                        if let Some((a, b)) = s.split_once(' ') {
                            bpe_merge_ranks.insert((a.to_string(), b.to_string()), rank);
                        }
                    } else if let Some(pair) = merge.as_array() {
                        if let (Some(a), Some(b)) = (
                            pair.first().and_then(Value::as_str),
                            pair.get(1).and_then(Value::as_str),
                        ) {
                            bpe_merge_ranks.insert((a.to_string(), b.to_string()), rank);
                        }
                    }
                }
            }
            TokenizerKind::Bpe
        } else {
            let map = model
                .get("vocab")
                .and_then(Value::as_object)
                .ok_or_else(|| FolioError::ModelCompatibility {
                    message: "WordPiece tokenizer missing vocabulary map.".into(),
                    model_id: None,
                    architecture: None,
                })?;
            for (piece, id_val) in map {
                if let Some(id) = id_val.as_i64() {
                    max_piece_chars = max_piece_chars.max(piece.chars().count());
                    vocab.insert(piece.clone(), id);
                }
            }
            if let Some(pref) = model
                .get("continuing_subword_prefix")
                .and_then(Value::as_str)
            {
                continuing_prefix = pref.to_string();
            }
            if let Some(max_c) = model
                .get("max_input_chars_per_word")
                .and_then(Value::as_u64)
            {
                max_word_chars = max_c as usize;
            }
            TokenizerKind::WordPiece
        };

        // Register added_tokens so special tokens like <s>, </s>, <pad>, [CLS], [SEP] resolve.
        if let Some(added) = decoded.get("added_tokens").and_then(Value::as_array) {
            for tok in added {
                if let (Some(content), Some(id)) = (
                    tok.get("content").and_then(Value::as_str),
                    tok.get("id").and_then(Value::as_i64),
                ) {
                    vocab.entry(content.to_string()).or_insert(id);
                }
            }
        }

        let lookup_any = |candidates: &[&str], fallback: i64| -> i64 {
            for c in candidates {
                if let Some(&id) = vocab.get(*c) {
                    return id;
                }
            }
            fallback
        };

        let is_xlm_like = vocab.contains_key("<s>") && vocab.contains_key("</s>");
        let cls_token_id = lookup_any(&["[CLS]", "<s>"], 0);
        let sep_token_id = lookup_any(&["[SEP]", "</s>"], 2);
        let pad_token_id = lookup_any(&["[PAD]", "<pad>"], if is_xlm_like { 1 } else { 0 });
        let unk_token_id = explicit_unk_id.unwrap_or_else(|| lookup_any(&["[UNK]", "<unk>"], 3));

        Ok(Self {
            kind,
            vocab,
            unigram_scores,
            bpe_merge_ranks,
            max_piece_chars,
            cls_token_id,
            sep_token_id,
            pad_token_id,
            unk_token_id,
            double_separator_pairs: is_xlm_like,
            continuing_prefix,
            metaspace_char,
            lowercase,
            use_metaspace: use_metaspace || kind == TokenizerKind::Unigram,
            max_input_chars_per_word: max_word_chars,
        })
    }

    pub fn vocab_size(&self) -> usize {
        self.vocab.len()
    }

    pub fn encode_batch(&self, texts: &[String], max_length: usize) -> EncodedBatchDto {
        let max_len = max_length.max(2);
        let mut seqs: Vec<Vec<i64>> = Vec::with_capacity(texts.len());
        let mut longest = 0usize;

        for text in texts {
            let mut tokens = self.tokenize_text(text);
            let max_content = max_len.saturating_sub(2);
            if tokens.len() > max_content {
                tokens.truncate(max_content);
            }
            let mut full = Vec::with_capacity(tokens.len() + 2);
            full.push(self.cls_token_id);
            full.extend_from_slice(&tokens);
            full.push(self.sep_token_id);
            longest = longest.max(full.len());
            seqs.push(full);
        }

        let batch_size = seqs.len();
        let seq_len = longest.max(1);
        let total = batch_size * seq_len;
        let mut input_ids = vec![self.pad_token_id; total];
        let mut attention_mask = vec![0i64; total];
        let token_type_ids = vec![0i64; total];

        for (b, seq) in seqs.iter().enumerate() {
            let base = b * seq_len;
            for (i, &id) in seq.iter().enumerate() {
                input_ids[base + i] = id;
                attention_mask[base + i] = 1;
            }
        }

        EncodedBatchDto {
            batch_size,
            sequence_length: seq_len,
            input_ids,
            attention_mask,
            token_type_ids,
        }
    }

    pub fn encode_pair_batch(
        &self,
        pairs: &[(String, String)],
        max_length: usize,
    ) -> EncodedBatchDto {
        let max_len = max_length.max(4);
        let special_count = if self.double_separator_pairs { 4 } else { 3 };
        let budget = max_len.saturating_sub(special_count);

        let mut seqs: Vec<(Vec<i64>, Vec<i64>)> = Vec::with_capacity(pairs.len());
        let mut longest = 0usize;

        for (a, b) in pairs {
            let mut ta = self.tokenize_text(a);
            let mut tb = self.tokenize_text(b);

            // Longest-first truncation matching HuggingFace & Dart `OnnxTokenizer`.
            while ta.len() + tb.len() > budget {
                if ta.len() >= tb.len() {
                    ta.pop();
                } else {
                    tb.pop();
                }
            }

            let mut ids = Vec::with_capacity(ta.len() + tb.len() + special_count);
            let mut types = Vec::with_capacity(ids.capacity());
            ids.push(self.cls_token_id);
            types.push(0);
            for &id in &ta {
                ids.push(id);
                types.push(0);
            }
            ids.push(self.sep_token_id);
            types.push(0);
            if self.double_separator_pairs {
                ids.push(self.sep_token_id);
                types.push(0);
            }
            for &id in &tb {
                ids.push(id);
                types.push(if self.double_separator_pairs { 0 } else { 1 });
            }
            ids.push(self.sep_token_id);
            types.push(if self.double_separator_pairs { 0 } else { 1 });

            longest = longest.max(ids.len());
            seqs.push((ids, types));
        }

        let batch_size = seqs.len();
        let seq_len = longest.max(1);
        let total = batch_size * seq_len;
        let mut input_ids = vec![self.pad_token_id; total];
        let mut attention_mask = vec![0i64; total];
        let mut token_type_ids = vec![0i64; total];

        for (b, (ids, types)) in seqs.iter().enumerate() {
            let base = b * seq_len;
            for i in 0..ids.len() {
                input_ids[base + i] = ids[i];
                attention_mask[base + i] = 1;
                token_type_ids[base + i] = types[i];
            }
        }

        EncodedBatchDto {
            batch_size,
            sequence_length: seq_len,
            input_ids,
            attention_mask,
            token_type_ids,
        }
    }

    fn tokenize_text(&self, raw: &str) -> Vec<i64> {
        let trimmed = raw.trim();
        if trimmed.is_empty() {
            return Vec::new();
        }
        let text = if self.lowercase {
            trimmed.to_lowercase()
        } else {
            trimmed.to_string()
        };

        match self.kind {
            TokenizerKind::WordPiece => self.tokenize_wordpiece(&text),
            TokenizerKind::Unigram => self.tokenize_unigram(&text),
            TokenizerKind::Bpe => self.tokenize_bpe(&text),
        }
    }

    fn tokenize_wordpiece(&self, text: &str) -> Vec<i64> {
        let mut ids = Vec::new();
        for token in split_basic_tokens(text) {
            if token.chars().count() > self.max_input_chars_per_word {
                ids.push(self.unk_token_id);
                continue;
            }
            let chars: Vec<char> = token.chars().collect();
            let mut start = 0usize;
            let mut sub_ids = Vec::new();
            let mut is_bad = false;

            while start < chars.len() {
                let mut end = chars.len();
                let mut found: Option<i64> = None;
                while start < end {
                    let piece: String = if start > 0 {
                        let mut s = self.continuing_prefix.clone();
                        s.extend(&chars[start..end]);
                        s
                    } else {
                        chars[start..end].iter().collect()
                    };
                    if let Some(&id) = self.vocab.get(&piece) {
                        found = Some(id);
                        break;
                    }
                    end -= 1;
                }
                if let Some(id) = found {
                    sub_ids.push(id);
                    start = end;
                } else {
                    is_bad = true;
                    break;
                }
            }
            if is_bad {
                ids.push(self.unk_token_id);
            } else {
                ids.extend(sub_ids);
            }
        }
        ids
    }

    fn tokenize_unigram(&self, text: &str) -> Vec<i64> {
        let mut normalized = String::with_capacity(text.len() + 8);
        let mut prev_space = true;
        for ch in text.chars() {
            if ch.is_whitespace() {
                prev_space = true;
            } else {
                if prev_space && self.use_metaspace {
                    normalized.push(self.metaspace_char);
                }
                normalized.push(ch);
                prev_space = false;
            }
        }

        let chars: Vec<char> = normalized.chars().collect();
        let n = chars.len();
        if n == 0 {
            return Vec::new();
        }

        // Exact Viterbi DP segmentation.
        let mut best_score = vec![f64::NEG_INFINITY; n + 1];
        let mut best_prev = vec![0usize; n + 1];
        let mut best_id = vec![self.unk_token_id; n + 1];
        best_score[0] = 0.0;

        for i in 0..n {
            if !best_score[i].is_finite() {
                continue;
            }
            let max_end = (i + self.max_piece_chars).min(n);
            let mut matched_any = false;
            let mut piece = String::new();
            for j in (i + 1)..=max_end {
                piece.push(chars[j - 1]);
                if let (Some(&id), Some(&sc)) =
                    (self.vocab.get(&piece), self.unigram_scores.get(&piece))
                {
                    matched_any = true;
                    let candidate = best_score[i] + sc;
                    if candidate > best_score[j] {
                        best_score[j] = candidate;
                        best_prev[j] = i;
                        best_id[j] = id;
                    }
                }
            }
            if !matched_any {
                let candidate = best_score[i] - 100.0;
                if candidate > best_score[i + 1] {
                    best_score[i + 1] = candidate;
                    best_prev[i + 1] = i;
                    best_id[i + 1] = self.unk_token_id;
                }
            }
        }

        let mut ids = Vec::new();
        let mut pos = n;
        while pos > 0 {
            ids.push(best_id[pos]);
            pos = best_prev[pos];
        }
        ids.reverse();
        ids
    }

    fn tokenize_bpe(&self, text: &str) -> Vec<i64> {
        let mut ids = Vec::new();
        for (word_idx, raw_word) in text.split_whitespace().enumerate() {
            let word = if self.use_metaspace {
                format!("{}{raw_word}", self.metaspace_char)
            } else if word_idx > 0 && self.vocab.contains_key(&format!("Ġ{raw_word}")) {
                format!("Ġ{raw_word}")
            } else {
                raw_word.to_string()
            };

            let mut syms: Vec<String> = word.chars().map(|c| c.to_string()).collect();
            while syms.len() >= 2 {
                let mut best_rank = usize::MAX;
                let mut best_idx = None;
                for i in 0..(syms.len() - 1) {
                    if let Some(&rank) = self
                        .bpe_merge_ranks
                        .get(&(syms[i].clone(), syms[i + 1].clone()))
                    {
                        if rank < best_rank {
                            best_rank = rank;
                            best_idx = Some(i);
                        }
                    }
                }
                let Some(idx) = best_idx else {
                    break;
                };
                let merged = format!("{}{}", syms[idx], syms[idx + 1]);
                syms[idx] = merged;
                syms.remove(idx + 1);
            }
            for s in syms {
                ids.push(*self.vocab.get(&s).unwrap_or(&self.unk_token_id));
            }
        }
        ids
    }
}

fn split_basic_tokens(text: &str) -> Vec<String> {
    let mut out = Vec::new();
    let mut buf = String::new();
    for ch in text.chars() {
        if ch.is_whitespace() {
            if !buf.is_empty() {
                out.push(std::mem::take(&mut buf));
            }
        } else if ch.is_ascii_punctuation() {
            if !buf.is_empty() {
                out.push(std::mem::take(&mut buf));
            }
            out.push(ch.to_string());
        } else {
            buf.push(ch);
        }
    }
    if !buf.is_empty() {
        out.push(buf);
    }
    out
}

fn json_contains_bool_flag(val: Option<&Value>, key: &str) -> bool {
    let Some(v) = val else {
        return false;
    };
    if let Some(obj) = v.as_object() {
        if obj.get(key).and_then(Value::as_bool) == Some(true) {
            return true;
        }
        for child in obj.values() {
            if json_contains_bool_flag(Some(child), key) {
                return true;
            }
        }
    } else if let Some(arr) = v.as_array() {
        for child in arr {
            if json_contains_bool_flag(Some(child), key) {
                return true;
            }
        }
    }
    false
}

fn json_has_type(val: Option<&Value>, target: &str) -> bool {
    let Some(v) = val else {
        return false;
    };
    if let Some(obj) = v.as_object() {
        if obj.get("type").and_then(Value::as_str) == Some(target) {
            return true;
        }
        for child in obj.values() {
            if json_has_type(Some(child), target) {
                return true;
            }
        }
    } else if let Some(arr) = v.as_array() {
        for child in arr {
            if json_has_type(Some(child), target) {
                return true;
            }
        }
    }
    false
}

fn extract_metaspace_char(val: Option<&Value>) -> Option<char> {
    let v = val?;
    if let Some(obj) = v.as_object() {
        if obj.get("type").and_then(Value::as_str) == Some("Metaspace") {
            if let Some(rep) = obj.get("replacement").and_then(Value::as_str) {
                return rep.chars().next();
            }
        }
        for child in obj.values() {
            if let Some(c) = extract_metaspace_char(Some(child)) {
                return Some(c);
            }
        }
    } else if let Some(arr) = v.as_array() {
        for child in arr {
            if let Some(c) = extract_metaspace_char(Some(child)) {
                return Some(c);
            }
        }
    }
    None
}
