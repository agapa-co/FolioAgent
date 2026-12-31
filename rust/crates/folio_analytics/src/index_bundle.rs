//! Streaming `.folioindex.zip` inspect, extract, pack, and parallel local SHA-256 verification.

use std::collections::HashSet;
use std::fs::{self, File};
use std::io::{self, Read, Write};
use std::path::Path;

use folio_core::FolioError;
use folio_fs::hash::sha256_file_path;
use rayon::prelude::*;
use serde::{Deserialize, Serialize};
use zip::write::SimpleFileOptions;
use zip::{CompressionMethod, ZipArchive, ZipReadOptions, ZipWriter};

pub const DEFAULT_MAX_ARCHIVE_BYTES: u64 = 512 * 1024 * 1024;
pub const DEFAULT_MAX_UNCOMPRESSED_BYTES: u64 = 2 * 1024 * 1024 * 1024;
const MAX_MANIFEST_BYTES: u64 = 16 * 1024 * 1024;

pub const ALLOWED_ENTRIES: [&str; 4] = [
    "manifest.json",
    "documents.jsonl",
    "chunks.jsonl",
    "embeddings.jsonl",
];

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct InspectBundleResult {
    pub archive_size_bytes: u64,
    pub manifest_json: String,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct VerifyFileItem {
    pub relative_path: String,
    pub native_path: String,
    #[serde(default)]
    pub expected_size: i64,
    #[serde(default)]
    pub expected_sha256: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct VerifyFilesResult {
    pub missing_paths: Vec<String>,
    pub mismatched_paths: Vec<String>,
    pub matched_paths: Vec<String>,
}

fn validate_entry_name(raw_name: &str, locator: Option<String>) -> Result<String, FolioError> {
    let normalized = raw_name.replace('\\', "/");
    if normalized.starts_with('/')
        || normalized.contains("..")
        || !ALLOWED_ENTRIES.contains(&normalized.as_str())
    {
        return Err(FolioError::security(
            format!("Index bundle contains unexpected or unsafe entry: \"{raw_name}\"."),
            locator,
            Some("folioindex.zip".to_string()),
        ));
    }
    Ok(normalized)
}

/// Validates a `.folioindex.zip` archive without reading bulk entries into memory and returns
/// the archive byte size plus the decoded `manifest.json` string.
pub fn inspect_index_bundle(
    zip_path: &Path,
    max_archive_bytes: u64,
) -> Result<InspectBundleResult, FolioError> {
    let loc = Some(zip_path.to_string_lossy().into_owned());
    let meta = fs::metadata(zip_path)
        .map_err(|_| FolioError::storage("Selected bundle file does not exist.", loc.clone()))?;
    let archive_size = meta.len();
    let limit = if max_archive_bytes == 0 {
        DEFAULT_MAX_ARCHIVE_BYTES
    } else {
        max_archive_bytes
    };
    if archive_size > limit {
        return Err(FolioError::security(
            "Index bundle exceeds the 512 MB safety limit.",
            loc,
            Some("folioindex.zip".to_string()),
        ));
    }

    let file = File::open(zip_path).map_err(|e| {
        FolioError::storage(format!("failed to open index bundle: {e}"), loc.clone())
    })?;
    let mut archive = ZipArchive::new(file).map_err(|e| {
        FolioError::parse(
            format!("invalid index bundle zip: {e}"),
            loc.clone(),
            Some("folioindex.zip".to_string()),
        )
    })?;
    archive.validate_header_consistency().map_err(|e| {
        FolioError::security(
            format!("index bundle failed zip header consistency validation: {e}"),
            loc.clone(),
            Some("folioindex.zip".to_string()),
        )
    })?;

    let mut seen = HashSet::new();
    let mut manifest_index: Option<usize> = None;

    for i in 0..archive.len() {
        let entry = archive
            .by_index_with_options(i, ZipReadOptions::new().enforce_header_consistency(true))
            .map_err(|e| {
                FolioError::parse(
                    format!("corrupt zip entry: {e}"),
                    loc.clone(),
                    Some("folioindex.zip".to_string()),
                )
            })?;
        if entry.is_symlink() {
            return Err(FolioError::security(
                "Index bundle contains a symbolic link entry and was rejected.",
                loc.clone(),
                Some("folioindex.zip".to_string()),
            ));
        }
        if entry.is_dir() {
            continue;
        }
        let entry_name = entry.name().map_err(|e| {
            FolioError::parse(
                format!("invalid zip entry name: {e}"),
                loc.clone(),
                Some("folioindex.zip".to_string()),
            )
        })?;
        let normalized = validate_entry_name(entry_name.as_ref(), loc.clone())?;
        if normalized == "manifest.json" {
            manifest_index = Some(i);
        }
        seen.insert(normalized);
    }

    let required_ok = ALLOWED_ENTRIES.iter().all(|&name| seen.contains(name));
    let Some(m_idx) = manifest_index else {
        return Err(FolioError::parse(
            "Archive is incomplete or missing required FolioAgent index bundle files.",
            loc,
            Some("folioindex.zip".to_string()),
        ));
    };
    if !required_ok {
        return Err(FolioError::parse(
            "Archive is incomplete or missing required FolioAgent index bundle files.",
            loc,
            Some("folioindex.zip".to_string()),
        ));
    }

    let mut manifest_entry = archive
        .by_index_with_options(
            m_idx,
            ZipReadOptions::new().enforce_header_consistency(true),
        )
        .map_err(|e| {
            FolioError::parse(
                format!("failed to read manifest.json: {e}"),
                loc.clone(),
                Some("folioindex.zip".to_string()),
            )
        })?;
    let mut buf = Vec::new();
    let mut limited = (&mut manifest_entry).take(MAX_MANIFEST_BYTES + 1);
    limited.read_to_end(&mut buf).map_err(|e| {
        FolioError::parse(
            format!("failed to read manifest.json: {e}"),
            loc.clone(),
            Some("folioindex.zip".to_string()),
        )
    })?;
    if buf.len() as u64 > MAX_MANIFEST_BYTES {
        return Err(FolioError::security(
            "manifest.json exceeds safety size cap.",
            loc,
            Some("folioindex.zip".to_string()),
        ));
    }
    let manifest_json = String::from_utf8(buf).map_err(|e| {
        FolioError::parse(
            format!("manifest.json is not valid UTF-8: {e}"),
            loc,
            Some("folioindex.zip".to_string()),
        )
    })?;

    Ok(InspectBundleResult {
        archive_size_bytes: archive_size,
        manifest_json,
    })
}

/// Validates and streams the 4 allowed entries of a `.folioindex.zip` into `dest_dir`.
pub fn extract_index_bundle(
    zip_path: &Path,
    dest_dir: &Path,
    max_archive_bytes: u64,
    max_uncompressed_bytes: u64,
) -> Result<(), FolioError> {
    let loc = Some(zip_path.to_string_lossy().into_owned());
    let meta = fs::metadata(zip_path)
        .map_err(|_| FolioError::storage("Selected bundle file does not exist.", loc.clone()))?;
    let limit = if max_archive_bytes == 0 {
        DEFAULT_MAX_ARCHIVE_BYTES
    } else {
        max_archive_bytes
    };
    if meta.len() > limit {
        return Err(FolioError::security(
            "Index bundle exceeds the 512 MB safety limit.",
            loc,
            Some("folioindex.zip".to_string()),
        ));
    }
    let uncomp_limit = if max_uncompressed_bytes == 0 {
        DEFAULT_MAX_UNCOMPRESSED_BYTES
    } else {
        max_uncompressed_bytes
    };

    fs::create_dir_all(dest_dir).map_err(|e| {
        FolioError::storage(
            format!("failed to create extract dir: {e}"),
            Some(dest_dir.to_string_lossy().into_owned()),
        )
    })?;

    let file = File::open(zip_path).map_err(|e| {
        FolioError::storage(format!("failed to open index bundle: {e}"), loc.clone())
    })?;
    let mut archive = ZipArchive::new(file).map_err(|e| {
        FolioError::parse(
            format!("invalid index bundle zip: {e}"),
            loc.clone(),
            Some("folioindex.zip".to_string()),
        )
    })?;
    archive.validate_header_consistency().map_err(|e| {
        FolioError::security(
            format!("index bundle failed zip header consistency validation: {e}"),
            loc.clone(),
            Some("folioindex.zip".to_string()),
        )
    })?;

    // First pass: validate all entry names before writing any byte to disk.
    let mut file_entries: Vec<(usize, String)> = Vec::new();
    let mut seen = HashSet::new();
    for i in 0..archive.len() {
        let entry = archive
            .by_index_with_options(i, ZipReadOptions::new().enforce_header_consistency(true))
            .map_err(|e| {
                FolioError::parse(
                    format!("corrupt zip entry: {e}"),
                    loc.clone(),
                    Some("folioindex.zip".to_string()),
                )
            })?;
        if entry.is_symlink() {
            return Err(FolioError::security(
                "Index bundle contains a symbolic link entry and was rejected.",
                loc.clone(),
                Some("folioindex.zip".to_string()),
            ));
        }
        if entry.is_dir() {
            continue;
        }
        let entry_name = entry.name().map_err(|e| {
            FolioError::parse(
                format!("invalid zip entry name: {e}"),
                loc.clone(),
                Some("folioindex.zip".to_string()),
            )
        })?;
        let normalized = validate_entry_name(entry_name.as_ref(), loc.clone())?;
        seen.insert(normalized.clone());
        file_entries.push((i, normalized));
    }
    if !ALLOWED_ENTRIES.iter().all(|&name| seen.contains(name)) {
        return Err(FolioError::parse(
            "Archive is missing required FolioAgent index bundle files.",
            loc,
            Some("folioindex.zip".to_string()),
        ));
    }

    let mut total_written = 0u64;
    let mut copy_buf = vec![0u8; 64 * 1024];

    for (idx, normalized) in file_entries {
        let mut entry = archive
            .by_index_with_options(idx, ZipReadOptions::new().enforce_header_consistency(true))
            .map_err(|e| {
                FolioError::parse(
                    format!("failed reading entry {normalized}: {e}"),
                    loc.clone(),
                    Some("folioindex.zip".to_string()),
                )
            })?;
        let out_path = dest_dir.join(&normalized);
        let mut out_file = File::create(&out_path).map_err(|e| {
            FolioError::storage(
                format!("failed creating {normalized}: {e}"),
                Some(out_path.to_string_lossy().into_owned()),
            )
        })?;

        loop {
            let n = entry.read(&mut copy_buf).map_err(|e| {
                FolioError::parse(
                    format!("corrupt deflate stream: {e}"),
                    loc.clone(),
                    Some("folioindex.zip".to_string()),
                )
            })?;
            if n == 0 {
                break;
            }
            total_written = total_written.saturating_add(n as u64);
            if total_written > uncomp_limit {
                return Err(FolioError::security(
                    "Index bundle uncompressed content exceeds safety limit.",
                    loc,
                    Some("folioindex.zip".to_string()),
                ));
            }
            out_file.write_all(&copy_buf[..n]).map_err(|e| {
                FolioError::storage(
                    format!("failed writing {normalized}: {e}"),
                    Some(out_path.to_string_lossy().into_owned()),
                )
            })?;
        }
    }

    Ok(())
}

/// Streams the 4 staged bundle files from `staging_dir` into `dest_zip_path`.
pub fn pack_index_bundle(staging_dir: &Path, dest_zip_path: &Path) -> Result<(), FolioError> {
    let dest_loc = Some(dest_zip_path.to_string_lossy().into_owned());
    if let Some(parent) = dest_zip_path.parent() {
        fs::create_dir_all(parent).map_err(|e| {
            FolioError::storage(
                format!("failed creating destination directory: {e}"),
                dest_loc.clone(),
            )
        })?;
    }
    let out_file = File::create(dest_zip_path).map_err(|e| {
        FolioError::storage(
            format!("failed creating destination zip: {e}"),
            dest_loc.clone(),
        )
    })?;
    let mut writer = ZipWriter::new(out_file);
    let options = SimpleFileOptions::default().compression_method(CompressionMethod::Deflated);

    for name in ALLOWED_ENTRIES {
        let src_path = staging_dir.join(name);
        let mut src_file = File::open(&src_path).map_err(|e| {
            FolioError::storage(
                format!("missing staged file {name}: {e}"),
                Some(src_path.to_string_lossy().into_owned()),
            )
        })?;
        writer.start_file(name, options).map_err(|e| {
            FolioError::storage(
                format!("failed starting zip entry {name}: {e}"),
                dest_loc.clone(),
            )
        })?;
        io::copy(&mut src_file, &mut writer).map_err(|e| {
            FolioError::storage(format!("failed compressing {name}: {e}"), dest_loc.clone())
        })?;
    }

    writer
        .finish()
        .map_err(|e| FolioError::storage(format!("failed finalizing zip: {e}"), dest_loc))?;
    Ok(())
}

/// Verifies local native files in parallel (existence, byte size, and streaming SHA-256).
pub fn verify_bundle_files(items: &[VerifyFileItem]) -> VerifyFilesResult {
    enum Outcome {
        Missing(String),
        Mismatched(String),
        Matched(String),
    }

    let outcomes: Vec<Outcome> = items
        .par_iter()
        .map(|item| {
            let path = Path::new(&item.native_path);
            let Ok(meta) = fs::metadata(path) else {
                return Outcome::Missing(item.relative_path.clone());
            };
            if item.expected_size > 0 && meta.len() > 0 && meta.len() != item.expected_size as u64 {
                return Outcome::Mismatched(item.relative_path.clone());
            }
            if let Some(ref expected_hash) = item.expected_sha256 {
                if !expected_hash.is_empty() {
                    match sha256_file_path(path, None) {
                        Ok(actual) => {
                            if !actual.eq_ignore_ascii_case(expected_hash) {
                                return Outcome::Mismatched(item.relative_path.clone());
                            }
                        }
                        Err(_) => return Outcome::Mismatched(item.relative_path.clone()),
                    }
                }
            }
            Outcome::Matched(item.relative_path.clone())
        })
        .collect();

    let mut missing_paths = Vec::new();
    let mut mismatched_paths = Vec::new();
    let mut matched_paths = Vec::new();

    for outcome in outcomes {
        match outcome {
            Outcome::Missing(p) => missing_paths.push(p),
            Outcome::Mismatched(p) => mismatched_paths.push(p),
            Outcome::Matched(p) => matched_paths.push(p),
        }
    }

    VerifyFilesResult {
        missing_paths,
        mismatched_paths,
        matched_paths,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pack_inspect_extract_and_reject_traversal() {
        let tmp = std::env::temp_dir().join(format!(
            "folio_analytics_bundle_test_{}",
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&tmp);
        let stage = tmp.join("stage");
        fs::create_dir_all(&stage).unwrap();
        fs::write(stage.join("manifest.json"), r#"{"version":1}"#).unwrap();
        fs::write(stage.join("documents.jsonl"), "{}\n").unwrap();
        fs::write(stage.join("chunks.jsonl"), "{}\n").unwrap();
        fs::write(stage.join("embeddings.jsonl"), "").unwrap();

        let zip_path = tmp.join("bundle.folioindex.zip");
        pack_index_bundle(&stage, &zip_path).unwrap();

        let inspected = inspect_index_bundle(&zip_path, DEFAULT_MAX_ARCHIVE_BYTES).unwrap();
        assert_eq!(inspected.manifest_json, r#"{"version":1}"#);

        let extract_dir = tmp.join("out");
        extract_index_bundle(
            &zip_path,
            &extract_dir,
            DEFAULT_MAX_ARCHIVE_BYTES,
            DEFAULT_MAX_UNCOMPRESSED_BYTES,
        )
        .unwrap();
        assert!(extract_dir.join("documents.jsonl").exists());

        // Traversal archive must be rejected
        let evil_zip = tmp.join("evil.zip");
        {
            let f = File::create(&evil_zip).unwrap();
            let mut w = ZipWriter::new(f);
            w.start_file("../evil.txt", SimpleFileOptions::default())
                .unwrap();
            w.write_all(b"bad").unwrap();
            w.finish().unwrap();
        }
        assert!(inspect_index_bundle(&evil_zip, DEFAULT_MAX_ARCHIVE_BYTES).is_err());

        // Local file header vs central directory mismatch must be rejected
        let mismatched_zip = tmp.join("mismatched.folioindex.zip");
        let mut bundle_bytes = fs::read(&zip_path).unwrap();
        let needle = b"manifest.json";
        let first_pos = bundle_bytes
            .windows(needle.len())
            .position(|w| w == needle)
            .expect("local header manifest.json");
        bundle_bytes[first_pos] = b'x';
        fs::write(&mismatched_zip, &bundle_bytes).unwrap();
        assert!(inspect_index_bundle(&mismatched_zip, DEFAULT_MAX_ARCHIVE_BYTES).is_err());
        assert!(extract_index_bundle(
            &mismatched_zip,
            &tmp.join("out_mismatch"),
            DEFAULT_MAX_ARCHIVE_BYTES,
            DEFAULT_MAX_UNCOMPRESSED_BYTES,
        )
        .is_err());

        // Symlink entry inside bundle must be rejected
        let symlink_zip = tmp.join("symlink.folioindex.zip");
        {
            let f = File::create(&symlink_zip).unwrap();
            let mut w = ZipWriter::new(f);
            w.add_symlink("manifest.json", "/etc/passwd", SimpleFileOptions::default())
                .unwrap();
            for name in ["documents.jsonl", "chunks.jsonl", "embeddings.jsonl"] {
                w.start_file(name, SimpleFileOptions::default()).unwrap();
                w.write_all(b"{}\n").unwrap();
            }
            w.finish().unwrap();
        }
        assert!(inspect_index_bundle(&symlink_zip, DEFAULT_MAX_ARCHIVE_BYTES).is_err());
        assert!(extract_index_bundle(
            &symlink_zip,
            &tmp.join("out_symlink"),
            DEFAULT_MAX_ARCHIVE_BYTES,
            DEFAULT_MAX_UNCOMPRESSED_BYTES,
        )
        .is_err());

        let _ = fs::remove_dir_all(&tmp);
    }
}
