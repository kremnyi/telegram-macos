#![cfg(unix)]

use std::fs::{self, File, FileTimes, Permissions};
#[cfg(target_os = "linux")]
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::{MetadataExt, PermissionsExt, symlink};
use std::os::unix::net::UnixListener;
use std::path::PathBuf;
use std::sync::atomic::{AtomicU32, Ordering};
use std::time::{Duration, SystemTime};
use telegram_leftovers::answer;

struct Folder(PathBuf);

impl Folder {
    fn new() -> Self {
        static NEXT: AtomicU32 = AtomicU32::new(0);
        let name = format!("lo-{}-{}", std::process::id(), NEXT.fetch_add(1, Ordering::Relaxed));
        let path = std::env::temp_dir().join(name);
        fs::create_dir(&path).unwrap();
        Self(path)
    }

    fn at(&self, name: &str) -> String {
        self.0.join(name).to_str().unwrap().to_owned()
    }

    fn file(&self, name: &str) -> String {
        let path = self.at(name);
        fs::write(&path, [1]).unwrap();
        fs::set_permissions(&path, Permissions::from_mode(0o644)).unwrap();
        path
    }

    fn folder(&self, name: &str) -> String {
        let path = self.at(name);
        fs::create_dir_all(&path).unwrap();
        path
    }

    fn session(&self, name: &str, mode: u32, age: u64) -> String {
        let path = self.folder(name);
        self.file(&format!("{name}/preview"));
        fs::set_permissions(&path, Permissions::from_mode(mode)).unwrap();
        let then = SystemTime::now() - Duration::from_secs(age);
        File::open(&path).unwrap().set_times(FileTimes::new().set_modified(then)).unwrap();
        path
    }

    fn names(&self, name: &str) -> Vec<String> {
        let mut names: Vec<String> =
            fs::read_dir(self.at(name)).unwrap().map(|entry| entry.unwrap().file_name().into_string().unwrap()).collect();
        names.sort();
        names
    }

    fn user(&self) -> String {
        fs::metadata(&self.0).unwrap().uid().to_string()
    }
}

