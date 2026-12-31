//! Deterministic adversarial fuzz & property-based hardening suite across all workspace crates.
//!
//! Guarantees zero panics, zero OOMs, UTF-16 offset invariants, archive security
//! invariants, corrupt `.fvec` header resilience, and C-ABI null-pointer safety.

use std::fs;
use std::io::Write;
use std::path::Path;
use std::ptr;

use folio_analytics::diff::{compute_document_diff, ChunkWire, DiffRequest};
use folio_analytics::duplicates::{
    analyze_lexical, analyze_semantic, DocChunksInputWire, LexicalAnalysisRequest,
    RawChunkSliceWire, SemanticAnalysisMeta, VectorEntryMetaWire,
};
use folio_analytics::index_bundle::{
    extract_index_bundle, inspect_index_bundle, DEFAULT_MAX_ARCHIVE_BYTES,
    DEFAULT_MAX_UNCOMPRESSED_BYTES,
};
use folio_analytics::redactor::redact_secrets;
use folio_core::utf16::Utf16OffsetMapper;
use folio_extract::normalizer::TextNormalizer;
use folio_extract::worker::{extract_and_chunk_bytes, ExtractionRequest};
use folio_rust::analytics_ffi::folio_rust_analytics_diff_json;
use folio_rust::buf::FolioBuf;
use folio_rust::extract_ffi::folio_rust_extract_bytes_json;
use folio_rust::vision_ffi::folio_rust_vision_decode_rgb;
use folio_rust::{folio_rust_clear_last_error, folio_rust_last_error_json};
use folio_search::excerpt::build_excerpt;
use folio_search::vector_store::VectorStore;
use folio_vision::codec::{decode_image_to_rgb, encode_bgra_to_bmp};
use folio_vision::ocria::extract_det_line_boxes;
use folio_vision::region_detector::{detect_non_text_regions, mask_native_text_and_crop};

struct Rng(u64);

impl Rng {
    fn new(seed: u64) -> Self {
        Self(seed)
    }
    fn next_u64(&mut self) -> u64 {
        let mut x = self.0;
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        self.0 = x;
        x
    }
    fn next_usize(&mut self, bound: usize) -> usize {
        if bound == 0 {
            return 0;
        }
        (self.next_u64() as usize) % bound
    }
    fn fill_bytes(&mut self, len: usize) -> Vec<u8> {
        let mut out = vec![0u8; len];
        for b in &mut out {
            *b = (self.next_u64() & 0xff) as u8;
        }
        out
    }
    fn random_unicode_string(&mut self, max_chars: usize) -> String {
        const ALPHABET: &[char] = &[
            'a', 'Z', '0', ' ', '\t', '\r', '\n', '.', '-', '/', 'ا', 'ب', 'گ', 'چ', 'ی', 'ک',
            '\u{200C}', // ZWNJ
            '\u{200D}', // ZWJ
            '\u{FEFF}', // BOM
            '中', '文', '🚀', '👩', '🔬', 'é',
        ];
        let n = self.next_usize(max_chars + 1);
        let mut s = String::with_capacity(n * 2);
        for _ in 0..n {
            s.push(ALPHABET[self.next_usize(ALPHABET.len())]);
        }
        s
    }
}

#[test]
fn property_utf16_mapper_and_normalizer_invariants_hold_over_500_random_multilingual_strings() {
    let mut rng = Rng::new(0xF011_0A6E_4701);
    for _ in 0..500 {
        let s = rng.random_unicode_string(260);
        let mapper = Utf16OffsetMapper::new(&s);
        assert_eq!(mapper.utf16_len(), s.encode_utf16().count());

        let mut expected_u16 = 0usize;
        for (byte_idx, ch) in s.char_indices() {
            assert_eq!(mapper.byte_to_utf16(byte_idx), expected_u16);
            expected_u16 += ch.len_utf16();
        }
        assert_eq!(mapper.byte_to_utf16(s.len()), expected_u16);

        let norm = TextNormalizer.normalize(&s, 17, false);
        assert_eq!(norm.utf16_len, norm.text.encode_utf16().count());
        assert_eq!(norm.original_offsets.len(), norm.utf16_len + 1);
        for w in norm.original_offsets.windows(2) {
            assert!(w[0] <= w[1], "original_offsets must be monotonic");
        }
        if !norm.is_empty() {
            let (orig_start, orig_end) = norm.map_range_to_original(0, norm.utf16_len);
            assert!(orig_start >= 17);
            assert!(orig_end >= orig_start);
            assert!(orig_end <= 17 + s.encode_utf16().count());
        }
    }
}

