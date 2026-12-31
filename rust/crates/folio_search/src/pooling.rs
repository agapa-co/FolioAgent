use folio_core::FolioError;
use serde::{Deserialize, Serialize};

use crate::simd::l2_normalize_in_place;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PoolingMode {
    Mean,
    Cls,
    Pooled2d,
}

impl PoolingMode {
    pub fn from_u32(v: u32) -> Self {
        match v {
            0 => Self::Mean,
            1 => Self::Cls,
            2 => Self::Pooled2d,
            _ => Self::Mean,
        }
    }
}

/// Performs attention-mask weighted Mean pooling, CLS extraction, or 2D pass-through followed
/// by L2 normalization for a full transformer batch in one zero-allocation pass.
pub fn pool_and_normalize(
    hidden: &[f32],
    attention_mask: &[i64],
    batch_size: usize,
    seq_len: usize,
    hidden_size: usize,
    mode: PoolingMode,
) -> Result<Vec<f32>, FolioError> {
    if batch_size == 0 || hidden_size == 0 {
        return Ok(Vec::new());
    }

    let mut out = vec![0.0f32; batch_size * hidden_size];

    match mode {
        PoolingMode::Pooled2d => {
            if hidden.len() < batch_size * hidden_size {
                return Err(FolioError::invalid_arg(
                    "Pooled2D tensor smaller than batch*hidden",
                ));
            }
            for b in 0..batch_size {
                let src = &hidden[b * hidden_size..(b + 1) * hidden_size];
                let dst = &mut out[b * hidden_size..(b + 1) * hidden_size];
                dst.copy_from_slice(src);
                l2_normalize_in_place(dst);
            }
        }
        PoolingMode::Cls => {
            if seq_len == 0 || hidden.len() < batch_size * seq_len * hidden_size {
                return Err(FolioError::invalid_arg(
                    "3D hidden tensor smaller than batch*seq*hidden",
                ));
            }
            for b in 0..batch_size {
                let offset = b * seq_len * hidden_size;
                let dst = &mut out[b * hidden_size..(b + 1) * hidden_size];
                dst.copy_from_slice(&hidden[offset..offset + hidden_size]);
                l2_normalize_in_place(dst);
            }
        }
        PoolingMode::Mean => {
            if seq_len == 0
                || hidden.len() < batch_size * seq_len * hidden_size
                || attention_mask.len() < batch_size * seq_len
            {
                return Err(FolioError::invalid_arg(
                    "Mean pooling inputs smaller than batch*seq*hidden / batch*seq",
                ));
            }
            for b in 0..batch_size {
                let dst = &mut out[b * hidden_size..(b + 1) * hidden_size];
                let mut weight_sum = 0.0f32;
                for s in 0..seq_len {
                    let mask = attention_mask[b * seq_len + s];
                    if mask <= 0 {
                        continue;
                    }
                    let w = mask as f32;
                    weight_sum += w;
                    let src_start = (b * seq_len + s) * hidden_size;
                    let src = &hidden[src_start..src_start + hidden_size];
                    for d in 0..hidden_size {
                        dst[d] += src[d] * w;
                    }
                }
                if weight_sum > 0.0 {
                    let inv = 1.0 / weight_sum;
                    for v in dst.iter_mut() {
                        *v *= inv;
                    }
                }
                l2_normalize_in_place(dst);
            }
        }
    }

    Ok(out)
}
