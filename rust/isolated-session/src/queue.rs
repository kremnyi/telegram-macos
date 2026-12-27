use crate::{Effect, Error, Kind, Message, Pending, Phase, Priority, Running, Session};
use std::sync::Arc;
use telegram_isolated_frame::milliseconds;

impl Session {
    fn active(&self) -> Vec<usize> {
        let mut order: Vec<_> =
            self.running.iter().enumerate().filter(|(_, w)| w.grace.is_none()).map(|(i, _)| i).collect();
        order.sort_unstable_by_key(|&i| self.running[i].request.id);
        order
    }

    pub(super) fn finish(&mut self, i: usize, result: Result<Message, Error>) {
        let work = self.running.remove(i);
        self.failures = 0;
        self.effects.push(Effect::Complete(work.request.id, result));
    }

    fn fail_queue(&mut self) {
        for request in self.queue.drain(..) {
            self.effects.push(Effect::Complete(request.id, Err(Error::Unavailable)));
        }
    }

    pub(super) fn abandon(&mut self, i: usize, error: Error, now: f64) {
        let work = &mut self.running[i];
        work.grace = Some(now + self.limits.cancellation_grace);
        let (frame, op) = (work.frame_id, work.request.operation.id);
        self.effects.push(Effect::Complete(work.request.id, Err(error)));
        self.send(Kind::Cancel, frame, op, 0, Arc::default());
    }

    pub fn invalidate(&mut self) {
        for i in self.active() {
            self.effects.push(Effect::Complete(self.running[i].request.id, Err(Error::Unavailable)))
        }
        self.fail_queue();
        self.posts.clear();
        self.stop();
    }

    pub(super) fn lose(&mut self, error: Error, culprits: Option<&[u64]>, now: f64) {
        if matches!(self.phase, Phase::Stopped) {
            return;
        }
        let mut returned = Vec::new();
        self.running.sort_unstable_by_key(|w| w.request.id);
        for work in self.running.drain(..).filter(|w| w.grace.is_none()) {
            let mut request = work.request;
            let blamed = culprits.map(|ids| ids.contains(&work.frame_id));
            if work.execution == f64::INFINITY && !request.returned && blamed != Some(true) {
                request.returned = true;
                returned.push(request);
            } else {
                let reason = if blamed == Some(false) { Error::ConnectionLost } else { error };
                self.effects.push(Effect::Complete(request.id, Err(reason)));
            }
        }
        if matches!(self.phase, Phase::Starting(_)) {
            self.fail_queue()
        }
        if !returned.is_empty() {
            returned.append(&mut self.queue);
            self.queue = returned;
        }
        self.posts.clear();
        self.delay_launch(now);
        self.stop();
    }

    fn delay_launch(&mut self, now: f64) {
        self.failures = (self.failures + 1).min(16);
        let delay =
            if self.failures == 1 { 0.0 } else { self.limits.relaunch_delay * f64::from(1u32 << (self.failures - 2)) };
        self.next_launch = now
            + if self.cannot_start() {
                self.limits.failed_start_delay
            } else {
                delay.min(self.limits.maximum_relaunch_delay)
            };
        if self.limits.maximum_losses_per_minute != usize::MAX {
            self.recent_losses.retain(|&t| t > now - 60.0);
            self.recent_losses.push(now);
            if self.recent_losses.len() >= self.limits.maximum_losses_per_minute {
                self.next_launch = self.next_launch.max(self.recent_losses[0] + 60.0);
            }
        }
    }

    pub(super) fn stop(&mut self) {
        self.effects.extend(self.leases.iter().copied().map(Effect::Lost));
        self.leases.clear();
        if matches!(self.phase, Phase::Stopped) {
            return;
        }
        self.phase = Phase::Stopped;
        self.running.clear();
        self.idle = f64::INFINITY;
        self.decoder = Default::default();
        self.effects.push(Effect::Terminate(self.generation));
    }

    fn expire_queue(&mut self, deadline: f64, reason: Error) {
        self.queue.retain(|q| {
            if q.deadline <= deadline {
                self.effects.push(Effect::Complete(q.id, Err(reason)));
                false
            } else {
                true
            }
        });
    }

