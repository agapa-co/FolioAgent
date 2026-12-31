use serde::{Deserialize, Serialize};
use unicode_bidi::BidiInfo;

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct DetLineBox {
    pub x0: f64,
    pub y0: f64,
    pub x1: f64,
    pub y1: f64,
    pub score: f64,
}

/// Converts interleaved RGB `[H, W, 3]` into `OCRia-nano` `det.onnx` NCHW Float32 tensor
/// normalized to `(px / 127.5) - 1.0`.
pub fn rgb_to_det_nchw(rgb: &[u8], width: usize, height: usize) -> Vec<f32> {
    let plane = width * height;
    let mut out = vec![0.0f32; 3 * plane];
    let inv = 1.0f32 / 127.5;
    for i in 0..plane {
        let s = i * 3;
        out[i] = (rgb[s] as f32) * inv - 1.0;
        out[plane + i] = (rgb[s + 1] as f32) * inv - 1.0;
        out[2 * plane + i] = (rgb[s + 2] as f32) * inv - 1.0;
    }
    out
}

/// Stage 1 `det.onnx` post-processing: 4-connected component labeling on the probability map,
/// `SHRINK` unshrinking expansion, score filtering, and horizontal line merging.
#[allow(clippy::too_many_arguments)]
pub fn extract_det_line_boxes(
    prob_map: &[f32],
    map_w: usize,
    map_h: usize,
    orig_w: usize,
    orig_h: usize,
    thresh: f32,
    shrink_ratio: f64,
    min_score: f64,
    merge_gap_ratio: f64,
) -> Vec<DetLineBox> {
    if map_w == 0 || map_h == 0 || prob_map.len() < map_w * map_h {
        return Vec::new();
    }

    let mut visited = vec![0u8; map_w * map_h];
    let mut queue = Vec::with_capacity(256);
    let sx = orig_w as f64 / map_w as f64;
    let sy = orig_h as f64 / map_h as f64;
    let mut boxes = Vec::new();

    for y in 0..map_h {
        for x in 0..map_w {
            let start = y * map_w + x;
            if visited[start] != 0 || prob_map[start] < thresh {
                continue;
            }
            visited[start] = 1;
            queue.clear();
            queue.push(start);

            let mut min_x = x;
            let mut max_x = x;
            let mut min_y = y;
            let mut max_y = y;
            let mut sum_score = 0.0f64;
            let mut count = 0usize;
            let mut head = 0usize;

            while head < queue.len() {
                let idx = queue[head];
                head += 1;
                sum_score += prob_map[idx] as f64;
                count += 1;
                let cx = idx % map_w;
                let cy = idx / map_w;
                min_x = min_x.min(cx);
                max_x = max_x.max(cx);
                min_y = min_y.min(cy);
                max_y = max_y.max(cy);

                if cx > 0 {
                    let n = idx - 1;
                    if visited[n] == 0 && prob_map[n] >= thresh {
                        visited[n] = 1;
                        queue.push(n);
                    }
                }
                if cx + 1 < map_w {
                    let n = idx + 1;
                    if visited[n] == 0 && prob_map[n] >= thresh {
                        visited[n] = 1;
                        queue.push(n);
                    }
                }
                if cy > 0 {
                    let n = idx - map_w;
                    if visited[n] == 0 && prob_map[n] >= thresh {
                        visited[n] = 1;
                        queue.push(n);
                    }
                }
                if cy + 1 < map_h {
                    let n = idx + map_w;
                    if visited[n] == 0 && prob_map[n] >= thresh {
                        visited[n] = 1;
                        queue.push(n);
                    }
                }
            }

            if count < 4 {
                continue;
            }
            let mean_score = sum_score / count as f64;
            if mean_score < min_score {
                continue;
            }

            let bh = (max_y - min_y + 1) as f64 * sy;
            let pad_y = bh * (shrink_ratio / (1.0 - shrink_ratio).max(0.1)) * 0.5;
            let pad_x = pad_y * 0.8;

            let x0 = (min_x as f64 * sx - pad_x).clamp(0.0, orig_w as f64);
            let y0 = (min_y as f64 * sy - pad_y).clamp(0.0, orig_h as f64);
            let x1 = ((max_x + 1) as f64 * sx + pad_x).clamp(x0 + 1.0, orig_w as f64);
            let y1 = ((max_y + 1) as f64 * sy + pad_y).clamp(y0 + 1.0, orig_h as f64);

            boxes.push(DetLineBox {
                x0,
                y0,
                x1,
                y1,
                score: mean_score,
            });
        }
    }

    // Sort top-to-bottom then left-to-right and merge horizontally adjacent fragments on same line.
    boxes.sort_by(|a, b| a.y0.total_cmp(&b.y0).then_with(|| a.x0.total_cmp(&b.x0)));
    let mut merged: Vec<DetLineBox> = Vec::with_capacity(boxes.len());
    for b in boxes {
        if let Some(prev) = merged.last_mut() {
            let prev_h = (prev.y1 - prev.y0).max(1.0);
            let cur_h = (b.y1 - b.y0).max(1.0);
            let overlap_y = (prev.y1.min(b.y1) - prev.y0.max(b.y0)).max(0.0);
            let gap_x = b.x0 - prev.x1;
            if overlap_y >= 0.5 * prev_h.min(cur_h)
                && gap_x >= -prev_h * 0.5
                && gap_x <= prev_h.max(cur_h) * merge_gap_ratio
            {
                prev.x0 = prev.x0.min(b.x0);
                prev.y0 = prev.y0.min(b.y0);
                prev.x1 = prev.x1.max(b.x1);
                prev.y1 = prev.y1.max(b.y1);
                prev.score = (prev.score + b.score) * 0.5;
                continue;
            }
        }
        merged.push(b);
    }
    merged
}

