use std::sync::atomic::{AtomicU32, AtomicU64, Ordering};
use std::sync::Arc;

use once_cell::sync::Lazy;
use parking_lot::{Mutex, RwLock};
use serde::{Deserialize, Serialize};

use crate::error::FolioError;

/// Memory pressure levels forwarded from Flutter (`App.didHaveMemoryPressure` / lifecycle hooks).
#[repr(u32)]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum MemoryPressureLevel {
    Moderate = 1,
    Critical = 2,
    Background = 3,
}

impl MemoryPressureLevel {
    pub fn from_u32(value: u32) -> Self {
        match value {
            1 => Self::Moderate,
            2 => Self::Critical,
            3 => Self::Background,
            _ => Self::Moderate,
        }
    }
}

/// Diagnostic snapshot exposed to Settings -> About and test suites.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct EngineInfo {
    pub engine_version: String,
    pub abi_version: u32,
    pub target_arch: String,
    pub target_os: String,
    pub simd_features: Vec<String>,
    pub rayon_max_threads: u32,
    pub rayon_active_threads: u32,
    pub memory_trim_count: u64,
}

pub const FOLIO_RUST_ABI_VERSION: u32 = 1;

static MAX_THREADS: AtomicU32 = AtomicU32::new(0);
static MEMORY_TRIM_COUNT: AtomicU64 = AtomicU64::new(0);

type TrimHook = Box<dyn Fn(MemoryPressureLevel) + Send + Sync + 'static>;

static TRIM_HOOKS: Lazy<Mutex<Vec<TrimHook>>> = Lazy::new(|| Mutex::new(Vec::new()));

struct ManagedPool {
    threads: usize,
    pool: Arc<rayon::ThreadPool>,
}

static RAYON_POOL: Lazy<RwLock<Option<ManagedPool>>> = Lazy::new(|| RwLock::new(None));

fn default_thread_count() -> usize {
    let available = std::thread::available_parallelism()
        .map(|n| n.get())
        .unwrap_or(2);
    if cfg!(target_os = "android") {
        available.clamp(1, 2)
    } else {
        available.clamp(1, 8)
    }
}

fn build_pool(threads: usize) -> Result<Arc<rayon::ThreadPool>, FolioError> {
    rayon::ThreadPoolBuilder::new()
        .num_threads(threads)
        .thread_name(|idx| format!("folio-rust-{idx}"))
        .build()
        .map(Arc::new)
        .map_err(|err| FolioError::InsufficientMemory {
            message: format!("Failed to initialize Rust worker pool ({threads} threads): {err}"),
            required_bytes: None,
            available_bytes: None,
        })
}

/// Sets the dynamic concurrency cap (`1..=64`) used by FolioAgent's managed `rayon` worker pool.
///
/// Called by `IndexingPipeline.setMaxConcurrency` and `PowerGuardEvaluator` to throttle
/// background CPU/RAM usage on mobile or Battery Saver.
pub fn set_max_threads(max_threads: u32) -> Result<u32, FolioError> {
    if max_threads == 0 || max_threads > 64 {
        return Err(FolioError::invalid_arg(format!(
            "max_threads must be between 1 and 64, got {max_threads}"
        )));
    }
    let clamped = max_threads as usize;
    MAX_THREADS.store(max_threads, Ordering::Release);

    let mut guard = RAYON_POOL.write();
    if let Some(existing) = guard.as_ref() {
        if existing.threads == clamped {
            return Ok(max_threads);
        }
    }
    // Rebuild lazily if a pool already exists; otherwise it will be built on first use.
    if guard.is_some() {
        let pool = build_pool(clamped)?;
        *guard = Some(ManagedPool {
            threads: clamped,
            pool,
        });
    }
    Ok(max_threads)
}

/// Returns the configured maximum worker count (initializing to the platform default if unset).
pub fn current_max_threads() -> u32 {
    let configured = MAX_THREADS.load(Ordering::Acquire);
    if configured > 0 {
        configured
    } else {
        default_thread_count() as u32
    }
}

/// Returns the active `rayon` pool (creating it lazily on first use).
pub fn active_pool() -> Result<Arc<rayon::ThreadPool>, FolioError> {
    let desired = current_max_threads() as usize;
    {
        let read = RAYON_POOL.read();
        if let Some(managed) = read.as_ref() {
            if managed.threads == desired {
                return Ok(Arc::clone(&managed.pool));
            }
        }
    }

    let mut write = RAYON_POOL.write();
    if let Some(managed) = write.as_ref() {
        if managed.threads == desired {
            return Ok(Arc::clone(&managed.pool));
        }
    }
    let pool = build_pool(desired)?;
    *write = Some(ManagedPool {
        threads: desired,
        pool: Arc::clone(&pool),
    });
    Ok(pool)
}

