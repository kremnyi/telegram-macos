use std::collections::{HashMap, HashSet, VecDeque};

const RECORD_LIMIT: usize = 2048;
const LIFETIME: f64 = 3600.;
const TERMINAL_LIMIT: usize = 4096;
const REMEMBERED_CRASHES: usize = 64;
const SLOW_FRAME: f64 = 0.5;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Failure {
    Crashed,
    TimeLimit,
    InvalidReply,
    ConnectionLost,
    ProtocolViolation,
    Unavailable,
    MalformedInput,
    Other,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Incident {
    Service(Failure, i64),
    Failure(Option<i64>),
    Suspicion(Option<i64>),
    Slow { seconds: f64, frames: i32 },
    Clean { since: f64 },
}

#[derive(Debug, PartialEq)]
pub enum Decision {
    Unchanged,
    Disabled,
    Suspected,
    Spared,
    Strike { count: usize, seconds: Option<f64> },
    Cleared,
}

#[derive(Debug, PartialEq)]
pub enum Refusal {
    Clock,
    EvictionOrder,
}

#[derive(Default, Debug, PartialEq)]
pub struct Status {
    pub strikes: usize,
    pub suspected: bool,
    pub terminal: bool,
    pub blocked: bool,
}

#[derive(Clone, Copy)]
struct Record {
    strikes: usize,
    until: f64,
    incident: f64,
    suspected: bool,
    crash: i64,
    touched: f64,
}

impl Record {
    fn expired(&self, now: f64) -> bool {
        now >= self.until && now - self.touched > LIFETIME
    }
}

#[derive(Default)]
pub struct Policy {
    records: HashMap<i64, Record>,
    crashes: VecDeque<i64>,
    terminal: HashSet<i64>,
    full: bool,
}

pub fn slow(seconds: f64, frames: usize) -> bool {
    seconds > SLOW_FRAME * frames as f64
}

impl Policy {
    pub fn terminal(&self, key: i64) -> bool {
        self.full || self.terminal.contains(&key)
    }

    pub fn record_count(&self) -> usize {
        self.records.len()
    }

    fn record(&self, key: i64, now: f64) -> Option<&Record> {
        self.records.get(&key).filter(|r| !r.expired(now))
    }

    pub fn status(&self, key: i64, now: f64) -> Result<Status, Refusal> {
        if !now.is_finite() {
            return Err(Refusal::Clock);
        }
        let terminal = self.terminal(key);
        let mut status = Status { terminal, blocked: terminal, ..Status::default() };
        if let Some(record) = self.record(key, now) {
            status.strikes = record.strikes;
            status.suspected = record.suspected;
            status.blocked |= record.strikes >= 3 && now < record.until;
        }
        Ok(status)
    }

    fn store(&mut self, key: i64, record: Record) -> Result<(), Refusal> {
        if self.records.len() == RECORD_LIMIT && !self.records.contains_key(&key) {
            self.records.retain(|_, r| !r.expired(record.touched));
            if self.records.len() == RECORD_LIMIT {
                let mut oldest = key;
                let mut time = record.touched;
                let mut tied = false;
                for (&k, r) in &self.records {
                    if r.touched < time {
                        oldest = k;
                        time = r.touched;
                        tied = false
                    } else if r.touched == time {
                        tied = true
                    }
                }
                if tied {
                    return Err(Refusal::EvictionOrder);
                }
                if oldest == key {
                    return Ok(());
                }
                self.records.remove(&oldest);
            }
        }
        self.records.insert(key, record);
        Ok(())
    }

    pub fn apply(&mut self, key: i64, now: f64, incident: Incident) -> Result<Decision, Refusal> {
        if !now.is_finite() {
            return Err(Refusal::Clock);
        }
        let mut r = self.record(key, now).copied().unwrap_or(Record {
            strikes: 0,
            until: 0.,
            incident: f64::NEG_INFINITY,
            suspected: false,
            crash: -1,
            touched: now,
        });
        r.touched = now;
        let (suspect, crash) = match incident {
            Incident::Service(Failure::Crashed | Failure::TimeLimit | Failure::InvalidReply, _) => {
                if self.terminal.len() < TERMINAL_LIMIT {
                    self.terminal.insert(key);
                } else if !self.terminal.contains(&key) {
                    self.full = true
                }
                return Ok(Decision::Disabled);
            }
            Incident::Service(Failure::ConnectionLost | Failure::ProtocolViolation, id) => {
                if r.crash == id {
                    self.store(key, r)?;
                    return Ok(Decision::Unchanged);
                }
                r.crash = id;
                (true, Some(id))
            }
            Incident::Service(_, _) => return Ok(Decision::Unchanged),
            Incident::Clean { since } => {
                if r.strikes > 0 && r.incident < since {
                    r.strikes = 0;
                    r.until = 0.;
                    self.store(key, r)?;
                    return Ok(Decision::Cleared);
                }
                return Ok(Decision::Unchanged);
            }
            Incident::Slow { seconds, frames } => {
                if frames <= 0 || !seconds.is_finite() || !slow(seconds, frames as usize) {
                    return Ok(Decision::Unchanged);
                }
                (false, None)
            }
            Incident::Suspicion(id) => (true, id),
            Incident::Failure(id) => (false, id),
        };
        r.incident = now;
        if suspect {
            r.suspected = !r.suspected;
            if r.suspected {
                self.store(key, r)?;
                return Ok(Decision::Suspected);
            }
        }
        if crash.is_some_and(|id| self.crashes.contains(&id)) {
            r.suspected = true;
            self.store(key, r)?;
            return Ok(Decision::Spared);
        }
        r.strikes = r.strikes.saturating_add(1);
        let seconds = (r.strikes >= 3).then(|| (15. * (1u32 << (r.strikes - 3).min(6)) as f64).min(600.));
        if let Some(duration) = seconds {
            r.until = now + duration
        }
        self.store(key, r)?;
        if let Some(id) = crash {
            if self.crashes.len() == REMEMBERED_CRASHES {
                self.crashes.pop_front();
            }
            self.crashes.push_back(id);
        }
        Ok(Decision::Strike { count: r.strikes, seconds })
    }
}
