#![forbid(unsafe_code)]

mod connection;
mod queue;
mod types;

use std::collections::BTreeSet;
use std::sync::Arc;
use telegram_isolated_frame::{Decoder, Header, Kind, MAXIMUM_PAYLOAD_BYTES};
pub use types::{Attachments, Candidate, Effect, Error, Limits, Message, MessageLimits, Operation, Priority, Refusal};

#[derive(Clone, Copy)]
enum Phase {
    Stopped,
    Starting(f64),
    Ready,
}

struct Pending {
    id: u64,
    operation: Operation,
    message: Arc<Message>,
    deadline: f64,
    priority: Priority,
    returned: bool,
}

struct Running {
    frame_id: u64,
    request: Pending,
    execution: f64,
    grace: Option<f64>,
}

impl Running {
    fn earliest(&self) -> f64 {
        self.execution.min(self.grace.unwrap_or(self.request.deadline))
    }
}

pub struct Session {
    limits: Limits,
    concurrency: usize,
    waiting: usize,
    messages: Option<MessageLimits>,
    posts: Vec<Message>,
    phase: Phase,
    running: Vec<Running>,
    user_streak: usize,
    queue: Vec<Pending>,
    decoder: Decoder<Attachments>,
    effects: Vec<Effect>,
    last_id: u64,
    last_frame: u64,
    failures: u32,
    failed_starts: usize,
    next_launch: f64,
    recent_losses: Vec<f64>,
    idle: f64,
    leases: BTreeSet<u64>,
    generation: u64,
}

impl Session {
    pub fn new(
        limits: Limits,
        concurrency: usize,
        waiting: usize,
        messages: Option<MessageLimits>,
    ) -> Result<Self, Refusal> {
        if !(1..=16).contains(&concurrency)
            || waiting > 16 - concurrency
            || messages.is_some_and(|m| m.maximum_bytes > MAXIMUM_PAYLOAD_BYTES)
            || [
                limits.startup_time,
                limits.request_lifetime,
                limits.cancellation_grace,
                limits.relaunch_delay,
                limits.maximum_relaunch_delay,
                limits.failed_start_delay,
                limits.idle_time,
            ]
            .iter()
            .any(|t| t.is_nan() || *t < 0.0)
        {
            return Err(Refusal::InvalidLimits);
        }
        Ok(Self {
            limits,
            concurrency,
            waiting,
            messages,
            posts: Vec::new(),
            phase: Phase::Stopped,
            running: Vec::new(),
            user_streak: 0,
            queue: Vec::new(),
            decoder: Decoder::new(),
            effects: Vec::new(),
            last_id: 0,
            last_frame: 0,
            failures: 0,
            failed_starts: 0,
            next_launch: 0.0,
            recent_losses: Vec::new(),
            idle: f64::INFINITY,
            leases: BTreeSet::new(),
            generation: 0,
        })
    }

    pub fn generation(&self) -> u64 {
        self.generation
    }

    pub fn is_ready(&self) -> bool {
        matches!(self.phase, Phase::Ready)
    }

    fn is_live(&self, generation: u64) -> bool {
        generation == self.generation && !matches!(self.phase, Phase::Stopped)
    }

    fn serving(&self) -> bool {
        self.running.iter().any(|work| work.grace.is_none())
    }

    fn has_work(&self) -> bool {
        !self.queue.is_empty() || !self.posts.is_empty()
    }

    fn cannot_start(&self) -> bool {
        self.failed_starts >= self.limits.maximum_failed_starts
    }

    pub fn usage(&self) -> (usize, usize) {
        let active = self.running.iter().filter(|w| w.grace.is_none()).map(|w| &w.request);
        self.queue
            .iter()
            .chain(active)
            .fold((0, 0), |(count, bytes), request| (count + 1, bytes + request.message.data.len()))
    }

    pub fn next_wake(&self) -> Option<f64> {
        let phase = match self.phase {
            Phase::Stopped if self.has_work() => Some(self.next_launch),
            Phase::Starting(deadline) => Some(deadline),
            Phase::Ready if self.idle.is_finite() => Some(self.idle),
            _ => None,
        };
        let shared = self.serving();
        self.queue
            .iter()
            .map(|request| request.deadline)
            .chain(phase)
            .chain(self.running.iter().map(|w| if shared && w.grace.is_some() { w.execution } else { w.earliest() }))
            .reduce(f64::min)
    }

