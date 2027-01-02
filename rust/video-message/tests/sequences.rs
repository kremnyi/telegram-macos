#![forbid(unsafe_code)]
use std::collections::{HashMap, HashSet, VecDeque};
use telegram_video_message::{Effect, Event, Machine, Phase, SHORTEST, Take};

struct Steps(u64);

impl Steps {
    fn next(&mut self, count: u64) -> u64 {
        self.0 = self.0.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        (self.0 >> 33) % count
    }
}

enum Reply {
    Ready,
    Prepared,
    Ended(f64),
    Joined(i64, Option<Take>),
}

struct Recorder {
    machine: Machine,
    replies: VecDeque<Reply>,
    removed: HashSet<String>,
    opened: u32,
    closed: u32,
    writing: bool,
    prepared: bool,
    seconds: f64,
    fails_join: bool,
    problems: Vec<&'static str>,
    unsaid: bool,
    strict: bool,
    notices: Vec<Option<f64>>,
    whole: Vec<f64>,
}

impl Recorder {
    fn send(&mut self, event: Event) {
        match &event {
            Event::Failure if self.writing => {
                (self.unsaid, self.writing) = (true, false);
                self.replies.clear()
            }
            Event::Ended(seconds) => self.whole.push(*seconds),
            Event::Joined(_, None) => self.unsaid = true,
            _ => {}
        }
        for effect in self.machine.handle(event) {
            self.perform(effect)
        }
        let result = self.machine.result();
        if result.is_some_and(|t| self.removed.contains(&t.path)) {
            self.problems.push("the result was removed")
        }
        if matches!(self.machine.phase(), Phase::Paused | Phase::Finished) && result.is_none() {
            self.problems.push("settled without a result")
        }
    }

    fn reply(&mut self) {
        match self.replies.pop_front() {
            Some(Reply::Ready) => self.send(Event::Ready),
            Some(Reply::Prepared) => {
                self.prepared = true;
                self.send(Event::Prepared)
            }
            Some(Reply::Ended(seconds)) => {
                self.writing = false;
                self.send(Event::Ended(seconds))
            }
            Some(Reply::Joined(id, take)) => self.send(Event::Joined(id, take)),
            None => {}
        }
    }

    fn perform(&mut self, effect: Effect) {
        match effect {
            Effect::OpenCapture => {
                self.opened += 1;
                self.replies.push_back(Reply::Ready)
            }
            Effect::CloseCapture => self.closed += 1,
            Effect::Begin(path) => {
                if self.writing {
                    self.problems.push("two files at once")
                }
                if self.removed.contains(&path) {
                    self.problems.push("a removed file is written again")
                }
                (self.writing, self.prepared, self.seconds) = (true, false, 0.);
                self.replies.push_back(Reply::Prepared)
            }
            Effect::End => {
                if !self.writing || !self.prepared {
                    self.problems.push("the end of a file that is not written")
                }
                self.replies.push_back(Reply::Ended(self.seconds))
            }
            Effect::Join { id, paths, path, .. } => {
                if paths.iter().any(|p| self.removed.contains(p)) {
                    self.problems.push("a removed file is joined")
                }
                let seconds = self.machine.total().max(SHORTEST);
                let take = (!self.fails_join).then(|| Take { path, seconds });
                self.replies.push_back(Reply::Joined(id, take))
            }
            Effect::Remove(paths) => self.removed.extend(paths),
            Effect::NotStored { seconds, .. } => {
                if !std::mem::take(&mut self.unsaid) && self.strict {
                    self.problems.push("a loss is told that did not happen")
                }
                self.notices.push(seconds)
            }
            Effect::AbandonJoin | Effect::Publish(_) => {}
        }
    }
}

