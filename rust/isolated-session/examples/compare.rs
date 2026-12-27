#![forbid(unsafe_code)]
#[path = "../tests/common/mod.rs"]
mod common;
use common::{message, operation, packet};
use telegram_isolated_frame::{Kind, encoded_head};
use telegram_isolated_session::{Effect, Limits, Priority, Session};

fn batch(count: usize) -> usize {
    let mut session = Session::new(Limits::default(), 4, 0, None).unwrap();
    for _ in 0..count {
        session.submit(operation(None, false), message(vec![43; 64]), 2.0, Priority::User, 0.0).unwrap();
    }
    session.receive(message(packet(Kind::Ready, 1, 0, 0, vec![])), 1, 0.0);
    session.next_candidate(1, 0.0);
    for id in 1..=count as u64 {
        session.receive(message(packet(Kind::Reply, 1, id, 0, vec![44; 8])), 1, 0.0);
        let c = session.next_candidate(1, 0.0).unwrap();
        session.settle(c, true, 0.0);
    }
    let mut sum = 0;
    for e in session.take_effects() {
        match e {
            Effect::Send(h, m) => {
                let mut bytes = encoded_head(&h, m.data.len()).unwrap().to_vec();
                bytes.extend_from_slice(&m.data);
                sum += std::hint::black_box(bytes).len();
            }
            Effect::Complete(_, Ok(m)) => sum += m.data.len(),
            _ => {}
        }
    }
    sum
}

fn main() {
    if let Some(arg) = std::env::args().nth(1) {
        let n = arg.parse::<usize>().unwrap();
        let start = std::time::Instant::now();
        let sum: usize = (0..16384 / n).map(|_| batch(n)).sum();
        println!("{n} {sum} {}", start.elapsed().as_secs_f64() * 1000.0 / (16384 / n) as f64);
    } else {
        for seed in 0..200000 {
            println!("{seed} {}", common::answer(seed))
        }
    }
}
