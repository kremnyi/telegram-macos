#![forbid(unsafe_code)]

mod names;
mod system;

pub use names::{is_archive, is_temporary};

use names::{ARCHIVE, QUEUED, SESSION, is_session};
use std::ffi::OsString;
use std::fs;
use std::io;
use std::path::Path;

const MARKS: usize = 256;

pub fn answer(message: &[u8]) -> Option<Vec<u8>> {
    let (&operation, text) = message.split_first()?;
    let fields: Vec<&str> = std::str::from_utf8(text).ok()?.split('\0').collect();
    match (operation, fields.as_slice()) {
        (0, [path, parent, name]) => {
            remove_temporary(path, parent, name);
            Some(Vec::new())
        }
        (1, [parent, name]) => Some(vec![u8::from(has_queued_archive(parent, name))]),
        (2, [user, folder, name, parent, temporary]) => {
            Some(vec![u8::from(is_archive_folder(user.parse().ok()?, folder, name, parent, temporary))])
        }
        (3, [user, temporary, name, owner]) => Some(queued_marks(user.parse().ok()?, temporary, name, owner).join("\0").into_bytes()),
        (4, [user, shared]) => {
            system::clean(user.parse().ok()?, shared);
            Some(Vec::new())
        }
        (5, [temporary]) => {
            system::remove_old(temporary);
            Some(Vec::new())
        }
        _ => None,
    }
}

fn entries(folder: impl AsRef<Path>) -> Option<Vec<OsString>> {
    let names: io::Result<Vec<_>> = fs::read_dir(folder).ok()?.map(|entry| entry.map(|entry| entry.file_name())).collect();
    names.ok()
}

fn texts(folder: &str) -> Option<Vec<String>> {
    Some(entries(folder)?.into_iter().filter_map(|name| name.into_string().ok()).collect())
}

fn child(folder: &str, name: &str) -> String {
    format!("{}/{name}", folder.trim_end_matches('/'))
}

fn parent(path: &str) -> Option<&str> {
    path.rsplit_once('/').map(|(parent, _)| parent)
}

fn remove_temporary(path: &str, parent: &str, name: &str) {
    if !is_temporary(name) {
        return;
    }
    if !name.starts_with(ARCHIVE) || !system::is_folder(path) {
        system::remove(path);
    } else if !has_queued_archive(parent, name) {
        remove_files(Path::new(path));
        let _ = fs::remove_dir_all(path);
    }
}

fn remove_files(path: &Path) {
    if !system::is_folder(path) {
        system::remove(path);
        return;
    }
    system::make_writable(path);
    for name in entries(path).unwrap_or_default() {
        remove_files(&path.join(name));
    }
}

fn has_queued_archive(parent: &str, folder: &str) -> bool {
    let Some(names) = texts(parent) else { return true };
    let mark = format!("{folder}.");
    names.iter().any(|name| name.starts_with(&mark) && name.ends_with(QUEUED) && system::is_file(child(parent, name)))
}

fn is_own_session(user: u32, folder: &str, name: &str, temporary: &str) -> bool {
    parent(folder) == parent(temporary) && is_session(name) && system::is_owned_folder(folder, user)
}

fn is_archive_folder(user: u32, folder: &str, name: &str, holder: &str, temporary: &str) -> bool {
    system::is_owned_folder(folder, user)
        && is_archive(name)
        && (holder == temporary || holder.rsplit_once('/').is_some_and(|(_, last)| is_own_session(user, holder, last, temporary)))
}

fn queued_marks(user: u32, temporary: &str, own: &str, owner: &str) -> Vec<String> {
    let mut marks = Vec::new();
    collect(temporary, owner, &mut marks);
    let shared = parent(temporary).unwrap_or_default();
    let shared = if shared.is_empty() { "/" } else { shared };
    for name in texts(shared).unwrap_or_default().iter().filter(|name| name.starts_with(SESSION)) {
        if marks.len() == MARKS {
            break;
        }
        let session = child(shared, name);
        if name != own && is_own_session(user, &session, name, temporary) {
            collect(&session, owner, &mut marks);
        }
    }
    marks
}

fn collect(folder: &str, owner: &str, marks: &mut Vec<String>) {
    let holder = format!(".{owner}.");
    for name in texts(folder).unwrap_or_default() {
        if !name.contains(&holder) || !name.ends_with(QUEUED) {
            continue;
        }
        if marks.len() == MARKS {
            return;
        }
        let parts: Vec<&str> = name.split('.').collect();
        if parts.len() == 5 && parts[1] == owner && parts[0].starts_with(ARCHIVE) {
            marks.push(child(folder, &name));
        }
    }
}
