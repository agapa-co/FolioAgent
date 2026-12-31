use folio_core::FolioError;

/// Converts top-down BGRA8888 pixels to interleaved RGB alpha-composited over white.
pub fn bgra_to_rgb(bgra: &[u8], width: usize, height: usize) -> Result<Vec<u8>, FolioError> {
    let count = width.saturating_mul(height);
    if bgra.len() < count.saturating_mul(4) {
        return Err(FolioError::invalid_arg("BGRA buffer too small"));
    }
    let mut out = vec![0u8; count * 3];
    for i in 0..count {
        let s = i * 4;
        let d = i * 3;
        let b = bgra[s];
        let g = bgra[s + 1];
        let r = bgra[s + 2];
        let a = bgra[s + 3];
        if a == 255 {
            out[d] = r;
            out[d + 1] = g;
            out[d + 2] = b;
        } else if a == 0 {
            out[d] = 255;
            out[d + 1] = 255;
            out[d + 2] = 255;
        } else {
            let a32 = a as u32;
            let inv = 255 - a32;
            out[d] = ((r as u32 * a32 + 255 * inv) / 255) as u8;
            out[d + 1] = ((g as u32 * a32 + 255 * inv) / 255) as u8;
            out[d + 2] = ((b as u32 * a32 + 255 * inv) / 255) as u8;
        }
    }
    Ok(out)
}

/// BT.601 fixed-point grayscale matching OpenCV `COLOR_RGB2GRAY` and Dart `RgbImage.toGray`.
pub fn rgb_to_gray(rgb: &[u8], width: usize, height: usize) -> Result<Vec<u8>, FolioError> {
    let count = width.saturating_mul(height);
    if rgb.len() < count.saturating_mul(3) {
        return Err(FolioError::invalid_arg("RGB buffer too small"));
    }
    let mut out = vec![0u8; count];
    for (i, dst) in out.iter_mut().enumerate() {
        let s = i * 3;
        let v =
            (rgb[s] as u32) * 4899 + (rgb[s + 1] as u32) * 9617 + (rgb[s + 2] as u32) * 1868 + 8192;
        *dst = (v >> 14).min(255) as u8;
    }
    Ok(out)
}

/// Resizes an interleaved 1- or 3-channel 8-bit image using box-area averaging for downscale
/// or bilinear interpolation for upscale (matching Dart `RgbImage.resize` 1:1).
pub fn resize_image(
    src: &[u8],
    src_w: usize,
    src_h: usize,
    channels: usize,
    dst_w: usize,
    dst_h: usize,
) -> Result<Vec<u8>, FolioError> {
    if src_w == 0 || src_h == 0 || dst_w == 0 || dst_h == 0 || (channels != 1 && channels != 3) {
        return Err(FolioError::invalid_arg(
            "Invalid resize image dimensions/channels",
        ));
    }
    let expected = src_w * src_h * channels;
    if src.len() < expected {
        return Err(FolioError::invalid_arg("Source image buffer too small"));
    }
    if src_w == dst_w && src_h == dst_h {
        return Ok(src[..expected].to_vec());
    }
    if dst_w < src_w && dst_h < src_h {
        Ok(resize_area(src, src_w, src_h, channels, dst_w, dst_h))
    } else {
        Ok(resize_bilinear(src, src_w, src_h, channels, dst_w, dst_h))
    }
}

fn resize_area(
    src: &[u8],
    src_w: usize,
    src_h: usize,
    channels: usize,
    dst_w: usize,
    dst_h: usize,
) -> Vec<u8> {
    let mut out = vec![0u8; dst_w * dst_h * channels];
    let scale_x = (src_w as f64) / (dst_w as f64);
    let scale_y = (src_h as f64) / (dst_h as f64);

    for dy in 0..dst_h {
        let sy0 = (dy as f64) * scale_y;
        let sy1 = ((dy + 1) as f64) * scale_y;
        let iy0 = (sy0.floor() as usize).min(src_h - 1);
        let iy1 = (sy1.ceil() as usize).min(src_h);

        for dx in 0..dst_w {
            let sx0 = (dx as f64) * scale_x;
            let sx1 = ((dx + 1) as f64) * scale_x;
            let ix0 = (sx0.floor() as usize).min(src_w - 1);
            let ix1 = (sx1.ceil() as usize).min(src_w);

            let dst_base = (dy * dst_w + dx) * channels;
            let mut acc = [0.0f64; 3];
            let mut w_sum = 0.0f64;

            for sy in iy0..iy1 {
                let wy = (sy1.min((sy + 1) as f64) - sy0.max(sy as f64)).clamp(0.0, 1.0);
                if wy <= 0.0 {
                    continue;
                }
                let row_off = sy * src_w;
                for sx in ix0..ix1 {
                    let wx = (sx1.min((sx + 1) as f64) - sx0.max(sx as f64)).clamp(0.0, 1.0);
                    if wx <= 0.0 {
                        continue;
                    }
                    let w = wx * wy;
                    w_sum += w;
                    let base = (row_off + sx) * channels;
                    for c in 0..channels {
                        acc[c] += (src[base + c] as f64) * w;
                    }
                }
            }
            if w_sum > 0.0 {
                let inv = 1.0 / w_sum;
                for c in 0..channels {
                    out[dst_base + c] = (acc[c] * inv).round().clamp(0.0, 255.0) as u8;
                }
            } else {
                for c in 0..channels {
                    out[dst_base + c] = 255;
                }
            }
        }
    }
    out
}

fn resize_bilinear(
    src: &[u8],
    src_w: usize,
    src_h: usize,
    channels: usize,
    dst_w: usize,
    dst_h: usize,
) -> Vec<u8> {
    let mut out = vec![0u8; dst_w * dst_h * channels];
    let scale_x = (src_w as f64) / (dst_w as f64);
    let scale_y = (src_h as f64) / (dst_h as f64);
    let max_x = (src_w - 1) as f64;
    let max_y = (src_h - 1) as f64;

    for dy in 0..dst_h {
        let fy = (((dy as f64) + 0.5) * scale_y - 0.5).clamp(0.0, max_y);
        let y0 = fy.floor() as usize;
        let y1 = (y0 + 1).min(src_h - 1);
        let wy = fy - (y0 as f64);
        let inv_wy = 1.0 - wy;

        for dx in 0..dst_w {
            let fx = (((dx as f64) + 0.5) * scale_x - 0.5).clamp(0.0, max_x);
            let x0 = fx.floor() as usize;
            let x1 = (x0 + 1).min(src_w - 1);
            let wx = fx - (x0 as f64);
            let inv_wx = 1.0 - wx;

            let p00 = (y0 * src_w + x0) * channels;
            let p10 = (y0 * src_w + x1) * channels;
            let p01 = (y1 * src_w + x0) * channels;
            let p11 = (y1 * src_w + x1) * channels;
            let dst_base = (dy * dst_w + dx) * channels;

            for c in 0..channels {
                let top = (src[p00 + c] as f64) * inv_wx + (src[p10 + c] as f64) * wx;
                let bot = (src[p01 + c] as f64) * inv_wx + (src[p11 + c] as f64) * wx;
                out[dst_base + c] = (top * inv_wy + bot * wy).round().clamp(0.0, 255.0) as u8;
            }
        }
    }
    out
}