    pub(super) fn expire(&mut self, now: f64) {
        self.expire_queue(now, Error::DeadlineExceeded);
        if matches!(self.phase,Phase::Starting(deadline) if deadline<=now) {
            self.lose(Error::Unavailable, None, now)
        }
        if self.idle <= now {
            self.stop()
        }
        if !self.running.iter().any(|w| w.earliest() <= now) {
            return;
        }
        for i in self.active() {
            let work = &self.running[i];
            if work.request.deadline <= now && work.execution > now {
                self.abandon(i, Error::DeadlineExceeded, now);
            }
        }
        let overdue: Vec<_> = self.running.iter().filter(|w| w.execution <= now).map(|w| w.frame_id).collect();
        if !overdue.is_empty() && self.serving() {
            self.lose(Error::TimeLimitExceeded, Some(&overdue), now);
        }
        if !self.serving() && self.running.iter().any(|w| w.grace.is_some() && w.earliest() <= now) {
            self.stop()
        }
    }

    pub(super) fn pump(&mut self, now: f64) {
        if !self.has_work() {
            self.start_clocks(now);
            if self.is_ready() && self.running.is_empty() && self.leases.is_empty() && self.idle == f64::INFINITY {
                self.idle = now + self.limits.idle_time;
            }
            return;
        }
        self.idle = f64::INFINITY;
        match self.phase {
            Phase::Starting(_) => return,
            Phase::Stopped => {
                if self.next_launch > now {
                    if self.limits.refuses_paused_requests || self.cannot_start() {
                        let latest = if self.next_launch - now > self.limits.startup_time {
                            f64::INFINITY
                        } else {
                            self.next_launch
                        };
                        self.expire_queue(latest, Error::Unavailable);
                    }
                    return;
                }
                let Some(next) = self.generation.checked_add(1) else { return self.invalidate() };
                self.generation = next;
                self.phase = Phase::Starting(now + self.limits.startup_time);
                self.effects.push(Effect::Launch(next));
                self.send(Kind::Start, 0, 0, 0, Arc::default());
                return;
            }
            Phase::Ready => {}
        }
        for message in std::mem::take(&mut self.posts) {
            self.send(Kind::Message, 0, 0, 0, Arc::new(message));
        }
        self.start_clocks(now);
        while let Some(request) = self.take_next(now) {
            let Some(frame_id) = self.last_frame.checked_add(1) else {
                self.effects.push(Effect::Complete(request.id, Err(Error::Unavailable)));
                return self.invalidate();
            };
            self.last_frame = frame_id;
            let allowed = request.operation.time_limit.min(request.deadline - now);
            self.send(
                Kind::Request,
                frame_id,
                request.operation.id,
                milliseconds(allowed),
                Arc::clone(&request.message),
            );
            self.running.push(Running { frame_id, request, execution: f64::INFINITY, grace: None });
            self.start_clocks(now);
        }
    }

    fn start_clocks(&mut self, now: f64) {
        for work in self.running.iter_mut().take(self.concurrency) {
            if work.execution == f64::INFINITY {
                work.execution = now + work.request.operation.time_limit;
            }
        }
    }

    fn take_next(&mut self, now: f64) -> Option<Pending> {
        if self.queue.is_empty() || self.running.iter().any(|w| w.grace.unwrap_or(f64::INFINITY) <= now) {
            return None;
        }
        let free = |q: &Pending| {
            q.operation.lane.is_none() || self.running.iter().all(|w| w.request.operation.lane != q.operation.lane)
        };
        if self.running.len() >= self.concurrency {
            if self.running.len() >= self.concurrency + self.waiting
                || self.queue.iter().any(|q| q.priority != Priority::User)
            {
                return None;
            }
            return self.queue.iter().position(free).map(|i| self.queue.remove(i));
        }
        let busy = self.running.iter().filter(|w| w.request.priority == Priority::Background).count();
        let user = self.queue.iter().position(|q| q.priority == Priority::User && free(q));
        let background = if busy < (self.concurrency - 1).max(1) {
            self.queue.iter().position(|q| q.priority == Priority::Background && free(q))
        } else {
            None
        };
        let turn = user.is_none()
            || (background.is_some() && self.user_streak >= self.limits.user_requests_ahead_of_background);
        let index = if turn { background } else { user }?;
        self.user_streak = if turn || background.is_none() { 0 } else { self.user_streak + 1 };
        Some(self.queue.remove(index))
    }
}
