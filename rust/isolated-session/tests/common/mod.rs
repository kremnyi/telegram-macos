use std::fmt::Write;
use telegram_isolated_frame::{Frame, FrameError, Header, Kind, encoded_head};
use telegram_isolated_session::{Effect, Error, Limits, Message, MessageLimits, Operation, Priority, Session};

pub fn message(data: Vec<u8>) -> Message {
    Message { data, attachments: None }
}

pub fn operation(lane: Option<u32>, progress: bool) -> Operation {
    Operation { id: 1, maximum_reply_bytes: 8, time_limit: 2.0, lane, reports_progress: progress }
}

pub fn packet(kind: Kind, generation: u64, request_id: u64, detail: u32, payload: Vec<u8>) -> Vec<u8> {
    let h = Header {
        kind,
        generation,
        request_id,
        operation: u32::from(request_id != 0),
        detail,
        payload_bytes: payload.len(),
    };
    Frame::<()>::new(h, payload).encoded().unwrap()
}

fn error(e: Error) -> u32 {
    match e {
        Error::Unavailable => 1,
        Error::UnsupportedOperation => 2,
        Error::InvalidRequest => 3,
        Error::Overloaded => 4,
        Error::Cancelled => 5,
        Error::DeadlineExceeded => 6,
        Error::TimeLimitExceeded => 7,
        Error::ConnectionLost => 8,
        Error::Crashed => 9,
        Error::InvalidReply => 10,
        Error::Rejected(n) => 20 + n,
        Error::ProtocolViolation(FrameError::UnexpectedFrame) => 31,
        Error::ProtocolViolation(FrameError::ExcessLength) => 32,
        Error::ProtocolViolation(FrameError::ShortLength) => 33,
        Error::ProtocolViolation(other) => panic!("{other:?}"),
    }
}

fn hex(s: &mut String, data: &[u8]) {
    for b in data {
        write!(s, "{b:02x}").unwrap()
    }
}

fn effects(s: &mut String, session: &mut Session) {
    for e in session.take_effects() {
        match e {
            Effect::Launch(g) => write!(s, "L{g}"),
            Effect::Send(h, m) => {
                s.push('S');
                hex(s, &encoded_head(&h, m.data.len()).unwrap());
                hex(s, &m.data);
                Ok(())
            }
            Effect::Terminate(g) => write!(s, "T{g}"),
            Effect::Progress(id, f) => write!(s, "P{id}:{}", f.to_bits()),
            Effect::Message(m) => {
                s.push('M');
                hex(s, &m.data);
                Ok(())
            }
            Effect::Complete(id, Ok(m)) => {
                write!(s, "C{id}:").unwrap();
                hex(s, &m.data);
                Ok(())
            }
            Effect::Complete(id, Err(e)) => write!(s, "E{id}:{}", error(e)),
            Effect::Lost(id) => write!(s, "X{id}"),
        }
        .unwrap();
        s.push(',');
    }
    let (n, b) = session.usage();
    write!(
        s,
        "{}:{}:{n}:{b}:{};",
        session.generation(),
        u8::from(session.is_ready()),
        session.next_wake().map_or_else(|| "-".into(), |f| f.to_bits().to_string())
    )
    .unwrap();
}

pub fn answer(seed: u64) -> String {
    let mut state = seed;
    let mut roll = |n: u64| {
        state = state.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        (state >> 32) % n
    };
    let limits = Limits {
        maximum_requests: 6,
        maximum_bytes: 24,
        request_lifetime: 5.0,
        startup_time: 2.0,
        maximum_failed_starts: 2,
        maximum_losses_per_minute: 3,
        idle_time: 1.0,
        user_requests_ahead_of_background: 2,
        refuses_paused_requests: seed % 2 == 1,
        ..Default::default()
    };
    let mut session = Session::new(
        limits,
        1 + roll(3) as usize,
        roll(3) as usize,
        Some(MessageLimits { maximum_bytes: 8, surfaces: 0 }),
    )
    .unwrap();
    let mut s = String::new();
    let mut now = 0.0;
    let mut lease = 0;
    for i in 0..16 {
        let action = match i {
            0..=2 => 0,
            3 => 16,
            _ => roll(25),
        };
        let x = roll(65536);
        if i >= 4 {
            now += [0.0, 0.015625, 0.125, 0.25, 1.0, 3.0, 61.0, 0.0][roll(8) as usize]
        }
        let g = session.generation();
        let id = 1 + x % 5;
        match action {
            0..=5 => {
                let lane = ((x >> 5) % 4) as u32;
                let op = operation((lane < 2).then_some(lane), x & 4 != 0);
                let timeout = [0.0, 0.25, 1.0, 2.0, 9.0, f64::INFINITY, f64::NAN, -0.0][((x >> 7) % 8) as usize];
                let priority = if x & 1 == 0 { Priority::User } else { Priority::Background };
                let id = session
                    .submit(op, message(vec![x as u8; ((x >> 10) % 13) as usize]), timeout, priority, now)
                    .unwrap();
                write!(s, "Q{id},").unwrap();
            }
            6 | 7 => session.cancel(id, x & 8 != 0, now),
            8 => session.tick(now),
            9 => {
                lease = session.lease(now).unwrap();
                write!(s, "A{lease},").unwrap();
            }
            10 => session.post(message(vec![7; (x % 10) as usize]), lease, now),
            11 => session.give_up(lease, now),
            12 => session.release(lease, now),
            13 => session.disconnect(g, &[id], now),
            14 => session.end_if_idle(now),
            15 => session.invalidate(),
            _ => {
                let bytes = match action {
                    16 => packet(Kind::Ready, g, 0, 0, vec![]),
                    17 => packet(Kind::Message, g, 0, 0, vec![42]),
                    18 => packet(Kind::Progress, g, id, x as u32, vec![]),
                    19 => packet(Kind::Failure, g, id, 1 + (x % 5) as u32, vec![]),
                    20 => vec![0, 0, 0, 1],
                    _ => packet(Kind::Reply, g, id, 0, vec![11; ((x >> 3) % 10) as usize]),
                };
                let epoch = if x & 128 == 0 && i != 3 { g + 1 } else { g };
                let cut = bytes.len() / 2;
                session.receive(message(bytes[..cut].to_vec()), epoch, now);
                assert!(session.next_candidate(epoch, now).is_none());
                session.receive(message(bytes[cut..].to_vec()), epoch, now);
                if let Some(c) = session.next_candidate(epoch, now) {
                    write!(s, "V{}:{}:", c.generation, c.frame_id).unwrap();
                    hex(&mut s, &c.request.data);
                    s.push(':');
                    hex(&mut s, &c.reply.data);
                    s.push(',');
                    if x & 256 != 0 {
                        session.cancel(id, false, now)
                    }
                    session.settle(c, x & 512 != 0, now);
                }
            }
        }
        effects(&mut s, &mut session);
    }
    s
}
