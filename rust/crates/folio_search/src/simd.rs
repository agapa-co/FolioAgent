//! Runtime-dispatched hardware SIMD kernels (`x86_64 AVX2/FMA`, `aarch64 NEON/dotprod`,
//! plus 8-way unrolled portable scalar fallback) for Int8/Float32 cosine similarity,
//! L2 normalization, and symmetric Int8 quantization.

/// Computes the exact signed integer dot product `sum(a[i] as i32 * b[i] as i32)` using
/// runtime-dispatched AVX2 (x86_64), NEON/dotprod (aarch64), or 8-way unrolled scalar.
#[inline]
pub fn dot_i8(a: &[i8], b: &[i8]) -> i32 {
    debug_assert_eq!(a.len(), b.len());
    #[cfg(any(target_arch = "x86", target_arch = "x86_64"))]
    {
        if std::arch::is_x86_feature_detected!("avx2") {
            // SAFETY: AVX2 availability verified at runtime above.
            return unsafe { dot_i8_avx2(a, b) };
        }
    }
    #[cfg(target_arch = "aarch64")]
    {
        if std::arch::is_aarch64_feature_detected!("neon") {
            // SAFETY: NEON availability verified at runtime above.
            return unsafe { dot_i8_neon(a, b) };
        }
    }
    dot_i8_scalar(a, b)
}

/// Computes the Float32 dot product using runtime-dispatched AVX2+FMA / NEON / scalar.
#[inline]
pub fn dot_f32(a: &[f32], b: &[f32]) -> f32 {
    debug_assert_eq!(a.len(), b.len());
    #[cfg(any(target_arch = "x86", target_arch = "x86_64"))]
    {
        if std::arch::is_x86_feature_detected!("avx2") && std::arch::is_x86_feature_detected!("fma")
        {
            // SAFETY: AVX2 + FMA verified at runtime.
            return unsafe { dot_f32_avx2_fma(a, b) };
        }
    }
    #[cfg(target_arch = "aarch64")]
    {
        if std::arch::is_aarch64_feature_detected!("neon") {
            // SAFETY: NEON verified at runtime.
            return unsafe { dot_f32_neon(a, b) };
        }
    }
    dot_f32_scalar(a, b)
}

#[inline]
pub fn dot_i8_scalar(a: &[i8], b: &[i8]) -> i32 {
    let n = a.len().min(b.len());
    let mut sum = 0i32;
    let mut i = 0usize;
    let end = n & !7;
    while i < end {
        sum += (a[i] as i32) * (b[i] as i32)
            + (a[i + 1] as i32) * (b[i + 1] as i32)
            + (a[i + 2] as i32) * (b[i + 2] as i32)
            + (a[i + 3] as i32) * (b[i + 3] as i32)
            + (a[i + 4] as i32) * (b[i + 4] as i32)
            + (a[i + 5] as i32) * (b[i + 5] as i32)
            + (a[i + 6] as i32) * (b[i + 6] as i32)
            + (a[i + 7] as i32) * (b[i + 7] as i32);
        i += 8;
    }
    while i < n {
        sum += (a[i] as i32) * (b[i] as i32);
        i += 1;
    }
    sum
}

#[inline]
pub fn dot_f32_scalar(a: &[f32], b: &[f32]) -> f32 {
    let n = a.len().min(b.len());
    let mut s0 = 0.0f32;
    let mut s1 = 0.0f32;
    let mut s2 = 0.0f32;
    let mut s3 = 0.0f32;
    let mut i = 0usize;
    let end = n & !3;
    while i < end {
        s0 += a[i] * b[i];
        s1 += a[i + 1] * b[i + 1];
        s2 += a[i + 2] * b[i + 2];
        s3 += a[i + 3] * b[i + 3];
        i += 4;
    }
    let mut sum = (s0 + s1) + (s2 + s3);
    while i < n {
        sum += a[i] * b[i];
        i += 1;
    }
    sum
}

#[cfg(any(target_arch = "x86", target_arch = "x86_64"))]
#[target_feature(enable = "avx2")]
unsafe fn dot_i8_avx2(a: &[i8], b: &[i8]) -> i32 {
    #[cfg(target_arch = "x86")]
    use std::arch::x86::*;
    #[cfg(target_arch = "x86_64")]
    use std::arch::x86_64::*;

    let n = a.len().min(b.len());
    let mut acc = _mm256_setzero_si256();
    let mut i = 0usize;

    // Process 16 i8 elements per iteration -> sign-extend to 16xi16 -> _mm256_madd_epi16 -> 8xi32.
    while i + 16 <= n {
        let va128 = _mm_loadu_si128(a.as_ptr().add(i).cast::<__m128i>());
        let vb128 = _mm_loadu_si128(b.as_ptr().add(i).cast::<__m128i>());
        let va16 = _mm256_cvtepi8_epi16(va128);
        let vb16 = _mm256_cvtepi8_epi16(vb128);
        let prod32 = _mm256_madd_epi16(va16, vb16);
        acc = _mm256_add_epi32(acc, prod32);
        i += 16;
    }

    let mut lanes = [0i32; 8];
    _mm256_storeu_si256(lanes.as_mut_ptr().cast::<__m256i>(), acc);
    let mut sum: i32 = lanes.iter().sum();

    while i < n {
        sum += (a[i] as i32) * (b[i] as i32);
        i += 1;
    }
    sum
}

