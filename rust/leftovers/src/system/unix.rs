use crate::names::{ARCHIVE, QUEUED, SESSION, is_session, is_temporary};
use std::collections::HashSet;
use std::fs::{self, File, Metadata, OpenOptions, Permissions};
use std::io;
use std::os::unix::fs::{MetadataExt, OpenOptionsExt, PermissionsExt};
use std::path::Path;
#[cfg(any(target_os = "linux", target_os = "android"))]
use std::os::fd::AsRawFd;
use std::time::Duration;

const IS_LINUX: bool = cfg!(any(target_os = "linux", target_os = "android"));
const NO_FOLLOW: i32 = match (IS_LINUX, cfg!(any(target_arch = "arm", target_arch = "aarch64"))) {
    (false, _) => 0x100,
    (true, false) => 0x2_0000,
    (true, true) => 0x8000,
};
#[cfg(any(target_os = "linux", target_os = "android"))]
const NAME_ONLY: i32 = 0o1000_0000;
const NO_WAIT: i32 = if IS_LINUX { 0o4000 } else { 0x4 };
const YOUNG: Duration = Duration::from_secs(60);

fn found(path: impl AsRef<Path>) -> Option<Metadata> {
    fs::symlink_metadata(path).ok()
}

pub fn is_folder(path: impl AsRef<Path>) -> bool {
    found(path).is_some_and(|data| data.is_dir())
}

pub fn is_file(path: impl AsRef<Path>) -> bool {
    found(path).is_some_and(|data| data.is_file())
}

pub fn is_owned_folder(path: &str, user: u32) -> bool {
    found(path).is_some_and(|data| data.is_dir() && data.uid() == user)
}

pub fn remove(path: impl AsRef<Path>) {
    let _ = fs::remove_file(path);
}

fn open(path: impl AsRef<Path>) -> io::Result<File> {
    OpenOptions::new().read(true).custom_flags(NO_FOLLOW | NO_WAIT).open(path)
}

fn writable(data: &Metadata) -> Permissions {
    Permissions::from_mode(data.mode() & 0o7777 | 0o700)
}

#[cfg(any(target_os = "linux", target_os = "android"))]
pub fn make_writable(path: &Path) {
    let Ok(named) = OpenOptions::new().read(true).custom_flags(NO_FOLLOW | NAME_ONLY).open(path) else { return };
    let Some(data) = named.metadata().ok().filter(Metadata::is_dir) else { return };
    let _ = fs::set_permissions(format!("/proc/self/fd/{}", named.as_raw_fd()), writable(&data));
}

#[cfg(not(any(target_os = "linux", target_os = "android")))]
pub fn make_writable(path: &Path) {
    let Some(data) = found(path).filter(Metadata::is_dir) else { return };
    let _ = match open(path) {
        Ok(folder) => folder.set_permissions(writable(&data)),
        Err(error) if error.kind() == io::ErrorKind::PermissionDenied => fs::set_permissions(path, writable(&data)),
        Err(error) => Err(error),
    };
}

pub fn clean(user: u32, shared: &str) {
    for name in crate::texts(shared).unwrap_or_default() {
        if !name.starts_with(SESSION) && !is_temporary(&name) {
            continue;
        }
        let path = crate::child(shared, &name);
        let Ok(held) = open(&path) else { continue };
        let Ok(data) = held.metadata() else { continue };
        if data.uid() != user {
            continue;
        }
        if is_temporary(&name) && data.is_file() && data.nlink() == 1 {
            let _ = held.set_permissions(Permissions::from_mode(0o600));
        }
        let is_old = || data.modified().ok().and_then(|changed| changed.elapsed().ok()).is_some_and(|age| age > YOUNG);
        if is_session(&name) && data.is_dir() && data.mode() & 0o777 == 0o700 && is_old() && held.try_lock().is_ok() {
            clean_session(&path);
        }
    }
}

fn clean_session(session: &str) {
    let Some(names) = crate::entries(session) else { return };
    let mut kept = HashSet::new();
    for name in names.iter().filter_map(|name| name.to_str()).filter(|name| name.starts_with(ARCHIVE) && name.ends_with(QUEUED)) {
        let folder = name.split('.').next().unwrap_or_default();
        if is_folder(crate::child(session, folder)) && is_file(crate::child(session, name)) {
            kept.extend([folder, name]);
        }
    }
    for name in names.iter().filter(|name| !name.to_str().is_some_and(|name| kept.contains(name))) {
        let path = Path::new(session).join(name);
        let _ = if is_folder(&path) { fs::remove_dir_all(&path) } else { fs::remove_file(&path) };
    }
    if kept.is_empty() {
        let _ = fs::remove_dir(session);
    }
}

pub fn remove_old(_: &str) {}
