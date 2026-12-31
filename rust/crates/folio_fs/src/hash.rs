use std::fs::File;
use std::io::Read;
use std::path::Path;

use folio_core::{install_in_pool, CancellationToken, FolioError};
use rayon::prelude::*;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

const HASH_BUF_SIZE: usize = 64 * 1024;

/// Result entry returned by [`hash_files_batch`].
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BatchHashItem {
    pub path: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub sha256: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
}

/// Computes lowercase hex SHA-256 of an in-memory byte slice using hardware SHA-NI / ARMv8 Crypto.
pub fn sha256_bytes(bytes: &[u8]) -> String {
    let digest = Sha256::digest(bytes);
    hex::encode(digest)
}

/// Streams a `Read` source in 64 KB chunks to compute its lowercase hex SHA-256 digest.
pub fn sha256_reader<R: Read>(
    reader: &mut R,
    cancel: Option<&CancellationToken>,
) -> Result<String, FolioError> {
    let mut hasher = Sha256::new();
    let mut buf = [0u8; HASH_BUF_SIZE];
    loop {
        if let Some(tok) = cancel {
            tok.check()?;
        }
        let n = reader.read(&mut buf)?;
        if n == 0 {
            break;
        }
        hasher.update(&buf[..n]);
    }
    Ok(hex::encode(hasher.finalize()))
}

/// Computes lowercase hex SHA-256 of a native file path using 64 KB streaming I/O.
pub fn sha256_file_path(
    path: &Path,
    cancel: Option<&CancellationToken>,
) -> Result<String, FolioError> {
    if let Some(tok) = cancel {
        tok.check()?;
    }
    let mut file = File::open(path).map_err(|e| {
        FolioError::storage(
            format!("Unable to open file for SHA-256: {e}"),
            Some(path.to_string_lossy().into_owned()),
        )
    })?;
    sha256_reader(&mut file, cancel).map_err(|e| match e {
        FolioError::Cancelled => FolioError::Cancelled,
        other => FolioError::storage(other.to_string(), Some(path.to_string_lossy().into_owned())),
    })
}

/// Takes ownership of a POSIX/Android detached read-only file descriptor (`ParcelFileDescriptor.detachFd()`),
/// streams its contents to compute SHA-256, and closes the descriptor deterministically on exit.
///
/// # Safety
/// `fd` must be a valid, owned, open file descriptor not simultaneously closed by another owner.
#[cfg(unix)]
pub unsafe fn sha256_raw_fd(
    fd: i32,
    cancel: Option<&CancellationToken>,
) -> Result<String, FolioError> {
    use std::os::unix::io::FromRawFd;

    if fd < 0 {
        return Err(FolioError::invalid_arg(format!(
            "Invalid file descriptor: {fd}"
        )));
    }
    let mut file = File::from_raw_fd(fd);
    sha256_reader(&mut file, cancel)
}

/// Hashes a batch of native file paths in parallel inside FolioAgent's bounded `rayon` pool.
///
/// Individual file read failures are recorded per item without aborting the batch; cancellation
/// aborts promptly and returns `Err(FolioError::Cancelled)`.
pub fn hash_files_batch(
    paths: &[String],
    cancel: Option<&CancellationToken>,
) -> Result<Vec<BatchHashItem>, FolioError> {
    if paths.is_empty() {
        return Ok(Vec::new());
    }
    if let Some(tok) = cancel {
        tok.check()?;
    }

    let cancel_owned = cancel.cloned();
    let results = install_in_pool(|| {
        paths
            .par_iter()
            .map(|path_str| {
                if let Some(ref tok) = cancel_owned {
                    if tok.is_cancelled() {
                        return Err(FolioError::Cancelled);
                    }
                }
                match sha256_file_path(Path::new(path_str), cancel_owned.as_ref()) {
                    Ok(digest) => Ok(BatchHashItem {
                        path: path_str.clone(),
                        sha256: Some(digest),
                        error: None,
                    }),
                    Err(FolioError::Cancelled) => Err(FolioError::Cancelled),
                    Err(err) => Ok(BatchHashItem {
                        path: path_str.clone(),
                        sha256: None,
                        error: Some(err.to_string()),
                    }),
                }
            })
            .collect::<Result<Vec<_>, FolioError>>()
    })??;

    Ok(results)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;

    #[test]
    fn sha256_matches_known_nist_vectors_and_batch_parallel() {
        // SHA-256("abc") = ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad
        assert_eq!(
            sha256_bytes(b"abc"),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        );
        assert_eq!(
            sha256_bytes(b""),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        );

        let dir = std::env::temp_dir().join("folio_fs_hash_batch_test");
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).expect("mkdir");

        let p1 = dir.join("a.txt");
        let p2 = dir.join("b.txt");
        File::create(&p1).unwrap().write_all(b"abc").unwrap();
        File::create(&p2).unwrap().write_all(b"folio").unwrap();
        let missing = dir.join("missing.txt");

        let batch = hash_files_batch(
            &[
                p1.to_string_lossy().into_owned(),
                p2.to_string_lossy().into_owned(),
                missing.to_string_lossy().into_owned(),
            ],
            None,
        )
        .expect("batch succeeded");

        assert_eq!(batch.len(), 3);
        assert_eq!(
            batch[0].sha256.as_deref(),
            Some("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        );
        assert_eq!(
            batch[1].sha256.as_deref(),
            Some(sha256_bytes(b"folio").as_str())
        );
        assert!(batch[2].sha256.is_none());
        assert!(batch[2].error.is_some());

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[cfg(unix)]
    #[test]
    fn sha256_raw_fd_streams_and_closes_fd() {
        use std::os::unix::io::IntoRawFd;

        let path = std::env::temp_dir().join("folio_fs_raw_fd_test.txt");
        File::create(&path).unwrap().write_all(b"abc").unwrap();
        let fd = File::open(&path).unwrap().into_raw_fd();
        let digest = unsafe { sha256_raw_fd(fd, None) }.expect("fd hash");
        assert_eq!(
            digest,
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        );
        let _ = std::fs::remove_file(&path);
    }
}