#[test]
fn every_sequence_ends_and_keeps_its_files() {
    let mut endings = HashMap::new();
    for seed in 1..=40_000_u64 {
        let restored = seed > 20_000;
        let mut steps = Steps(seed);
        let mut r = Recorder {
            machine: Machine::new("original"),
            replies: VecDeque::new(),
            removed: HashSet::new(),
            opened: 0,
            closed: 0,
            writing: false,
            prepared: false,
            seconds: 0.,
            fails_join: steps.next(8) == 0,
            problems: Vec::new(),
            unsaid: false,
            strict: false,
            notices: Vec::new(),
            whole: Vec::new(),
        };
        if !restored {
            r.send(Event::Start)
        } else {
            let mut takes = vec![Take { path: "original".into(), seconds: 3. }];
            if steps.next(2) != 0 {
                takes.push(Take { path: "part".into(), seconds: 2. })
            }
            r.send(Event::Restore(takes))
        }
        r.reply();
        for index in 0..3 + steps.next(12) {
            match steps.next(24) {
                0..8 => r.reply(),
                8..13 if r.prepared && r.writing => {
                    r.seconds = [0.1, 0.4, 2., 30., 60.][steps.next(5) as usize];
                    r.send(Event::Elapsed(r.seconds))
                }
                13..16 => r.send(Event::Pause),
                16..19 => r.send(Event::Resume(&format!("resumed{index}"))),
                19..22 => {
                    let end = r.machine.result().map_or(1., |t| t.seconds) / 2.;
                    r.send(Event::Trim(0.0..end, &format!("trimmed{index}")))
                }
                22 => r.send(Event::DeviceLost),
                23 if steps.next(4) == 0 => r.send(Event::Cancel),
                _ => {}
            }
        }
        r.send(Event::Stop);
        while !r.replies.is_empty() {
            r.reply()
        }
        assert_eq!(r.problems, [""; 0], "seed {seed}");
        assert!(matches!(r.machine.phase(), Phase::Finished | Phase::Stopped | Phase::Failed), "seed {seed}");
        assert!(r.opened == 1 || restored && r.opened == 0, "seed {seed}");
        assert!(r.closed > 0, "seed {seed} keeps the camera");
        *endings.entry(r.machine.phase() as u8).or_insert(0) += 1;
    }
    for phase in [Phase::Finished, Phase::Stopped, Phase::Failed] {
        assert!(endings[&(phase as u8)] > 500, "{phase:?}");
    }
}

#[test]
fn every_loss_is_said_once_and_keeps_what_is_whole() {
    let mut endings = HashMap::new();
    for seed in 1..=20_000_u64 {
        let mut steps = Steps(seed);
        let mut r = Recorder {
            machine: Machine::new("original"),
            replies: VecDeque::new(),
            removed: HashSet::new(),
            opened: 0,
            closed: 0,
            writing: false,
            prepared: false,
            seconds: 0.,
            fails_join: false,
            problems: Vec::new(),
            unsaid: false,
            strict: true,
            notices: Vec::new(),
            whole: Vec::new(),
        };
        r.send(Event::Start);
        r.reply();
        for index in 1..=4 + steps.next(16) {
            r.fails_join = steps.next(3) == 0;
            match steps.next(8) {
                0..3 => {
                    r.seconds = [0.2, 3., 10.][steps.next(3) as usize];
                    r.reply()
                }
                3 => r.send(Event::Elapsed(3.)),
                4 => r.send(Event::Pause),
                5 | 6 => r.send(Event::Resume(&format!("resumed{index}"))),
                _ if steps.next(3) == 0 => r.send(Event::Failure),
                _ => {}
            }
        }
        r.send(Event::Elapsed(3.));
        r.send(Event::Stop);
        while !r.replies.is_empty() {
            r.reply()
        }
        assert_eq!(r.problems, [""; 0], "seed {seed}");
        assert!(!r.unsaid, "seed {seed} loses without saying so");
        let failed = r.machine.phase() == Phase::Failed;
        assert_eq!(failed, r.notices.last() == Some(&None), "seed {seed}");
        if failed {
            assert!(r.whole.iter().all(|&s| s < SHORTEST), "seed {seed} drops a whole file");
        }
        *endings.entry((r.machine.phase() as u8, !r.notices.is_empty())).or_insert(0) += 1;
    }
    for ending in [(Phase::Finished, false), (Phase::Finished, true), (Phase::Failed, true)] {
        let count = endings.get(&(ending.0 as u8, ending.1)).copied().unwrap_or(0);
        assert!(count > 500, "{ending:?} {count}");
    }
}
