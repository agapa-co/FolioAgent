//! Runtime-dispatched SIMD vector kernels (`AVX2` / `NEON`), off-heap `memmap2`
//! `.fvec` vector store with pre-filter bitsets, native transformer tokenizer (WordPiece,
//! SentencePiece Unigram Viterbi, BPE), attention-mask pooling, RRF ranking, and UTF-16
//! `aho-corasick` `ExcerptBuilder`.

pub mod excerpt;
pub mod pooling;
pub mod ranking;
pub mod simd;
pub mod tokenizer;
pub mod vector_store;

pub use excerpt::{build_excerpt, find_match_spans, ExcerptResultDto, HighlightSpanDto};
pub use pooling::{pool_and_normalize, PoolingMode};
pub use ranking::{fuse_rrf, suppress_near_duplicates, RankedItem, RrfInput};
pub use simd::{dot_f32, dot_i8, l2_normalize_in_place, quantize_int8};
pub use tokenizer::{EncodedBatchDto, NativeTokenizer};
pub use vector_store::{
    VectorEntryInput, VectorQuantKind, VectorSearchHit, VectorSearchRequest, VectorStore,
};
