//! A panic shows to the reader as a file that did not open, which would hide a bug of the
//! app. So each one is written down next to the library.

use std::io::Write;
use std::path::PathBuf;
use std::sync::{Once, OnceLock};

/// A file that has grown past this is begun again.
const LARGEST: u64 = 64 * 1024;

static PATH: OnceLock<PathBuf> = OnceLock::new();

/// Writes down every panic from now on, on any thread, also those that are caught.
pub fn keep_in(path: PathBuf) {
    static SET: Once = Once::new();
    let _ = PATH.set(path);
    SET.call_once(|| {
        let before = std::panic::take_hook();
        std::panic::set_hook(Box::new(move |info| {
            write(&info.to_string());
            before(info);
        }));
    });
}

fn write(message: &str) {
    let Some(path) = PATH.get() else { return };
    let is_large = std::fs::metadata(path).is_ok_and(|m| m.len() > LARGEST);
    let file = std::fs::OpenOptions::new()
        .create(true)
        .write(true)
        .append(!is_large)
        .truncate(is_large)
        .open(path);
    let seconds = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |d| d.as_secs());
    let thread = std::thread::current();
    if let Ok(mut file) = file {
        let name = thread.name().unwrap_or("unnamed");
        let _ = writeln!(file, "{seconds} [{name}] {message}");
    }
}
