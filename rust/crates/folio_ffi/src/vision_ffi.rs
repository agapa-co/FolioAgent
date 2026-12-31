use folio_core::ffi_guard::ffi_catch;
use folio_core::FolioError;
use folio_vision::{
    bgra_to_rgb, decode_image_to_rgb, detect_non_text_regions, encode_bgra_to_bmp,
    extract_det_line_boxes, mask_native_text_and_crop, resize_image, rgb_to_det_nchw, rgb_to_gray,
    NormalizedBox, NormalizedTextRect,
};
use serde::Deserialize;

use crate::buf::{slice_to_str, write_out_buf, FolioBuf};

#[derive(Debug, Deserialize)]
struct MaskCropReq {
    native_text_rects: Vec<NormalizedTextRect>,
    region: NormalizedBox,
}

/// Headless image decoder (`PNG`, `JPEG`, `WEBP`, `BMP`, `TIFF`) -> RGB bytes + `(width, height)`.
///
/// # Safety
/// `bytes_ptr` valid for `bytes_len`; `out_width`, `out_height`, `out_rgb` non-null.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_vision_decode_rgb(
    bytes_ptr: *const u8,
    bytes_len: usize,
    out_width: *mut u32,
    out_height: *mut u32,
    out_rgb: *mut FolioBuf,
) -> i32 {
    ffi_catch(|| {
        if bytes_ptr.is_null() || out_width.is_null() || out_height.is_null() {
            return Err(FolioError::invalid_arg("Null decode argument pointer"));
        }
        let bytes = std::slice::from_raw_parts(bytes_ptr, bytes_len);
        let decoded = decode_image_to_rgb(bytes)?;
        *out_width = decoded.width;
        *out_height = decoded.height;
        write_out_buf(out_rgb, FolioBuf::from_vec(decoded.rgb))
    })
}

/// Lossless BGRA8888 -> 24-bit bottom-up Windows BMP encoder (alpha composited over white).
///
/// # Safety
/// `bgra_ptr` valid for `bgra_len`; `out_bmp` non-null.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_vision_bgra_to_bmp(
    bgra_ptr: *const u8,
    bgra_len: usize,
    width: u32,
    height: u32,
    out_bmp: *mut FolioBuf,
) -> i32 {
    ffi_catch(|| {
        if bgra_ptr.is_null() {
            return Err(FolioError::invalid_arg("Null bgra_ptr"));
        }
        let bgra = std::slice::from_raw_parts(bgra_ptr, bgra_len);
        let bmp = encode_bgra_to_bmp(bgra, width, height)?;
        write_out_buf(out_bmp, FolioBuf::from_vec(bmp))
    })
}

/// Fast BGRA8888 -> interleaved RGB conversion (alpha composited over white).
///
/// # Safety
/// `bgra_ptr` valid for `bgra_len`; `out_rgb` non-null.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_vision_bgra_to_rgb(
    bgra_ptr: *const u8,
    bgra_len: usize,
    width: u32,
    height: u32,
    out_rgb: *mut FolioBuf,
) -> i32 {
    ffi_catch(|| {
        if bgra_ptr.is_null() {
            return Err(FolioError::invalid_arg("Null bgra_ptr"));
        }
        let bgra = std::slice::from_raw_parts(bgra_ptr, bgra_len);
        let rgb = bgra_to_rgb(bgra, width as usize, height as usize)?;
        write_out_buf(out_rgb, FolioBuf::from_vec(rgb))
    })
}

/// Fast BT.601 fixed-point RGB -> grayscale conversion.
///
/// # Safety
/// `rgb_ptr` valid for `rgb_len`; `out_gray` non-null.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_vision_rgb_to_gray(
    rgb_ptr: *const u8,
    rgb_len: usize,
    width: u32,
    height: u32,
    out_gray: *mut FolioBuf,
) -> i32 {
    ffi_catch(|| {
        if rgb_ptr.is_null() {
            return Err(FolioError::invalid_arg("Null rgb_ptr"));
        }
        let rgb = std::slice::from_raw_parts(rgb_ptr, rgb_len);
        let gray = rgb_to_gray(rgb, width as usize, height as usize)?;
        write_out_buf(out_gray, FolioBuf::from_vec(gray))
    })
}

/// Box-area downscale / bilinear upscale image resize (`channels` = 1 or 3).
///
/// # Safety
/// `src_ptr` valid for `src_len`; `out_buf` non-null.
#[no_mangle]
#[allow(clippy::too_many_arguments)]
pub unsafe extern "C" fn folio_rust_vision_resize(
    src_ptr: *const u8,
    src_len: usize,
    src_w: u32,
    src_h: u32,
    channels: u32,
    dst_w: u32,
    dst_h: u32,
    out_buf: *mut FolioBuf,
) -> i32 {
    ffi_catch(|| {
        if src_ptr.is_null() {
            return Err(FolioError::invalid_arg("Null src_ptr"));
        }
        let src = std::slice::from_raw_parts(src_ptr, src_len);
        let resized = resize_image(
            src,
            src_w as usize,
            src_h as usize,
            channels as usize,
            dst_w as usize,
            dst_h as usize,
        )?;
        write_out_buf(out_buf, FolioBuf::from_vec(resized))
    })
}

