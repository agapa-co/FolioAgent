use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use crossbeam_channel::{unbounded, Receiver, RecvTimeoutError, Sender};
use folio_core::FolioError;
use notify::event::{ModifyKind, RenameMode};
use notify::{Event, EventKind, RecommendedWatcher, RecursiveMode, Watcher};
use parking_lot::RwLock;
use serde::{Deserialize, Serialize};

use crate::exclusion::{normalize_relative_path, ExclusionMatcher, ExclusionRule};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum WatchEventKind {
    Created,
    Modified,
    Deleted,
    Moved,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct RawWatchEvent {
    pub kind: WatchEventKind,
    pub path: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub destination_path: Option<String>,
    pub timestamp_ms: i64,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct WatchEventDto {
    pub folder_id: String,
    pub path: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub previous_path: Option<String>,
    pub kind: WatchEventKind,
    pub timestamp_ms: i64,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct WatchBatchDto {
    pub folder_id: String,
    pub events: Vec<WatchEventDto>,
    pub emitted_at_ms: i64,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum WatchWarningKind {
    InotifyWatchLimitReached,
    PermissionRevoked,
    PathMissing,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct WatchWarningDto {
    pub folder_id: String,
    pub folder_name: String,
    pub kind: WatchWarningKind,
    pub message: String,
    pub remediation_hint: String,
    pub timestamp_ms: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct WatcherConfig {
    pub folder_id: String,
    pub folder_name: String,
    pub root_path: String,
    #[serde(default = "default_debounce_ms")]
    pub debounce_ms: u64,
    #[serde(default)]
    pub case_sensitive_exclusions: bool,
    #[serde(default)]
    pub exclusions: Vec<ExclusionRule>,
}

fn default_debounce_ms() -> u64 {
    600
}

/// Coalesces duplicate path bursts, drops ephemeral temp create+delete pairs, converts
/// atomic editor replace (delete+create same path) into `Modified`, and correlates
/// cross-directory moves / same-directory renames into `Moved`.
///
/// Exact semantic port of `DesktopFileWatcher.correlateAndCompactEvents`.
pub fn correlate_and_compact_events(
    folder_id: &str,
    raw_events: &[RawWatchEvent],
) -> Vec<WatchEventDto> {
    let mut result = Vec::new();
    let mut latest_by_path: HashMap<String, RawWatchEvent> = HashMap::new();
    let mut path_order: Vec<String> = Vec::new();
    let mut explicit_moves: Vec<RawWatchEvent> = Vec::new();

    for ev in raw_events {
        if ev.kind == WatchEventKind::Moved {
            if let Some(ref dest) = ev.destination_path {
                latest_by_path.remove(&ev.path);
                latest_by_path.remove(dest);
                explicit_moves.push(ev.clone());
                continue;
            }
        }
        match latest_by_path.get(&ev.path).cloned() {
            None => {
                path_order.push(ev.path.clone());
                latest_by_path.insert(ev.path.clone(), ev.clone());
            }
            Some(prev)
                if prev.kind == WatchEventKind::Created && ev.kind == WatchEventKind::Modified =>
            {
                latest_by_path.insert(
                    ev.path.clone(),
                    RawWatchEvent {
                        kind: WatchEventKind::Created,
                        path: ev.path.clone(),
                        destination_path: None,
                        timestamp_ms: ev.timestamp_ms,
                    },
                );
            }
            Some(prev)
                if prev.kind == WatchEventKind::Created && ev.kind == WatchEventKind::Deleted =>
            {
                latest_by_path.remove(&ev.path);
            }
            Some(prev)
                if prev.kind == WatchEventKind::Deleted && ev.kind == WatchEventKind::Created =>
            {
                latest_by_path.insert(
                    ev.path.clone(),
                    RawWatchEvent {
                        kind: WatchEventKind::Modified,
                        path: ev.path.clone(),
                        destination_path: None,
                        timestamp_ms: ev.timestamp_ms,
                    },
                );
            }
            Some(_) => {
                latest_by_path.insert(ev.path.clone(), ev.clone());
            }
        }
    }

    for mv in explicit_moves {
        if let Some(dest) = mv.destination_path {
            result.push(WatchEventDto {
                folder_id: folder_id.to_string(),
                path: dest,
                previous_path: Some(mv.path),
                kind: WatchEventKind::Moved,
                timestamp_ms: mv.timestamp_ms,
            });
        }
    }

    let mut remaining = Vec::new();
    let mut seen_keys = HashSet::new();
    for key in path_order {
        if seen_keys.insert(key.clone()) {
            if let Some(ev) = latest_by_path.remove(&key) {
                remaining.push(ev);
            }
        }
    }

    let mut deleted_indices = Vec::new();
    let mut created_indices = Vec::new();
    for (idx, ev) in remaining.iter().enumerate() {
        match ev.kind {
            WatchEventKind::Deleted => deleted_indices.push(idx),
            WatchEventKind::Created => created_indices.push(idx),
            _ => {}
        }
    }

    let mut matched_indices = HashSet::new();
    for &del_idx in &deleted_indices {
        let del_ev = &remaining[del_idx];
        let del_path = Path::new(&del_ev.path);
        let del_name = del_path.file_name();
        let del_parent = del_path.parent();

        let mut best_create_idx = None;
        for &cr_idx in &created_indices {
            if matched_indices.contains(&cr_idx) {
                continue;
            }
            let cr_ev = &remaining[cr_idx];
            if Path::new(&cr_ev.path).file_name() == del_name && cr_ev.path != del_ev.path {
                best_create_idx = Some(cr_idx);
                break;
            }
        }

        if best_create_idx.is_none() && deleted_indices.len() == 1 && created_indices.len() == 1 {
            let cr_idx = created_indices[0];
            if !matched_indices.contains(&cr_idx) {
                let cr_ev = &remaining[cr_idx];
                let cr_path = Path::new(&cr_ev.path);
                let del_ext = del_path
                    .extension()
                    .and_then(|e| e.to_str())
                    .map(|s| s.to_ascii_lowercase());
                let cr_ext = cr_path
                    .extension()
                    .and_then(|e| e.to_str())
                    .map(|s| s.to_ascii_lowercase());
                if cr_path.parent() == del_parent && del_ext == cr_ext {
                    best_create_idx = Some(cr_idx);
                }
            }
        }

        if let Some(cr_idx) = best_create_idx {
            let cr_ev = &remaining[cr_idx];
            matched_indices.insert(del_idx);
            matched_indices.insert(cr_idx);
            result.push(WatchEventDto {
                folder_id: folder_id.to_string(),
                path: cr_ev.path.clone(),
                previous_path: Some(del_ev.path.clone()),
                kind: WatchEventKind::Moved,
                timestamp_ms: cr_ev.timestamp_ms,
            });
        }
    }

    for (idx, ev) in remaining.into_iter().enumerate() {
        if matched_indices.contains(&idx) {
            continue;
        }
        result.push(WatchEventDto {
            folder_id: folder_id.to_string(),
            path: ev.path,
            previous_path: None,
            kind: ev.kind,
            timestamp_ms: ev.timestamp_ms,
        });
    }

    result
}

/// Native OS directory watcher (`inotify` on Linux, `ReadDirectoryChangesW` on Windows)
/// running debounce, `globset` exclusion filtering, and move correlation entirely in Rust.
pub struct FolderWatcher {
    _watcher: RecommendedWatcher,
    matcher: Arc<RwLock<ExclusionMatcher>>,
    stop_flag: Arc<AtomicBool>,
    wake_tx: Sender<notify::Result<Event>>,
    worker: Option<JoinHandle<()>>,
}

impl FolderWatcher {
    pub fn start<FBatch, FWarn>(
        config: WatcherConfig,
        on_batch: FBatch,
        on_warning: FWarn,
    ) -> Result<Self, FolioError>
    where
        FBatch: Fn(WatchBatchDto) + Send + 'static,
        FWarn: Fn(WatchWarningDto) + Send + 'static,
    {
        let root_path = PathBuf::from(&config.root_path);
        if !root_path.exists() {
            return Err(FolioError::storage(
                format!(
                    "Cannot watch \"{}\" because the directory no longer exists.",
                    config.folder_name
                ),
                Some(config.root_path.clone()),
            ));
        }

        let matcher = Arc::new(RwLock::new(ExclusionMatcher::new(
            &config.exclusions,
            config.case_sensitive_exclusions,
        )));
        let stop_flag = Arc::new(AtomicBool::new(false));
        let (tx, rx) = unbounded::<notify::Result<Event>>();
        let tx_watcher = tx.clone();

        let mut watcher = RecommendedWatcher::new(
            move |res| {
                let _ = tx_watcher.send(res);
            },
            notify::Config::default(),
        )
        .map_err(|e| classify_notify_error(&config, &e))?;

        watcher
            .watch(&root_path, RecursiveMode::Recursive)
            .map_err(|e| classify_notify_error(&config, &e))?;

        let matcher_bg = Arc::clone(&matcher);
        let stop_bg = Arc::clone(&stop_flag);
        let debounce = Duration::from_millis(config.debounce_ms.max(20));

        let worker = thread::Builder::new()
            .name(format!("folio-watch-{}", config.folder_id))
            .spawn(move || {
                run_debounce_loop(
                    config, root_path, debounce, matcher_bg, stop_bg, rx, on_batch, on_warning,
                );
            })
            .map_err(|e| {
                FolioError::storage(format!("Failed to start watcher thread: {e}"), None)
            })?;

        Ok(Self {
            _watcher: watcher,
            matcher,
            stop_flag,
            wake_tx: tx,
            worker: Some(worker),
        })
    }

    /// Updates exclusion rules dynamically without tearing down OS watch descriptors.
    pub fn update_exclusions(&self, exclusions: &[ExclusionRule], case_sensitive: bool) {
        let mut guard = self.matcher.write();
        *guard = ExclusionMatcher::new(exclusions, case_sensitive);
    }
}

impl Drop for FolderWatcher {
    fn drop(&mut self) {
        self.stop_flag.store(true, Ordering::Release);
        // Send a synthetic empty event to wake the debouncer thread immediately.
        let _ = self.wake_tx.send(Ok(Event::default()));
        if let Some(handle) = self.worker.take() {
            let _ = handle.join();
        }
    }
}

#[allow(clippy::too_many_arguments)]
fn run_debounce_loop<FBatch, FWarn>(
    config: WatcherConfig,
    root_path: PathBuf,
    debounce: Duration,
    matcher: Arc<RwLock<ExclusionMatcher>>,
    stop_flag: Arc<AtomicBool>,
    rx: Receiver<notify::Result<Event>>,
    on_batch: FBatch,
    on_warning: FWarn,
) where
    FBatch: Fn(WatchBatchDto),
    FWarn: Fn(WatchWarningDto),
{
    let mut pending: Vec<RawWatchEvent> = Vec::new();
    let mut flush_deadline: Option<Instant> = None;
    let mut pending_rename_from: Option<(String, i64)> = None;

    while !stop_flag.load(Ordering::Acquire) {
        let timeout = match flush_deadline {
            Some(deadline) => deadline.saturating_duration_since(Instant::now()),
            None => Duration::from_millis(250),
        };

        match rx.recv_timeout(timeout) {
            Ok(Ok(event)) => {
                if stop_flag.load(Ordering::Acquire) {
                    break;
                }
                let now_ms = now_epoch_ms();
                let guard = matcher.read();
                translate_notify_event(
                    &root_path,
                    &guard,
                    event,
                    now_ms,
                    &mut pending_rename_from,
                    &mut pending,
                );
                if !pending.is_empty() {
                    flush_deadline = Some(Instant::now() + debounce);
                }
            }
            Ok(Err(err)) => {
                if stop_flag.load(Ordering::Acquire) {
                    break;
                }
                let warning = notify_error_to_warning(&config, &err);
                on_warning(warning);
            }
            Err(RecvTimeoutError::Timeout) => {
                if let Some(deadline) = flush_deadline {
                    if Instant::now() >= deadline && !pending.is_empty() {
                        if let Some((from_path, ts)) = pending_rename_from.take() {
                            pending.push(RawWatchEvent {
                                kind: WatchEventKind::Deleted,
                                path: from_path,
                                destination_path: None,
                                timestamp_ms: ts,
                            });
                        }
                        let compacted = correlate_and_compact_events(&config.folder_id, &pending);
                        pending.clear();
                        flush_deadline = None;
                        if !compacted.is_empty() {
                            on_batch(WatchBatchDto {
                                folder_id: config.folder_id.clone(),
                                events: compacted,
                                emitted_at_ms: now_epoch_ms(),
                            });
                        }
                    }
                }
            }
            Err(RecvTimeoutError::Disconnected) => break,
        }
    }
}

fn translate_notify_event(
    root: &Path,
    matcher: &ExclusionMatcher,
    event: Event,
    now_ms: i64,
    pending_rename_from: &mut Option<(String, i64)>,
    out: &mut Vec<RawWatchEvent>,
) {
    let is_excluded_path = |p: &Path| -> bool {
        if let Ok(rel) = p.strip_prefix(root) {
            let rel_str = normalize_relative_path(&rel.to_string_lossy());
            if !rel_str.is_empty() {
                let is_dir = p.is_dir();
                return matcher.is_excluded(&rel_str, is_dir);
            }
        }
        false
    };

    match event.kind {
        EventKind::Modify(ModifyKind::Name(RenameMode::Both)) if event.paths.len() >= 2 => {
            let from = &event.paths[0];
            let to = &event.paths[1];
            let from_ex = is_excluded_path(from);
            let to_ex = is_excluded_path(to);
            match (from_ex, to_ex) {
                (true, true) => {}
                (true, false) => out.push(RawWatchEvent {
                    kind: WatchEventKind::Created,
                    path: to.to_string_lossy().into_owned(),
                    destination_path: None,
                    timestamp_ms: now_ms,
                }),
                (false, true) => out.push(RawWatchEvent {
                    kind: WatchEventKind::Deleted,
                    path: from.to_string_lossy().into_owned(),
                    destination_path: None,
                    timestamp_ms: now_ms,
                }),
                (false, false) => out.push(RawWatchEvent {
                    kind: WatchEventKind::Moved,
                    path: from.to_string_lossy().into_owned(),
                    destination_path: Some(to.to_string_lossy().into_owned()),
                    timestamp_ms: now_ms,
                }),
            }
        }
        EventKind::Modify(ModifyKind::Name(RenameMode::From)) => {
            if let Some(from) = event.paths.first() {
                if !is_excluded_path(from) {
                    *pending_rename_from = Some((from.to_string_lossy().into_owned(), now_ms));
                }
            }
        }
        EventKind::Modify(ModifyKind::Name(RenameMode::To)) => {
            if let Some(to) = event.paths.first() {
                let to_excluded = is_excluded_path(to);
                if let Some((from_path, _)) = pending_rename_from.take() {
                    if to_excluded {
                        out.push(RawWatchEvent {
                            kind: WatchEventKind::Deleted,
                            path: from_path,
                            destination_path: None,
                            timestamp_ms: now_ms,
                        });
                    } else {
                        out.push(RawWatchEvent {
                            kind: WatchEventKind::Moved,
                            path: from_path,
                            destination_path: Some(to.to_string_lossy().into_owned()),
                            timestamp_ms: now_ms,
                        });
                    }
                } else if !to_excluded {
                    out.push(RawWatchEvent {
                        kind: WatchEventKind::Created,
                        path: to.to_string_lossy().into_owned(),
                        destination_path: None,
                        timestamp_ms: now_ms,
                    });
                }
            }
        }
        EventKind::Create(_) => {
            for p in &event.paths {
                if !is_excluded_path(p) {
                    out.push(RawWatchEvent {
                        kind: WatchEventKind::Created,
                        path: p.to_string_lossy().into_owned(),
                        destination_path: None,
                        timestamp_ms: now_ms,
                    });
                }
            }
        }
        EventKind::Remove(_) => {
            for p in &event.paths {
                if !is_excluded_path(p) {
                    out.push(RawWatchEvent {
                        kind: WatchEventKind::Deleted,
                        path: p.to_string_lossy().into_owned(),
                        destination_path: None,
                        timestamp_ms: now_ms,
                    });
                }
            }
        }
        EventKind::Modify(_) => {
            for p in &event.paths {
                if !is_excluded_path(p) {
                    out.push(RawWatchEvent {
                        kind: WatchEventKind::Modified,
                        path: p.to_string_lossy().into_owned(),
                        destination_path: None,
                        timestamp_ms: now_ms,
                    });
                }
            }
        }
        _ => {}
    }
}

fn is_watch_limit_error(err: &notify::Error) -> bool {
    if matches!(err.kind, notify::ErrorKind::MaxFilesWatch) {
        return true;
    }
    if let notify::ErrorKind::Io(ref io_err) = err.kind {
        if let Some(code) = io_err.raw_os_error() {
            if code == 28 || code == 24 {
                return true;
            }
        }
    }
    let msg = err.to_string().to_lowercase();
    msg.contains("no space left on device")
        || msg.contains("inotify")
        || msg.contains("watch limit")
        || msg.contains("too many open files")
}

fn classify_notify_error(config: &WatcherConfig, err: &notify::Error) -> FolioError {
    if is_watch_limit_error(err) {
        return FolioError::storage(
            format!(
                "System file-watch limit reached (ENOSPC/EMFILE) while monitoring \"{}\": {err}",
                config.folder_name
            ),
            Some(config.root_path.clone()),
        );
    }
    FolioError::storage(
        format!("Failed to watch \"{}\": {err}", config.folder_name),
        Some(config.root_path.clone()),
    )
}

fn notify_error_to_warning(config: &WatcherConfig, err: &notify::Error) -> WatchWarningDto {
    let now_ms = now_epoch_ms();
    if is_watch_limit_error(err) {
        return WatchWarningDto {
            folder_id: config.folder_id.clone(),
            folder_name: config.folder_name.clone(),
            kind: WatchWarningKind::InotifyWatchLimitReached,
            message: format!(
                "System file-watch limit reached while monitoring \"{}\". Falling back to manual and scheduled rescans.",
                config.folder_name
            ),
            remediation_hint: "Raise Linux inotify watches (e.g. `sudo sysctl fs.inotify.max_user_watches=524288`) or add exclusion rules for large build directories.".to_string(),
            timestamp_ms: now_ms,
        };
    }

    let is_perm = matches!(&err.kind, notify::ErrorKind::Io(io_err) if matches!(io_err.raw_os_error(), Some(1 | 5 | 13)));
    if is_perm {
        return WatchWarningDto {
            folder_id: config.folder_id.clone(),
            folder_name: config.folder_name.clone(),
            kind: WatchWarningKind::PermissionRevoked,
            message: format!(
                "Read permission denied while watching \"{}\".",
                config.folder_name
            ),
            remediation_hint: "Verify folder permissions or re-select the folder in Folders."
                .to_string(),
            timestamp_ms: now_ms,
        };
    }

    WatchWarningDto {
        folder_id: config.folder_id.clone(),
        folder_name: config.folder_name.clone(),
        kind: WatchWarningKind::PathMissing,
        message: format!(
            "Live watching stopped for \"{}\". Manual rescan remains available.",
            config.folder_name
        ),
        remediation_hint: "Verify the directory is mounted and try rescanning.".to_string(),
        timestamp_ms: now_ms,
    }
}

fn now_epoch_ms() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn correlate_and_compact_matches_dart_semantics() {
        let t0 = 1_780_000_000_000i64;

        // 1. Create + rapid modifies -> single Created
        let created = correlate_and_compact_events(
            "f1",
            &[
                RawWatchEvent {
                    kind: WatchEventKind::Created,
                    path: "/docs/a.md".into(),
                    destination_path: None,
                    timestamp_ms: t0,
                },
                RawWatchEvent {
                    kind: WatchEventKind::Modified,
                    path: "/docs/a.md".into(),
                    destination_path: None,
                    timestamp_ms: t0 + 50,
                },
            ],
        );
        assert_eq!(created.len(), 1);
        assert_eq!(created[0].kind, WatchEventKind::Created);

        // 2. Ephemeral create + delete -> empty
        let temp = correlate_and_compact_events(
            "f1",
            &[
                RawWatchEvent {
                    kind: WatchEventKind::Created,
                    path: "/docs/.save.swp".into(),
                    destination_path: None,
                    timestamp_ms: t0,
                },
                RawWatchEvent {
                    kind: WatchEventKind::Deleted,
                    path: "/docs/.save.swp".into(),
                    destination_path: None,
                    timestamp_ms: t0 + 10,
                },
            ],
        );
        assert!(temp.is_empty());

        // 3. Atomic save (delete + create same path) -> Modified
        let atomic = correlate_and_compact_events(
            "f1",
            &[
                RawWatchEvent {
                    kind: WatchEventKind::Deleted,
                    path: "/docs/report.txt".into(),
                    destination_path: None,
                    timestamp_ms: t0,
                },
                RawWatchEvent {
                    kind: WatchEventKind::Created,
                    path: "/docs/report.txt".into(),
                    destination_path: None,
                    timestamp_ms: t0 + 10,
                },
            ],
        );
        assert_eq!(atomic.len(), 1);
        assert_eq!(atomic[0].kind, WatchEventKind::Modified);

        // 4. Cross-dir move (same basename) -> Moved
        let moved = correlate_and_compact_events(
            "f1",
            &[
                RawWatchEvent {
                    kind: WatchEventKind::Deleted,
                    path: "/docs/inbox/budget.csv".into(),
                    destination_path: None,
                    timestamp_ms: t0,
                },
                RawWatchEvent {
                    kind: WatchEventKind::Created,
                    path: "/docs/archive/budget.csv".into(),
                    destination_path: None,
                    timestamp_ms: t0 + 25,
                },
            ],
        );
        assert_eq!(moved.len(), 1);
        assert_eq!(moved[0].kind, WatchEventKind::Moved);
        assert_eq!(
            moved[0].previous_path.as_deref(),
            Some("/docs/inbox/budget.csv")
        );
        assert_eq!(moved[0].path, "/docs/archive/budget.csv");
    }

    #[test]
    fn live_watcher_filters_exclusions_and_debounces_bursts() {
        let dir = std::env::temp_dir().join("folio_fs_live_watcher_test");
        let _ = std::fs::remove_dir_all(&dir);
        let git_dir = dir.join(".git");
        std::fs::create_dir_all(&git_dir).unwrap();

        let (tx, rx) = unbounded::<WatchBatchDto>();
        let watcher = FolderWatcher::start(
            WatcherConfig {
                folder_id: "f-live".into(),
                folder_name: "Workspace".into(),
                root_path: dir.to_string_lossy().into_owned(),
                debounce_ms: 80,
                case_sensitive_exclusions: false,
                exclusions: vec![
                    ExclusionRule {
                        pattern: ".git".into(),
                        is_directory: true,
                    },
                    ExclusionRule {
                        pattern: "*.tmp".into(),
                        is_directory: false,
                    },
                ],
            },
            move |batch| {
                let _ = tx.send(batch);
            },
            |_warn| {},
        )
        .expect("watcher started");

        std::fs::write(git_dir.join("HEAD"), "ref: refs/heads/main").unwrap();
        std::fs::write(dir.join("scratch.tmp"), "ignore").unwrap();

        let note = dir.join("notes.md");
        std::fs::write(&note, "v1").unwrap();
        std::fs::write(&note, "v2").unwrap();

        let batch = rx
            .recv_timeout(Duration::from_secs(3))
            .expect("expected debounced batch");
        assert!(batch.events.iter().all(|e| !e.path.contains(".git")));
        assert!(batch.events.iter().all(|e| !e.path.ends_with(".tmp")));
        assert!(batch.events.iter().any(|e| e.path.ends_with("notes.md")));

        drop(watcher);
        let _ = std::fs::remove_dir_all(&dir);
    }
}
