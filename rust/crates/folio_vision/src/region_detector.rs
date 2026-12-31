use serde::{Deserialize, Serialize};

pub const MIN_REGION_WIDTH: f64 = 0.06;
pub const MIN_REGION_HEIGHT: f64 = 0.04;
pub const MIN_REGION_AREA: f64 = 0.006;

#[derive(Debug, Clone, Copy, Serialize, Deserialize)]
pub struct NormalizedTextRect {
    pub left: f64,
    pub top: f64,
    pub right: f64,
    pub bottom: f64,
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct NormalizedBox {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

impl NormalizedBox {
    #[inline]
    pub fn right(self) -> f64 {
        self.x + self.width
    }
    #[inline]
    pub fn bottom(self) -> f64 {
        self.y + self.height
    }
    pub fn union(self, other: Self) -> Self {
        let nx0 = self.x.min(other.x);
        let ny0 = self.y.min(other.y);
        let nx1 = self.right().max(other.right());
        let ny1 = self.bottom().max(other.bottom());
        Self {
            x: nx0,
            y: ny0,
            width: (nx1 - nx0).max(0.0),
            height: (ny1 - ny0).max(0.0),
        }
    }
}

pub struct MaskedCropResult {
    pub crop_bgra: Vec<u8>,
    pub crop_width: usize,
    pub crop_height: usize,
    pub effective_region: NormalizedBox,
}

/// Exact Rust port of Dart `PdfVisualRegionDetector.detectNonTextRegions`.
pub fn detect_non_text_regions(
    bgra: &[u8],
    width: usize,
    height: usize,
    native_text_rects: &[NormalizedTextRect],
) -> Vec<NormalizedBox> {
    if width < 8 || height < 8 || bgra.len() < width * height * 4 {
        return Vec::new();
    }

    let (bg_b, bg_g, bg_r) = estimate_background_bgr(bgra, width, height);

    let mut masked = vec![0u8; width * height];
    let pad_x = ((width as f64) * 0.012).round().max(2.0) as isize;
    let pad_y = ((height as f64) * 0.010).round().max(2.0) as isize;

    for rect in native_text_rects {
        let x0 =
            ((rect.left * width as f64).floor() as isize - pad_x).clamp(0, width as isize) as usize;
        let y0 = ((rect.top * height as f64).floor() as isize - pad_y).clamp(0, height as isize)
            as usize;
        let x1 =
            ((rect.right * width as f64).ceil() as isize + pad_x).clamp(0, width as isize) as usize;
        let y1 = ((rect.bottom * height as f64).ceil() as isize + pad_y).clamp(0, height as isize)
            as usize;
        if x1 <= x0 || y1 <= y0 {
            continue;
        }
        for y in y0..y1 {
            let row = y * width;
            masked[row + x0..row + x1].fill(1);
        }
    }

    let cell_size = (width.min(height) / 48).max(4);
    let cols = width.div_ceil(cell_size);
    let rows = height.div_ceil(cell_size);
    let mut active_grid = vec![0u8; cols * rows];

    for gy in 0..rows {
        let py0 = gy * cell_size;
        let py1 = height.min(py0 + cell_size);
        for gx in 0..cols {
            let px0 = gx * cell_size;
            let px1 = width.min(px0 + cell_size);
            let mut unmasked = 0usize;
            let mut ink = 0usize;
            for y in py0..py1 {
                let mask_row = y * width;
                let pix_row = mask_row * 4;
                for x in px0..px1 {
                    if masked[mask_row + x] != 0 {
                        continue;
                    }
                    unmasked += 1;
                    let p = pix_row + x * 4;
                    let diff = (bgra[p] as i32 - bg_b as i32).abs()
                        + (bgra[p + 1] as i32 - bg_g as i32).abs()
                        + (bgra[p + 2] as i32 - bg_r as i32).abs();
                    if diff > 45 {
                        ink += 1;
                    }
                }
            }
            if unmasked >= 4 && ink * 100 >= unmasked * 12 {
                active_grid[gy * cols + gx] = 1;
            }
        }
    }

    // 8-connected components with 2-cell dilation gap bridging.
    let mut visited = vec![0u8; cols * rows];
    let mut queue = Vec::with_capacity(128);
    let mut regions = Vec::new();

    for gy in 0..rows {
        for gx in 0..cols {
            let start = gy * cols + gx;
            if active_grid[start] == 0 || visited[start] != 0 {
                continue;
            }
            visited[start] = 1;
            queue.clear();
            queue.push(start);

            let mut min_gx = gx;
            let mut max_gx = gx;
            let mut min_gy = gy;
            let mut max_gy = gy;
            let mut active_cells = 0usize;
            let mut head = 0usize;

            while head < queue.len() {
                let idx = queue[head];
                head += 1;
                active_cells += 1;
                let cx = idx % cols;
                let cy = idx / cols;
                min_gx = min_gx.min(cx);
                max_gx = max_gx.max(cx);
                min_gy = min_gy.min(cy);
                max_gy = max_gy.max(cy);

                let y_lo = cy.saturating_sub(2);
                let y_hi = (cy + 2).min(rows - 1);
                let x_lo = cx.saturating_sub(2);
                let x_hi = (cx + 2).min(cols - 1);

                for ny in y_lo..=y_hi {
                    let row_off = ny * cols;
                    for nx in x_lo..=x_hi {
                        let n_idx = row_off + nx;
                        if active_grid[n_idx] != 0 && visited[n_idx] == 0 {
                            visited[n_idx] = 1;
                            queue.push(n_idx);
                        }
                    }
                }
            }

            let cell_w = max_gx - min_gx + 1;
            let cell_h = max_gy - min_gy + 1;
            if cell_w <= 1 || cell_h <= 1 {
                continue;
            }
            let aspect = (cell_w as f64 / cell_h as f64).max(cell_h as f64 / cell_w as f64);
            if aspect > 24.0 && active_cells < cell_w.max(cell_h) * 2 {
                continue;
            }

            let left = ((min_gx * cell_size) as f64 / width as f64).clamp(0.0, 1.0);
            let top = ((min_gy * cell_size) as f64 / height as f64).clamp(0.0, 1.0);
            let right = (width.min((max_gx + 1) * cell_size) as f64 / width as f64).clamp(0.0, 1.0);
            let bottom =
                (height.min((max_gy + 1) * cell_size) as f64 / height as f64).clamp(0.0, 1.0);
            let nw = right - left;
            let nh = bottom - top;
            if nw >= MIN_REGION_WIDTH && nh >= MIN_REGION_HEIGHT && (nw * nh) >= MIN_REGION_AREA {
                regions.push(NormalizedBox {
                    x: left,
                    y: top,
                    width: nw,
                    height: nh,
                });
            }
        }
    }

    if regions.is_empty() {
        return regions;
    }

    let mut merged = merge_overlapping_boxes(regions);
    merged.sort_by(|a, b| a.y.total_cmp(&b.y).then_with(|| a.x.total_cmp(&b.x)));
    merged
}

/// Exact Rust port of Dart `PdfVisualRegionDetector.maskNativeTextAndCrop`.
pub fn mask_native_text_and_crop(
    bgra: &[u8],
    width: usize,
    height: usize,
    native_text_rects: &[NormalizedTextRect],
    region: NormalizedBox,
) -> MaskedCropResult {
    let (bg_b, bg_g, bg_r) = estimate_background_bgr(bgra, width, height);

    const MARGIN: f64 = 0.012;
    let rx0 = (region.x - MARGIN).clamp(0.0, 1.0);
    let ry0 = (region.y - MARGIN).clamp(0.0, 1.0);
    let rx1 = (region.right() + MARGIN).clamp(0.0, 1.0);
    let ry1 = (region.bottom() + MARGIN).clamp(0.0, 1.0);

    let x0 = ((rx0 * width as f64).floor() as usize).min(width.saturating_sub(1));
    let y0 = ((ry0 * height as f64).floor() as usize).min(height.saturating_sub(1));
    let x1 = ((rx1 * width as f64).ceil() as usize).clamp(x0 + 1, width);
    let y1 = ((ry1 * height as f64).ceil() as usize).clamp(y0 + 1, height);
    let cw = x1 - x0;
    let ch = y1 - y0;

    let mut out = vec![0u8; cw * ch * 4];
    for cy in 0..ch {
        let src_off = ((y0 + cy) * width + x0) * 4;
        let dst_off = cy * cw * 4;
        out[dst_off..dst_off + cw * 4].copy_from_slice(&bgra[src_off..src_off + cw * 4]);
    }

    let pad_x = ((width as f64) * 0.004).round().max(2.0) as isize;
    let pad_y = ((height as f64) * 0.004).round().max(2.0) as isize;
    for rect in native_text_rects {
        let mx0 = (((rect.left * width as f64).floor() as isize - pad_x)
            .clamp(x0 as isize, x1 as isize)
            - x0 as isize) as usize;
        let my0 = (((rect.top * height as f64).floor() as isize - pad_y)
            .clamp(y0 as isize, y1 as isize)
            - y0 as isize) as usize;
        let mx1 = (((rect.right * width as f64).ceil() as isize + pad_x)
            .clamp(x0 as isize, x1 as isize)
            - x0 as isize) as usize;
        let my1 = (((rect.bottom * height as f64).ceil() as isize + pad_y)
            .clamp(y0 as isize, y1 as isize)
            - y0 as isize) as usize;
        if mx1 <= mx0 || my1 <= my0 {
            continue;
        }
        for y in my0..my1 {
            let row = y * cw * 4;
            for x in mx0..mx1 {
                let p = row + x * 4;
                out[p] = bg_b;
                out[p + 1] = bg_g;
                out[p + 2] = bg_r;
                out[p + 3] = 255;
            }
        }
    }

    MaskedCropResult {
        crop_bgra: out,
        crop_width: cw,
        crop_height: ch,
        effective_region: NormalizedBox {
            x: x0 as f64 / width as f64,
            y: y0 as f64 / height as f64,
            width: cw as f64 / width as f64,
            height: ch as f64 / height as f64,
        },
    }
}

fn merge_overlapping_boxes(mut result: Vec<NormalizedBox>) -> Vec<NormalizedBox> {
    let mut merged_any = true;
    while merged_any {
        merged_any = false;
        'outer: for i in 0..result.len() {
            for j in (i + 1)..result.len() {
                if boxes_near_or_overlap(result[i], result[j], 0.02) {
                    result[i] = result[i].union(result[j]);
                    result.remove(j);
                    merged_any = true;
                    break 'outer;
                }
            }
        }
    }
    result
}

fn boxes_near_or_overlap(a: NormalizedBox, b: NormalizedBox, margin: f64) -> bool {
    a.x - margin <= b.right()
        && a.right() + margin >= b.x
        && a.y - margin <= b.bottom()
        && a.bottom() + margin >= b.y
}

fn estimate_background_bgr(bgra: &[u8], w: usize, h: usize) -> (u8, u8, u8) {
    let mut bs = Vec::with_capacity(16);
    let mut gs = Vec::with_capacity(16);
    let mut rs = Vec::with_capacity(16);
    let mut sample = |x: usize, y: usize| {
        let p = (y * w + x) * 4;
        if p + 3 < bgra.len() {
            bs.push(bgra[p]);
            gs.push(bgra[p + 1]);
            rs.push(bgra[p + 2]);
        }
    };
    let step_x = (w / 4).max(1);
    let step_y = (h / 4).max(1);
    let mut x = 0;
    while x < w {
        sample(x, 0);
        sample(x, h - 1);
        x += step_x;
    }
    let mut y = 0;
    while y < h {
        sample(0, y);
        sample(w - 1, y);
        y += step_y;
    }
    if bs.is_empty() {
        return (255, 255, 255);
    }
    bs.sort_unstable();
    gs.sort_unstable();
    rs.sort_unstable();
    let mid = bs.len() / 2;
    (bs[mid], gs[mid], rs[mid])
}
