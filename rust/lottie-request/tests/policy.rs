#![forbid(unsafe_code)]

mod sequence;

use telegram_lottie_request::{
    FrameBatch, OpenReply,
    client::{Animation, Client, FRAME_BUDGET, Lease, Open},
    policy::{Decision, Failure, Incident, Policy, Refusal},
};

fn animation(key: i64) -> Animation {
    Animation { key, reply: OpenReply { id: 1, start: 1, end: 10, fps: 30 } }
}

#[test]
fn recorded_events() {
    let answers = include_str!("policy.txt");
    assert_eq!(answers.lines().count(), 400);
    for (i, line) in answers.lines().enumerate() {
        assert_eq!(sequence::answer(i as u64), line, "sequence {i}")
    }
}

#[test]
fn one_crash_strikes_only_once() {
    let mut p = Policy::default();
    for key in [1, 2] {
        let charge = Incident::Service(Failure::ConnectionLost, 0);
        assert_eq!(p.apply(key, 0., charge), Ok(Decision::Suspected));
        assert_eq!(p.apply(key, 1., charge), Ok(Decision::Unchanged));
    }
    let lost = Incident::Service(Failure::ProtocolViolation, 1);
    assert_eq!(p.apply(1, 2., lost), Ok(Decision::Strike { count: 1, seconds: None }));
    assert_eq!(p.apply(2, 2., lost), Ok(Decision::Spared));
    assert!(p.status(2, 2.).unwrap().suspected);
    for id in 2..=65 {
        p.apply(id, 3., Incident::Failure(Some(id))).unwrap();
    }
    assert_eq!(p.apply(2, 4., Incident::Failure(Some(1))), Ok(Decision::Strike { count: 2, seconds: None }));
}

#[test]
fn the_block_has_an_open_end_and_a_clean_loop_must_start_later() {
    let mut p = Policy::default();
    let mut now = 0.;
    for duration in [0., 0., 15., 30., 60., 120., 240., 480., 600., 600.] {
        p.apply(1, now, Incident::Failure(None)).unwrap();
        assert_eq!(p.status(1, now).unwrap().blocked, duration > 0.);
        now += duration;
        assert!(!p.status(1, now).unwrap().blocked);
    }
    assert_eq!(p.apply(1, now, Incident::Clean { since: now - 600. }), Ok(Decision::Unchanged));
    assert_eq!(p.apply(1, now, Incident::Clean { since: now }), Ok(Decision::Cleared));
    assert_eq!(p.status(1, now).unwrap().strikes, 0);
    assert_eq!(p.apply(2, f64::NAN, Incident::Failure(None)), Err(Refusal::Clock));
}

#[test]
fn expiry_eviction_and_a_session_full_of_terminal_failures() {
    let mut p = Policy::default();
    for k in 0..=2048 {
        p.apply(k, k as f64, Incident::Failure(None)).unwrap();
    }
    assert_eq!(p.record_count(), 2048);
    assert_eq!(p.status(0, 2048.).unwrap().strikes, 0);
    assert_eq!(p.status(1, 3601.).unwrap().strikes, 1);
    assert_eq!(p.status(1, 3602.).unwrap().strikes, 0);
    p.apply(3000, 6000., Incident::Failure(None)).unwrap();
    assert_eq!(p.record_count(), 1);
    for k in 0..4096 {
        p.apply(k, 6001., Incident::Service(Failure::Crashed, 0)).unwrap();
    }
    p.apply(1, 6002., Incident::Service(Failure::InvalidReply, 0)).unwrap();
    assert!(!p.terminal(-1));
    p.apply(4096, 6003., Incident::Service(Failure::TimeLimit, 0)).unwrap();
    assert!(p.terminal(-1));
}

#[test]
fn equal_oldest_times_leave_the_choice_to_swift() {
    let mut p = Policy::default();
    for k in 0..2048 {
        p.apply(k, 0., Incident::Failure(None)).unwrap();
    }
    assert_eq!(p.apply(2048, 1., Incident::Failure(None)), Err(Refusal::EvictionOrder));
    assert_eq!(p.record_count(), 2048);
    assert_eq!(p.status(2048, 1.).unwrap().strikes, 0);
}

#[test]
fn lease_survives_pending_work_and_open_handles() {
    let (mut c, mut p) = (Client::default(), Policy::default());
    let a = animation(2);
    assert_eq!(c.submitted(), Lease::Acquire);
    assert_eq!(c.opened(&p, a), Open::Live);
    assert_eq!(c.opened(&p, a), Open::InvalidReply);
    assert_eq!(c.completed(), Some(Lease::Keep));
    assert_eq!(c.submitted(), Lease::Keep);
    assert_eq!(c.lost(), Lease::Replace);
    assert!(!c.live(a));
    assert_eq!(c.completed(), Some(Lease::Release));
    assert_eq!(c.completed(), None);
    assert!(c.can_open(&p, 2, 0.).unwrap());
    c.failed(&mut p, 1., Some(2), Failure::Crashed).unwrap();
    assert_eq!(c.opened(&p, a), Open::Close);
    assert!(!c.live(a));
    assert!(!c.can_open(&p, 2, 2.).unwrap());
}

#[test]
fn an_oversized_request_waits_for_an_empty_queue_and_keeps_its_deadline() {
    let (mut c, p) = (Client::default(), Policy::default());
    let a = animation(1);
    let b = animation(2);
    c.opened(&p, a);
    c.opened(&p, b);
    let small = FrameBatch::new(9, 2, 1, 1, 1, 4).unwrap();
    let large = FrameBatch::new(1, 1, 1, 8192, 4096, 32768).unwrap();
    assert!(c.can_draw(a, small));
    assert!(!c.can_draw(a, FrameBatch::new(9, 2, 2, 1, 1, 4).unwrap()));
    assert_eq!(c.enqueue(1, a, small, 0.).unwrap()[0].bytes, 8);
    assert!(c.enqueue(2, b, large, 1.).unwrap().is_empty());
    assert!(c.enqueue(3, a, small, 2.).unwrap().is_empty());
    c.draw_failed(a, Failure::MalformedInput);
    let ready = c.free(8).unwrap();
    assert_eq!(ready.len(), 2);
    assert_eq!(ready[0].deadline, Some(31.));
    assert_eq!(ready[1].deadline, None);
    assert_eq!(c.usage(), (2 * FRAME_BUDGET, 0));
    assert!(c.free(large.byte_count()).unwrap().is_empty());
    assert!(c.free(1).is_none());
}
