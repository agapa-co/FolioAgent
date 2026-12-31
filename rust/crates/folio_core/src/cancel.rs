use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

use crate::error::FolioError;

/// Lock-free cooperative cancellation token shared between Dart and Rust worker pools.
#[derive(Debug, Clone, Default)]
pub struct CancellationToken {
    cancelled: Arc<AtomicBool>,
}

impl CancellationToken {
    pub fn new() -> Self {
        Self {
            cancelled: Arc::new(AtomicBool::new(false)),
        }
    }

    /// Signals cancellation to every worker observing this token.
    pub fn cancel(&self) {
        self.cancelled.store(true, Ordering::Release);
    }

    /// Returns `true` once [`Self::cancel`] has been called.
    #[inline]
    pub fn is_cancelled(&self) -> bool {
        self.cancelled.load(Ordering::Acquire)
    }

    /// Returns `Err(FolioError::Cancelled)` when cancelled.
    #[inline]
    pub fn check(&self) -> Result<(), FolioError> {
        if self.is_cancelled() {
            Err(FolioError::Cancelled)
        } else {
            Ok(())
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cancel_propagates_across_clones_and_threads() {
        let token = CancellationToken::new();
        let worker_token = token.clone();
        assert!(!worker_token.is_cancelled());
        assert!(worker_token.check().is_ok());

        let handle = std::thread::spawn(move || {
            while !worker_token.is_cancelled() {
                std::thread::yield_now();
            }
            worker_token.check().is_err()
        });

        token.cancel();
        assert!(token.is_cancelled());
        assert!(handle.join().expect("worker joined"));
    }
}
