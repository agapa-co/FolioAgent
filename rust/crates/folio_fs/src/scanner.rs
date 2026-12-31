use std::collections::HashSet;
use std::fs;
use std::path::{Path, PathBuf};
use std::time::UNIX_EPOCH;

use folio_core::{install_in_pool, CancellationToken, FolioError};
use parking_lot::Mutex;
use rayon::prelude::*;
use serde::{Deserialize, Serialize};

use crate::exclusion::{normalize_relative_path, ExclusionMatcher, ExclusionRule};
use crate::mime::detect_mime_type;

/// File metadata record emitted by [`scan_folder`] matching Dart `FileEntryMetadata`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ScannedFileEntry {
    pub full_path: String,
    pub relative_path: String,
    pub file_name: String,
    pub mime_type: String,
    pub file_size: u64,
    /// Whole Unix epoch seconds (matching Drift SQLite `DateTimeColumn` precision).
    pub last_modified_secs: i64,
    /// Milliseconds since Unix epoch (UTC).
    pub last_modified_ms: i64,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash)]
enum DirIdentity {
    #[cfg(unix)]
    DevIno(u64, u64),
    #[cfg(not(unix))]
    CanonicalPath(PathBuf),
}

type LevelScanBatch = (Vec<ScannedFileEntry>, Vec<(PathBuf, String)>);

fn dir_identity(path: &Path, metadata: &fs::Metadata) -> DirIdentity {
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt;
        let _ = path;
        DirIdentity::DevIno(metadata.dev(), metadata.ino())
    }
    #[cfg(not(unix))]
    {
        let _ = metadata;
        let canon = fs::canonicalize(path).unwrap_or_else(|_| path.to_path_buf());
        DirIdentity::CanonicalPath(canon)
    }
}

/// Scans `root` recursively in parallel using FolioAgent's bounded `rayon` pool.
///
/// Guarantees:
/// - Symlink-loop protection via `(dev, ino)` on POSIX and canonical paths on Windows.
/// - Early directory pruning using compiled `globset` [`ExclusionMatcher`].
/// - Graceful skipping of unreadable subdirectories and broken symlinks.
/// - Deterministic sorted output ordered by `full_path`.
pub fn scan_folder(
    root: &Path,
    exclusions: &[ExclusionRule],
    case_sensitive_exclusions: bool,
    cancel: Option<&CancellationToken>,
) -> Result<Vec<ScannedFileEntry>, FolioError> {
    if let Some(tok) = cancel {
        tok.check()?;
    }

    let root_meta = fs::metadata(root).map_err(|e| {
        FolioError::storage(
            format!("Folder no longer exists or is unreadable: {e}"),
            Some(root.to_string_lossy().into_owned()),
        )
    })?;
    if !root_meta.is_dir() {
        return Err(FolioError::storage(
            "Expected a directory path for folder scan.",
            Some(root.to_string_lossy().into_owned()),
        ));
    }

    let matcher = ExclusionMatcher::new(exclusions, case_sensitive_exclusions);
    let visited = Mutex::new(HashSet::<DirIdentity>::new());
    visited.lock().insert(dir_identity(root, &root_meta));

    let cancel_owned = cancel.cloned();
    let mut entries = install_in_pool(|| -> Result<Vec<ScannedFileEntry>, FolioError> {
        let mut frontier: Vec<(PathBuf, String)> = vec![(root.to_path_buf(), String::new())];
        let mut collected = Vec::<ScannedFileEntry>::new();

        while !frontier.is_empty() {
            if let Some(ref tok) = cancel_owned {
                tok.check()?;
            }

            let level_results: Result<Vec<LevelScanBatch>, FolioError> = frontier
                .par_iter()
                .map(|(dir_path, rel_prefix)| {
                    if let Some(ref tok) = cancel_owned {
                        tok.check()?;
                    }
                    let mut local_files = Vec::new();
                    let mut local_subdirs = Vec::new();

                    let read_dir = match fs::read_dir(dir_path) {
                        Ok(rd) => rd,
                        Err(_) => {
                            // Skip unreadable subdirectory without aborting scan.
                            return Ok((local_files, local_subdirs));
                        }
                    };

                    for entry_res in read_dir {
                        if let Some(ref tok) = cancel_owned {
                            tok.check()?;
                        }
                        let entry = match entry_res {
                            Ok(e) => e,
                            Err(_) => continue,
                        };
                        let file_name = entry.file_name().to_string_lossy().into_owned();
                        if file_name.is_empty() {
                            continue;
                        }
                        let rel_path = if rel_prefix.is_empty() {
                            file_name.clone()
                        } else {
                            format!("{rel_prefix}/{file_name}")
                        };
                        let full_path = entry.path();

                        // Follow symlinks (matching Dart `FileStat.stat(entity.path)`) while
                        // breaking directory cycles via `dir_identity`.
                        let meta = match fs::metadata(&full_path) {
                            Ok(m) => m,
                            Err(_) => continue, // Broken symlink or concurrently deleted file.
                        };

                        if meta.is_dir() {
                            if matcher.is_excluded(&rel_path, true) {
                                continue;
                            }
                            let id = dir_identity(&full_path, &meta);
                            if visited.lock().insert(id) {
                                local_subdirs.push((full_path, rel_path));
                            }
                        } else if meta.is_file() {
                            if matcher.is_excluded(&rel_path, false) {
                                continue;
                            }
                            let (secs, ms) = extract_mtime(&meta);
                            let mime_type = detect_mime_type(&full_path);
                            local_files.push(ScannedFileEntry {
                                full_path: full_path.to_string_lossy().into_owned(),
                                relative_path: normalize_relative_path(&rel_path),
                                file_name,
                                mime_type,
                                file_size: meta.len(),
                                last_modified_secs: secs,
                                last_modified_ms: ms,
                            });
                        }
                    }

                    Ok((local_files, local_subdirs))
                })
                .collect();

            let mut next_frontier = Vec::new();
            for (mut files, mut subdirs) in level_results? {
                collected.append(&mut files);
                next_frontier.append(&mut subdirs);
            }
            frontier = next_frontier;
        }

        Ok(collected)
    })??;

    entries.sort_by(|a, b| a.full_path.cmp(&b.full_path));
    Ok(entries)
}