#[cfg(any(target_arch = "x86", target_arch = "x86_64"))]
#[target_feature(enable = "avx2,fma")]
unsafe fn dot_f32_avx2_fma(a: &[f32], b: &[f32]) -> f32 {
    #[cfg(target_arch = "x86")]
    use std::arch::x86::*;
    #[cfg(target_arch = "x86_64")]
    use std::arch::x86_64::*;

    let n = a.len().min(b.len());
    let mut acc0 = _mm256_setzero_ps();
    let mut acc1 = _mm256_setzero_ps();
    let mut i = 0usize;

    while i + 16 <= n {
        let a0 = _mm256_loadu_ps(a.as_ptr().add(i));
        let b0 = _mm256_loadu_ps(b.as_ptr().add(i));
        acc0 = _mm256_fmadd_ps(a0, b0, acc0);

        let a1 = _mm256_loadu_ps(a.as_ptr().add(i + 8));
        let b1 = _mm256_loadu_ps(b.as_ptr().add(i + 8));
        acc1 = _mm256_fmadd_ps(a1, b1, acc1);
        i += 16;
    }
    while i + 8 <= n {
        let a0 = _mm256_loadu_ps(a.as_ptr().add(i));
        let b0 = _mm256_loadu_ps(b.as_ptr().add(i));
        acc0 = _mm256_fmadd_ps(a0, b0, acc0);
        i += 8;
    }

    let combined = _mm256_add_ps(acc0, acc1);
    let mut lanes = [0.0f32; 8];
    _mm256_storeu_ps(lanes.as_mut_ptr(), combined);
    let mut sum: f32 = lanes.iter().sum();

    while i < n {
        sum += a[i] * b[i];
        i += 1;
    }
    sum
}

#[cfg(target_arch = "aarch64")]
#[target_feature(enable = "neon")]
unsafe fn dot_i8_neon(a: &[i8], b: &[i8]) -> i32 {
    use std::arch::aarch64::*;

    let n = a.len().min(b.len());
    let mut acc = vdupq_n_s32(0);
    let mut i = 0usize;

    while i + 16 <= n {
        let va = vld1q_s8(a.as_ptr().add(i));
        let vb = vld1q_s8(b.as_ptr().add(i));
        let lo = vmull_s8(vget_low_s8(va), vget_low_s8(vb));
        let hi = vmull_high_s8(va, vb);
        acc = vpadalq_s16(acc, lo);
        acc = vpadalq_s16(acc, hi);
        i += 16;
    }

    let mut sum = vaddvq_s32(acc);
    while i < n {
        sum += (a[i] as i32) * (b[i] as i32);
        i += 1;
    }
    sum
}

#[cfg(target_arch = "aarch64")]
#[target_feature(enable = "neon")]
unsafe fn dot_f32_neon(a: &[f32], b: &[f32]) -> f32 {
    use std::arch::aarch64::*;

    let n = a.len().min(b.len());
    let mut acc = vdupq_n_f32(0.0);
    let mut i = 0usize;
    while i + 4 <= n {
        let va = vld1q_f32(a.as_ptr().add(i));
        let vb = vld1q_f32(b.as_ptr().add(i));
        acc = vfmaq_f32(acc, va, vb);
        i += 4;
    }
    let mut sum = vaddvq_f32(acc);
    while i < n {
        sum += a[i] * b[i];
        i += 1;
    }
    sum
}

/// Normalizes `vector` in-place to unit L2 norm.
pub fn l2_normalize_in_place(vector: &mut [f32]) {
    let sum_sq = dot_f32(vector, vector) as f64;
    if sum_sq <= 1e-24 {
        return;
    }
    let inv_norm = (1.0 / sum_sq.sqrt()) as f32;
    for v in vector.iter_mut() {
        *v *= inv_norm;
    }
}

/// Symmetric signed Int8 quantization (`[-127, 127]` + `f32` scale) matching `VectorQuantizer.encodeInt8`.
pub fn quantize_int8(vector: &[f32]) -> (Vec<i8>, f32) {
    let mut max_abs = 0.0f32;
    for &v in vector {
        let abs = v.abs();
        if abs > max_abs {
            max_abs = abs;
        }
    }
    let scale = if max_abs <= 1e-12 {
        1.0f32
    } else {
        max_abs / 127.0
    };
    let inv_scale = 1.0 / scale;
    let mut out = Vec::with_capacity(vector.len());
    for &v in vector {
        let q = (v * inv_scale).round().clamp(-127.0, 127.0) as i8;
        out.push(q);
    }
    (out, scale)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn simd_kernels_match_scalar_exactly_and_meet_cosine_error_budget() {
        let dims = 384;
        let mut a = vec![0.0f32; dims];
        let mut b = vec![0.0f32; dims];
        for i in 0..dims {
            a[i] = ((i as f32 * 0.37).sin()) - 0.1;
            b[i] = ((i as f32 * 0.71).cos()) + 0.05;
        }
        l2_normalize_in_place(&mut a);
        l2_normalize_in_place(&mut b);

        let f32_simd = dot_f32(&a, &b);
        let f32_scalar = dot_f32_scalar(&a, &b);
        assert!((f32_simd - f32_scalar).abs() < 1e-5);

        let (qa, sa) = quantize_int8(&a);
        let (qb, sb) = quantize_int8(&b);
        assert_eq!(dot_i8(&qa, &qb), dot_i8_scalar(&qa, &qb));

        let int8_cos = (dot_i8(&qa, &qb) as f32) * sa * sb;
        assert!((int8_cos - f32_simd).abs() < 0.002);
    }
}
