#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Mode {
    Rtc,
    Broadcast { external: bool },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Join {
    Rtc,
    StreamPlayer,
    CallContext,
    Remove,
}

pub fn join(mode: Mode, has_stream_player: bool) -> Join {
    match (mode, has_stream_player) {
        (Mode::Rtc, false) => Join::Rtc,
        (Mode::Broadcast { external: true }, true) => Join::StreamPlayer,
        (Mode::Broadcast { external: false }, false) => Join::CallContext,
        _ => Join::Remove,
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum JoinError {
    AnonymousNotAllowed,
    TooManyParticipants,
    Other,
}

impl JoinError {
    pub fn code(self) -> Option<&'static str> {
        match self {
            Self::AnonymousNotAllowed => Some("anonymousNotAllowed"),
            Self::TooManyParticipants => Some("tooManyParticipants"),
            Self::Other => None,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Call {
    pub id: i64,
    pub access_hash: i64,
}

pub fn call_to_leave(active: Option<Call>, known: Option<Call>) -> Option<Call> {
    active.or(known)
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Check {
    None,
    Start,
    Stop,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Network {
    Connecting,
    Connected,
}

pub fn network(connected: bool, was_connecting: Option<bool>) -> (Network, Check) {
    let check = if was_connecting == Some(!connected) {
        Check::None
    } else if connected {
        Check::Stop
    } else {
        Check::Start
    };
    (if connected { Network::Connected } else { Network::Connecting }, check)
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Phase {
    Requesting,
    Scheduled,
    Active,
    Established,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum After {
    None,
    Established,
    ScheduledActive,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Transition {
    pub wants_join: bool,
    pub reset_connecting: bool,
    pub after: After,
}

pub fn transition(previous: Phase, next: Phase) -> Transition {
    Transition {
        wants_join: next == Phase::Active && previous != next,
        reset_connecting: next == Phase::Requesting && previous != next,
        after: match (previous, next) {
            (Phase::Established, _) => After::None,
            (_, Phase::Established) => After::Established,
            (_, Phase::Scheduled) => After::ScheduledActive,
            _ => After::None,
        },
    }
}