    pub fn take_effects(&mut self) -> Vec<Effect> {
        std::mem::take(&mut self.effects)
    }

    fn allocate(&mut self) -> Result<u64, Refusal> {
        self.last_id = self.last_id.checked_add(1).ok_or(Refusal::IdExhausted)?;
        Ok(self.last_id)
    }

    pub fn refuse(&mut self, error: Error) -> Result<u64, Refusal> {
        let id = self.allocate()?;
        self.effects.push(Effect::Complete(id, Err(error)));
        Ok(id)
    }

    pub fn submit(
        &mut self,
        operation: Operation,
        message: Message,
        timeout: f64,
        priority: Priority,
        now: f64,
    ) -> Result<u64, Refusal> {
        let id = self.allocate()?;
        self.expire(now);
        let (count, bytes) = self.usage();
        let reserve = priority == Priority::Background && count > 0;
        let budget = |limit: usize| if reserve { limit - limit / 4 } else { limit };
        let error = if timeout.is_nan() || timeout <= 0.0 {
            Some(Error::DeadlineExceeded)
        } else if operation.id == 0
            || !(0.001..=600.0).contains(&operation.time_limit)
            || operation.maximum_reply_bytes > MAXIMUM_PAYLOAD_BYTES
            || message.data.len() > MAXIMUM_PAYLOAD_BYTES
        {
            Some(Error::InvalidRequest)
        } else if count >= budget(self.limits.maximum_requests)
            || bytes > budget(self.limits.maximum_bytes)
            || message.data.len() > budget(self.limits.maximum_bytes) - bytes
        {
            Some(Error::Overloaded)
        } else {
            None
        };
        if let Some(error) = error {
            self.effects.push(Effect::Complete(id, Err(error)));
        } else {
            self.queue.push(Pending {
                id,
                operation,
                message: Arc::new(message),
                deadline: now + timeout.min(self.limits.request_lifetime),
                priority,
                returned: false,
            });
        }
        self.pump(now);
        Ok(id)
    }

    pub fn cancel(&mut self, id: u64, only_waiting: bool, now: f64) {
        self.expire(now);
        if let Some(i) = self.queue.iter().position(|q| q.id == id) {
            self.queue.remove(i);
            self.effects.push(Effect::Complete(id, Err(Error::Cancelled)));
        } else if !only_waiting
            && let Some(i) = self.running.iter().position(|w| w.request.id == id && w.grace.is_none())
        {
            self.abandon(i, Error::Cancelled, now);
        }
        self.pump(now);
    }

    pub fn lease(&mut self, now: f64) -> Result<u64, Refusal> {
        let id = self.allocate()?;
        self.expire(now);
        self.leases.insert(id);
        self.idle = f64::INFINITY;
        Ok(id)
    }

    pub fn release(&mut self, id: u64, now: f64) {
        self.expire(now);
        self.leases.remove(&id);
        self.pump(now);
    }

    pub fn give_up(&mut self, id: u64, now: f64) {
        self.expire(now);
        if self.is_ready() && self.leases.contains(&id) {
            self.lose(Error::TimeLimitExceeded, Some(&[]), now);
        }
        self.pump(now);
    }

    pub fn end_if_idle(&mut self, now: f64) {
        self.expire(now);
        if self.queue.is_empty() && self.running.is_empty() && self.leases.is_empty() {
            self.stop()
        }
        self.pump(now);
    }

    pub fn tick(&mut self, now: f64) {
        self.expire(now);
        self.pump(now);
    }

    fn send(&mut self, kind: Kind, request_id: u64, operation: u32, detail: u32, message: Arc<Message>) {
        let header = Header {
            kind,
            generation: self.generation,
            request_id,
            operation,
            detail,
            payload_bytes: message.data.len(),
        };
        self.effects.push(Effect::Send(header, message));
    }
}
