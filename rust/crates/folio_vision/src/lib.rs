//! Headless image decoding (`PNG`/`JPEG`/`WEBP`/`BMP`/`TIFF`), SIMD-friendly pixel ops,
//! lossless BGRA->BMP encoding, `PdfVisualRegionDetector`, and `OCRia-nano` CV/CTC/Bidi.

pub mod codec;
pub mod ocria;
pub mod ops;
pub mod region_detector;

pub use codec::{decode_image_to_rgb, encode_bgra_to_bmp, DecodedRgbImage};
pub use ocria::{
    extract_det_line_boxes, reorder_visual_rtl_to_logical, rgb_to_det_nchw, DetLineBox,
};
pub use ops::{bgra_to_rgb, resize_image, rgb_to_gray};
pub use region_detector::{
    detect_non_text_regions, mask_native_text_and_crop, MaskedCropResult, NormalizedBox,
    NormalizedTextRect,
};