/// Converts visual-order RTL OCR output (left-to-right scan of Persian/Arabic/Hebrew) into
/// logical Unicode reading order using UAX #9 (`unicode-bidi`).
pub fn reorder_visual_rtl_to_logical(visual_text: &str) -> String {
    if visual_text.trim().is_empty() {
        return visual_text.to_string();
    }
    // Reverse visual string to approximate logical RTL order while keeping embedded LTR runs (digits/Latin) intact.
    let bidi = BidiInfo::new(visual_text, Some(unicode_bidi::Level::rtl()));
    if let Some(para) = bidi.paragraphs.first() {
        let line = para.range.clone();
        return bidi.reorder_line(para, line).into_owned();
    }
    visual_text.to_string()
}

#[cfg(test)]
mod tests {
    use crate::codec::{decode_image_to_rgb, encode_bgra_to_bmp};
    use crate::region_detector::{detect_non_text_regions, NormalizedTextRect};

    #[test]
    fn bmp_roundtrip_and_visual_region_detection_work_headless() {
        let w = 200usize;
        let h = 200usize;
        let mut bgra = vec![255u8; w * h * 4]; // White page
                                               // Paint a dark diagram rectangle in the bottom half (y = 110..170, x = 40..160)
        for y in 110..170 {
            for x in 40..160 {
                let p = (y * w + x) * 4;
                bgra[p] = 20;
                bgra[p + 1] = 20;
                bgra[p + 2] = 20;
                bgra[p + 3] = 255;
            }
        }
        let bmp = encode_bgra_to_bmp(&bgra, w as u32, h as u32).expect("bmp encoded");
        let decoded = decode_image_to_rgb(&bmp).expect("headless decode");
        assert_eq!(decoded.width, 200);
        assert_eq!(decoded.height, 200);
        assert_eq!(decoded.rgb.len(), 200 * 200 * 3);

        let regions = detect_non_text_regions(
            &bgra,
            w,
            h,
            &[NormalizedTextRect {
                left: 0.1,
                top: 0.05,
                right: 0.9,
                bottom: 0.2,
            }],
        );
        assert_eq!(regions.len(), 1);
        assert!(regions[0].y >= 0.5);
    }
}
