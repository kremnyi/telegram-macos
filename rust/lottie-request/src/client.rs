use crate::{
    FrameBatch, OpenReply,
    policy::{Decision, Failure, Incident, Policy, Refusal},
};
use std::collections::{HashSet, VecDeque};

pub const TIMEOUT: f64 = 30.;
pub const FRAME_BUDGET: usize = 64 << 20;

#[derive(Clone, Copy, Debug, Eq, Hash, PartialEq)]
pub struct Animation {
    pub key: i64,
    pub reply: OpenReply,
}

#[derive(Debug, PartialEq)]
pub enum Open {
    Live,
    InvalidReply,
    Close,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Lease {
    Keep,
    Acquire,
    Release,
    Replace,
}

struct Waiting {
    ticket: u64,
    animation: Animation,
    deadline: f64,
    bytes: usize,
}

#[derive(Debug, PartialEq)]
pub struct Ready {
    pub ticket: u64,
    pub bytes: usize,
    pub deadline: Option<f64>,
}

#[derive(Default)]
pub struct Client {
    live: HashSet<Animation>,
    pending: usize,
    losses: i64,
    leased: bool,
    bytes: usize,
    waiting: VecDeque<Waiting>,
}

impl Client {
    pub fn can_open(&self, policy: &Policy, key: i64, now: f64) -> Result<bool, Refusal> {
        Ok(!policy.status(key, now)?.blocked)
    }

    pub fn opened(&mut self, policy: &Policy, animation: Animation) -> Open {
        if !animation.reply.is_valid() || !self.live.insert(animation) {
            return Open::InvalidReply;
        }
        if policy.terminal(animation.key) {
            self.close(animation);
            return Open::Close;
        }
        Open::Live
    }

    pub fn live(&self, animation: Animation) -> bool {
        self.live.contains(&animation)
    }

    pub fn close(&mut self, animation: Animation) -> bool {
        self.live.remove(&animation)
    }

    pub fn can_draw(&self, animation: Animation, batch: FrameBatch) -> bool {
        self.live(animation)
            && batch.frame >= animation.reply.start
            && batch.frame + (batch.count - 1) * batch.step <= animation.reply.end
    }

    pub fn submitted(&mut self) -> Lease {
        self.pending += 1;
        if self.leased {
            return Lease::Keep;
        }
        self.leased = true;
        Lease::Acquire
    }

    pub fn completed(&mut self) -> Option<Lease> {
        self.pending = self.pending.checked_sub(1)?;
        if self.pending == 0 && self.live.is_empty() {
            self.leased = false;
            return Some(Lease::Release);
        }
        Some(Lease::Keep)
    }

    pub fn lost(&mut self) -> Lease {
        self.losses += 1;
        self.live.clear();
        self.leased = self.pending > 0;
        if self.leased { Lease::Replace } else { Lease::Release }
    }

    pub fn failed(
        &mut self,
        policy: &mut Policy,
        now: f64,
        key: Option<i64>,
        error: Failure,
    ) -> Result<Decision, Refusal> {
        let decision = match key {
            Some(key) => policy.apply(key, now, Incident::Service(error, self.losses))?,
            None => Decision::Unchanged,
        };
        if !matches!(error, Failure::Other | Failure::MalformedInput) {
            self.live.clear()
        }
        Ok(decision)
    }

    pub fn draw_failed(&mut self, animation: Animation, error: Failure) {
        if error == Failure::MalformedInput {
            self.close(animation);
        }
    }

    pub fn usage(&self) -> (usize, usize) {
        (self.bytes, self.waiting.len())
    }

    pub fn enqueue(
        &mut self,
        ticket: u64,
        animation: Animation,
        batch: FrameBatch,
        now: f64,
    ) -> Result<Vec<Ready>, Refusal> {
        if !now.is_finite() {
            return Err(Refusal::Clock);
        }
        self.waiting.push_back(Waiting { ticket, animation, deadline: now + TIMEOUT, bytes: batch.byte_count() });
        Ok(self.start())
    }

    pub fn free(&mut self, bytes: usize) -> Option<Vec<Ready>> {
        self.bytes = self.bytes.checked_sub(bytes)?;
        Some(self.start())
    }

    fn start(&mut self) -> Vec<Ready> {
        let mut ready = Vec::new();
        while let Some(next) = self.waiting.front() {
            let live = self.live(next.animation);
            if live && self.bytes != 0 && self.bytes + next.bytes > FRAME_BUDGET {
                break;
            }
            let bytes = if live { next.bytes } else { 0 };
            self.bytes += bytes;
            ready.push(Ready { ticket: next.ticket, bytes, deadline: live.then_some(next.deadline) });
            self.waiting.pop_front();
        }
        ready
    }
}
