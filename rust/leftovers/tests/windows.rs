#![cfg(windows)]

use std::fs::{self, File, FileTimes, OpenOptions};
use std::os::windows::fs::OpenOptionsExt;
use std::thread;
use std::time::{Duration, SystemTime};
use telegram_leftovers::answer;

#[test]
fn a_start_removes_our_files_older_than_a_day_and_waits_a_moment_for_a_held_one() {
    let folder = std::env::temp_dir().join(format!("leftovers-{}", std::process::id()));
    fs::create_dir_all(folder.join("tg_image_2.png")).unwrap();
    let old = |name: &str, age: u64| {
        let path = folder.join(name);
        fs::write(&path, [1]).unwrap();
        let then = SystemTime::now() - Duration::from_secs(age);
        File::options().write(true).open(&path).unwrap().set_times(FileTimes::new().set_modified(then)).unwrap();
        path
    };
    let gone = old("tg_image_1.png", 86_500);
    let young = old("tg_image_3.png", 86_300);
    let foreign = old("notes.txt", 86_500);
    let closed = old("tg_image_4.png", 86_500);
    let mut permissions = fs::metadata(&closed).unwrap().permissions();
    permissions.set_readonly(true);
    fs::set_permissions(&closed, permissions.clone()).unwrap();
    let moment = old("tg_image_5.png", 86_500);
    let long = old("tg_image_6.png", 86_500);
    let hold = |path| OpenOptions::new().read(true).share_mode(1).open(path).unwrap();
    let (briefly, held) = (hold(&moment), hold(&long));
    let release = thread::spawn(move || {
        thread::sleep(Duration::from_millis(300));
        drop(briefly);
    });
    answer(&[&[5], folder.to_str().unwrap().as_bytes()].concat()).unwrap();
    release.join().unwrap();
    assert!(!gone.exists() && !moment.exists());
    assert!(young.exists() && foreign.exists() && closed.exists() && long.exists() && folder.join("tg_image_2.png").exists());
    drop(held);
    #[allow(clippy::permissions_set_readonly_false)]
    permissions.set_readonly(false);
    fs::set_permissions(&closed, permissions).unwrap();
    fs::remove_dir_all(folder).unwrap();
}