/// Detects non-text visual regions on a PDF page BGRA bitmap, returning JSON `[NormalizedBox]`.
///
/// # Safety
/// `bgra_ptr` valid for `bgra_len`; `rects_json_ptr` valid UTF-8; `out_buf` non-null.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_vision_detect_regions_json(
    bgra_ptr: *const u8,
    bgra_len: usize,
    width: u32,
    height: u32,
    rects_json_ptr: *const u8,
    rects_json_len: usize,
    out_buf: *mut FolioBuf,
) -> i32 {
    ffi_catch(|| {
        if bgra_ptr.is_null() {
            return Err(FolioError::invalid_arg("Null bgra_ptr"));
        }
        let bgra = std::slice::from_raw_parts(bgra_ptr, bgra_len);
        let rects_str = slice_to_str(rects_json_ptr, rects_json_len)?;
        let rects: Vec<NormalizedTextRect> = if rects_str.trim().is_empty() {
            Vec::new()
        } else {
            serde_json::from_str(rects_str)
                .map_err(|e| FolioError::invalid_arg(format!("Invalid text rects JSON: {e}")))?
        };
        let regions = detect_non_text_regions(bgra, width as usize, height as usize, &rects);
        let buf = FolioBuf::from_json(&regions)?;
        write_out_buf(out_buf, buf)
    })
}

/// Masks overlapping native text rects and crops a visual region from a BGRA page bitmap.
///
/// # Safety
/// Pointers must be non-null and valid for their respective byte lengths.
#[no_mangle]
#[allow(clippy::too_many_arguments)]
pub unsafe extern "C" fn folio_rust_vision_mask_and_crop(
    bgra_ptr: *const u8,
    bgra_len: usize,
    width: u32,
    height: u32,
    req_json_ptr: *const u8,
    req_json_len: usize,
    out_crop_w: *mut u32,
    out_crop_h: *mut u32,
    out_region_json: *mut FolioBuf,
    out_crop_bgra: *mut FolioBuf,
) -> i32 {
    ffi_catch(|| {
        if bgra_ptr.is_null() || out_crop_w.is_null() || out_crop_h.is_null() {
            return Err(FolioError::invalid_arg("Null mask_and_crop pointer"));
        }
        let bgra = std::slice::from_raw_parts(bgra_ptr, bgra_len);
        let req_str = slice_to_str(req_json_ptr, req_json_len)?;
        let req: MaskCropReq = serde_json::from_str(req_str)
            .map_err(|e| FolioError::invalid_arg(format!("Invalid mask_crop req JSON: {e}")))?;
        let res = mask_native_text_and_crop(
            bgra,
            width as usize,
            height as usize,
            &req.native_text_rects,
            req.region,
        );
        *out_crop_w = res.crop_width as u32;
        *out_crop_h = res.crop_height as u32;
        let reg_buf = FolioBuf::from_json(&res.effective_region)?;
        write_out_buf(out_region_json, reg_buf)?;
        write_out_buf(out_crop_bgra, FolioBuf::from_vec(res.crop_bgra))
    })
}

/// Writes `OCRia-nano` `det.onnx` RGB NCHW Float32 tensor `(px / 127.5) - 1.0` zero-copy into `out_ptr`.
///
/// # Safety
/// `rgb_ptr` valid for `width * height * 3`; `out_ptr` valid for `out_len >= width * height * 3` floats.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_vision_rgb_to_det_nchw(
    rgb_ptr: *const u8,
    rgb_len: usize,
    width: u32,
    height: u32,
    out_ptr: *mut f32,
    out_len: usize,
) -> i32 {
    ffi_catch(|| {
        let needed = (width as usize) * (height as usize) * 3;
        if rgb_ptr.is_null() || out_ptr.is_null() || rgb_len < needed || out_len < needed {
            return Err(FolioError::invalid_arg("Invalid NCHW tensor buffer size"));
        }
        let rgb = std::slice::from_raw_parts(rgb_ptr, needed);
        let nchw = rgb_to_det_nchw(rgb, width as usize, height as usize);
        std::slice::from_raw_parts_mut(out_ptr, needed).copy_from_slice(&nchw);
        Ok(())
    })
}

/// Extracts `OCRia-nano` text line boxes from a `det.onnx` probability map.
///
/// # Safety
/// `prob_ptr` valid for `map_w * map_h` floats; `out_buf` non-null.
#[no_mangle]
#[allow(clippy::too_many_arguments)]
pub unsafe extern "C" fn folio_rust_vision_det_extract_boxes_json(
    prob_ptr: *const f32,
    prob_len: usize,
    map_w: u32,
    map_h: u32,
    orig_w: u32,
    orig_h: u32,
    thresh: f32,
    shrink_ratio: f64,
    min_score: f64,
    merge_gap_ratio: f64,
    out_buf: *mut FolioBuf,
) -> i32 {
    ffi_catch(|| {
        if prob_ptr.is_null() {
            return Err(FolioError::invalid_arg("Null prob_ptr"));
        }
        let probs = std::slice::from_raw_parts(prob_ptr, prob_len);
        let boxes = extract_det_line_boxes(
            probs,
            map_w as usize,
            map_h as usize,
            orig_w as usize,
            orig_h as usize,
            thresh,
            shrink_ratio,
            min_score,
            merge_gap_ratio,
        );
        let buf = FolioBuf::from_json(&boxes)?;
        write_out_buf(out_buf, buf)
    })
}
