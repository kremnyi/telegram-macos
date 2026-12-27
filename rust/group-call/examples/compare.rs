#[path = "../tests/common/mod.rs"]
mod common;
use std::hint::black_box;
use std::io;
use std::time::Instant;
use telegram_group_call::speakers::{Level, Speakers};

fn main() {
    let args: Vec<usize> = std::env::args().skip(1).map(|s| s.parse().unwrap()).collect();
    if let [count, rounds] = args[..] {
        let levels: Vec<_> = (0..count)
            .map(|i| Level {
                peer: i as i64,
                source: i as u32,
                level: if i % 2 == 0 { 0.3 } else { 0.001 },
                voice: true,
            })
            .collect();
        let mut speakers = Speakers::default();
        let mut sum = 0;
        let start = Instant::now();
        for i in 0..rounds {
            let audible = speakers.update(black_box(&levels), i as i32).unwrap();
            sum += speakers.active.len() + black_box(audible).len();
        }
        println!("{} {sum}", start.elapsed().as_secs_f64() * 1e6 / rounds as f64);
    } else {
        for line in io::stdin().lines() {
            println!("{}", common::answer(&line.unwrap()));
        }
    }
}