/// Runs `op` inside the bounded FolioAgent `rayon` pool so all parallel workloads obey
/// `PowerGuardEvaluator` thread limits.
pub fn install_in_pool<OP, R>(op: OP) -> Result<R, FolioError>
where
    OP: FnOnce() -> R + Send,
    R: Send,
{
    let pool = active_pool()?;
    Ok(pool.install(op))
}

/// Registers a subsystem hook invoked when Flutter signals memory pressure (`trim_memory`).
pub fn register_trim_hook<F>(hook: F)
where
    F: Fn(MemoryPressureLevel) + Send + Sync + 'static,
{
    TRIM_HOOKS.lock().push(Box::new(hook));
}

/// Invokes all registered memory-trim hooks and drops idle worker threads on critical/background
/// pressure so mobile OSes do not OOM-kill FolioAgent.
pub fn trim_memory(level: MemoryPressureLevel) -> u64 {
    let count = MEMORY_TRIM_COUNT.fetch_add(1, Ordering::AcqRel) + 1;

    if matches!(
        level,
        MemoryPressureLevel::Critical | MemoryPressureLevel::Background
    ) {
        // Release idle rayon worker stacks; the pool will recreate lazily on next work item.
        let mut guard = RAYON_POOL.write();
        *guard = None;
    }

    let hooks = TRIM_HOOKS.lock();
    for hook in hooks.iter() {
        let _ = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
            hook(level);
        }));
    }
    count
}

/// Runtime CPU SIMD & hardware crypto capability detection.
pub fn detect_simd_features() -> Vec<String> {
    let mut features = Vec::new();

    #[cfg(any(target_arch = "x86", target_arch = "x86_64"))]
    {
        if std::arch::is_x86_feature_detected!("sse4.2") {
            features.push("SSE4.2".to_string());
        }
        if std::arch::is_x86_feature_detected!("avx2") {
            features.push("AVX2".to_string());
        }
        if std::arch::is_x86_feature_detected!("fma") {
            features.push("FMA".to_string());
        }
        if std::arch::is_x86_feature_detected!("avx512f") {
            features.push("AVX-512F".to_string());
        }
        if std::arch::is_x86_feature_detected!("avx512vnni") {
            features.push("AVX-512-VNNI".to_string());
        }
        if std::arch::is_x86_feature_detected!("sha") {
            features.push("SHA-NI".to_string());
        }
    }

    #[cfg(target_arch = "aarch64")]
    {
        if std::arch::is_aarch64_feature_detected!("neon") {
            features.push("NEON".to_string());
        }
        if std::arch::is_aarch64_feature_detected!("dotprod") {
            features.push("NEON-DOTPROD".to_string());
        }
        if std::arch::is_aarch64_feature_detected!("sha2") {
            features.push("ARMv8-SHA2".to_string());
        }
        if std::arch::is_aarch64_feature_detected!("fp16") {
            features.push("FP16".to_string());
        }
    }

    features
}

/// Builds a live [`EngineInfo`] diagnostic snapshot.
pub fn engine_info() -> EngineInfo {
    let active_threads = RAYON_POOL
        .read()
        .as_ref()
        .map(|m| m.threads as u32)
        .unwrap_or(0);

    EngineInfo {
        engine_version: env!("CARGO_PKG_VERSION").to_string(),
        abi_version: FOLIO_RUST_ABI_VERSION,
        target_arch: std::env::consts::ARCH.to_string(),
        target_os: std::env::consts::OS.to_string(),
        simd_features: detect_simd_features(),
        rayon_max_threads: current_max_threads(),
        rayon_active_threads: active_threads,
        memory_trim_count: MEMORY_TRIM_COUNT.load(Ordering::Acquire),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::AtomicUsize;

    #[test]
    fn rayon_pool_respects_dynamic_caps_and_trim_hooks() {
        assert!(set_max_threads(0).is_err());
        assert!(set_max_threads(65).is_err());

        assert_eq!(set_max_threads(2).expect("set 2"), 2);
        let sum = install_in_pool(|| {
            use rayon::prelude::*;
            (0..1000usize).into_par_iter().sum::<usize>()
        })
        .expect("pool ran");
        assert_eq!(sum, 499_500);

        let info = engine_info();
        assert_eq!(info.rayon_max_threads, 2);
        assert_eq!(info.rayon_active_threads, 2);
        assert_eq!(info.abi_version, FOLIO_RUST_ABI_VERSION);

        let hook_hits = Arc::new(AtomicUsize::new(0));
        let hook_hits_clone = Arc::clone(&hook_hits);
        register_trim_hook(move |_level| {
            hook_hits_clone.fetch_add(1, Ordering::Relaxed);
        });

        let trims = trim_memory(MemoryPressureLevel::Critical);
        assert!(trims >= 1);
        assert!(hook_hits.load(Ordering::Relaxed) >= 1);
        assert_eq!(engine_info().rayon_active_threads, 0);
    }
}
