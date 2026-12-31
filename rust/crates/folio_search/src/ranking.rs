use std::collections::HashMap;

use ahash::AHashSet;
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct RrfInput {
    pub id: String,
    pub rank: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct RankedItem {
    pub id: String,
    pub score: f64,
}

/// Weighted Reciprocal Rank Fusion (RRF) combining keyword and semantic ranked lists.
pub fn fuse_rrf(
    keyword_hits: &[RrfInput],
    semantic_hits: &[RrfInput],
    keyword_weight: f64,
    semantic_weight: f64,
    rrf_k: f64,
) -> Vec<RankedItem> {
    let k = rrf_k.max(1.0);
    let mut scores: HashMap<&str, f64> =
        HashMap::with_capacity(keyword_hits.len() + semantic_hits.len());

    for item in keyword_hits {
        let contrib = keyword_weight / (k + (item.rank as f64) + 1.0);
        *scores.entry(item.id.as_str()).or_insert(0.0) += contrib;
    }
    for item in semantic_hits {
        let contrib = semantic_weight / (k + (item.rank as f64) + 1.0);
        *scores.entry(item.id.as_str()).or_insert(0.0) += contrib;
    }

    let mut out: Vec<RankedItem> = scores
        .into_iter()
        .map(|(id, score)| RankedItem {
            id: id.to_string(),
            score,
        })
        .collect();
    out.sort_by(|a, b| b.score.total_cmp(&a.score).then_with(|| a.id.cmp(&b.id)));
    out
}

/// Suppresses near-duplicate passages using fast token-hash Jaccard similarity,
/// preserving the highest-ranked occurrence of each near-identical passage.
pub fn suppress_near_duplicates(texts: &[String], jaccard_threshold: f64) -> Vec<usize> {
    let mut kept_indices: Vec<usize> = Vec::with_capacity(texts.len());
    let mut kept_sets: Vec<AHashSet<u64>> = Vec::with_capacity(texts.len());

    for (idx, text) in texts.iter().enumerate() {
        let tokens = token_hash_set(text);
        if tokens.is_empty() {
            kept_indices.push(idx);
            kept_sets.push(tokens);
            continue;
        }
        let is_dup = kept_sets
            .iter()
            .any(|prev| jaccard(&tokens, prev) >= jaccard_threshold);
        if !is_dup {
            kept_indices.push(idx);
            kept_sets.push(tokens);
        }
    }
    kept_indices
}

fn token_hash_set(text: &str) -> AHashSet<u64> {
    use std::hash::{Hash, Hasher};
    let mut set = AHashSet::new();
    for raw in text.split(|c: char| !c.is_alphanumeric() && c != '\u{200C}' && c != '\u{200D}') {
        if raw.len() < 2 {
            continue;
        }
        let lower = raw.to_lowercase();
        let mut h = ahash::AHasher::default();
        lower.hash(&mut h);
        set.insert(h.finish());
    }
    set
}

fn jaccard(a: &AHashSet<u64>, b: &AHashSet<u64>) -> f64 {
    if a.is_empty() || b.is_empty() {
        return 0.0;
    }
    let (small, large) = if a.len() <= b.len() { (a, b) } else { (b, a) };
    let inter = small.iter().filter(|k| large.contains(*k)).count();
    let union = a.len() + b.len() - inter;
    if union == 0 {
        0.0
    } else {
        (inter as f64) / (union as f64)
    }
}
