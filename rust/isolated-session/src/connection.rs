use crate::{Candidate, Effect, Error, Kind, Message, Phase, Session};
use std::sync::Arc;
use telegram_isolated_frame::{FrameError, Refusal};

impl Session {
    pub fn post(&mut self, message: Message, lease: u64, now: f64) {
        self.expire(now);
        if self.leases.contains(&lease) && self.messages.is_some_and(|m| m.accepts(&message, false)) {
            let bytes: usize = self.posts.iter().map(|m| m.data.len()).sum();
            if message.data.len() > self.limits.maximum_bytes - bytes {
                self.lose(Error::Overloaded, Some(&[]), now);
            } else {
                self.posts.push(message);
            }
        }
        self.pump(now);
    }

    pub fn refuse_message(&mut self, now: f64) {
        self.lose(Error::InvalidReply, Some(&[]), now);
        self.pump(now);
    }

    pub fn disconnect(&mut self, generation: u64, culprits: &[u64], now: f64) {
        self.expire(now);
        if self.is_live(generation) {
            if matches!(self.phase, Phase::Starting(_)) {
                self.failed_starts += 1
            }
            self.lose(Error::Crashed, Some(culprits), now);
        }
        self.pump(now);
    }

    pub fn receive(&mut self, message: Message, generation: u64, now: f64) {
        self.expire(now);
        if self.is_live(generation) {
            let attachments = message.attachments.filter(|a| a.files != 0 || a.surfaces != 0);
            self.decoder.append_message(message.data, attachments);
        }
        self.pump(now);
    }

    pub fn next_candidate(&mut self, generation: u64, now: f64) -> Option<Candidate> {
        while self.is_live(generation) {
            let starting = matches!(self.phase, Phase::Starting(_));
            let next = self.decoder.next_frame(|h| {
                if h.generation != generation {
                    return Err(FrameError::UnexpectedFrame);
                }
                if starting {
                    return if h.kind == Kind::Ready { Ok(()) } else { Err(FrameError::UnexpectedFrame) };
                }
                let maximum = if h.kind == Kind::Message {
                    self.messages.ok_or(FrameError::UnexpectedFrame)?.maximum_bytes
                } else {
                    let work =
                        self.running.iter().find(|w| w.frame_id == h.request_id).ok_or(FrameError::UnexpectedFrame)?;
                    let op = work.request.operation;
                    if h.operation != op.id
                        || !(matches!(h.kind, Kind::Reply | Kind::Failure)
                            || h.kind == Kind::Progress && op.reports_progress)
                    {
                        return Err(FrameError::UnexpectedFrame);
                    }
                    op.maximum_reply_bytes
                };
                if h.payload_bytes > maximum { Err(FrameError::ExcessLength) } else { Ok(()) }
            });
            match next {
                Ok(None) => return None,
                Err(Refusal::Frame(e) | Refusal::NotAdmitted(e)) => self.lose(Error::ProtocolViolation(e), None, now),
                Ok(Some(frame)) => {
                    let h = frame.header;
                    let message = Message { data: frame.payload, attachments: frame.attachments };
                    if starting {
                        self.phase = Phase::Ready;
                        self.failed_starts = 0;
                    } else if h.kind == Kind::Message {
                        if self.messages.is_some_and(|m| m.accepts(&message, true)) {
                            self.failures = 0;
                            self.effects.push(Effect::Message(message));
                        } else {
                            self.lose(Error::ProtocolViolation(FrameError::UnexpectedFrame), None, now);
                        }
                    } else if let Some(i) = self.running.iter().position(|w| w.frame_id == h.request_id) {
                        let work = &self.running[i];
                        if h.kind == Kind::Progress {
                            if work.grace.is_some() {
                                continue;
                            }
                            self.effects.push(Effect::Progress(work.request.id, f64::from(h.detail) / 1_000_000.0));
                        } else if work.grace.is_some() {
                            self.running.remove(i);
                        } else if h.kind == Kind::Failure {
                            self.finish(i, Err(Error::Rejected(h.detail)));
                        } else {
                            return Some(Candidate {
                                generation,
                                frame_id: h.request_id,
                                operation: work.request.operation,
                                request: Arc::clone(&work.request.message),
                                reply: message,
                            });
                        }
                    }
                }
            }
            self.pump(now);
        }
        None
    }

    pub fn settle(&mut self, candidate: Candidate, valid: bool, now: f64) {
        self.expire(now);
        if self.is_live(candidate.generation)
            && let Some(i) = self.running.iter().position(|w| w.frame_id == candidate.frame_id)
        {
            if !valid {
                self.lose(Error::InvalidReply, Some(&[candidate.frame_id]), now)
            } else if self.running[i].grace.is_some() {
                self.running.remove(i);
            } else {
                self.finish(i, Ok(candidate.reply))
            }
        }
        self.pump(now);
    }
}