fn extract_mtime(meta: &fs::Metadata) -> (i64, i64) {
    match meta.modified() {
        Ok(st) => match st.duration_since(UNIX_EPOCH) {
            Ok(d) => (d.as_secs() as i64, d.as_millis() as i64),
            Err(before) => {
                let d = before.duration();
                (-(d.as_secs() as i64), -(d.as_millis() as i64))
            }
        },
        Err(_) => (0, 0),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;

    #[test]
    fn scans_exclusions_magic_mime_and_breaks_symlink_cycles() {
        let root = std::env::temp_dir().join("folio_fs_scanner_unit_test");
        let _ = fs::remove_dir_all(&root);
        let docs = root.join("docs");
        let sub = docs.join("sub");
        let git = root.join(".git");
        fs::create_dir_all(&sub).unwrap();
        fs::create_dir_all(&git).unwrap();

        fs::write(root.join("readme.md"), "# FolioAgent").unwrap();
        fs::write(root.join("scratch.tmp"), "ignore").unwrap();
        fs::write(docs.join("data.csv"), "a,b\n1,2\n").unwrap();
        fs::write(git.join("HEAD"), "ref: refs/heads/main").unwrap();

        let mut pdf = fs::File::create(sub.join("raw_document")).unwrap();
        pdf.write_all(b"%PDF-1.7\n").unwrap();

        #[cfg(unix)]
        {
            std::os::unix::fs::symlink(&root, sub.join("cycle_to_root")).unwrap();
        }

        let exclusions = vec![
            ExclusionRule {
                pattern: ".git".into(),
                is_directory: true,
            },
            ExclusionRule {
                pattern: "*.tmp".into(),
                is_directory: false,
            },
        ];

        let entries = scan_folder(&root, &exclusions, false, None).expect("scan ok");
        let rels: Vec<&str> = entries.iter().map(|e| e.relative_path.as_str()).collect();
        assert_eq!(
            rels,
            vec!["docs/data.csv", "docs/sub/raw_document", "readme.md"]
        );

        assert_eq!(entries[0].mime_type, "text/csv");
        assert_eq!(entries[1].mime_type, "application/pdf");
        assert_eq!(entries[2].mime_type, "text/markdown");

        let _ = fs::remove_dir_all(&root);
    }
}
