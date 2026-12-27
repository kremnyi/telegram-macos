#![forbid(unsafe_code)]
#[path = "../tests/sequence/mod.rs"]
mod sequence;

use telegram_lottie_request::policy::{Failure, Incident, Policy};

fn main() {
    if let Some(count) = std::env::args().nth(1) {
        let count: i64 = count.parse().unwrap();
        let runs = 65536 / count;
        let start = std::time::Instant::now();
        let mut sum = 0;
        for _ in 0..runs {
            let mut p = Policy::default();
            let mut now = 0.;
            for key in 0..count {
                now += 0.25;
                p.apply(key, now, Incident::Service(Failure::ConnectionLost, key)).unwrap();
                if !p.status(key, now).unwrap().blocked {
                    sum += usize::from(p.status(key, now).unwrap().suspected)
                }
            }
        }
        println!("{sum} {}", start.elapsed().as_nanos() as f64 / runs as f64);
    } else {
        for i in 0..200000 {
            println!("{}", sequence::answer(i))
        }
    }
}
