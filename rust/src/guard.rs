//! A file can be bad enough to take the whole app down. While one is read without the
//! user asking, a mark for it lies on the disk. A mark that is still there later means
//! that the app died on the file, and it is not read like that again.

use std::collections::HashSet;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::{Mutex, MutexGuard};

/// Marks of work that goes on now.
static ACTIVE: Mutex<Option<HashSet<PathBuf>>> = Mutex::new(None);

fn active() -> MutexGuard<'static, Option<HashSet<PathBuf>>> {
    ACTIVE.lock().unwrap_or_else(|e| e.into_inner())
}

/// Puts a mark on the disk. Without one the work still goes on: a full disk must not
/// stop the library.
pub fn put(mark: &Path) {
    if let Some(folder) = mark.parent() {
        let _ = fs::create_dir_all(folder).and_then(|()| fs::write(mark, ""));
    }
    active().get_or_insert_default().insert(mark.to_owned());
}

pub fn take(mark: &Path) {
    active().get_or_insert_default().remove(mark);
    let _ = fs::remove_file(mark);
}

/// The app is quitting as it should, so no work that is under way has harmed it.
pub fn take_all() {
    for mark in active().take().unwrap_or_default() {
        let _ = fs::remove_file(mark);
    }
}

pub struct ReadGuard(PathBuf);

impl ReadGuard {
    /// Marks `name` until the value is dropped. None when the mark is there already.
    pub fn set(folder: &Path, name: &str) -> Option<ReadGuard> {
        let mark = folder.join(name);
        if mark.exists() {
            return None;
        }
        put(&mark);
        Some(ReadGuard(mark))
    }
}

impl Drop for ReadGuard {
    fn drop(&mut self) {
        take(&self.0);
    }
}
