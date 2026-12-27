use std::{collections::VecDeque, fmt::Write};
use telegram_lottie_request::{
    FrameBatch, OpenReply,
    client::{Animation, Client},
    policy::{Failure, Incident, Policy},
};

pub fn answer(seed: u64) -> String {
    use Failure::*;
    let mut state = seed + 1;
    let mut next = |count: usize| {
        state = state.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        (state >> 33) as usize % count
    };
    let mut client = Client::default();
    let mut policy = Policy::default();
    let mut out = String::new();
    let mut now = 0.;
    let mut active = VecDeque::new();
    let durations = [f64::NAN, f64::INFINITY, f64::NEG_INFINITY, -0., 0.5, 0.50001, 2., 4., f64::MAX];
    let steps = [0., 0.25, 1., 14.999, 15., 30., 300., 600., 3600., 3601.];
    let errors = [Crashed, TimeLimit, InvalidReply, ConnectionLost, ProtocolViolation, Unavailable, Other];
    let animation = |key| Animation { key, reply: OpenReply { id: key + 1, start: 0, end: 10, fps: 30 } };
    for ticket in 0..20 {
        let key = next(3) as i64;
        let op = next(22);
        let n = next(1000);
        let a = animation(key);
        let mut ready = Vec::new();
        match op {
            0..=6 => {
                client.failed(&mut policy, now, Some(key), errors[op]).unwrap();
            }
            7 => now += steps[n % steps.len()],
            8 => {
                client.lost();
            }
            9 => {
                policy.apply(key, now, Incident::Clean { since: now - (n % 3) as f64 + 1. }).unwrap();
            }
            10 => {
                policy.apply(key, now, Incident::Slow { seconds: durations[n % 9], frames: (n % 5) as i32 }).unwrap();
            }
            11 | 12 => {
                policy.apply(key, now, Incident::Failure(None)).unwrap();
            }
            13 => {
                policy.apply(key, now, Incident::Suspicion(Some((n % 4) as i64))).unwrap();
            }
            14 | 15 => {
                if client.can_open(&policy, key, now).unwrap() {
                    client.opened(&policy, a);
                }
            }
            16 => {
                client.close(a);
            }
            17..=19 => {
                let batch = FrameBatch::new(0, 1, 1, 4096, 1024 * (1 + (n % 4) as i32), 16384).unwrap();
                ready = client.enqueue(ticket, a, batch, now).unwrap()
            }
            _ => {
                if let Some(bytes) = active.pop_front() {
                    ready = client.free(bytes).unwrap()
                }
            }
        }
        for r in ready {
            if r.deadline.is_some() {
                out.push('+');
                active.push_back(r.bytes)
            } else {
                out.push('-')
            }
            write!(out, "{}", r.ticket).unwrap();
        }
        let status = policy.status(key, now).unwrap();
        let live = (0..3).filter(|&k| client.live(animation(k))).count();
        let (bytes, waiting) = client.usage();
        let flag = if status.terminal {
            't'
        } else if status.blocked {
            'b'
        } else {
            '.'
        };
        write!(out, ":{}{}{flag}{live}{}{waiting}", status.strikes, u8::from(status.suspected), bytes >> 24).unwrap()
    }
    out
}
