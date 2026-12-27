use std::sync::Arc;
use telegram_isolated_frame::{FrameError, Header};

#[derive(Debug, Clone, Copy)]
pub struct Limits {
    pub maximum_requests: usize,
    pub maximum_bytes: usize,
    pub request_lifetime: f64,
    pub startup_time: f64,
    pub cancellation_grace: f64,
    pub relaunch_delay: f64,
    pub maximum_relaunch_delay: f64,
    pub maximum_failed_starts: usize,
    pub failed_start_delay: f64,
    pub maximum_losses_per_minute: usize,
    pub idle_time: f64,
    pub user_requests_ahead_of_background: usize,
    pub refuses_paused_requests: bool,
}

impl Default for Limits {
    fn default() -> Self {
        Self {
            maximum_requests: 128,
            maximum_bytes: 64 << 20,
            request_lifetime: 30.0,
            startup_time: 30.0,
            cancellation_grace: 0.25,
            relaunch_delay: 0.25,
            maximum_relaunch_delay: 2.0,
            maximum_failed_starts: 5,
            failed_start_delay: 60.0,
            maximum_losses_per_minute: usize::MAX,
            idle_time: 90.0,
            user_requests_ahead_of_background: 8,
            refuses_paused_requests: false,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Priority {
    User,
    Background,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Error {
    Unavailable,
    UnsupportedOperation,
    InvalidRequest,
    Overloaded,
    Cancelled,
    DeadlineExceeded,
    TimeLimitExceeded,
    ConnectionLost,
    Crashed,
    ProtocolViolation(FrameError),
    InvalidReply,
    Rejected(u32),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Refusal {
    InvalidLimits,
    IdExhausted,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Operation {
    pub id: u32,
    pub maximum_reply_bytes: usize,
    pub time_limit: f64,
    pub lane: Option<u32>,
    pub reports_progress: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Attachments {
    pub handle: u64,
    pub files: usize,
    pub surfaces: usize,
}

#[derive(Default, Debug, PartialEq, Eq)]
pub struct Message {
    pub data: Vec<u8>,
    pub attachments: Option<Attachments>,
}

#[derive(Clone, Copy, Debug)]
pub struct MessageLimits {
    pub maximum_bytes: usize,
    pub surfaces: usize,
}

impl MessageLimits {
    pub(super) fn accepts(self, message: &Message, from_helper: bool) -> bool {
        !message.data.is_empty()
            && message.data.len() <= self.maximum_bytes
            && message
                .attachments
                .is_none_or(|a| a.files == 0 && a.surfaces <= if from_helper { self.surfaces } else { 0 })
    }
}

#[derive(Debug, PartialEq)]
pub enum Effect {
    Launch(u64),
    Send(Header, Arc<Message>),
    Terminate(u64),
    Progress(u64, f64),
    Message(Message),
    Complete(u64, Result<Message, Error>),
    Lost(u64),
}

impl Effect {
    pub fn is_for_connection(&self) -> bool {
        matches!(self, Self::Launch(_) | Self::Send(..) | Self::Terminate(_))
    }
}

#[derive(Debug)]
pub struct Candidate {
    pub generation: u64,
    pub frame_id: u64,
    pub operation: Operation,
    pub request: Arc<Message>,
    pub reply: Message,
}