#[test]
fn fuzz_extract_parsers_never_panic_on_malformed_truncated_or_random_payloads() {
    let mut rng = Rng::new(0xE87A_C700_BEEF);
    let formats = [
        ("f.txt", "text/plain"),
        ("f.md", "text/markdown"),
        ("f.csv", "text/csv"),
        (
            "f.docx",
            "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        ),
        (
            "f.xlsx",
            "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        ),
        (
            "f.pptx",
            "application/vnd.openxmlformats-officedocument.presentationml.presentation",
        ),
        ("f.epub", "application/epub+zip"),
    ];

    let crafted_cases: Vec<Vec<u8>> = vec![
        Vec::new(),
        b"PK\x03\x04".to_vec(),
        b"\xD0\xCF\x11\xE0\xA1\xB1\x1A\xE1".to_vec(), // OLE2 magic
        vec![0xFF, 0xFE, 0x00, 0xD8, 0x00],           // Broken UTF-16 BOM
        b"\"unclosed,csv,\"\"field\n\x00\xff".to_vec(),
    ];

    let mk_req = |name: &str, mime: &str| -> ExtractionRequest {
        serde_json::from_str(&format!(
            r#"{{"document_id":"fuzz","file_name":"{name}","mime_type":"{mime}"}}"#
        ))
        .unwrap()
    };

    for payload in &crafted_cases {
        for &(name, mime) in &formats {
            let req = mk_req(name, mime);
            let _ = extract_and_chunk_bytes(payload, &req, None);
        }
    }

    for iter in 0..140 {
        let len = rng.next_usize(1024);
        let bytes = rng.fill_bytes(len);
        let (name, mime) = formats[iter % formats.len()];
        let req = mk_req(name, mime);
        let _ = extract_and_chunk_bytes(&bytes, &req, None);
    }
}

#[test]
fn fuzz_search_fvec_corrupt_files_and_excerpt_utf16_bounds() {
    let mut rng = Rng::new(0x5EA8_C400_C0DE);
    let tmp = std::env::temp_dir().join(format!("folio_r6_fvec_fuzz_{}", std::process::id()));
    let _ = fs::remove_dir_all(&tmp);
    fs::create_dir_all(&tmp).unwrap();

    let corrupt_payloads: Vec<Vec<u8>> = vec![
        Vec::new(),
        b"BAD!".to_vec(),
        b"FVEC\x99\x00\x00\x00".to_vec(),
        // Valid header magic/version claiming 1_000_000 records in a 64-byte file
        {
            let mut h = Vec::new();
            h.extend_from_slice(b"FVEC");
            h.extend_from_slice(&1u32.to_le_bytes());
            h.extend_from_slice(&384u32.to_le_bytes());
            h.extend_from_slice(&0u32.to_le_bytes());
            h.extend_from_slice(&1_000_000u64.to_le_bytes());
            h.extend_from_slice(&[0u8; 40]);
            h
        },
        rng.fill_bytes(256),
    ];

    for (idx, payload) in corrupt_payloads.iter().enumerate() {
        let p = tmp.join(format!("corrupt_{idx}.fvec"));
        fs::write(&p, payload).unwrap();
        assert!(VectorStore::open_mmap(&p).is_err());
    }

    for _ in 0..200 {
        let text = rng.random_unicode_string(200);
        let query = rng.random_unicode_string(20);
        let excerpt = build_excerpt(&text, &[query], 120);
        let excerpt_u16_len = excerpt.excerpt.encode_utf16().count();
        for span in &excerpt.spans {
            assert!(span.start <= span.end);
            assert!(span.end <= excerpt_u16_len);
        }
    }

    let _ = fs::remove_dir_all(&tmp);
}

#[test]
fn fuzz_vision_codecs_and_region_detector_never_panic() {
    let mut rng = Rng::new(0x7151_0A00_CAFE);

    // Random & truncated image payloads across PNG/JPEG/BMP/WebP/TIFF headers
    let headers: &[&[u8]] = &[
        b"\x89PNG\r\n\x1a\n",
        b"\xFF\xD8\xFF\xE0",
        b"BM\x36\x00\x00\x00",
        b"RIFF\x10\x00\x00\x00WEBP",
        b"II*\x00",
        b"",
    ];
    for i in 0..120 {
        let hdr = headers[i % headers.len()];
        let mut bytes = hdr.to_vec();
        let extra_len = rng.next_usize(512);
        bytes.extend_from_slice(&rng.fill_bytes(extra_len));
        let _ = decode_image_to_rgb(&bytes);
    }

    // Edge-case pixel dimensions & invalid lengths
    assert!(encode_bgra_to_bmp(&[], 0, 0).is_err());
    assert!(encode_bgra_to_bmp(&[0u8; 3], 1, 1).is_err());
    assert!(detect_non_text_regions(&[], 0, 0, &[]).is_empty());
    let masked = mask_native_text_and_crop(
        &[255u8; 16],
        2,
        2,
        &[],
        folio_vision::region_detector::NormalizedBox {
            x: 0.0,
            y: 0.0,
            width: 1.0,
            height: 1.0,
        },
    );
    assert_eq!(masked.crop_width, 2);
    assert_eq!(masked.crop_height, 2);
    assert!(extract_det_line_boxes(&[], 0, 0, 100, 100, 0.3, 1.5, 0.5, 0.4).is_empty());
}

#[test]
fn fuzz_analytics_diff_duplicates_bundles_and_redactor_invariants() {
    let mut rng = Rng::new(0xA4A1_71C5_9999);

    for _ in 0..50 {
        let text_a = rng.random_unicode_string(180);
        let text_b = rng.random_unicode_string(180);
        let diff = compute_document_diff(&DiffRequest {
            chunks_a: vec![ChunkWire {
                text: text_a.clone(),
                page_number: Some(1),
                heading: None,
                start_offset: None,
                end_offset: None,
            }],
            chunks_b: vec![ChunkWire {
                text: text_b.clone(),
                page_number: Some(1),
                heading: None,
                start_offset: None,
                end_offset: None,
            }],
        });
        assert!(!diff.truncated_for_performance);
        assert!((0.0..=1.0).contains(&diff.similarity));

        let _ = analyze_lexical(&LexicalAnalysisRequest {
            documents: vec![
                DocChunksInputWire {
                    doc_id: "a".into(),
                    chunks: vec![RawChunkSliceWire {
                        text: text_a.clone(),
                        start_offset: None,
                        end_offset: None,
                    }],
                },
                DocChunksInputWire {
                    doc_id: "b".into(),
                    chunks: vec![RawChunkSliceWire {
                        text: text_b.clone(),
                        start_offset: None,
                        end_offset: None,
                    }],
                },
            ],
            threshold: 0.5,
            excluded_pair_keys: vec![],
        });

        let _ = redact_secrets(&text_a);
    }

    // Out-of-bounds semantic vector blob must return clean Err, never panic
    let bad_sem = analyze_semantic(
        &SemanticAnalysisMeta {
            entries: vec![
                VectorEntryMetaWire {
                    document_id: "a".into(),
                    offset: 100,
                    len: 16,
                    dimensions: 4,
                    quantization: 0,
                    scale: 1.0,
                },
                VectorEntryMetaWire {
                    document_id: "b".into(),
                    offset: 0,
                    len: 4,
                    dimensions: 4,
                    quantization: 0,
                    scale: 1.0,
                },
            ],
            threshold: 0.8,
            excluded_pair_keys: vec![],
        },
        &[0u8; 8],
    );
    assert!(bad_sem.is_err());

    // Corrupt & traversal.folioindex.zip archives must return Err
    let tmp = std::env::temp_dir().join(format!("folio_r6_bundle_fuzz_{}", std::process::id()));
    let _ = fs::remove_dir_all(&tmp);
    fs::create_dir_all(&tmp).unwrap();
    let bad_zip = tmp.join("corrupt.zip");
    fs::write(&bad_zip, rng.fill_bytes(128)).unwrap();
    assert!(inspect_index_bundle(&bad_zip, DEFAULT_MAX_ARCHIVE_BYTES).is_err());
    assert!(extract_index_bundle(
        &bad_zip,
        &tmp.join("out"),
        DEFAULT_MAX_ARCHIVE_BYTES,
        DEFAULT_MAX_UNCOMPRESSED_BYTES,
    )
    .is_err());

    let missing = Path::new("/nonexistent/folio_missing_bundle.zip");
    assert!(inspect_index_bundle(missing, DEFAULT_MAX_ARCHIVE_BYTES).is_err());

    // Unexpected extra entry inside valid zip must be rejected
    let extra_zip = tmp.join("extra.zip");
    {
        let f = fs::File::create(&extra_zip).unwrap();
        let mut w = zip::ZipWriter::new(f);
        let opts = zip::write::SimpleFileOptions::default();
        for name in [
            "manifest.json",
            "documents.jsonl",
            "chunks.jsonl",
            "embeddings.jsonl",
            "shell.sh",
        ] {
            w.start_file(name, opts).unwrap();
            w.write_all(b"{}").unwrap();
        }
        w.finish().unwrap();
    }
    assert!(inspect_index_bundle(&extra_zip, DEFAULT_MAX_ARCHIVE_BYTES).is_err());
    let _ = fs::remove_dir_all(&tmp);
}

#[test]
fn ffi_null_pointers_and_malformed_json_return_error_codes_without_panicking() {
    unsafe {
        folio_rust_clear_last_error();
        let mut out = FolioBuf::EMPTY;
        let code = folio_rust_analytics_diff_json(ptr::null(), 10, &mut out);
        assert_ne!(code, 0);

        let bad_json = b"{not valid json";
        let code2 = folio_rust_analytics_diff_json(bad_json.as_ptr(), bad_json.len(), &mut out);
        assert_ne!(code2, 0);

        let mut err_buf = FolioBuf::EMPTY;
        assert_eq!(folio_rust_last_error_json(&mut err_buf), 0);
        assert!(err_buf.len > 0);
        FolioBuf::free(err_buf.ptr, err_buf.len, err_buf.cap);

        let mut w = 0u32;
        let mut h = 0u32;
        let code3 = folio_rust_vision_decode_rgb(ptr::null(), 5, &mut w, &mut h, &mut out);
        assert_ne!(code3, 0);

        let code4 =
            folio_rust_extract_bytes_json(ptr::null(), 5, ptr::null(), 0, ptr::null(), &mut out);
        assert_ne!(code4, 0);
    }
}
