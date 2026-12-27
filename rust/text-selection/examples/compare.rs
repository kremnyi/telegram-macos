#[path = "../tests/common/mod.rs"]
mod common;
use std::{hint::black_box, io, time::Instant};
use telegram_text_selection::{paragraph, word};

fn bench() {
    for size in [4, 512] {
        let text = "message_".repeat(size);
        let mut times = [0.0; 9];
        let count = if size == 4 { 100000 } else { 1000 };
        let mut total = 0;
        for elapsed in &mut times {
            let start = Instant::now();
            for i in 0..count {
                let s: Vec<u16> = black_box(&text).encode_utf16().collect();
                let at = size * 4 + i % 4;
                let w = word(&s, at, None, |_| None, |_| unreachable!()).unwrap();
                let p = paragraph(&s, at, None).unwrap();
                total += black_box(w.len() + p.len());
            }
            *elapsed = start.elapsed().as_nanos() as f64 / count as f64;
        }
        times.sort_by(f64::total_cmp);
        println!("Rust {} {} ns {total}", size * 8, times[4]);
    }
}

fn main() {
    if std::env::args().nth(1).as_deref() == Some("bench") {
        return bench();
    }
    let mut count = 0;
    let mut different = 0;
    for line in io::stdin().lines() {
        let line = line.unwrap();
        let (input, expected) = line.split_once(" | ").unwrap();
        let actual = common::answer(input);
        count += 1;
        if actual != expected {
            different += 1;
            if different <= 5 {
                eprintln!("{line} got {actual}");
            }
        }
    }
    println!("{count} cases, {different} differences");
    assert!(count >= 200000 && different == 0);
}