impl Drop for Folder {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn ask(operation: u8, fields: &[&str]) -> Option<Vec<u8>> {
    answer(&[&[operation], fields.join("\0").as_bytes()].concat())
}

fn mode(path: &str) -> u32 {
    fs::symlink_metadata(path).unwrap().mode() & 0o7777
}

fn exists(path: &str) -> bool {
    fs::symlink_metadata(path).is_ok()
}

#[test]
fn only_a_session_folder_that_is_ours_old_private_and_free_is_cleaned() {
    let root = Folder::new();
    let ended = root.session("telegram-session-ended1", 0o700, 61);
    let young = root.session("telegram-session-young1", 0o700, 59);
    let shared = root.session("telegram-session-shared", 0o750, 61);
    let longer = root.session("telegram-session-longer1", 0o700, 61);
    let shorter = root.session("telegram-session-short", 0o700, 61);
    let other = root.session("telegram-session-others", 0o700, 61);
    let held = root.session("telegram-session-locked", 0o700, 61);
    let linked = root.session("elsewhere", 0o700, 61);
    symlink(&linked, root.at("telegram-session-linked")).unwrap();
    let _socket = UnixListener::bind(root.at("telegram-session-socket")).unwrap();
    let lock = File::open(&held).unwrap();
    lock.lock_shared().unwrap();
    let stranger = (root.user().parse::<u32>().unwrap() + 1).to_string();
    ask(4, &[&stranger, &root.at("")]).unwrap();
    assert!(exists(&ended) && exists(&other));
    fs::set_permissions(&other, Permissions::from_mode(0o0)).unwrap();
    ask(4, &[&root.user(), &root.at("")]).unwrap();
    assert!(!exists(&ended));
    for kept in [&young, &shared, &longer, &shorter, &other, &held, &linked] {
        assert!(exists(kept), "{kept}");
    }
    assert!(exists(&root.at("telegram-session-linked")) && exists(&root.at("telegram-session-socket")));
    fs::set_permissions(&other, Permissions::from_mode(0o700)).unwrap();
}

#[test]
fn a_queued_archive_and_its_mark_outlive_the_start_that_made_them() {
    let root = Folder::new();
    let session = "telegram-session-queued";
    root.folder(&format!("{session}/tg_temp_archive_1_2"));
    root.folder(&format!("{session}/tg_temp_archive_3_4"));
    root.folder(&format!("{session}/tg_temp_archive_5_6.account.a.b.queued"));
    root.file(&format!("{session}/tg_temp_archive_1_2.account.binding.writing.queued"));
    root.file(&format!("{session}/tg_temp_archive_7_8.account.binding.writing.queued"));
    let film = root.file("film");
    symlink(&film, root.at(&format!("{session}/link"))).unwrap();
    symlink(&film, root.at(&format!("{session}/tg_temp_archive_3_4.queued"))).unwrap();
    root.session(session, 0o700, 61);
    ask(4, &[&root.user(), &root.at("")]).unwrap();
    assert_eq!(root.names(session), ["tg_temp_archive_1_2", "tg_temp_archive_1_2.account.binding.writing.queued"]);
    assert!(exists(&film));
}

#[test]
fn a_temporary_file_in_the_shared_folder_is_closed_only_when_it_is_one_regular_file_of_ours() {
    let root = Folder::new();
    let picture = root.file("tg_image_1.jpeg");
    let film = root.file("film.mp4");
    let twice = root.file("tg_image_3.jpeg");
    fs::hard_link(&twice, root.at("again")).unwrap();
    let folder = root.folder("tg_image_2.jpeg");
    fs::set_permissions(&folder, Permissions::from_mode(0o755)).unwrap();
    symlink(&film, root.at("tg_image_4.jpeg")).unwrap();
    let _socket = UnixListener::bind(root.at("tg_image_5.jpeg")).unwrap();
    ask(4, &[&root.user(), &root.at("")]).unwrap();
    assert_eq!(mode(&picture), 0o600);
    assert_eq!((mode(&film), mode(&twice), mode(&folder)), (0o644, 0o644, 0o755));
}

#[test]
fn removing_a_temporary_file_follows_no_link_and_leaves_a_queued_archive() {
    let root = Folder::new();
    let remove = |name: &str| ask(0, &[&root.at(name), &root.at(""), name]).unwrap();
    let film = root.file("film.mp4");
    remove("film.mp4");
    assert!(exists(&film));
    let folder = root.folder("tg_image_2.jpeg");
    remove("tg_image_2.jpeg");
    assert!(exists(&folder));
    symlink(&film, root.at("tg_image_1.jpeg")).unwrap();
    remove("tg_image_1.jpeg");
    assert!(!exists(&root.at("tg_image_1.jpeg")) && exists(&film));
    let kept = root.folder("kept");
    root.file("kept/inside");
    let archive = root.folder("tg_temp_archive_1_2");
    let locked = root.folder("tg_temp_archive_1_2/holiday/sea");
    root.file("tg_temp_archive_1_2/holiday/sea/photo.png");
    symlink(&kept, root.at("tg_temp_archive_1_2/holiday/link")).unwrap();
    let closed = root.folder("tg_temp_archive_1_2/holiday/closed");
    root.file("tg_temp_archive_1_2/holiday/closed/note");
    fs::set_permissions(closed, Permissions::from_mode(0o0)).unwrap();
    #[cfg(target_os = "linux")]
    {
        let odd = PathBuf::from(&archive).join(std::ffi::OsStr::from_bytes(b"odd-\xff"));
        fs::create_dir(&odd).unwrap();
        fs::write(odd.join("note"), [1]).unwrap();
        fs::set_permissions(odd, Permissions::from_mode(0o500)).unwrap();
    }
    for path in [&locked, &root.at("tg_temp_archive_1_2/holiday")] {
        fs::set_permissions(path, Permissions::from_mode(0o500)).unwrap();
    }
    let mark = root.file("tg_temp_archive_1_2.account.binding.writing.queued");
    remove("tg_temp_archive_1_2");
    assert!(exists(&root.at("tg_temp_archive_1_2/holiday/sea/photo.png")));
    fs::remove_file(mark).unwrap();
    remove("tg_temp_archive_1_2");
    assert!(!exists(&archive) && exists(&root.at("kept/inside")));
    symlink(&kept, root.at("tg_temp_archive_3_4")).unwrap();
    remove("tg_temp_archive_3_4");
    assert!(!exists(&root.at("tg_temp_archive_3_4")) && exists(&root.at("kept/inside")));
}

#[test]
fn an_archive_is_queued_when_its_mark_is_a_file_or_the_folder_cannot_be_read() {
    let root = Folder::new();
    let queued = |parent: &str| ask(1, &[parent, "tg_temp_archive_1"]).unwrap();
    assert_eq!(queued(&root.at("missing")), [1]);
    root.folder("tg_temp_archive_1.a.queued");
    root.file("tg_temp_archive_12.queued");
    root.file("tg_temp_archive_1.queued.old");
    assert_eq!(queued(&root.at("")), [0]);
    root.file("tg_temp_archive_1.queued");
    assert_eq!(queued(&root.at("")), [1]);
}

#[test]
fn an_archive_folder_is_ours_in_this_temporary_folder_or_in_another_session_beside_it() {
    let root = Folder::new();
    let own = root.folder("telegram-session-mine01");
    let other = root.folder("telegram-session-other1");
    let far = root.folder("deeper/telegram-session-other1");
    let named = root.folder("telegram-session-other12");
    let user = root.user();
    let archive = |parent: &str, name: &str, user: &str| {
        ask(2, &[user, &format!("{parent}/{name}"), name, parent, &own]).unwrap()
    };
    for parent in [&own, &other, &far, &named] {
        root.folder(&format!("{}/tg_temp_archive_1", &parent[root.at("").len()..]));
    }
    assert_eq!(archive(&own, "tg_temp_archive_1", &user), [1]);
    assert_eq!(archive(&other, "tg_temp_archive_1", &user), [1]);
    assert_eq!(archive(&far, "tg_temp_archive_1", &user), [0]);
    assert_eq!(archive(&named, "tg_temp_archive_1", &user), [0]);
    assert_eq!(archive(&own, "tg_temp_archive_1", "4294967295"), [0]);
    assert_eq!(archive(&own, "tg_temp_archive_2", &user), [0]);
    root.folder("telegram-session-mine01/photos");
    assert_eq!(archive(&own, "photos", &user), [0]);
    symlink(&other, format!("{own}/tg_temp_archive_3")).unwrap();
    assert_eq!(archive(&own, "tg_temp_archive_3", &user), [0]);
}

#[test]
fn only_the_marks_of_one_account_are_listed_and_no_more_than_256() {
    let root = Folder::new();
    let own = root.folder("telegram-session-mine01");
    root.folder("telegram-session-other1");
    root.folder("deeper");
    let marks = |owner: &str| ask(3, &[&root.user(), &own, "telegram-session-mine01", owner]).unwrap();
    assert_eq!(marks("account"), b"");
    for name in ["tg_temp_archive_1.other.b.w.queued", "tg_temp_archive_1.account.b.queued", "x.account.b.w.queued", "tg_temp_archive_1.b.account.w.queued"] {
        root.file(&format!("telegram-session-mine01/{name}"));
    }
    assert_eq!(marks("account"), b"");
    let far = root.file("telegram-session-other1/tg_temp_archive_9.account.b.w.queued");
    assert_eq!(marks("account"), far.as_bytes());
    for number in 0..255 {
        root.file(&format!("telegram-session-mine01/tg_temp_archive_{number}.account.b.w.queued"));
    }
    assert_eq!(marks("account").split(|byte| *byte == 0).count(), 256);
    root.file("telegram-session-mine01/tg_temp_archive_900.account.b.w.queued");
    root.file("telegram-session-mine01/tg_temp_archive_901.account.b.w.queued");
    let all = marks("account");
    assert_eq!(all.split(|byte| *byte == 0).count(), 256);
    assert!(!all.split(|byte| *byte == 0).any(|mark| mark == far.as_bytes()));
}
