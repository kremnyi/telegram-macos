use crate::names::is_temporary;
use std::fs::{self, Metadata};
use std::os::windows::fs::MetadataExt;
use std::path::Path;
use std::thread;
use std::time::Duration;

const LINK: u32 = 0x400;
const SHARING_VIOLATION: i32 = 32;
const LOCK_VIOLATION: i32 = 33;
const ATTEMPTS: u32 = 40;
const RETRY_DELAY: Duration = Duration::from_millis(50);
const DAY: Duration = Duration::from_secs(86_400);

fn found(path: impl AsRef<Path>) -> Option<Metadata> {
    fs::symlink_metadata(path).ok().filter(|data| data.file_attributes() & LINK == 0)
}

pub fn is_folder(path: impl AsRef<Path>) -> bool {
    found(path).is_some_and(|data| data.is_dir())
}

pub fn is_file(path: impl AsRef<Path>) -> bool {
    found(path).is_some_and(|data| !data.is_dir())
}

pub fn is_owned_folder(path: &str, _: u32) -> bool {
    is_folder(path)
}

pub fn remove(path: impl AsRef<Path>) {
    let path = path.as_ref();
    if fs::symlink_metadata(path).is_ok_and(|data| data.permissions().readonly()) {
        return;
    }
    for _ in 1..ATTEMPTS {
        match fs::remove_file(path) {
            Err(error) if matches!(error.raw_os_error(), Some(SHARING_VIOLATION | LOCK_VIOLATION)) => thread::sleep(RETRY_DELAY),
            _ => return,
        }
    }
    let _ = fs::remove_file(path);
}

pub fn make_writable(_: &Path) {}

pub fn clean(_: u32, _: &str) {}

pub fn remove_old(temporary: &str) {
    for name in crate::texts(temporary).unwrap_or_default().iter().filter(|name| is_temporary(name)) {
        let path = crate::child(temporary, name);
        let age = found(&path).filter(|data| !data.is_dir()).and_then(|data| data.modified().ok()?.elapsed().ok());
        if age.is_some_and(|age| age > DAY) {
            remove(&path);
        }
    }
}
