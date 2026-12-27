#![forbid(unsafe_code)]

pub mod connection;
pub mod speakers;
pub mod state;

pub type PeerId = i64;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Mute {
    pub can_unmute: bool,
    pub muted_by_you: bool,
}

impl Mute {
    pub const FORCED: Self = Self { can_unmute: false, muted_by_you: false };
}
