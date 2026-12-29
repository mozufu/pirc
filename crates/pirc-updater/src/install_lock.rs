//! Taking the lock that keeps one updater at work on an install.

use std::fs::File;
use std::time::Duration;

/// Whether `file` is now locked. A program this process is starting holds its
/// open files, a lock among them, for the moment before it runs: a lock that
/// was just released is waited for briefly.
pub fn take(file: &File) -> bool {
    for _ in 0..20 {
        if file.try_lock().is_ok() {
            return true;
        }
        std::thread::sleep(Duration::from_millis(10));
    }
    false
}
