use folio_core::FolioError;

/// Decoded interleaved 8-bit RGB image (`width * height * 3` bytes, alpha composited over white).
#[derive(Debug, Clone)]
pub struct DecodedRgbImage {
    pub width: u32,
    pub height: u32,
    pub rgb: Vec<u8>,
}

/// Decodes `PNG`, `JPEG`, `WEBP`, `BMP`, or `TIFF` bytes completely headless (zero `dart:ui`
/// dependency!), alpha-compositing transparent pixels over white for clean offline OCR.
pub fn decode_image_to_rgb(bytes: &[u8]) -> Result<DecodedRgbImage, FolioError> {
    if bytes.is_empty() {
        return Err(FolioError::Ocr {
            message: "OCR input image bytes are empty.".into(),
        });
    }
    let dyn_img = image::load_from_memory(bytes).map_err(|e| FolioError::Ocr {
        message: format!("Unable to decode image for offline OCR: {e}"),
    })?;
    let rgba = dyn_img.to_rgba8();
    let (width, height) = rgba.dimensions();
    let raw = rgba.into_raw();
    let count = (width as usize) * (height as usize);
    let mut rgb = vec![0u8; count * 3];

    for i in 0..count {
        let s = i * 4;
        let d = i * 3;
        let r = raw[s];
        let g = raw[s + 1];
        let b = raw[s + 2];
        let a = raw[s + 3];
        if a == 255 {
            rgb[d] = r;
            rgb[d + 1] = g;
            rgb[d + 2] = b;
        } else if a == 0 {
            rgb[d] = 255;
            rgb[d + 1] = 255;
            rgb[d + 2] = 255;
        } else {
            let a32 = a as u32;
            let inv = 255 - a32;
            rgb[d] = ((r as u32 * a32 + 255 * inv) / 255) as u8;
            rgb[d + 1] = ((g as u32 * a32 + 255 * inv) / 255) as u8;
            rgb[d + 2] = ((b as u32 * a32 + 255 * inv) / 255) as u8;
        }
    }

    Ok(DecodedRgbImage { width, height, rgb })
}

/// Encodes a top-down BGRA8888 buffer into a lossless 24-bit bottom-up Windows BMP byte buffer
/// alpha-composited over white (byte-for-byte parity with Dart `ImageCodecUtils.encodeBgraToBmp`).
pub fn encode_bgra_to_bmp(bgra: &[u8], width: u32, height: u32) -> Result<Vec<u8>, FolioError> {
    if width == 0 || height == 0 {
        return Err(FolioError::invalid_arg(format!(
            "Bitmap dimensions must be positive ({width} x {height})."
        )));
    }
    let w = width as usize;
    let h = height as usize;
    let expected = w.saturating_mul(h).saturating_mul(4);
    if bgra.len() < expected {
        return Err(FolioError::invalid_arg(format!(
            "BGRA buffer too short: expected {expected}, got {}",
            bgra.len()
        )));
    }

    let row_stride = ((w * 3) + 3) & !3;
    let pixel_data_size = row_stride * h;
    const HEADER_SIZE: usize = 54;
    let file_size = HEADER_SIZE + pixel_data_size;

    let mut out = vec![0u8; file_size];
    // BITMAPFILEHEADER
    out[0] = 0x42;
    out[1] = 0x4D;
    out[2..6].copy_from_slice(&(file_size as u32).to_le_bytes());
    out[10..14].copy_from_slice(&(HEADER_SIZE as u32).to_le_bytes());
    // BITMAPINFOHEADER
    out[14..18].copy_from_slice(&40u32.to_le_bytes());
    out[18..22].copy_from_slice(&(width as i32).to_le_bytes());
    out[22..26].copy_from_slice(&(height as i32).to_le_bytes());
    out[26..28].copy_from_slice(&1u16.to_le_bytes());
    out[28..30].copy_from_slice(&24u16.to_le_bytes());
    out[30..34].copy_from_slice(&0u32.to_le_bytes());
    out[34..38].copy_from_slice(&(pixel_data_size as u32).to_le_bytes());
    out[38..42].copy_from_slice(&5669i32.to_le_bytes());
    out[42..46].copy_from_slice(&5669i32.to_le_bytes());

    for y in 0..h {
        let src_row = (h - 1 - y) * w * 4;
        let dst_row = HEADER_SIZE + y * row_stride;
        for x in 0..w {
            let s = src_row + x * 4;
            let d = dst_row + x * 3;
            let b = bgra[s];
            let g = bgra[s + 1];
            let r = bgra[s + 2];
            let a = bgra[s + 3];
            if a == 255 {
                out[d] = b;
                out[d + 1] = g;
                out[d + 2] = r;
            } else if a == 0 {
                out[d] = 255;
                out[d + 1] = 255;
                out[d + 2] = 255;
            } else {
                let a32 = a as u32;
                let inv = 255 - a32;
                out[d] = ((b as u32 * a32 + 255 * inv) / 255) as u8;
                out[d + 1] = ((g as u32 * a32 + 255 * inv) / 255) as u8;
                out[d + 2] = ((r as u32 * a32 + 255 * inv) / 255) as u8;
            }
        }
    }

    Ok(out)
}
